import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final String message;
  final int? statusCode;
  const ApiException(this.message, {this.statusCode});
  @override
  String toString() => message;
}

class ReCircleApi {
  ReCircleApi({
    http.Client? client,
    FlutterSecureStorage? storage,
    String? baseUrl,
  }) : _client = client ?? http.Client(),
       _baseUrl = baseUrl ?? ReCircleApi.baseUrl,
       _storage = storage ?? const FlutterSecureStorage();

  final http.Client _client;
  final String _baseUrl;
  final FlutterSecureStorage _storage;
  static const _tokenKey = 'recircle_access_token';
  static const _configuredBaseUrl = String.fromEnvironment('API_BASE_URL');
  static const productionBaseUrl =
      'https://recircle-backend-upbt.onrender.com/api/v1';

  static String resolveBaseUrl(String configured, {required bool debugMode}) {
    final value = configured.trim();
    if (value.isNotEmpty) return value.replaceFirst(RegExp(r'/+$'), '');
    // Default both debug and release installs to the hosted API so a physical
    // phone never inherits the Android emulator's loopback-only address.
    // Local development remains opt-in through --dart-define=API_BASE_URL=...
    return productionBaseUrl;
  }

  static String get baseUrl =>
      resolveBaseUrl(_configuredBaseUrl, debugMode: kDebugMode);

  static String? get configurationError {
    final value = baseUrl;
    if (value.isEmpty) {
      return 'Production API URL is missing. Build with '
          '--dart-define=API_BASE_URL=https://your-api-host/api/v1.';
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return 'API_BASE_URL must be a valid API URL ending in /api/v1.';
    }
    if (uri.path.replaceFirst(RegExp(r'/+$'), '') != '/api/v1') {
      return 'API_BASE_URL must end in /api/v1.';
    }
    final host = uri.host.toLowerCase();
    final privateIpv4 =
        RegExp(r'^(10\.|127\.|192\.168\.|169\.254\.)').hasMatch(host) ||
        RegExp(r'^172\.(1[6-9]|2[0-9]|3[01])\.').hasMatch(host);
    if (kReleaseMode &&
        (host == 'localhost' ||
            host.endsWith('.localhost') ||
            host == '::1' ||
            host == '0.0.0.0' ||
            privateIpv4)) {
      return 'Release API_BASE_URL must use a publicly reachable host, not '
          'localhost or a private network address.';
    }
    if (kReleaseMode && uri.scheme != 'https') {
      return 'Release builds require an HTTPS API_BASE_URL.';
    }
    if (kReleaseMode && value != productionBaseUrl) {
      return 'Release builds must use $productionBaseUrl.';
    }
    if (!kReleaseMode && !{'http', 'https'}.contains(uri.scheme)) {
      return 'API_BASE_URL must use HTTP or HTTPS.';
    }
    return null;
  }

  String? _token;
  bool get hasSessionToken => _token != null;

  Future<void> restoreToken() async =>
      _token = await _storage.read(key: _tokenKey);
  Future<void> saveToken(String token) async {
    _token = token;
    await _storage.write(key: _tokenKey, value: token);
  }

  Future<void> clearToken() async {
    _token = null;
    await _storage.delete(key: _tokenKey);
  }

  Future<dynamic> get(String path) => _send('GET', path);
  Future<dynamic> post(String path, [Map<String, dynamic>? body]) =>
      _send('POST', path, body);
  Future<dynamic> patch(String path, Map<String, dynamic> body) =>
      _send('PATCH', path, body);

  Future<dynamic> getAnalysisHistory({int page = 1, int limit = 20}) =>
      get('/analysis/history?page=$page&limit=$limit');

  Future<dynamic> getAnalysisDetail(String id) =>
      get('/analysis/history/${Uri.encodeComponent(id)}');

  Future<dynamic> getRequest(String id) =>
      get('/requests/${Uri.encodeComponent(id)}');

  Future<dynamic> getPartnerProfile(String id) =>
      get('/partners/${Uri.encodeComponent(id)}');

  Future<dynamic> getOwnPartnerProfile() => get('/partner/profile');

  Future<dynamic> updateOwnPartnerProfile(Map<String, dynamic> profile) =>
      patch('/partner/profile', profile);

  Future<dynamic> cancelRequest(String id, {String? reason}) => post(
    '/requests/${Uri.encodeComponent(id)}/cancel',
    {if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim()},
  );

  Future<dynamic> getNotifications({int page = 1, int limit = 50}) =>
      get('/notifications?page=$page&limit=$limit');

  Future<dynamic> markNotificationRead(String id) =>
      patch('/notifications/${Uri.encodeComponent(id)}/read', {});

  Future<dynamic> markAllNotificationsRead() =>
      patch('/notifications/read-all', {});

  Future<dynamic> analyzeImage({
    required Uint8List image,
    required String mimeType,
    String? manualCategory,
  }) async {
    final stopwatch = Stopwatch()..start();
    debugPrint('ReCircle API POST /analysis started');
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': mimeType,
    };
    if (_token != null) headers['Authorization'] = 'Bearer $_token';
    if (manualCategory != null) {
      headers['X-ReCircle-Category'] = manualCategory;
    }
    try {
      final request = http.Request('POST', Uri.parse('$_baseUrl/analysis'))
        ..headers.addAll(headers)
        ..bodyBytes = image;
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 120));
      stopwatch.stop();
      debugPrint(
        'ReCircle API POST /analysis completed '
        'status=${response.statusCode} elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return await _decodeResponse(response);
    } on TimeoutException {
      stopwatch.stop();
      debugPrint(
        'ReCircle API POST /analysis failed '
        'type=timeout elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      throw const ApiException(
        'The hosted analysis service may still be starting. Wait a moment and retry.',
      );
    } on http.ClientException {
      stopwatch.stop();
      debugPrint(
        'ReCircle API POST /analysis failed '
        'type=connection elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      throw const ApiException(
        'Could not reach the ReCircle analysis service. Check your connection and retry.',
      );
    } on SocketException {
      stopwatch.stop();
      debugPrint(
        'ReCircle API POST /analysis failed '
        'type=connection elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      throw const ApiException(
        'Could not reach the ReCircle analysis service. Check your connection and retry.',
      );
    } on HandshakeException {
      stopwatch.stop();
      debugPrint(
        'ReCircle API POST /analysis failed '
        'type=secure_connection elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      throw const ApiException(
        'Could not establish a secure connection to ReCircle. Check your connection and device date and time.',
      );
    } on FormatException {
      stopwatch.stop();
      debugPrint(
        'ReCircle API POST /analysis failed '
        'type=invalid_response elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      throw const ApiException('The server returned an invalid response.');
    }
  }

  Future<dynamic> _send(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final uri = Uri.parse('$_baseUrl$path');
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    };
    if (_token != null) headers['Authorization'] = 'Bearer $_token';
    try {
      final request = http.Request(method, uri)..headers.addAll(headers);
      if (body != null) request.body = jsonEncode(body);
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 120));
      return await _decodeResponse(response);
    } on TimeoutException {
      throw const ApiException(
        'The hosted server may still be starting. Wait a moment and retry.',
      );
    } on http.ClientException {
      throw const ApiException(
        'Could not reach ReCircle server. Check the API address and network.',
      );
    } on SocketException {
      throw const ApiException(
        'Could not reach ReCircle server. Check the API address and network.',
      );
    } on HandshakeException {
      throw const ApiException(
        'Could not establish a secure connection to ReCircle. Check your connection and device date and time.',
      );
    } on FormatException {
      throw const ApiException('The server returned an invalid response.');
    }
  }

  Future<dynamic> _decodeResponse(http.Response response) async {
    final isAnalysisRequest =
        response.request?.url.path.endsWith('/analysis') ?? false;
    final hadToken = _token != null;
    Map<String, dynamic> decoded;
    try {
      final body = response.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(response.body);
      if (body is! Map) throw const FormatException('Expected a JSON object');
      decoded = body.cast<String, dynamic>();
    } on FormatException {
      final message = isAnalysisRequest && response.statusCode == 503
          ? 'The hosted analysis service is starting. Wait about a minute and retry.'
          : isAnalysisRequest
          ? 'The analysis service returned an unreadable response. Please retry.'
          : 'The server returned an invalid response.';
      throw ApiException(message, statusCode: response.statusCode);
    }
    if (response.statusCode == 401 && hadToken) await clearToken();
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        decoded['success'] != true) {
      final error = decoded['error'];
      final code = error is Map ? error['code'] : null;
      final isAnalysisRequest =
          response.request?.url.path.endsWith('/analysis') ?? false;
      final isCancellationRequest =
          response.request?.url.path.endsWith('/cancel') ?? false;
      final message = switch (code) {
        'ANALYSIS_RATE_LIMIT' =>
          'Too many image analyses. Please wait and retry.',
        'GEMINI_QUOTA' => 'Image analysis is busy. Please wait and retry.',
        'GEMINI_MODEL_UNAVAILABLE' =>
          'Image analysis is temporarily unavailable. Please retry later.',
        'GEMINI_SAFETY_BLOCK' => 'The image could not be analyzed by the safety filter. Choose another image and retry.',
        'ANALYSIS_STORAGE_UNAVAILABLE' =>
          'Analysis could not be saved. Check your connection and retry.',
        'INVALID_IMAGE' => 'This image could not be analyzed. Choose a JPG, PNG, or WebP photo and retry.',
        _ => switch (response.statusCode) {
          400 =>
            error is Map && error['message'] is String
                ? error['message'] as String
                : 'Check the information you entered and try again.',
          401 =>
            !hadToken
                ? isAnalysisRequest
                      ? 'Sign in to your ReCircle account to analyze this item.'
                      : 'Email or password is incorrect.'
                : isAnalysisRequest
                ? 'Your session expired. Sign in again to analyze this item.'
                : 'Your session expired. Sign in again to continue.',
          403 =>
            isCancellationRequest
                ? 'You can only cancel your own pickup request.'
                : 'This account cannot analyze images.',
          404 =>
            isCancellationRequest
                ? 'This pickup request could not be found.'
                : 'The requested information could not be found.',
          413 =>
            isAnalysisRequest
                ? 'This image is too large. Choose an image under 8 MB.'
                : 'The request was too large. Please retry.',
          429 => 'Too many requests. Please wait and retry.',
          502 =>
            isAnalysisRequest
                ? 'The analysis service returned an unreadable result. Please retry.'
                : 'ReCircle could not complete the request. Please retry.',
          503 =>
            isAnalysisRequest
                ? 'Image analysis is temporarily unavailable. Please retry shortly.'
                : error is Map &&
                      error['message'] is String &&
                      error['message'] != 'Internal server error'
                ? error['message'] as String
                : 'ReCircle is temporarily unavailable. Please retry shortly.',
          504 =>
            isAnalysisRequest
                ? 'Image analysis timed out. Check the connection and retry.'
                : 'The request timed out. Check the connection and retry.',
          409 =>
            isCancellationRequest
                ? 'This pickup can no longer be cancelled. Refresh its status.'
                : 'An account with this email already exists. Sign in instead.',
          >= 500 =>
            isAnalysisRequest
                ? 'ReCircle could not complete image analysis. Please retry shortly.'
                : 'ReCircle is having trouble right now. Try again shortly.',
          _ =>
            error is Map && error['message'] is String
                ? error['message'] as String
                : 'Request failed. Please try again.',
        },
      };
      throw ApiException(message, statusCode: response.statusCode);
    }
    return decoded['data'] ?? decoded;
  }

  Future<dynamic> register(String name, String email, String password) => post(
    '/auth/register',
    {'name': name, 'email': email, 'password': password},
  );
  Future<dynamic> login(String email, String password) =>
      post('/auth/login', {'email': email, 'password': password});
}
