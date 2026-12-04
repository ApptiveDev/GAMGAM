/// 화면에 쓰는 한국어 날짜·시간 문구.
abstract final class DateText {
  static const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  /// 오후 7:00
  static String time(DateTime date) {
    final period = date.hour < 12 ? '오전' : '오후';
    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    return '$period $hour:${date.minute.toString().padLeft(2, '0')}';
  }

  /// 9월 24일 (목)
  static String date(DateTime date) => '${date.month}월 ${date.day}일 (${_weekdays[date.weekday - 1]})';

  /// 9월 24일 (목) 오후 7:00
  static String dateTime(DateTime date) => '${DateText.date(date)} ${time(date)}';

  /// 오늘 기준 남은 날짜. 오늘이면 D-day.
  static String dDay(DateTime date, {DateTime? now}) {
    final today = _dateOnly(now ?? DateTime.now());
    final days = _dateOnly(date).difference(today).inDays;
    if (days == 0) return 'D-day';
    return days > 0 ? 'D-$days' : 'D+${-days}';
  }

  /// 30분 · 2시간 · 1시간 30분
  static String minutes(int minutes) {
    final h = minutes ~/ 60, m = minutes % 60;
    if (h == 0) return '$m분';
    return m == 0 ? '$h시간' : '$h시간 $m분';
  }

  /// 방금 전 · 5분 전 · 3시간 전 · 2일 전
  static String ago(DateTime date, {DateTime? now}) {
    final passed = (now ?? DateTime.now()).difference(date);
    if (passed.inMinutes < 1) return '방금 전';
    if (passed.inHours < 1) return '${passed.inMinutes}분 전';
    if (passed.inDays < 1) return '${passed.inHours}시간 전';
    return '${passed.inDays}일 전';
  }

  /// 30분 후 종료 · 3시간 후 종료 · 2일 후 종료. 이미 지났으면 "곧 종료"(서버가 다음 조회 때 마감으로 알려준다).
  static String endsIn(DateTime end, {DateTime? now}) {
    final left = end.difference(now ?? DateTime.now());
    if (left <= Duration.zero) return '곧 종료';
    final minutes = (left.inSeconds / 60).ceil();
    if (minutes < 60) return '$minutes분 후 종료';
    if (left.inHours < 24) return '${left.inHours}시간 후 종료';
    return '${left.inDays}일 후 종료';
  }

  /// 1:42:08
  static String countdown(Duration remaining) {
    if (remaining.isNegative) return '0:00:00';
    final h = remaining.inHours;
    final m = remaining.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = remaining.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  static DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);
}
