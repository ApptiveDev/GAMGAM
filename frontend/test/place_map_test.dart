import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/data/api/api_client.dart';
import 'package:gamgam/data/models/geo_point.dart';
import 'package:gamgam/data/models/place.dart';
import 'package:gamgam/data/repositories/appointment_repository.dart';
import 'package:gamgam/data/repositories/mock_appointment_repository.dart';
import 'package:gamgam/features/place_map/place_map_page.dart';
import 'package:provider/provider.dart';

void main() {
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.views.first;
    view.physicalSize = const Size(360 * 3, 760 * 3);
    view.devicePixelRatio = 3;
  });

  /// 버튼을 누르면 지도 화면을 열고, 돌려받은 장소를 [result]에 담는 앱. 검색은 [repository]에 묻는다.
  Future<void> open(WidgetTester tester, {Place? initial, required void Function(Place?) result, AppointmentRepository? repository}) async {
    await tester.pumpWidget(ChangeNotifierProvider<AppointmentRepository>.value(
      value: repository ?? MockAppointmentRepository(),
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result(await openPlaceMapPage(context, initial: initial)),
            child: const Text('열기'),
          ),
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

  group('장소 검색 (#43)', () {
    const station = Place(
      name: '홍대입구역 2호선',
      address: '서울 마포구 양화로 160',
      category: '지하철역',
      location: GeoPoint(37.5572, 126.9245),
    );

    Future<void> search(WidgetTester tester, String query) async {
      await tester.tap(find.byTooltip('장소 검색'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), query);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
    }

    testWidgets('검색 결과를 고르면 지도 하단에 그 장소가 뜨고, 확인하면 그 장소를 돌려준다', (tester) async {
      Place? picked;
      await open(tester, result: (p) => picked = p, repository: _SearchRepository(result: [station], attribution: 'Kakao'));

      await search(tester, '홍대');
      expect(find.text('지하철역 · 서울 마포구 양화로 160'), findsOneWidget);
      expect(find.text('Kakao'), findsOneWidget, reason: '검색 데이터 출처를 함께 보여준다');

      await tester.tap(find.text('홍대입구역 2호선'));
      await tester.pumpAndSettle();
      expect(find.text('홍대입구역 2호선'), findsOneWidget);
      expect(find.text('서울 마포구 양화로 160'), findsOneWidget);

      await tester.tap(find.text('확인'));
      await tester.pumpAndSettle();
      expect(picked, same(station));
    });

    testWidgets('서버 검색 기능이 꺼져 있으면(503) 지도로 직접 고르라고 안내한다', (tester) async {
      await open(tester, result: (_) {}, repository: _SearchRepository(error: const ApiException(503, 'PROVIDER_UNAVAILABLE', null)));

      await search(tester, '홍대');
      expect(find.textContaining('장소 검색을 지금 쓸 수 없어요'), findsOneWidget);
    });
  });
}

/// 검색 결과를 정해 두거나 실패하게 만든 저장소.
class _SearchRepository extends MockAppointmentRepository {
  _SearchRepository({this.result = const [], this.attribution, this.error});

  final List<Place> result;
  final String? attribution;
  final Object? error;

  @override
  Future<({List<Place> places, String? attribution})> searchPlaces(String query, {GeoPoint? near}) async {
    if (error case final error?) throw error;
    return (places: result, attribution: attribution);
  }
}
