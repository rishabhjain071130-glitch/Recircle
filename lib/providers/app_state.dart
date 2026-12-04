import 'package:flutter/foundation.dart';

import '../models/user.dart';
import '../models/pickup.dart';
import '../models/impact_stats.dart';
import '../models/ewaste_weight_estimates.dart';
import '../models/reuse_idea.dart';
import '../models/app_notification.dart';
import '../features/requests/data/recircle_api.dart';

class AppState extends ChangeNotifier {
  AppState({ReCircleApi? api}) : api = api ?? ReCircleApi();

  User _user = User.defaultUser;
  final List<Pickup> _pickups = [];
  final List<AppNotification> _notifications = [];
  int _unreadNotificationCount = 0;
  final ReCircleApi api;
  bool sessionReady = false;
  bool loadingRequests = false;
  String? currentRole;
  String? requestError;
  bool loadingNotifications = false;
  String? notificationError;
  bool get isAuthenticated => currentRole != null;
  bool get isPartner => currentRole == 'partner';
  bool get isAdmin => currentRole == 'admin';
  ImpactStats _impactStats = const ImpactStats(
    itemsReused: 0,
    itemsRecycled: 0,
    pickupsCompleted: 0,
    rewardPoints: 0,
    estimatedWasteDivertedKg: 0,
  );
  final List<RewardActivity> _rewardActivities = [];
  final Set<String> _savedReuseIdeaIds = {};

  User get user => _user;
  List<Pickup> get pickups => List.unmodifiable(_pickups);
  List<AppNotification> get notifications => List.unmodifiable(_notifications);
  int get unreadNotificationCount => _unreadNotificationCount;
  ImpactStats get impactStats => _impactStats.copyWith(
    pickupsCompleted: _pickups
        .where((pickup) => pickup.status == PickupStatus.completed)
        .length,
  );
  List<RewardActivity> get rewardActivities =>
      List.unmodifiable(_rewardActivities);
  bool isReuseIdeaSaved(String ideaId) => _savedReuseIdeaIds.contains(ideaId);

  Future<void> restoreSession() async {
    try {
      await api.restoreToken();
      if (!api.hasSessionToken) return;
      final profile = (await api.get('/auth/me') as Map)
          .cast<String, dynamic>();
      _setProfile(profile);
      await refreshRequests();
    } on ApiException catch (error) {
      requestError = error.message;
      if (error.statusCode == 401) await logout();
    } finally {
      if (isAuthenticated) {
        try {
          await refreshNotifications();
        } on ApiException {
          // Notifications are optional when the server is temporarily offline.
        } catch (_) {
          // Keep restored authentication if a notification response is malformed.
        }
      }
      sessionReady = true;
      notifyListeners();
    }
  }

  Future<void> login(String email, String password) async {
    final result = (await api.login(email, password) as Map)
        .cast<String, dynamic>();
    await api.saveToken(result['token'] as String);
    _setProfile((result['user'] as Map).cast<String, dynamic>());
    try {
      await refreshRequests();
    } on ApiException {
      /* Keep a valid session when the request list is temporarily offline. */
    }
    try {
      await refreshNotifications();
    } on ApiException {
      /* Keep a valid session when notifications are temporarily offline. */
    } catch (_) {
      /* Keep a valid session if notification data cannot be parsed. */
    }
    notifyListeners();
  }

  Future<void> register(String name, String email, String password) async {
    final result = (await api.register(name, email, password) as Map)
        .cast<String, dynamic>();
    await api.saveToken(result['token'] as String);
    _setProfile((result['user'] as Map).cast<String, dynamic>());
    try {
      await refreshRequests();
    } on ApiException {
      /* Keep a valid session when the request list is temporarily offline. */
    }
    try {
      await refreshNotifications();
    } on ApiException {
      /* Keep a valid session when notifications are temporarily offline. */
    } catch (_) {
      /* Keep a valid session if notification data cannot be parsed. */
    }
    notifyListeners();
  }

  void _setProfile(Map<String, dynamic> profile) {
    currentRole = profile['role']?.toString();
    final address = profile['address']?.toString().trim() ?? '';
    final city = profile['city']?.toString().trim() ?? '';
    final pinCode = profile['pinCode']?.toString().trim() ?? '';
    final location = profile['location']?.toString().trim();
    _user = User(
      name: profile['name']?.toString().trim() ?? '',
      email: profile['email']?.toString() ?? '',
      phone: profile['phone']?.toString().trim() ?? '',
      address: address,
      city: city,
      pinCode: pinCode,
      location: location?.isNotEmpty == true
          ? location!
          : [
              address,
              city,
              pinCode,
            ].where((part) => part.isNotEmpty).join(', '),
      avatarUrl: profile['avatarUrl']?.toString() ?? '',
      createdAt: DateTime.tryParse(profile['createdAt']?.toString() ?? ''),
    );
  }

  Future<void> logout() async {
    await api.clearToken();
    currentRole = null;
    _user = User.defaultUser;
    _pickups.clear();
    _notifications.clear();
    _unreadNotificationCount = 0;
    _impactStats = const ImpactStats();
    _rewardActivities.clear();
    requestError = null;
    notificationError = null;
    notifyListeners();
  }

  Future<void> refreshRequests() async {
    loadingRequests = true;
    requestError = null;
    notifyListeners();
    try {
      final result = isPartner
          ? await api.get('/partner/requests/mine')
          : await api.get('/requests/mine');
      if (result is! List) {
        throw const ApiException(
          'The server returned an invalid requests list.',
        );
      }
      // Parse the complete response before replacing cached records. A single
      // malformed document must not make a refresh look like an empty inbox.
      final pickups = result
          .whereType<Map>()
          .map((entry) => Pickup.fromApiJson(entry.cast<String, dynamic>()))
          .toList();
      _pickups
        ..clear()
        ..addAll(pickups);
    } on ApiException catch (error) {
      requestError = error.message;
      if (error.statusCode == 401) {
        currentRole = null;
        _user = User.defaultUser;
        _pickups.clear();
        _notifications.clear();
        _unreadNotificationCount = 0;
      }
      rethrow;
    } catch (error) {
      requestError = 'Could not parse pickup requests: $error';
      rethrow;
    } finally {
      loadingRequests = false;
      notifyListeners();
    }
  }

  Future<Pickup?> refreshRequest(String id) async {
    try {
      final result = await api.getRequest(id);
      final pickup = Pickup.fromApiJson(
        (result as Map).cast<String, dynamic>(),
      );
      final index = _pickups.indexWhere((item) => item.id == id);
      if (index >= 0) {
        _pickups[index] = pickup;
      } else {
        _pickups.insert(0, pickup);
      }
      notifyListeners();
      return pickup;
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        currentRole = null;
        _user = User.defaultUser;
        _pickups.clear();
        _notifications.clear();
        _unreadNotificationCount = 0;
      }
      notifyListeners();
      rethrow;
    }
  }

  Future<Pickup> cancelRequest(String id, {String? reason}) async {
    final result = await api.cancelRequest(id, reason: reason);
    final pickup = Pickup.fromApiJson((result as Map).cast<String, dynamic>());
    final index = _pickups.indexWhere((item) => item.id == id);
    if (index >= 0) {
      _pickups[index] = pickup;
    } else {
      _pickups.insert(0, pickup);
    }
    notifyListeners();
    try {
      await refreshNotifications();
    } on ApiException {
      // The cancellation is already saved; notification refresh can be retried later.
    }
    return pickup;
  }

  Future<void> refreshNotifications() async {
    if (!isAuthenticated) return;
    loadingNotifications = true;
    notificationError = null;
    notifyListeners();
    try {
      final result = await api.getNotifications();
      final data = (result as Map).cast<String, dynamic>();
      final items = (data['items'] as List?) ?? const [];
      _notifications
        ..clear()
        ..addAll(
          items.whereType<Map>().map(
            (item) => AppNotification.fromJson(item.cast<String, dynamic>()),
          ),
        );
      final unreadCount = data['unreadCount'];
      _unreadNotificationCount = unreadCount is num
          ? unreadCount.toInt()
          : _notifications.where((notification) => !notification.isRead).length;
    } on ApiException catch (error) {
      notificationError = error.message;
      if (error.statusCode == 401) {
        currentRole = null;
        _user = User.defaultUser;
        _notifications.clear();
        _unreadNotificationCount = 0;
      }
      rethrow;
    } catch (_) {
      notificationError = 'Could not load notifications. Please retry.';
      rethrow;
    } finally {
      loadingNotifications = false;
      notifyListeners();
    }
  }

  Future<void> markNotificationRead(String id) async {
    await api.markNotificationRead(id);
    final index = _notifications.indexWhere((item) => item.id == id);
    if (index >= 0 && !_notifications[index].isRead) {
      _notifications[index] = _notifications[index].copyWith(isRead: true);
      _unreadNotificationCount = (_unreadNotificationCount - 1)
          .clamp(0, 1 << 31)
          .toInt();
      notifyListeners();
    }
  }

  Future<void> markAllNotificationsRead() async {
    await api.markAllNotificationsRead();
    for (var index = 0; index < _notifications.length; index++) {
      _notifications[index] = _notifications[index].copyWith(isRead: true);
    }
    _unreadNotificationCount = 0;
    notifyListeners();
  }

  Future<Pickup> createRequest({
    required String itemName,
    required String category,
    required String condition,
    required int quantity,
    required String address,
    required String contactName,
    required String contactPhone,
    String? notes,
    String? preferredDate,
    String? preferredTime,
    String? preferredPartnerId,
  }) async {
    final pickupDetails = <String, dynamic>{
      'address': address,
      'contactName': contactName,
      'contactPhone': contactPhone,
    };
    if (preferredDate != null) pickupDetails['preferredDate'] = preferredDate;
    if (preferredTime != null) pickupDetails['preferredTime'] = preferredTime;
    if (notes != null && notes.isNotEmpty) pickupDetails['notes'] = notes;
    if (preferredPartnerId != null && preferredPartnerId.isNotEmpty) {
      pickupDetails['preferredPartnerId'] = preferredPartnerId;
    }
    final result = await api.post('/requests', {
      'item': {
        'category': category,
        'name': itemName,
        'condition': condition,
        'quantity': quantity,
      },
      'pickup': pickupDetails,
    });
    final raw = (result as Map).cast<String, dynamic>();
    final pickup = Pickup.fromApiJson(raw);
    _pickups.insert(0, pickup);
    notifyListeners();
    return pickup;
  }

  Future<List<Pickup>> eligibleRequests() async {
    final result = await api.get('/partner/requests/eligible');
    return ((result as List?) ?? const [])
        .whereType<Map>()
        .map((entry) => Pickup.fromApiJson(entry.cast<String, dynamic>()))
        .toList();
  }

  Future<Pickup> acceptRequest(String id) async {
    final result = await api.post('/partner/requests/$id/accept');
    final pickup = Pickup.fromApiJson((result as Map).cast<String, dynamic>());
    _upsertPickup(pickup);
    await _refreshPartnerAfterMutation();
    return pickup;
  }

  Future<void> updatePartnerStatus(
    String id,
    PickupStatus target, {
    String note = '',
  }) async {
    final status = switch (target) {
      PickupStatus.collected => 'Collected',
      PickupStatus.processing => 'ReceivedForProcessing',
      PickupStatus.completed => 'Completed',
      _ => throw const ApiException('This status transition is not available.'),
    };
    final result = await api.patch('/partner/requests/$id/status', {
      'status': status,
      if (note.isNotEmpty) 'note': note,
    });
    final pickup = Pickup.fromApiJson((result as Map).cast<String, dynamic>());
    _upsertPickup(pickup);
    await _refreshPartnerAfterMutation();
  }

  void _upsertPickup(Pickup pickup) {
    final index = _pickups.indexWhere((item) => item.id == pickup.id);
    if (index < 0) {
      _pickups.insert(0, pickup);
    } else {
      _pickups[index] = pickup;
    }
    notifyListeners();
  }

  Future<void> _refreshPartnerAfterMutation() async {
    // The mutation response is authoritative and already stored above. Keep
    // it visible if either follow-up refresh is temporarily unavailable.
    try {
      await refreshRequests();
    } catch (_) {
      // The refresh exposes its useful error through requestError.
    }
    try {
      await refreshNotifications();
    } catch (_) {
      // The refresh exposes its useful error through notificationError.
    }
  }

  void toggleSavedReuseIdea(String ideaId) {
    if (!_savedReuseIdeaIds.add(ideaId)) {
      _savedReuseIdeaIds.remove(ideaId);
    }
    notifyListeners();
  }

  Pickup? get activePickup {
    final active = _pickups.where((p) => p.isActive).toList();
    if (active.isNotEmpty) {
      return active.first;
    }
    return null;
  }

  void updateUser(User updatedUser) {
    _user = updatedUser;
    notifyListeners();
  }

  void markItemAsReused(ReuseIdea idea, {String? itemName, String? category}) {
    _recordItemImpact(
      itemName: itemName ?? idea.title,
      category: category ?? idea.category,
      reused: true,
    );
  }

  void markAnalyzedItemAsReused({
    required String itemName,
    required String category,
  }) => _recordItemImpact(itemName: itemName, category: category, reused: true);

  void markAnalyzedItemAsRecycled({
    required String itemName,
    required String category,
  }) =>
      _recordItemImpact(itemName: itemName, category: category, reused: false);

  void _recordItemImpact({
    required String itemName,
    required String category,
    required bool reused,
  }) {
    const pointsEarned = 20;
    final estimatedWeightKg = EwasteWeightEstimates.estimateKg(
      category: category,
      itemName: itemName,
    );
    _impactStats = _impactStats.copyWith(
      itemsReused: _impactStats.itemsReused + (reused ? 1 : 0),
      itemsRecycled: _impactStats.itemsRecycled + (reused ? 0 : 1),
      rewardPoints: _impactStats.rewardPoints + (reused ? pointsEarned : 0),
      estimatedWasteDivertedKg:
          _impactStats.estimatedWasteDivertedKg + estimatedWeightKg,
    );

    _rewardActivities.insert(
      0,
      RewardActivity(
        title: '${reused ? 'Reused' : 'Marked for recycling'}: $itemName',
        category: category,
        points: reused ? pointsEarned : 0,
        date: DateTime.now(),
        note: reused
            ? 'Demo points only. No reward has been verified or issued. '
                  'Impact uses an estimated category weight.'
            : 'Impact uses an estimated category weight. Recycling or '
                  'facility delivery has not been verified.',
      ),
    );
    notifyListeners();
  }
}
