import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/data/models/place.dart';
import 'package:gamgam/features/appointment/place_vote_page.dart';

void main() {
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.views.first;
    view.physicalSize = const Size(360 * 3, 760 * 3);
    view.devicePixelRatio = 3;
  });

  /// 성수다락이 이미 후보로 있는 장소 수정하기 페이지.
  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: PlaceVotePage(title: '장소 수정하기', initialPlaces: [Place(name: '성수다락')]),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('항목 추가로 생긴 빈 줄의 "지도"를 누르면 줄이 남은 채로 지도가 열린다', (tester) async {
    await open(tester);
    await tester.tap(find.text('항목 추가'));
    await tester.pumpAndSettle();
    expect(find.text('지도'), findsNWidgets(2));

    // 빈 줄(마지막)의 지도를 누른다. 예전에는 누르는 순간 포커스가 빠져 빈 줄이 먼저 지워졌다.
    await tester.tap(find.text('지도').last);
    await tester.pumpAndSettle();
    expect(find.text('선택 위치'), findsOneWidget);

    await tester.tap(find.byTooltip('뒤로'));
    await tester.pumpAndSettle();
    expect(find.text('지도'), findsNWidgets(2));
  });

  testWidgets('이미 고른 장소 줄의 회색 "지도"는 눌러도 지도가 열리지 않는다', (tester) async {
    await open(tester);

    await tester.tap(find.text('지도'));
    await tester.pumpAndSettle();
    expect(find.text('선택 위치'), findsNothing);
  });
}
