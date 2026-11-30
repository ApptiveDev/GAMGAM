import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/core/utils/date_text.dart';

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
}
