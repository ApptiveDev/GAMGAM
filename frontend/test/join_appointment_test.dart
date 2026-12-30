import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/app.dart';
import 'package:gamgam/core/router/app_routes.dart';
import 'package:gamgam/data/api/api_client.dart';
import 'package:gamgam/data/repositories/api_appointment_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _joinPath = '/api/v1/appointments/a1/members/me';

Map<String, dynamic> _appointment({String status = 'CONFIRMED', bool joined = false}) => {
      'id': 'a1',
      'name': '토요일 등산',
      'roomId': 'r1',
      'template': 'ALL',
      'status': status,
      'hostId': 'u-2',
      'createdAt': '2026-12-02T00:00:00Z',
      'members': [
        {'userId': 'u-2', 'name': '도윤'},
        if (joined) {'userId': 'u-me', 'name': '예은'},
      ],
      if (status != 'COORDINATING') ...{
        'confirmedTime': '2099-10-06T02:03:00+09:00',
        'confirmedPlace': {'name': '성수다락', 'address': '서울특별시 성동구 뚝섬로9길 20'},
      },
    };

void main() {
  /// 약속 상세를 열고, 받은 참여 요청을 담는 목록을 돌려준다. [reject]면 서버가 400으로 거절한다.
  Future<List<String>> open(WidgetTester tester, Map<String, dynamic> appointment, {bool reject = false}) async {
    final joins = <String>[];
    http.Response reply(int code, Object body) =>
        http.Response.bytes(utf8.encode(jsonEncode(body)), code, headers: {'content-type': 'application/json'});
    http.Response ok(Object? data) => reply(200, {'success': true, 'data': data});
    final client = ApiClient(
      client: MockClient((r) async {
        if (r.url.path == _joinPath) {
          joins.add(r.method);
          return reject
              ? reply(400, {'success': false, 'code': 'BAD_REQUEST'})
              : ok(_appointment(status: appointment['status'] as String, joined: true));
        }
        return switch (r.url.path) {
          '/api/v1/auth/login' => ok({
              'accessToken': 't',
              'user': {'id': 'u-me', 'name': '예은'},
            }),
          '/api/v1/rooms' => ok([
              {'id': 'r1', 'name': '앱티브', 'createdAt': '2026-12-01T00:00:00Z'},
            ]),
          '/api/v1/appointments' => ok([appointment]),
          '/api/v1/appointments/a1' => ok(appointment),
          _ => reply(503, {'success': false, 'code': 'PROVIDER_UNAVAILABLE'}),
        };
      }),
    );
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();
    await tester.pumpWidget(GamgamApp(repository: repo, initialLocation: AppRoutes.room('a1')));
    await tester.pumpAndSettle();
    return joins;
  }

  final button = find.text('약속 참여하기', skipOffstage: false);

  for (final status in ['CONFIRMED', 'COORDINATING']) {
    testWidgets('$status 약속에 참여 전이면 버튼으로 참여하고, 참여하면 버튼이 사라진다', (tester) async {
      final joins = await open(tester, _appointment(status: status));
      expect(find.textContaining('1명 참여'), findsOneWidget);

      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(joins, ['PUT']);
      expect(button, findsNothing);
      expect(find.text('약속에 참여했어요'), findsOneWidget);
      expect(find.textContaining('2명 참여', skipOffstage: false), findsOneWidget);
    });
  }

  testWidgets('이미 참여했거나 끝난 약속이면 버튼이 없다', (tester) async {
    await open(tester, _appointment(joined: true));
    expect(button, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await open(tester, _appointment(status: 'COMPLETED'));
    expect(button, findsNothing);
  });

  testWidgets('서버가 거절하면 이유를 알리고 버튼을 그대로 둔다', (tester) async {
    await open(tester, _appointment(), reject: true);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('이미 끝난 약속이에요'), findsOneWidget);
    expect(button, findsOneWidget);
  });
}
