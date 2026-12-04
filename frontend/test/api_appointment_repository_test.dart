import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/data/api/api_client.dart';
import 'package:gamgam/data/models/geo_point.dart';
import 'package:gamgam/data/models/place.dart';
import 'package:gamgam/data/models/vote_settings.dart';
import 'package:gamgam/data/repositories/api_appointment_repository.dart';
import 'package:gamgam/features/appointment/vote_messages.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  /// 로그인, 약속 목록, 투표 현황·종료·후보 추가·삭제·설정, 확정, 날씨만 있는 가짜 서버. 로그인한 나는 u-me다.
  /// 받은 요청은 [calls]에 "POST /api/v1/... {본문}" 꼴로 남는다. 확정은 [confirmed]를 돌려준다.
  /// [pollHasVotes]면 투표 설정 저장을 이미 표가 있다며 409로 거절한다.
  ApiClient fakeServer(
    List<Map<String, dynamic>> appointments, {
    Map<String, dynamic>? votes,
    Map<String, dynamic>? confirmed,
    Map<String, dynamic>? weather,
    Map<String, dynamic>? searchResult,
    bool pollHasVotes = false,
    List<String>? calls,
  }) {
    http.Response ok(Object? data) =>
        http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200, headers: {'content-type': 'application/json'});
    return ApiClient(
      client: MockClient((request) async {
        final query = request.url.hasQuery ? '?${request.url.query}' : '';
        calls?.add('${request.method} ${request.url.path}$query ${request.body}'.trim());
        return switch (request.url.path) {
          '/api/v1/auth/login' => ok({
              'accessToken': 'token',
              'user': {'id': 'u-me', 'name': '예은'},
            }),
          final path when path.contains('/confirm/') || path.endsWith('/complete') => ok(confirmed),
          '/api/v1/places/search' => ok(searchResult),
          final path when request.method == 'PUT' && path.contains('/polls/') =>
            pollHasVotes ? http.Response(jsonEncode({'success': false, 'code': 'POLL_HAS_VOTES'}), 409) : ok(votes),
          final path when request.method == 'DELETE' && path.contains('-candidates/') => ok(votes),
          // 날씨를 주지 않으면 서버 날씨 기능이 꺼진 것처럼 503을 돌려준다.
          final path when path.endsWith('/weather') =>
            weather == null ? http.Response(jsonEncode({'success': false, 'code': 'PROVIDER_UNAVAILABLE'}), 503) : ok(weather),
          final path when path.endsWith('/votes') || path.contains('/votes/') || path.endsWith('/close') || path.endsWith('-candidates') =>
            ok(votes),
          _ => ok(appointments),
        };
      }),
    );
  }

  test('서버 후보 id와 후보별 투표자를 그대로 읽는다', () async {
    final client = fakeServer([
      {
        'id': 'a1',
        'name': '토요일 등산',
        'template': 'BOTH',
        'status': 'COORDINATING',
        'hostId': 'u-me',
        'members': [
          {'userId': 'u-me', 'name': '예은'},
          {'userId': 'u-2', 'name': '도윤'},
        ],
        'candidatesTime': [
          {'candidateId': 'time-uuid-1', 'time': '2026-12-05T10:00:00+09:00'},
          {'candidateId': 'time-uuid-2', 'time': '2026-12-06T10:00:00+09:00'},
        ],
        'candidatesPlace': [
          {
            'candidateId': 'place-uuid-1',
            'place': {
              'name': '성수다락',
              'latitude': 37.5444,
              'longitude': 127.0374,
              'address': '서울 성동구 뚝섬로9길 20',
              'category': '양식',
              'providerId': 'kakao-1',
              'mapUrl': 'https://place.map.kakao.com/1',
            },
          },
        ],
        'timeVotes': {
          'time-uuid-1': ['u-me', 'u-2'],
        },
        'placeVotes': {
          'place-uuid-1': ['u-2'],
        },
      },
    ]);
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();

    final a = repo.findById('a1')!;
    expect(a.timeOptions.map((o) => o.id), ['time-uuid-1', 'time-uuid-2']);
    expect(a.timeOptions.first.voteCount, 2);
    expect(a.timeOptions.first.votedBy(repo.me.id), isTrue);
    expect(a.timeOptions.last.voteCount, 0);

    final place = a.placeOptions.single;
    expect(place.id, 'place-uuid-1');
    expect(place.voterIds, ['u-2']);
    expect(place.value.address, '서울 성동구 뚝섬로9길 20');
    expect(place.value.category, '양식');
    expect(place.value.providerId, 'kakao-1');
    expect(place.value.mapUrl, 'https://place.map.kakao.com/1');
  });

  test('익명 투표면 투표자 맵이 비어 있어도 후보는 읽는다', () async {
    final client = fakeServer([
      {
        'id': 'a2',
        'name': '익명 약속',
        'template': 'TIME_ONLY',
        'status': 'COORDINATING',
        'hostId': 'u-me',
        'candidatesTime': [
          {'candidateId': 'time-uuid-1', 'time': '2026-12-05T10:00:00+09:00'},
        ],
        'timeVotes': <String, dynamic>{},
      },
    ]);
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();

    final option = repo.findById('a2')!.timeOptions.single;
    expect(option.id, 'time-uuid-1');
    expect(option.voteCount, 0);
  });

  test('투표 현황을 받아 득표·설정·확정대기 상태를 반영한다', () async {
    final client = fakeServer(
      [
        {
          'id': 'a1',
          'name': '토요일 등산',
          'template': 'BOTH',
          'status': 'COORDINATING',
          'hostId': 'u-me',
          'candidatesTime': [
            {'candidateId': 'time-uuid-1', 'time': '2026-12-05T10:00:00+09:00'},
          ],
        },
      ],
      votes: {
        'appointmentId': 'a1',
        'status': 'COORDINATING',
        'timeOptions': [
          {
            'candidateId': 'time-uuid-1',
            'time': '2026-12-05T10:00:00+09:00',
            'voteCount': 2,
            'voterIds': ['u-me', 'u-2'],
            'votedByMe': true,
          },
          {
            'candidateId': 'time-uuid-2',
            'time': '2026-12-06T10:00:00+09:00',
            'voteCount': 0,
            'voterIds': <String>[],
            'votedByMe': false,
          },
        ],
        'placeOptions': <Object>[],
        'timePoll': {
          'multipleSelection': true,
          'anonymous': false,
          'allowAddingOptions': false,
          'state': 'CLOSED',
          'startedAt': '2026-12-01T00:00:00Z',
          'endsAt': '2026-12-01T01:00:00Z',
        },
        'placePoll': {
          'multipleSelection': false,
          'anonymous': false,
          'allowAddingOptions': true,
          'state': 'EMPTY',
          'startedAt': null,
          'endsAt': null,
        },
      },
    );
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();
    await repo.refreshVotes('a1');

    final a = repo.findById('a1')!;
    expect(a.timeOptions.map((o) => o.id), ['time-uuid-1', 'time-uuid-2']);
    expect(a.timeOptions.first.votedBy(repo.me.id), isTrue);
    expect(a.timeVoteSettings.multiple, isTrue);
    expect(a.timeVoteSettings.allowAdd, isFalse);
    expect(a.timeVoteDuration, VoteDuration.hour1);
    expect(a.timeVoteStartedAt, DateTime.utc(2026, 12, 1).toLocal());
    expect(a.timeVoteEndsAt, DateTime.utc(2026, 12, 1, 1).toLocal());
    expect(a.placeVoteStartedAt, isNull);
    expect(a.awaitsTimeConfirm, isTrue);
    expect(a.placeVoteClosed, isFalse);
  });

  test('서버 약속의 투표 종료는 종료 API를 부르고 확정대기가 된다', () async {
    final calls = <String>[];
    final client = fakeServer(
      [
        {
          'id': 'a1',
          'name': '토요일 등산',
          'template': 'PLACE_ONLY',
          'status': 'COORDINATING',
          'hostId': 'u-me',
        },
      ],
      votes: {
        'status': 'COORDINATING',
        'timeOptions': <Object>[],
        'placeOptions': [
          {'candidateId': 'p1', 'place': {'name': '성수다락'}, 'voteCount': 1, 'voterIds': ['u-2'], 'votedByMe': false},
        ],
        'placePoll': {'multipleSelection': false, 'anonymous': false, 'allowAddingOptions': true, 'state': 'CLOSED'},
      },
      calls: calls,
    );
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();
    await repo.closePlaceVote('a1');

    expect(calls, contains('POST /api/v1/appointments/a1/polls/PLACE/close'));
    expect(repo.findById('a1')!.awaitsPlaceConfirm, isTrue);
  });

  test('이미 있는 장소 후보는 이름과 좌표로 찾아 그 id로만 확정한다', () async {
    Map<String, dynamic> starbucks(String id, double latitude) => {
          'candidateId': id,
          'place': {'name': '스타벅스', 'latitude': latitude, 'longitude': 127.0},
        };
    final calls = <String>[];
    final client = fakeServer(
      [
        {
          'id': 'a1',
          'name': '토요일 등산',
          'template': 'PLACE_ONLY',
          'status': 'COORDINATING',
          'hostId': 'u-me',
          'candidatesPlace': [starbucks('gangnam', 37.49), starbucks('seongsu', 37.54)],
        },
      ],
      confirmed: {
        'id': 'a1',
        'name': '토요일 등산',
        'template': 'PLACE_ONLY',
        'status': 'CONFIRMED',
        'confirmedPlace': {'name': '스타벅스', 'latitude': 37.54, 'longitude': 127.0},
      },
      calls: calls,
    );
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();

    // 확정하기 페이지에서 성수점을 고른 경우. 이름이 같은 강남점과 헷갈리면 안 된다.
    final seongsu = repo.findById('a1')!.placeOptions.last.value;
    await repo.decidePlace('a1', seongsu);

    expect(calls.where((c) => c.contains('-candidates')), isEmpty);
    expect(calls, contains('POST /api/v1/appointments/a1/confirm/place {"candidateId":"seongsu"}'));
    final a = repo.findById('a1')!;
    expect(a.isConfirmed, isTrue);
    expect(a.confirmedPlace!.location!.latitude, 37.54);
  });

  test('바로 정하기로 새 시간을 고르면 후보로 추가하고 받은 id로 확정한다', () async {
    final calls = <String>[];
    final client = fakeServer(
      [
        {'id': 'a1', 'name': '토요일 등산', 'template': 'TIME_ONLY', 'status': 'COORDINATING', 'hostId': 'u-me'},
      ],
      votes: {
        'status': 'COORDINATING',
        'timeOptions': [
          {'candidateId': 'new-time', 'time': '2026-12-05T01:00:00Z', 'voteCount': 0, 'voterIds': <String>[], 'votedByMe': false},
        ],
        'placeOptions': <Object>[],
      },
      confirmed: {
        'id': 'a1',
        'name': '토요일 등산',
        'template': 'TIME_ONLY',
        'status': 'CONFIRMED',
        'confirmedTime': '2026-12-05T10:00:00+09:00',
      },
      calls: calls,
    );
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();

    await repo.decideTime('a1', DateTime.utc(2026, 12, 5, 1).toLocal());

    expect(calls, contains('POST /api/v1/appointments/a1/time-candidates {"time":"2026-12-05T01:00:00.000Z"}'));
    expect(calls, contains('POST /api/v1/appointments/a1/confirm/time {"candidateId":"new-time"}'));
    expect(repo.findById('a1')!.confirmedTime, DateTime.utc(2026, 12, 5, 1).toLocal());
  });

  group('확정 장소 날씨', () {
    final appointment = {'id': 'a1', 'name': '토요일 등산', 'template': 'ALL', 'status': 'CONFIRMED', 'hostId': 'u-me'};

    test('서버가 준 기온과 날씨 코드를 읽는다', () async {
      final client = fakeServer([appointment], weather: {'temperatureCelsius': 3.6, 'weatherCode': 71});
      await client.login('a@gamgam.dev', 'password1');
      final repo = ApiAppointmentRepository(client: client);
      await repo.load();

      final weather = await repo.weatherOf('a1');
      expect(weather?.temperature, 3.6);
      expect(weather?.code, 71);
    });

    test('서버 날씨 기능이 꺼져 있으면 null', () async {
      final client = fakeServer([appointment]);
      await client.login('a@gamgam.dev', 'password1');
      final repo = ApiAppointmentRepository(client: client);
      await repo.load();

      expect(await repo.weatherOf('a1'), isNull);
    });
  });

  group('투표 수정하기', () {
    // 12월 5일·6일 10시(KST) 두 후보가 있는 시간 투표.
    final appointment = {
      'id': 'a1',
      'name': '토요일 등산',
      'template': 'TIME_ONLY',
      'status': 'COORDINATING',
      'hostId': 'u-me',
      'candidatesTime': [
        {'candidateId': 'keep', 'time': '2026-12-05T10:00:00+09:00'},
        {'candidateId': 'drop', 'time': '2026-12-06T10:00:00+09:00'},
      ],
    };
    final keep = DateTime.utc(2026, 12, 5, 1).toLocal();
    final added = DateTime.utc(2026, 12, 7, 1).toLocal();

    test('없어진 후보는 지우고 새 후보만 추가하며, 설정이 같으면 설정은 저장하지 않는다', () async {
      final calls = <String>[];
      final client = fakeServer([appointment], calls: calls);
      await client.login('a@gamgam.dev', 'password1');
      final repo = ApiAppointmentRepository(client: client);
      await repo.load();

      final saved = await repo.editTimeVote('a1', times: [keep, added], settings: const VoteSettings(), duration: VoteDuration.min30);

      expect(saved, isTrue);
      final writes = calls.where((c) => !c.startsWith('GET') && !c.contains('/auth/')).toList();
      expect(writes, [
        'DELETE /api/v1/appointments/a1/time-candidates/drop',
        'POST /api/v1/appointments/a1/time-candidates {"time":"2026-12-07T01:00:00.000Z"}',
      ]);
    });

    test('설정을 바꿨는데 이미 표가 있으면 후보만 고치고 false', () async {
      final calls = <String>[];
      final client = fakeServer([appointment], pollHasVotes: true, calls: calls);
      await client.login('a@gamgam.dev', 'password1');
      final repo = ApiAppointmentRepository(client: client);
      await repo.load();

      final saved = await repo.editTimeVote('a1',
          times: [keep], settings: const VoteSettings(multiple: true), duration: VoteDuration.hour1);

      expect(saved, isFalse);
      expect(calls, contains('DELETE /api/v1/appointments/a1/time-candidates/drop'));
      expect(
        calls,
        contains('PUT /api/v1/appointments/a1/polls/TIME '
            '{"multipleSelection":true,"anonymous":false,"allowAddingOptions":true,"durationMinutes":60}'),
      );
    });
  });

  group('투표 현황 응답 (12월 1일 명세)', () {
    // 등록순: 5일 → 6일 → 7일.
    final appointment = {
      'id': 'a1',
      'name': '토요일 등산',
      'template': 'TIME_ONLY',
      'status': 'COORDINATING',
      'hostId': 'u-me',
      'candidatesTime': [
        {'candidateId': 't5', 'time': '2026-12-05T10:00:00+09:00'},
        {'candidateId': 't6', 'time': '2026-12-06T10:00:00+09:00'},
        {'candidateId': 't7', 'time': '2026-12-07T10:00:00+09:00'},
      ],
    };
    Map<String, dynamic> option(String id, int day, int count, {List<String> voters = const [], bool mine = false}) => {
          'candidateId': id,
          'time': '2026-12-${day.toString().padLeft(2, '0')}T10:00:00+09:00',
          'voteCount': count,
          'voterIds': voters,
          'votedByMe': mine,
        };

    Future<ApiAppointmentRepository> load(Map<String, dynamic> votes) async {
      final client = fakeServer([appointment], votes: votes);
      await client.login('a@gamgam.dev', 'password1');
      final repo = ApiAppointmentRepository(client: client);
      await repo.load();
      await repo.refreshVotes('a1');
      return repo;
    }

    test('서버는 득표순으로 주지만 투표 카드는 등록순을 지킨다', () async {
      final repo = await load({
        'status': 'COORDINATING',
        'timeOptions': [option('t7', 7, 3), option('t5', 5, 1), option('t6', 6, 0)],
        'placeOptions': <Object>[],
      });

      expect(repo.findById('a1')!.timeOptions.map((o) => o.id), ['t5', 't6', 't7']);
    });

    test('익명 투표는 투표자 목록이 비어도 서버가 센 득표 수와 내 투표 여부를 쓴다', () async {
      final repo = await load({
        'status': 'COORDINATING',
        'timeOptions': [option('t5', 5, 3, mine: true), option('t6', 6, 1), option('t7', 7, 0)],
        'placeOptions': <Object>[],
        'timePoll': {'multipleSelection': false, 'anonymous': true, 'allowAddingOptions': true, 'state': 'OPEN'},
      });

      final [t5, t6, t7] = repo.findById('a1')!.timeOptions;
      expect([t5.voteCount, t6.voteCount, t7.voteCount], [3, 1, 0]);
      expect(t5.votedBy(repo.me.id), isTrue);
      expect(t6.votedBy(repo.me.id), isFalse);
    });
  });

  group('투표하기·후보 추가·투표 시작 (#41)', () {
    final appointment = {
      'id': 'a1',
      'name': '토요일 등산',
      'template': 'BOTH',
      'status': 'COORDINATING',
      'hostId': 'u-me',
      'candidatesTime': [
        {'candidateId': 't5', 'time': '2026-12-05T10:00:00+09:00'},
      ],
      'candidatesPlace': [
        {
          'candidateId': 'p1',
          'place': {'name': '성수다락'},
        },
      ],
    };
    // 투표한 뒤 서버가 돌려주는 투표 현황: 내가 t5에 투표했다.
    final afterVote = {
      'status': 'COORDINATING',
      'timeOptions': [
        {'candidateId': 't5', 'time': '2026-12-05T10:00:00+09:00', 'voteCount': 1, 'voterIds': ['u-me'], 'votedByMe': true},
      ],
      'placeOptions': [
        {'candidateId': 'p1', 'place': {'name': '성수다락'}, 'voteCount': 0, 'voterIds': <String>[], 'votedByMe': false},
      ],
    };

    Future<(ApiAppointmentRepository, List<String>)> load() async {
      final calls = <String>[];
      final client = fakeServer([appointment], votes: afterVote, calls: calls);
      await client.login('a@gamgam.dev', 'password1');
      final repo = ApiAppointmentRepository(client: client);
      await repo.load();
      return (repo, calls);
    }

    test('투표하기는 고른 후보 id를 보내고, 응답으로 내 투표를 반영한다', () async {
      final (repo, calls) = await load();

      await repo.voteTimes('a1', {'t5'});

      expect(calls, contains('PUT /api/v1/appointments/a1/votes/time {"candidateIds":["t5"]}'));
      expect(repo.findById('a1')!.timeOptions.single.votedBy(repo.me.id), isTrue);
    });

    test('다시 투표하기는 빈 목록을 보내 내 표를 지운다', () async {
      final (repo, calls) = await load();

      await repo.clearMyTimeVotes('a1');
      await repo.clearMyPlaceVotes('a1');

      expect(calls, contains('PUT /api/v1/appointments/a1/votes/time {"candidateIds":[]}'));
      expect(calls, contains('PUT /api/v1/appointments/a1/votes/place {"candidateIds":[]}'));
    });

    test('투표 중 항목 추가는 후보를 서버에 올린다', () async {
      final (repo, calls) = await load();

      await repo.addPlaceOption('a1', const Place(name: '난포', category: '한식'));

      expect(calls.where((c) => c.startsWith('POST /api/v1/appointments/a1/place-candidates')).single, contains('"name":"난포"'));
    });

    test('투표로 정하기는 새 후보만 올리고, 설정이 기본값이어도 투표 설정을 저장한다', () async {
      final (repo, calls) = await load();
      final t5 = DateTime.utc(2026, 12, 5, 1).toLocal();
      final t6 = DateTime.utc(2026, 12, 6, 1).toLocal();

      await repo.startTimeVote('a1', times: [t5, t6], settings: const VoteSettings(), duration: VoteDuration.min30);

      final writes = calls.where((c) => !c.startsWith('GET') && !c.contains('/auth/')).toList();
      expect(writes, [
        'POST /api/v1/appointments/a1/time-candidates {"time":"2026-12-06T01:00:00.000Z"}',
        'PUT /api/v1/appointments/a1/polls/TIME '
            '{"multipleSelection":false,"anonymous":false,"allowAddingOptions":true,"durationMinutes":30}',
      ]);
    });

    test('서버 거절 이유를 안내 문구로 바꾼다', () {
      expect(voteErrorMessage(const ApiException(409, 'POLL_CLOSED', null)), '투표가 이미 끝났어요');
      expect(voteErrorMessage(const ApiException(403, 'APPOINTMENT_HOST_ONLY', null)), '이 투표는 약속장만 후보를 추가할 수 있어요');
      expect(voteErrorMessage(Exception('network')), '서버에 연결하지 못했어요. 잠시 후 다시 시도해 주세요');
    });
  });

  test('약속의 위치 공유 창(locationSharing)을 읽고, 없으면 서버 기본 전후 30분으로 둔다 (#43)', () async {
    final client = fakeServer([
      {
        'id': 'a1',
        'name': '설정 있음',
        'template': 'ALL',
        'status': 'CONFIRMED',
        'hostId': 'u-me',
        'locationSharing': {'startMinutesBefore': 60, 'maxMinutesAfter': 15},
      },
      {'id': 'a2', 'name': '설정 없음', 'template': 'ALL', 'status': 'CONFIRMED', 'hostId': 'u-me'},
    ]);
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();

    expect((repo.findById('a1')!.sharingMinutesBefore, repo.findById('a1')!.sharingMinutesAfter), (60, 15));
    expect((repo.findById('a2')!.sharingMinutesBefore, repo.findById('a2')!.sharingMinutesAfter), (30, 30));
  });

  test('정산 완료는 서버에 완료를 요청하고 응답 상태로 지난 약속이 된다 (#43)', () async {
    final calls = <String>[];
    final client = fakeServer(
      [
        {'id': 'a1', 'name': '토요일 등산', 'template': 'ALL', 'status': 'CONFIRMED', 'hostId': 'u-me'},
      ],
      confirmed: {'id': 'a1', 'name': '토요일 등산', 'template': 'ALL', 'status': 'COMPLETED', 'hostId': 'u-me'},
      calls: calls,
    );
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();

    await repo.complete('a1', lateCount: 1);

    expect(calls, contains('POST /api/v1/appointments/a1/complete'));
    final a = repo.findById('a1')!;
    expect(a.isCompleted, isTrue);
    expect(a.lateCount, 1);
  });

  test('장소 검색은 검색어와 근처 좌표를 보내고 결과·출처를 읽는다 (#43)', () async {
    final calls = <String>[];
    final client = fakeServer(
      [],
      searchResult: {
        'items': [
          {
            'name': '홍대입구역 2호선',
            'latitude': 37.5572,
            'longitude': 126.9245,
            'address': '서울 마포구 양화로 160',
            'category': '지하철역',
            'providerId': 'kakao-21160',
            'mapUrl': 'https://place.map.kakao.com/21160',
          },
        ],
        'page': 1,
        'hasNext': false,
        'attribution': 'Kakao',
      },
      calls: calls,
    );
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);

    final result = await repo.searchPlaces('홍대 입구', near: const GeoPoint(37.55, 126.92));

    expect(calls, contains('GET /api/v1/places/search?query=%ED%99%8D%EB%8C%80+%EC%9E%85%EA%B5%AC&latitude=37.55&longitude=126.92'));
    final place = result.places.single;
    expect(place.name, '홍대입구역 2호선');
    expect(place.location!.latitude, 37.5572);
    expect((place.category, place.address, place.providerId), ('지하철역', '서울 마포구 양화로 160', 'kakao-21160'));
    expect(result.attribution, 'Kakao');
  });
}
