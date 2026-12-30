import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/app.dart';
import 'package:gamgam/core/router/app_routes.dart';
import 'package:gamgam/data/api/api_client.dart';
import 'package:gamgam/data/repositories/api_appointment_repository.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// 값을 바꾸면 다음 조회부터 바뀐 응답을 주는 서버.
class _Server {
  var members = ['u-2'];
  var status = 'COORDINATING';
  var regardless = <String>[];
  var timeIds = ['t1', 't2'];
  final myVotes = <String>{};
  var reads = 0;

  /// 있으면 투표 현황 조회가 이 신호까지 기다린다. 응답 내용은 요청을 받은 때의 것이다.
  Completer<void>? holdVotes;

  Map<String, dynamic> get appointment => {
        'id': 'a1',
        'name': '토요일 등산',
        'roomId': 'r1',
        'template': 'TIME_ONLY',
        'status': status,
        'hostId': 'u-2',
        'createdAt': '2026-12-02T00:00:00Z',
        'members': [
          for (final id in members) {'userId': id, 'name': id == 'u-me' ? '예은' : '친구$id'},
        ],
        'candidatesTime': [
          for (final id in timeIds) {'candidateId': id, 'time': '2099-10-0${id.substring(1)}T10:00:00+09:00'},
        ],
        'confirmedPlace': {'name': '성수다락'},
        if (status != 'COORDINATING') 'confirmedTime': '2099-10-01T10:00:00+09:00',
      };

  Map<String, dynamic> get votes => {
        'status': status,
        'participating': members.contains('u-me'),
        'regardlessParticipantIds': regardless,
        'timeOptions': [
          for (final id in timeIds)
            {
              'candidateId': id,
              'time': '2099-10-0${id.substring(1)}T10:00:00+09:00',
              'voteCount': myVotes.contains(id) ? 1 : 0,
              'voterIds': [if (myVotes.contains(id)) 'u-me'],
            },
        ],
        'placeOptions': <Object>[],
      };

  Future<http.Response> handle(http.Request r) async {
    http.Response ok(Object? data) =>
        http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200, headers: {'content-type': 'application/json'});
    switch ('${r.method} ${r.url.path}') {
      case 'POST /api/v1/auth/login':
        return ok({
          'accessToken': 't',
          'user': {'id': 'u-me', 'name': '예은'},
        });
      case 'GET /api/v1/rooms':
        return ok([
          {'id': 'r1', 'name': '앱티브', 'createdAt': '2026-12-01T00:00:00Z'},
        ]);
      case 'GET /api/v1/appointments':
        return ok([appointment]);
      case 'GET /api/v1/appointments/a1':
        reads++;
        return ok(appointment);
      case 'GET /api/v1/appointments/a1/votes':
        final response = ok(votes);
        await holdVotes?.future;
        return response;
      case 'PUT /api/v1/appointments/a1/votes/time':
        myVotes
          ..clear()
          ..addAll(((jsonDecode(r.body) as Map)['candidateIds'] as List).cast<String>());
        if (!members.contains('u-me')) members = [...members, 'u-me'];
        return ok(votes);
    }
    return http.Response('{"success":false,"code":"PROVIDER_UNAVAILABLE"}', 503);
  }
}

void main() {
  Future<(_Server, ApiAppointmentRepository)> open(WidgetTester tester, {_Server? server}) async {
    final s = server ?? _Server();
    final client = ApiClient(client: MockClient(s.handle));
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();
    await tester.pumpWidget(GamgamApp(repository: repo, initialLocation: AppRoutes.room('a1')));
    await tester.pump(const Duration(milliseconds: 500));
    return (s, repo);
  }

  Future<void> tick(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('화면을 열어 두면 친구의 참여와 확정이 저절로 보인다', (tester) async {
    final (server, _) = await open(tester);
    expect(find.textContaining('1명 참여'), findsOneWidget);

    server.members = ['u-2', 'u-3'];
    await tick(tester);
    expect(find.textContaining('2명 참여'), findsOneWidget);

    server.status = 'CONFIRMED';
    await tick(tester);
    expect(find.text('확정'), findsOneWidget);
  });

  testWidgets('다른 화면이 위에 있거나 앱이 뒤로 가면 멈추고, 앱으로 돌아오면 바로 읽는다', (tester) async {
    final (server, _) = await open(tester);
    final context = tester.element(find.text('토요일 등산'));
    unawaited(GoRouter.of(context).push(AppRoutes.createGroup));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    var before = server.reads;
    await tick(tester);
    expect(server.reads, before, reason: '다른 화면이 위에 있을 때');

    GoRouter.of(context).pop();
    await tester.pump(const Duration(milliseconds: 500));
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    before = server.reads;
    await tick(tester);
    expect(server.reads, before, reason: '앱이 뒤에 있을 때');

    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(server.reads, before + 1, reason: '돌아오면 바로');
  });

  testWidgets('끝난 약속이거나 화면을 나가면 더 읽지 않는다', (tester) async {
    final (server, _) = await open(tester, server: _Server()..status = 'COMPLETED');
    final before = server.reads;
    await tick(tester);
    expect(server.reads, before);

    final (other, _) = await open(tester);
    await tester.pumpWidget(const SizedBox());
    final left = other.reads;
    await tick(tester);
    expect(other.reads, left);
  });

  test('조회하는 사이 투표하면 투표 전 응답이 내 표를 지우지 않는다', () async {
    final server = _Server();
    final client = ApiClient(client: MockClient(server.handle));
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();

    final hold = server.holdVotes = Completer<void>();
    final slowRead = repo.refreshVotes('a1');
    await Future<void>.delayed(Duration.zero);
    await repo.voteTimes('a1', {'t1'});
    server.holdVotes = null;

    final seen = <bool>[];
    repo.addListener(() => seen.add(repo.findById('a1')!.timeOptions.first.votedBy(repo.me.id)));
    hold.complete();
    await slowRead;
    expect(seen, isNotEmpty);
    expect(seen, everyElement(isTrue), reason: '잠깐이라도 표가 사라지면 안 된다');
  });

  test('약속을 다시 읽어도 "상관없이 참여" 표시가 풀리지 않는다', () async {
    final server = _Server()
      ..members = ['u-2', 'u-me']
      ..regardless = ['u-me'];
    final client = ApiClient(client: MockClient(server.handle));
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();
    await repo.refreshVotes('a1');
    expect(repo.findById('a1')!.regardlessIds, [repo.me.id]);
    await repo.refreshAppointment('a1');
    expect(repo.findById('a1')!.regardlessIds, [repo.me.id]);
  });
}
