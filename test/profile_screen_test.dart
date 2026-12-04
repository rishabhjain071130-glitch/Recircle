import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:recircle/features/requests/data/recircle_api.dart';
import 'package:recircle/providers/app_state.dart';
import 'package:recircle/screens/profile_screen.dart';

void main() {
  testWidgets('profile uses authenticated data and backend pickup counts', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(360, 820);
    tester.view.devicePixelRatio = 1;
    final fixture = await _ProfileFixture.create();
    await tester.pumpWidget(_profileApp(fixture.state));
    await tester.pumpAndSettle();

    expect(find.text('Riya Patel'), findsWidgets);
    expect(find.text('riya.patel@example.test'), findsWidgets);
    expect(find.text('CUSTOMER'), findsOneWidget);
    expect(find.text('Member since'), findsNothing);
    expect(find.text('Your Name'), findsNothing);
    expect(find.text('user@example.com'), findsNothing);
    expect(find.textContaining('points available'), findsNothing);
    _expectActivity('Total pickups', 3);
    _expectActivity('Active pickups', 1);
    _expectActivity('Completed', 1);
    _expectActivity('Cancelled', 1);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(900, 1100);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('optional account fields render only when supplied', (
    tester,
  ) async {
    final fixture = await _ProfileFixture.create(pickups: const []);
    fixture.state.updateUser(
      fixture.state.user.copyWith(
        phone: '+1 555 0100',
        address: '24 Cedar Lane',
        city: 'Portland',
        pinCode: '97201',
        createdAt: DateTime.utc(2024, 5, 10),
      ),
    );
    await tester.pumpWidget(_profileApp(fixture.state));
    await tester.pumpAndSettle();

    expect(find.text('+1 555 0100'), findsOneWidget);
    expect(find.text('24 Cedar Lane'), findsOneWidget);
    expect(find.text('Portland'), findsOneWidget);
    expect(find.text('97201'), findsOneWidget);
    expect(find.text('Member since May 2024'), findsOneWidget);
    expect(find.text('Not provided'), findsNothing);
  });

  testWidgets('unsupported customer edits stay read-only with empty fields', (
    tester,
  ) async {
    final fixture = await _ProfileFixture.create(pickups: const []);
    await tester.pumpWidget(_profileApp(fixture.state));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Profile details are read-only.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('updates are not supported yet'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Save Changes'), findsNothing);
    expect(find.text('Not provided'), findsNWidgets(4));
    _expectActivity('Total pickups', 0);
    expect(find.text('No pickup activity yet.'), findsOneWidget);
  });

  testWidgets('sign out requires confirmation and clears the session', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    final fixture = await _ProfileFixture.create();
    await tester.pumpWidget(_profileApp(fixture.state));
    await tester.pumpAndSettle();

    final signOut = find.byKey(const ValueKey<String>('profile-sign-out'));
    await _scrollUntilHit(tester, signOut);
    await tester.tap(signOut);
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
    expect(fixture.state.isAuthenticated, isTrue);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fixture.state.isAuthenticated, isTrue);

    await tester.tap(signOut);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(fixture.state.isAuthenticated, isFalse);
    expect(fixture.state.user.name, isEmpty);
    expect(fixture.state.user.email, isEmpty);
  });

  testWidgets('pickup API failure shows its error and retains cached counts', (
    tester,
  ) async {
    final fixture = await _ProfileFixture.create();
    await tester.pumpWidget(_profileApp(fixture.state));
    await tester.pumpAndSettle();

    fixture.failRequests = true;
    await expectLater(
      fixture.state.refreshRequests(),
      throwsA(isA<ApiException>()),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Pickup service is temporarily unavailable'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    _expectActivity('Total pickups', 3);
    expect(fixture.state.pickups, hasLength(3));
  });

  testWidgets('expired sessions clear cached profile data', (tester) async {
    final fixture = await _ProfileFixture.create();
    fixture.failureStatus = 401;
    await expectLater(
      fixture.state.refreshRequests(),
      throwsA(isA<ApiException>()),
    );

    expect(fixture.state.isAuthenticated, isFalse);
    expect(fixture.state.user.name, isEmpty);
    expect(fixture.state.user.email, isEmpty);
    expect(fixture.state.pickups, isEmpty);
    expect(fixture.storage.values, isNot(contains('recircle_access_token')));
  });
}

Widget _profileApp(AppState state) =>
    MaterialApp(home: ProfileScreen(appState: state));

Future<void> _scrollUntilHit(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 12; attempt++) {
    if (finder.hitTestable().evaluate().isNotEmpty) return;
    await tester.drag(
      find.byKey(const ValueKey<String>('customer-profile-scroll')),
      const Offset(0, -320),
    );
    await tester.pumpAndSettle();
  }
  expect(finder.hitTestable(), findsOneWidget);
}

void _expectActivity(String label, int value) {
  final key = ValueKey<String>(
    'profile-activity-${label.toLowerCase().replaceAll(' ', '-')}',
  );
  final card = find.byKey(key);
  expect(card, findsOneWidget);
  expect(
    find.descendant(of: card, matching: find.text('$value')),
    findsOneWidget,
  );
}

class _ProfileFixture {
  _ProfileFixture(this.state, this.storage, this._setFailureStatus);

  final AppState state;
  final _MemorySecureStorage storage;
  final void Function(int? value) _setFailureStatus;

  set failRequests(bool value) => _setFailureStatus(value ? 503 : null);
  set failureStatus(int? value) => _setFailureStatus(value);

  static Future<_ProfileFixture> create({
    List<Map<String, dynamic>>? pickups,
  }) async {
    int? failureStatus;
    final storage = _MemorySecureStorage();
    final api = ReCircleApi(
      storage: storage,
      client: MockClient((request) async {
        if (request.url.path.endsWith('/auth/login')) {
          return _response(request, {
            'success': true,
            'data': {
              'token': 'profile-test-token',
              'user': {
                'id': 'customer-1',
                'name': 'Riya Patel',
                'email': 'riya.patel@example.test',
                'role': 'customer',
              },
            },
          });
        }
        if (request.url.path.endsWith('/requests/mine')) {
          if (failureStatus != null) {
            return _response(request, {
              'success': false,
              'error': {'message': 'Pickup service is temporarily unavailable'},
            }, status: failureStatus!);
          }
          return _response(request, {
            'success': true,
            'data': pickups ?? _pickupFixtures(),
          });
        }
        if (request.url.path.endsWith('/notifications')) {
          return _response(request, {
            'success': true,
            'data': {'items': [], 'unreadCount': 0},
          });
        }
        return _response(request, {
          'success': false,
          'error': {'message': 'Unexpected test request'},
        }, status: 404);
      }),
    );
    final state = AppState(api: api);
    await state.login('riya.patel@example.test', 'password');
    state.sessionReady = true;
    return _ProfileFixture(state, storage, (value) => failureStatus = value);
  }
}

List<Map<String, dynamic>> _pickupFixtures() => [
  _pickup('pickup-1', 'Laptop', 'Submitted'),
  _pickup('pickup-2', 'Phone', 'Completed'),
  _pickup('pickup-3', 'Battery', 'Cancelled'),
];

Map<String, dynamic> _pickup(String id, String name, String status) => {
  '_id': id,
  'item': {
    'category': 'E-Waste',
    'name': name,
    'condition': 'Used',
    'quantity': 1,
  },
  'pickup': {
    'address': '1 Pickup Road',
    'contactName': 'Riya Patel',
    'contactPhone': '+1 555 0100',
    'preferredDate': 'Tomorrow',
    'preferredTime': '10:00 AM',
  },
  'status': status,
  'createdAt': '2026-11-01T10:00:00Z',
  'history': [],
};

http.Response _response(
  http.Request request,
  Map<String, dynamic> body, {
  int status = 200,
}) => http.Response(jsonEncode(body), status, request: request);

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> values = {};

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => values[key];

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    values.remove(key);
  }
}
