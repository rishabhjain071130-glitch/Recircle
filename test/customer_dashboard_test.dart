import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:recircle/features/requests/data/recircle_api.dart';
import 'package:recircle/providers/app_state.dart';
import 'package:recircle/screens/home_screen.dart';

void main() {
  testWidgets(
    'dashboard shows the signed-in customer and backend pickup counts',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = await _DashboardFixture.create(
        pickups: _pickupFixtures(),
      );
      tester.view.physicalSize = const Size(320, 820);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(_dashboard(fixture.state));
      await tester.pumpAndSettle();

      expect(find.text('Welcome, Riya'), findsOneWidget);
      expect(find.byTooltip('Notifications, 2 unread'), findsOneWidget);
      expect(find.text('Rewards are on the way'), findsOneWidget);
      expect(find.text('Demo points'), findsNothing);
      await _scrollUntilVisible(tester, find.text('Total requests'));
      await tester.pumpAndSettle();
      _expectCount('Total requests', 6);
      _expectCount('Submitted', 1);
      _expectCount('Accepted', 1);
      _expectCount('Collected', 1);
      _expectCount('Processing', 1);
      _expectCount('Completed', 1);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(800, 1000);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('refresh errors preserve pickups and provide a retry state', (
    tester,
  ) async {
    final fixture = await _DashboardFixture.create(
      pickups: [_pickupFixtures().first],
    );
    await tester.pumpWidget(_dashboard(fixture.state));
    await tester.pumpAndSettle();
    await _scrollUntilVisible(tester, find.text('Old laptop'));
    await tester.pumpAndSettle();
    expect(find.text('Old laptop'), findsOneWidget);

    fixture.failRequests = true;
    await expectLater(
      fixture.state.refreshRequests(),
      throwsA(isA<ApiException>()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Old laptop'), findsOneWidget);
    for (var attempt = 0; attempt < 12; attempt++) {
      if (find.text('Welcome, Riya').hitTestable().evaluate().isNotEmpty) {
        break;
      }
      await tester.drag(
        find.byKey(const ValueKey<String>('customer-dashboard-scroll')),
        const Offset(0, 320),
      );
      await tester.pumpAndSettle();
    }
    expect(
      fixture.state.requestError,
      'Pickup service is temporarily unavailable',
    );
    expect(find.text(fixture.state.requestError!), findsWidgets);
    expect(find.text('Retry'), findsWidgets);
    expect(fixture.state.pickups, hasLength(1));
  });

  testWidgets('a successful empty response shows a true empty state', (
    tester,
  ) async {
    final fixture = await _DashboardFixture.create(pickups: const []);
    await tester.pumpWidget(_dashboard(fixture.state));
    await tester.pumpAndSettle();
    expect(fixture.state.pickups, isEmpty);
    expect(fixture.state.loadingRequests, isFalse);
    expect(fixture.state.sessionReady, isTrue);
    expect(fixture.state.requestError, isNull);
    await _scrollUntilVisible(tester, find.text('Total requests'));
    _expectCount('Total requests', 0);
    await _scrollUntilVisible(tester, find.text('No pickup requests yet'));
    expect(find.text('No pickup requests yet'), findsOneWidget);
    expect(fixture.state.requestError, isNull);
  });
}

Widget _dashboard(AppState state) => MaterialApp(
  home: HomeScreen(appState: state, onNavigateToTab: (_, {actionMode}) {}),
);

Future<void> _scrollUntilVisible(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 12; attempt++) {
    if (finder.hitTestable().evaluate().isNotEmpty) return;
    await tester.drag(
      find.byKey(const ValueKey<String>('customer-dashboard-scroll')),
      const Offset(0, -320),
    );
    await tester.pumpAndSettle();
  }
  expect(finder.hitTestable(), findsOneWidget);
}

void _expectCount(String label, int value) {
  final card = find.byKey(ValueKey<String>('pickup-card-$label'));
  expect(card, findsOneWidget);
  expect(
    find.descendant(of: card, matching: find.text('$value')),
    findsOneWidget,
  );
}

List<Map<String, dynamic>> _pickupFixtures() => [
  _pickup('pickup-1', 'Old laptop', 'Submitted', '2026-12-01T10:00:00Z'),
  _pickup('pickup-2', 'Phone', 'Accepted', '2026-12-02T10:00:00Z'),
  _pickup('pickup-3', 'Monitor', 'Collected', '2026-12-03T10:00:00Z'),
  _pickup(
    'pickup-4',
    'Keyboard',
    'ReceivedForProcessing',
    '2026-12-04T10:00:00Z',
  ),
  _pickup('pickup-5', 'Tablet', 'Completed', '2026-12-05T10:00:00Z'),
  _pickup('pickup-6', 'Battery', 'Cancelled', '2026-12-06T10:00:00Z'),
];

Map<String, dynamic> _pickup(
  String id,
  String name,
  String status,
  String createdAt,
) => {
  '_id': id,
  'item': {
    'category': 'E-Waste',
    'name': name,
    'condition': 'Used',
    'quantity': 1,
  },
  'pickup': {
    'address': '12 Green Street',
    'contactName': 'Riya',
    'contactPhone': '1234567890',
    'preferredDate': 'Tomorrow',
    'preferredTime': '10:00 AM',
  },
  'partner': {'name': 'Green Loop'},
  'status': status,
  'createdAt': createdAt,
  'history': [],
};

class _DashboardFixture {
  _DashboardFixture(this.state, this._setFailure);

  final AppState state;
  final void Function(bool value) _setFailure;

  set failRequests(bool value) => _setFailure(value);

  static Future<_DashboardFixture> create({
    required List<Map<String, dynamic>> pickups,
  }) async {
    var failRequests = false;
    final api = ReCircleApi(
      storage: _MemorySecureStorage(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/auth/login')) {
          return _response(request, {
            'success': true,
            'data': {
              'token': 'dashboard-test-token',
              'user': {
                'id': 'customer-1',
                'name': 'Riya Sharma',
                'email': 'riya@example.com',
                'role': 'customer',
              },
            },
          });
        }
        if (request.url.path.endsWith('/requests/mine')) {
          if (failRequests) {
            return _response(request, {
              'success': false,
              'error': {'message': 'Pickup service is temporarily unavailable'},
            }, status: 503);
          }
          return _response(request, {'success': true, 'data': pickups});
        }
        if (request.url.path.endsWith('/notifications')) {
          return _response(request, {
            'success': true,
            'data': {'items': [], 'unreadCount': 2},
          });
        }
        return _response(request, {
          'success': false,
          'error': {'message': 'Unexpected test request'},
        }, status: 404);
      }),
    );
    final state = AppState(api: api)..sessionReady = true;
    await state.login('riya@example.com', 'passphrase');
    state.sessionReady = true;
    return _DashboardFixture(state, (value) => failRequests = value);
  }
}

http.Response _response(
  http.Request request,
  Map<String, dynamic> body, {
  int status = 200,
}) => http.Response(jsonEncode(body), status, request: request);

class _MemorySecureStorage extends FlutterSecureStorage {
  final Map<String, String> _values = {};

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
      _values.remove(key);
    } else {
      _values[key] = value;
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
  }) async => _values[key];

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
    _values.remove(key);
  }
}
