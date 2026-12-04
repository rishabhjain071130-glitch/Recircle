import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:recircle/features/requests/data/recircle_api.dart';
import 'package:recircle/models/pickup.dart';
import 'package:recircle/providers/app_state.dart';

typedef _MockHandler = Future<http.Response> Function(http.Request request);

void main() {
  test('pickup parser accepts an unpopulated Mongo partner ID', () {
    final pickup = Pickup.fromApiJson(_pickup(status: 'Accepted'));
    expect(pickup.status, PickupStatus.partnerAssigned);
    expect(pickup.id, 'pickup-1');
    expect(pickup.partnerName, isNull);
  });

  test(
    'request refresh failure preserves records and exposes the API error',
    () async {
      var requestCalls = 0;
      final state = _partnerState((request) async {
        if (request.url.path.endsWith('/requests/mine')) {
          requestCalls++;
          if (requestCalls == 1) {
            return _response(request, {
              'success': true,
              'data': [_pickup()],
            });
          }
          return _response(request, {
            'success': false,
            'error': {'message': 'Database is temporarily unavailable'},
          }, status: 503);
        }
        return _response(request, {
          'success': true,
          'data': {'items': [], 'unreadCount': 0},
        });
      });

      await state.refreshRequests();
      await expectLater(state.refreshRequests(), throwsA(isA<ApiException>()));

      expect(state.pickups, hasLength(1));
      expect(state.pickups.single.id, 'pickup-1');
      expect(state.requestError, contains('temporarily unavailable'));
    },
  );

  test(
    'accept immediately stores the response if the follow-up list fails',
    () async {
      var mineCalls = 0;
      final state = _partnerState((request) async {
        if (request.method == 'POST' && request.url.path.endsWith('/accept')) {
          return _response(request, {
            'success': true,
            'data': _pickup(status: 'Accepted'),
          });
        }
        if (request.url.path.endsWith('/requests/mine')) {
          mineCalls++;
          return _response(request, {
            'success': false,
            'error': {'message': 'Refresh unavailable'},
          }, status: 503);
        }
        return _response(request, {
          'success': true,
          'data': {'items': [], 'unreadCount': 0},
        });
      });

      final accepted = await state.acceptRequest('pickup-1');

      expect(mineCalls, 1);
      expect(accepted.status, PickupStatus.partnerAssigned);
      expect(state.pickups, hasLength(1));
      expect(state.pickups.single.status, PickupStatus.partnerAssigned);
      expect(state.requestError, contains('Refresh unavailable'));
    },
  );
}

AppState _partnerState(_MockHandler handler) =>
    AppState(api: ReCircleApi(client: MockClient(handler)))
      ..currentRole = 'partner';

http.Response _response(
  http.Request request,
  Map<String, dynamic> body, {
  int status = 200,
}) => http.Response(jsonEncode(body), status, request: request);

Map<String, dynamic> _pickup({String status = 'Accepted'}) => {
  '_id': 'pickup-1',
  'item': {
    'name': 'Old laptop',
    'category': 'E-Waste',
    'condition': 'Used',
    'quantity': 1,
  },
  'pickup': {
    'address': '12 Green Street',
    'contactName': 'Riya',
    'contactPhone': '1234567890',
    'preferredDate': '',
    'preferredTime': '',
  },
  'partner': 'partner-1',
  'status': status,
  'createdAt': '2026-12-04T00:00:00.000Z',
  'history': [],
};
