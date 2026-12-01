import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/data/models/geo_point.dart';
import 'package:gamgam/data/repositories/api_live_location_repository.dart';
import 'package:gamgam/data/repositories/mock_appointment_repository.dart';
import 'package:gamgam/data/repositories/mock_live_location_repository.dart';

void main() {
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
