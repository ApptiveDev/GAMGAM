import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/core/utils/date_text.dart';
import 'package:gamgam/data/models/appointment.dart';
import 'package:gamgam/data/models/decision_template.dart';

void main() {
  final now = DateTime(2026, 12, 1, 12);

  test('투표를 연 지 얼마나 됐는지', () {
    expect(DateText.ago(now.subtract(const Duration(seconds: 30)), now: now), '방금 전');
    expect(DateText.ago(now.subtract(const Duration(minutes: 5)), now: now), '5분 전');
    expect(DateText.ago(now.subtract(const Duration(hours: 3, minutes: 10)), now: now), '3시간 전');
    expect(DateText.ago(now.subtract(const Duration(days: 2)), now: now), '2일 전');
  });

  test('마감까지 남은 시간', () {
    // 방금 30분짜리 투표를 열었으면 몇 초가 지나도 30분으로 보인다.
    expect(DateText.endsIn(now.add(const Duration(minutes: 29, seconds: 58)), now: now), '30분 후 종료');
    expect(DateText.endsIn(now.add(const Duration(hours: 4)), now: now), '4시간 후 종료');
    expect(DateText.endsIn(now.add(const Duration(days: 3)), now: now), '3일 후 종료');
    expect(DateText.endsIn(now.subtract(const Duration(minutes: 1)), now: now), '곧 종료');
  });

  test('분을 읽기 좋게', () {
    expect(DateText.minutes(30), '30분');
    expect(DateText.minutes(120), '2시간');
    expect(DateText.minutes(90), '1시간 30분');
  });

  test('위치 공유 창은 약속의 서버 설정(기본 전후 30분)을 따른다 (#43)', () {
    final time = now.add(const Duration(hours: 1));
    Appointment confirmed({int before = 30, int after = 30}) => Appointment(
          id: 'a1',
          name: '토요일 등산',
          template: DecisionTemplate.hostDecides,
          hostId: 'u-me',
          inviteCode: 'A1',
          participants: const [],
          status: AppointmentStatus.confirmed,
          confirmedTime: time,
          sharingMinutesBefore: before,
          sharingMinutesAfter: after,
        );

    final basic = confirmed();
    // 예전 고정값(2시간 전)이면 열렸을 시각. 서버는 아직 위치 요청을 거절한다.
    expect(basic.isSharingLocation(time.subtract(const Duration(minutes: 40))), isFalse);
    expect(basic.isSharingLocation(time.subtract(const Duration(minutes: 30))), isTrue);
    expect(basic.isSharingLocation(time.add(const Duration(minutes: 29))), isTrue);
    expect(basic.isSharingLocation(time.add(const Duration(minutes: 30))), isFalse);
    expect(basic.sharingWindowText, '약속 30분 전부터 30분 후까지');

    final long = confirmed(before: 120, after: 60);
    expect(long.isSharingLocation(time.subtract(const Duration(minutes: 90))), isTrue);
    expect(long.sharingWindowText, '약속 2시간 전부터 1시간 후까지');
  });
}
