import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/data/api/api_client.dart';
import 'package:gamgam/data/models/appointment.dart';
import 'package:gamgam/data/models/decision_template.dart';
import 'package:gamgam/data/models/geo_point.dart';
import 'package:gamgam/data/models/live_location.dart';
import 'package:gamgam/data/models/participant.dart';
import 'package:gamgam/data/repositories/api_live_location_repository.dart';
import 'package:gamgam/data/repositories/mock_appointment_repository.dart';
import 'package:gamgam/data/repositories/mock_live_location_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  /// 확정된 서버 약속. 앱에서 나는 me-local, 서버에서 나는 u-me다.
  final appointment = Appointment(
    id: 'a1',
    name: '토요일 등산',
    template: DecisionTemplate.hostDecides,
    hostId: 'me-local',
    inviteCode: 'A1',
    status: AppointmentStatus.confirmed,
    confirmedTime: DateTime.utc(2026, 12, 2, 10).toLocal(),
    participants: const [
      Participant(id: 'me-local', name: '예은'),
      Participant(id: 'u-2', name: '도윤'),
      Participant(id: 'u-3', name: '서아'),
      Participant(id: 'u-4', name: '민준'),
    ],
  );

  /// 로그인과 도착 현황만 있는 가짜 서버. 테스트에는 GPS가 없어 위치·지도 요청은 오지 않는다.
  Future<ApiLiveLocationRepository> startWith(Map<String, dynamic> attendance, List<String> calls) async {
    http.Response ok(Object? data) =>
        http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200, headers: {'content-type': 'application/json'});
    final client = ApiClient(
      client: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        return switch (request.url.path) {
          '/api/v1/auth/login' => ok({
              'accessToken': 'token',
              'user': {'id': 'u-me', 'name': '예은'},
            }),
          _ => ok(attendance),
        };
      }),
    );
    await client.login('a@gamgam.dev', 'password1');
    final live = ApiLiveLocationRepository(meId: 'me-local', client: client, isServerAppointment: (_) => true);
    addTearDown(live.dispose);
    live.start(appointment);
    await pumpEventQueue();
    return live;
  }

  test('도착 현황을 받아 상태·ETA·도착·메시지·지각·콕 찌르기 쿨다운을 반영한다', () async {
    final calls = <String>[];
    final live = await startWith({
      'appointmentId': 'a1',
      'participants': [
        {'id': 'u-me', 'state': 'EN_ROUTE', 'statusMessage': '곧 가요', 'sharingEnabled': true},
        {'id': 'u-2', 'state': 'ARRIVED', 'arrivedAt': '2026-12-02T10:00:30Z', 'late': true, 'sharingEnabled': true},
        {
          'id': 'u-3',
          'state': 'EN_ROUTE',
          'transport': 'TRANSIT',
          'etaMinutes': 12,
          'sharingEnabled': true,
          'nextPokeAt': DateTime.now().add(const Duration(minutes: 3)).toUtc().toIso8601String(),
        },
        {'id': 'u-4', 'state': 'NOT_DEPARTED', 'sharingEnabled': false},
      ],
    }, calls);

    expect(calls, contains('GET /api/v1/appointments/a1/attendance'));
    final s = live.session('a1')!;

    // 서버의 내 id(u-me)를 앱의 내 id로 바꿔 반영한다.
    expect(s.byId('me-local')!.statusMessage, '곧 가요');
    expect(s.byId('me-local')!.departed, isTrue);

    final arrived = s.byId('u-2')!;
    expect(arrived.arrived, isTrue);
    expect(arrived.arrivedAt, DateTime.utc(2026, 12, 2, 10, 0, 30).toLocal());
    expect(arrived.late, isTrue);

    final moving = s.byId('u-3')!;
    expect(moving.status, LiveStatus.moving);
    expect(moving.transport, Transport.bus);
    expect(moving.etaMinutes, 12);
    expect(live.pokeCooldownOf('a1', 'u-3'), greaterThan(Duration.zero));

    final off = s.byId('u-4')!;
    expect(off.status, LiveStatus.sharingOff);
    expect(live.pokeCooldownOf('a1', 'u-4'), Duration.zero);

    expect(s.statusMessages, {'me-local': '곧 가요'});
  });
  test('지도 응답에서 친구 위치만 꺼내고, 좌표를 숨긴 사람은 null로 둔다', () {
    final positions = ApiLiveLocationRepository.mapPositions({
      'participants': [
        {'id': 'u-me', 'self': true, 'latitude': 37.1, 'longitude': 127.1},
        {'id': 'u-close', 'self': false, 'latitude': 37.2, 'longitude': 127.2},
        // 12월 1일 명세: BASIC은 다른 참여자에게 좌표를 주지 않는다.
        {'id': 'u-basic', 'self': false, 'latitude': null, 'longitude': null},
      ],
    });

    expect(positions.keys, ['u-close', 'u-basic']);
    expect(positions['u-close']!.latitude, 37.2);
    expect(positions['u-basic'], isNull);
  });

  test('좌표가 없거나 응답에서 빠진 친구는 마지막 위치를 지우고, 내 위치는 그대로 둔다', () {
    final appointments = MockAppointmentRepository();
    final live = MockLiveLocationRepository(meId: appointments.me.id, tick: const Duration(hours: 1));
    addTearDown(live.dispose);
    final appointment = appointments.findById('a-hongdae')!;
    live.start(appointment);

    final before = live.session(appointment.id)!;
    final friends = before.participants.where((p) => p.id != appointments.me.id).toList();
    expect(friends.length, greaterThanOrEqualTo(3));
    final [shown, hidden, missing, ...] = friends;

    live.applyServerPositions(appointment.id, {shown.id: const GeoPoint(37.5, 127.0), hidden.id: null});

    final after = live.session(appointment.id)!;
    expect(after.byId(shown.id)!.position!.latitude, 37.5);
    expect(after.byId(hidden.id)!.position, isNull);
    expect(after.byId(missing.id)!.position, isNull);
    expect(after.byId(appointments.me.id)!.position, before.byId(appointments.me.id)!.position);
  });
}
