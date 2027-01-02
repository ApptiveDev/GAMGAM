import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/app.dart';
import 'package:gamgam/core/config/app_links.dart';
import 'package:gamgam/data/repositories/mock_appointment_repository.dart';
import 'package:gamgam/data/repositories/mock_live_location_repository.dart';

void main() {
  // Figma 기준 360×760
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.views.first;
    view.physicalSize = const Size(360 * 3, 760 * 3);
    view.devicePixelRatio = 3;
  });

  Future<MockAppointmentRepository> open(WidgetTester tester) async {
    final repo = MockAppointmentRepository();
    final live = MockLiveLocationRepository(meId: repo.me.id);
    addTearDown(live.dispose);
    await tester.pumpWidget(GamgamApp(repository: repo, liveRepository: live, initialLocation: '/profile'));
    await tester.pump(const Duration(milliseconds: 300));
    return repo;
  }

  testWidgets('내정보: 이름, 버튼 둘, 의견보내기·정보 메뉴가 보인다', (tester) async {
    final repo = await open(tester);
    for (final text in [repo.me.name, '프로필 수정', '공유하기', '의견보내기', '오류신고', '기능 피드백', '정보', '서비스 이용약관', '개인정보 처리방침', '위치 기반 서비스 이용약관']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('내정보: 약관은 준비 중 안내를 띄운다', (tester) async {
    await open(tester);
    await tester.tap(find.text('서비스 이용약관'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('서비스 이용약관은 준비 중이에요'), findsOneWidget);
  });

  testWidgets('내정보: 오류신고·기능 피드백은 구글폼을 연다', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final opened = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') opened.add((call.arguments as Map)['url']);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await open(tester);
    for (final row in ['오류신고', '기능 피드백']) {
      await tester.tap(find.text(row));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(opened, [AppLinks.errorReport, AppLinks.feedback]);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('내정보: 프로필 수정은 사진·이름 창을 연다', (tester) async {
    final repo = await open(tester);
    await tester.tap(find.text('프로필 수정'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('사진과 이름 바꾸기'), findsOneWidget);
    expect(find.byTooltip('프로필 사진 고르기'), findsOneWidget);
    expect(find.widgetWithText(TextField, repo.me.name), findsOneWidget);
  });

  testWidgets('내정보: ⋮ → 방별 위치 공유에서 약속을 고르면 범위 설정 화면으로 간다', (tester) async {
    final repo = await open(tester);
    await tester.tap(find.byTooltip('더보기'));
    await tester.pumpAndSettle();
    expect(find.text('로그아웃'), findsOneWidget);
    await tester.tap(find.text('방별 위치 공유'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    final confirmed = repo.myAppointments.firstWhere((a) => a.isConfirmed);
    await tester.tap(find.text(confirmed.name).last);
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    expect(find.textContaining('어디까지 보여줄까요?'), findsOneWidget);
  });
}
