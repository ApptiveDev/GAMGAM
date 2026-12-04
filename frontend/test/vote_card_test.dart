import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/app.dart';
import 'package:gamgam/data/api/api_client.dart';
import 'package:gamgam/data/repositories/mock_appointment_repository.dart';
import 'package:gamgam/data/repositories/mock_live_location_repository.dart';
import 'package:gamgam/features/appointment/widgets/vote_card.dart';

/// 장소 투표를 서버가 늘 거절하는 저장소. 몇 번 시도했는지 센다.
class _RejectingRepository extends MockAppointmentRepository {
  var placeVotes = 0;

  @override
  Future<void> votePlace(String appointmentId, String optionId) async {
    placeVotes++;
    throw const ApiException(409, 'POLL_CLOSED', null);
  }
}

void main() {
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.views.first;
    view.physicalSize = const Size(390 * 3, 1400 * 3);
    view.devicePixelRatio = 3;
  });

  Widget card({required bool host}) => MaterialApp(
        home: Scaffold(
          body: VoteCard(
            rows: [VoteRow(id: 't1', label: const Text('12월 5일'), votes: 0, mine: false)],
            hasVoted: false,
            selected: const {},
            onSelect: (_) {},
            onVote: () {},
            onAdd: null,
            onClose: host ? () {} : null,
            onRevote: () {},
            pendingVoters: 2,
            participantCount: 2,
          ),
        ),
      );

  testWidgets('약속장은 투표하기 전에도 투표를 끝낼 수 있다 (#43)', (tester) async {
    await tester.pumpWidget(card(host: true));
    expect(find.text('투표 종료하기'), findsOneWidget);
    expect(find.text('투표하기'), findsOneWidget);

    await tester.pumpWidget(card(host: false));
    expect(find.text('투표 종료하기'), findsNothing);
    expect(find.text('투표하기'), findsOneWidget);
  });

  testWidgets('투표가 거절되면 이유를 띄우고 고른 후보를 그대로 둬서 다시 누를 수 있다 (#43)', (tester) async {
    final repo = _RejectingRepository();
    final live = MockLiveLocationRepository(meId: repo.me.id, tick: const Duration(hours: 1));
    addTearDown(live.dispose);
    // 동기 모임: 나는 장소 투표를 아직 하지 않았다.
    await tester.pumpWidget(GamgamApp(repository: repo, liveRepository: live, initialLocation: '/appointments/a-donggi'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('난포').first);
    await tester.pump();
    final vote = find.text('투표하기').last;
    await tester.ensureVisible(vote);
    await tester.tap(vote);
    await tester.pumpAndSettle();
    expect(repo.placeVotes, 1);
    expect(find.text('투표가 이미 끝났어요'), findsOneWidget);

    // 선택이 남아 있어 투표하기가 그대로 눌린다.
    await tester.tap(find.text('투표하기').last);
    await tester.pumpAndSettle();
    expect(repo.placeVotes, 2);
  });
}
