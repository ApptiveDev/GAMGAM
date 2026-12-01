import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/data/models/geo_point.dart';
import 'package:gamgam/data/models/place.dart';
import 'package:gamgam/features/place_map/place_map_page.dart';

void main() {
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.views.first;
    view.physicalSize = const Size(360 * 3, 760 * 3);
    view.devicePixelRatio = 3;
  });

  /// 버튼을 누르면 지도 화면을 열고, 돌려받은 장소를 [result]에 담는 앱.
  Future<void> open(WidgetTester tester, {Place? initial, required void Function(Place?) result}) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result(await openPlaceMapPage(context, initial: initial)),
          child: const Text('열기'),
        ),
      ),
    ));
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
  }

  testWidgets('좌표가 있는 장소로 열면 그 장소를 보여주고, 확인하면 그대로 돌려준다', (tester) async {
    const darak = Place(name: '성수다락', address: '서울 성동구 뚝섬로9길 20', location: GeoPoint(37.5444, 127.0374));
    Place? picked;
    await open(tester, initial: darak, result: (p) => picked = p);

    expect(find.text('선택 위치'), findsOneWidget);
    expect(find.text('성수다락'), findsOneWidget);
    expect(find.text('서울 성동구 뚝섬로9길 20'), findsOneWidget);

    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(picked, same(darak));
  });

  testWidgets('뒤로 가면 아무것도 돌려주지 않는다', (tester) async {
    Place? picked = const Place(name: '아직');
    await open(tester, initial: const Place(name: '성수다락', location: GeoPoint(37.5444, 127.0374)), result: (p) => picked = p);

    await tester.tap(find.byTooltip('뒤로'));
    await tester.pumpAndSettle();
    expect(picked, isNull);
  });
}
