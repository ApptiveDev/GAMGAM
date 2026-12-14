import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/features/appointment/widgets/time_pick_parts.dart';

void main() {
  /// 시 휠을 [items]칸 돌린다(양수 = 다음 시각). 한 칸은 55px.
  Future<void> spinHour(WidgetTester tester, String from, int items) async {
    await tester.drag(find.text(from), Offset(0, -55.0 * items), warnIfMissed: false);
    await tester.pumpAndSettle();
  }

  Future<List<DateTime>> pumpWheel(WidgetTester tester, DateTime start) async {
    final emitted = <DateTime>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => TimeWheel(
            value: emitted.lastOrNull ?? start,
            onChanged: (v) => setState(() => emitted.add(v)),
          ),
        ),
      ),
    ));
    return emitted;
  }

  testWidgets('12시에서 1시로 넘어가면 오전이 오후로 바뀐다', (tester) async {
    final emitted = await pumpWheel(tester, DateTime(2026, 12, 5, 0)); // 오전 12시
    await spinHour(tester, '12', 1);
    expect(emitted.last.hour, 13); // 오후 1시
  });

  testWidgets('1시에서 12시로 되돌리면 오후가 오전으로 바뀐다', (tester) async {
    final emitted = await pumpWheel(tester, DateTime(2026, 12, 5, 13)); // 오후 1시
    await spinHour(tester, '1', -1);
    expect(emitted.last.hour, 0); // 오전 12시
  });

  testWidgets('12시를 지나지 않으면 오전·오후가 그대로다', (tester) async {
    final emitted = await pumpWheel(tester, DateTime(2026, 12, 5, 9)); // 오전 9시
    await spinHour(tester, '9', 2);
    expect(emitted.last.hour, 11); // 오전 11시
  });
}
