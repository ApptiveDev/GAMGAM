import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/app.dart';
import 'package:gamgam/core/widgets/gam/gam_icon.dart';
import 'package:gamgam/data/models/appointment.dart';
import 'package:gamgam/data/models/place.dart';
import 'package:gamgam/data/models/vote_settings.dart';
import 'package:gamgam/data/repositories/mock_appointment_repository.dart';
import 'package:gamgam/data/repositories/mock_live_location_repository.dart';

void main() {
  // Figma 기준 360×760
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.views.first;
    view.physicalSize = const Size(360 * 3, 760 * 3);
    view.devicePixelRatio = 3;
  });

  Future<MockAppointmentRepository> open(WidgetTester tester, {String? at}) async {
    final repo = MockAppointmentRepository();
    final live = MockLiveLocationRepository(meId: repo.me.id);
    addTearDown(live.dispose);
    await tester.pumpWidget(GamgamApp(repository: repo, liveRepository: live, initialLocation: at));
    await tester.pump(const Duration(milliseconds: 300));
    return repo;
  }

  /// 목업 저장소의 쓰기에는 250ms 지연이 있다. pumpAndSettle은 타이머를 기다리지 않으므로 먼저 시간을 흘린다.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(text).first);
    await settle(tester);
  }

  /// 투표 종료하기 → 확인 창 "종료" → 확정대기 카드의 "확정하기" → 1위로 확정.
  Future<void> closeAndConfirm(WidgetTester tester) async {
    await tapText(tester, '투표 종료하기');
    await tester.tap(find.text('종료'));
    await settle(tester);
    expect(find.text('확정대기 중'), findsOneWidget);
    await tapText(tester, '확정하기');
    await tester.tap(find.textContaining('로 확정'));
    await settle(tester);
  }

  testWidgets('홈: 인사, 가장 가까운 약속 카운트다운, 내 약속 카드', (tester) async {
    await open(tester);

    expect(find.text('Hello,\nthere.'), findsOneWidget, reason: '홈 인사는 이름 대신 고정 문구다');
    expect(find.text('약속까지'), findsNothing, reason: '약속 이름과 한 줄로 붙어 있다');
    expect(find.textContaining('홍대 저녁 모임'), findsWidgets);
    expect(find.text('토요일 등산'), findsOneWidget);
    // 내가 참여하지 않은 약속은 안 보인다.
    expect(find.text('금요일 보드게임'), findsNothing);
  });

  testWidgets('홈 카운트다운의 "더보기 >"를 누르면 그 약속 상세로 간다', (tester) async {
    await open(tester);
    await tester.tap(find.text('더보기 >'));
    await tester.pumpAndSettle();
    expect(find.text('홍대 저녁 모임'), findsWidgets);
    expect(find.text('지도에서 보기'), findsOneWidget, reason: '곧 시작하는 약속의 상세');
  });

  testWidgets('그룹 탭 → 앱티브 → 필터와 검색', (tester) async {
    await open(tester);

    await tester.tap(find.bySemanticsLabel('그룹'));
    await tester.pumpAndSettle();
    expect(find.text('약속 7건'), findsOneWidget);
    expect(find.text('test'), findsOneWidget);

    await tester.tap(find.text('앱티브'));
    await tester.pumpAndSettle();
    expect(find.text('전체  7'), findsOneWidget);
    expect(find.text('약속 전  5'), findsOneWidget);
    expect(find.text('약속 완료  2'), findsOneWidget);

    await tapText(tester, '약속 완료  2');
    expect(find.text('한강 피크닉'), findsOneWidget);
    expect(find.text('동기 모임'), findsNothing);

    await tester.tap(find.byTooltip('검색'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '야르');
    await tester.pumpAndSettle();
    expect(find.text('야르와(과) 일치하는 결과 없음'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '동기');
    await tester.pumpAndSettle();
    expect(find.text('동기 모임'), findsOneWidget);
  });

  testWidgets('그룹 만들기 → 약속 만들기 → 시간 후보 → 투표 → 투표 종료', (tester) async {
    final repo = await open(tester, at: '/groups');

    await tester.tap(find.byTooltip('그룹 만들기'));
    await tester.pumpAndSettle();
    expect(find.text('그룹 이름을 지정하세요'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '스터디');
    await tester.pump();
    await tester.tap(find.text('만들기'));
    await settle(tester);
    expect(find.text('스터디'), findsOneWidget);
    expect(find.text('전체  0'), findsOneWidget);

    await tester.tap(find.byTooltip('약속 만들기'));
    await tester.pumpAndSettle();
    expect(find.text('약속 이름을 지정하세요'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '중간고사 회의');
    await tester.pump();
    await tester.tap(find.text('만들기'));
    await settle(tester);

    // 약속 생성 초기화면
    expect(find.text('언제로 할까요?'), findsOneWidget);
    expect(find.text('어디서 만날까요?'), findsOneWidget);
    expect(find.text('조율중'), findsOneWidget);

    // 약속장은 방식을 고른다 → 투표로 정하기 페이지는 내일 오후 8시 후보 하나로 시작한다.
    await tester.tap(find.text('시간 정하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('투표로 정하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('완료'));
    await settle(tester);
    final created = repo.myAppointments.firstWhere((a) => a.name == '중간고사 회의');
    expect(created.timeOptions, hasLength(1));

    // 고르기 전에는 투표할 수 없다.
    await tester.tap(find.text('투표하기'));
    await tester.pump();
    expect(repo.findById(created.id)!.timeOptions.first.voteCount, 0);

    await tester.tap(find.textContaining('오후 8:00'));
    await tester.pump();
    await tester.tap(find.text('투표하기'));
    await tester.pumpAndSettle();
    expect(find.text('1명'), findsOneWidget);
    expect(find.text('모두 투표 완료했어요'), findsOneWidget);

    await closeAndConfirm(tester);
    final closed = repo.findById(created.id)!;
    expect(closed.confirmedTime, isNotNull);
    expect(closed.status, AppointmentStatus.coordinating, reason: '장소가 아직 안 정해졌다');
    expect(find.text('어디서 만날까요?'), findsOneWidget);

    // 장소도 투표로 정한다: 빈 줄에 이름을 쓰고 ✓.
    await tapText(tester, '장소 정하기');
    await tester.tap(find.text('투표로 정하기'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '학교 앞 카페');
    await tester.pump();
    await tester.tap(find.byTooltip('완료'));
    await settle(tester);
    expect(repo.findById(created.id)!.placeOptions.map((o) => o.value.name), ['학교 앞 카페']);
  });

  testWidgets('장소 투표 → 확정되면 확정 화면', (tester) async {
    final repo = await open(tester, at: '/appointments/a-donggi');

    await tester.scrollUntilVisible(find.text('추천 장소'), 300);
    expect(find.text('추천 장소'), findsOneWidget);
    await tapText(tester, '성수다락');
    await tapText(tester, '투표하기');
    expect(repo.findById('a-donggi')!.placeOptions.first.votedBy(repo.me.id), isTrue);

    // 시간 → 장소 순서로 투표를 끝내고 1위로 확정한다. 장소는 성수다락이 1위가 아니면 직접 고른다.
    await closeAndConfirm(tester);
    await tapText(tester, '투표 종료하기');
    await tester.tap(find.text('종료'));
    await settle(tester);
    await tapText(tester, '확정하기');
    if (find.text('성수다락로 확정').evaluate().isEmpty) {
      await tester.tap(find.text('성수다락').last);
      await tester.pump();
    }
    await tester.tap(find.text('성수다락로 확정'));
    await settle(tester);

    final a = repo.findById('a-donggi')!;
    expect(a.isConfirmed, isTrue);
    expect(find.text('확정'), findsOneWidget);
    expect(find.text('대한민국 서울특별시 성동구 뚝섬로9길 20, 2층'), findsOneWidget);
    expect(find.text('추천 장소', skipOffstage: false), findsNothing);
  });

  test('선택항목 추가 허용이 꺼지면 약속장만 후보를 더한다', () {
    final a = MockAppointmentRepository().findById('a-donggi')!;
    const off = VoteSettings(allowAdd: false);
    final closed = a.copyWith(timeVoteSettings: off, placeVoteSettings: off);
    expect(closed.placeOptions, isNotEmpty);
    expect(closed.canAddTimeOption(a.hostId), isTrue);
    expect(closed.canAddPlaceOption(a.hostId), isTrue);
    expect(closed.canAddTimeOption('someone-else'), isFalse);
    expect(closed.canAddPlaceOption('someone-else'), isFalse);
    expect(a.canAddPlaceOption('someone-else'), isTrue, reason: '기본값은 허용');
  });

  test('투표 진행 시간은 시간·장소가 따로 저장된다', () async {
    final repo = MockAppointmentRepository();
    final id = repo.myAppointments.first.id;
    await repo.startTimeVote(id, times: [DateTime(2026, 12, 1, 19)], settings: const VoteSettings(), duration: VoteDuration.hour1);
    await repo.startPlaceVote(id, places: const [Place(name: '학교 앞 카페')], settings: const VoteSettings(), duration: VoteDuration.day3);
    final a = repo.findById(id)!;
    expect(a.timeVoteDuration, VoteDuration.hour1, reason: '장소 투표가 덮어쓰지 않는다');
    expect(a.placeVoteDuration, VoteDuration.day3);
  });

  testWidgets('위치 공유 시간이 된 약속은 지도 버튼과 남은 시간을 보여준다', (tester) async {
    await open(tester, at: '/appointments/a-hongdae');

    expect(find.text('지도에서 보기'), findsOneWidget);
    expect(find.text('Time Left'), findsOneWidget);
    expect(find.text('총 8명'), findsOneWidget);
    expect(find.text('이몸 도착 완료'), findsOneWidget);
  });

  testWidgets('클립보드가 막혀 복사가 실패하면 초대 링크를 창으로 보여준다', (tester) async {
    // https가 아닌 개발용 IP 주소의 웹처럼 클립보드 쓰기가 늘 실패한다.
    var copyCalls = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copyCalls++;
        throw PlatformException(code: 'copy_fail');
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await open(tester, at: '/groups/g-aptive');

    await tester.tap(find.byWidgetPredicate((w) => w is GamIcon && w.name == 'ic_share'));
    await tester.pumpAndSettle();
    expect(copyCalls, 1);
    expect(find.text('그룹 초대 링크'), findsOneWidget);
    expect(find.text('https://gamgam.app/rooms/invite/g-aptive'), findsOneWidget);

    // 창의 "복사"도 실패하면 직접 복사하라고 안내하고 창은 그대로 둔다.
    await tester.tap(find.text('복사'));
    await tester.pumpAndSettle();
    expect(copyCalls, 2);
    expect(find.text('복사하지 못했어요. 링크 칸을 길게 눌러 복사해 주세요'), findsOneWidget);
    expect(find.text('그룹 초대 링크'), findsOneWidget);
  });

  testWidgets('초대 코드 끝이 잘린 링크는 만료가 아니라 잘렸다고 안내한다', (tester) async {
    await open(tester, at: '/rooms/invite/a98f9679-54e7-4e34-99c3-4cdd');
    await tester.tap(find.text('참여하기'));
    await settle(tester);
    expect(find.text('링크가 잘렸어요'), findsOneWidget);
    expect(find.text('만료된 초대 링크예요'), findsNothing);
  });

  testWidgets('완전히 잘못된 초대 코드는 만료로 안내한다', (tester) async {
    await open(tester, at: '/rooms/invite/abc');
    await tester.tap(find.text('참여하기'));
    await settle(tester);
    expect(find.text('만료된 초대 링크예요'), findsOneWidget);
  });

  testWidgets('벌칙을 정한 약속은 상세에 벌칙과 지각 기준이 보인다', (tester) async {
    await open(tester, at: '/appointments/a-hongdae');
    await tester.scrollUntilVisible(find.text('커피 사기'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('커피 사기'), findsOneWidget);
    expect(find.text('10분 넘게 늦은 사람 모두'), findsOneWidget);
  });

  testWidgets('약속장이 아니면 약속 이름 변경 버튼이 없다', (tester) async {
    await open(tester, at: '/appointments/a-seongsu');
    expect(find.text('변경'), findsNothing);
  });

  testWidgets('약속장은 약속 이름을 바꾼다', (tester) async {
    final repo = await open(tester, at: '/appointments/a-meat');
    await tester.tap(find.text('변경'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '퇴근 후 삼겹살');
    await tester.pump();
    await tester.tap(find.text('변경'));
    await settle(tester);
    expect(repo.findById('a-meat')!.name, '퇴근 후 삼겹살');
    expect(find.text('퇴근 후 삼겹살'), findsOneWidget);
  });
}
