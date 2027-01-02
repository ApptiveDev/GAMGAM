import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/data/api/api_client.dart';
import 'package:gamgam/data/repositories/api_appointment_repository.dart';
import 'package:gamgam/data/repositories/appointment_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// PR #42 비고의 남은 목업(그룹, 약속 만들기, 이름 바꾸기, 참여, 벌칙, 정산, 장소) 서버 연결.
void main() {
  const room = {'id': 'r1', 'name': '앱티브', 'ownerId': 'u-me', 'memberCount': 2, 'createdAt': '2026-12-01T00:00:00Z'};

  Map<String, dynamic> appointment({String name = '토요일 등산', String status = 'COORDINATING', Map<String, dynamic>? penalty}) => {
        'id': 'a1',
        'roomId': 'r1',
        'name': name,
        'template': 'BOTH',
        'status': status,
        'hostId': 'u-me',
        'createdAt': '2026-12-02T00:00:00Z',
        'members': [
          {'userId': 'u-me', 'name': '예은'},
          {'userId': 'u-2', 'name': '도윤'},
        ],
        'candidatesTime': [],
        'candidatesPlace': [],
        'penalty': penalty,
      };

  /// [routes]는 "GET /api/v1/rooms" 꼴의 키로 응답 데이터를 정한다. 값이 http.Response면 그대로 돌려준다.
  /// 받은 요청은 [calls]에 "메서드 경로 본문"으로 남는다.
  Future<(ApiAppointmentRepository, List<String>)> load(Map<String, Object?> routes) async {
    final calls = <String>[];
    final client = ApiClient(
      client: MockClient((request) async {
        final key = '${request.method} ${request.url.path}';
        calls.add('$key${request.url.hasQuery ? '?${request.url.query}' : ''} ${request.body}'.trim());
        if (request.url.path == '/api/v1/auth/login') {
          return _ok({
            'accessToken': 'token',
            'user': {'id': 'u-me', 'name': '예은'},
          });
        }
        final data = routes[key];
        if (data is http.Response) return data;
        return _ok(data ?? (request.method == 'GET' ? <Object>[] : null));
      }),
    );
    await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();
    calls.clear();
    return (repo, calls);
  }

  test('내 방을 그룹으로, 약속의 roomId를 그 그룹으로 읽는다', () async {
    final (repo, _) = await load({
      'GET /api/v1/rooms': [room],
      'GET /api/v1/appointments': [appointment()],
    });
    expect(repo.myGroups.map((g) => g.name), contains('앱티브'));
    expect(repo.appointmentsIn('r1').map((a) => a.id), ['a1']);
    expect(repo.findById('a1')!.participants.map((p) => p.name), containsAll(['도윤']));
  });

  test('서버 저장소는 목업 없이 비어서 시작하고, 내 이름은 로그인한 계정 이름이다', () async {
    final (repo, _) = await load({});
    expect(repo.myGroups, isEmpty);
    expect(repo.myAppointments, isEmpty);
    expect(repo.me.name, '예은');
    expect(repo.loadStatus, LoadStatus.ready, reason: '빈 목록도 정상');
  });

  test('서버에 닿지 못하면 실패 상태가 되고 다시 읽으면 돌아온다', () async {
    final routes = <String, Object?>{'GET /api/v1/rooms': http.Response('', 503)};
    final (repo, _) = await load(routes);
    expect(repo.loadStatus, LoadStatus.failed);
    routes['GET /api/v1/rooms'] = [room];
    await repo.refresh();
    expect(repo.loadStatus, LoadStatus.ready);
    expect(repo.myGroups.map((g) => g.id), ['r1']);
  });

  test('계정을 바꾸면 앞 계정의 그룹·약속을 지우고, 늦게 온 앞 계정 응답은 버린다', () async {
    final routes = <String, Object?>{
      'GET /api/v1/rooms': [room],
      'GET /api/v1/appointments': [appointment()],
    };
    final (repo, _) = await load(routes);
    expect(repo.myAppointments, hasLength(1));

    final pending = repo.load(); // 앞 계정으로 보낸 요청
    repo.reset(); // 응답이 오기 전에 계정이 바뀌었다
    await pending;
    expect(repo.myGroups, isEmpty);
    expect(repo.myAppointments, isEmpty);
    expect(repo.isServerAppointment('a1'), isFalse);
  });

  test('방 멤버는 참여 전 약속도 보고, 투표·상관없이 참여하면 참여자가 된다', () async {
    final notJoined = {
      ...appointment(),
      'hostId': 'u-2',
      'members': [
        {'userId': 'u-2', 'name': '도윤'},
      ],
    };
    final (repo, calls) = await load({
      'GET /api/v1/rooms': [room],
      'GET /api/v1/appointments': [notJoined],
      'PUT /api/v1/appointments/a1/votes/regardless': {
        'status': 'COORDINATING',
        'participating': true,
        'participatingRegardless': true,
        'regardlessParticipantIds': ['u-me'],
        'timeOptions': [],
        'placeOptions': [],
      },
    });
    final before = repo.findById('a1')!;
    expect(repo.myAppointments.map((a) => a.id), ['a1'], reason: '참여 전이어도 내 방 약속은 보인다');
    expect(before.hasMember(repo.me.id), isFalse);
    expect(before.participants.map((p) => p.name), ['도윤']);

    await repo.setRegardless('a1', true);
    expect(calls, ['PUT /api/v1/appointments/a1/votes/regardless {"selected":true}']);
    final after = repo.findById('a1')!;
    expect(after.hasMember(repo.me.id), isTrue);
    expect(after.regardlessIds, [repo.me.id]);
  });

  test('주소로 바로 들어온 약속은 GET /appointments/{id}로 받는다', () async {
    final (repo, calls) = await load({
      'GET /api/v1/appointments/a9': {...appointment(name: '번개'), 'id': 'a9'},
    });
    expect(repo.findById('a9'), isNull);
    await repo.refreshAppointment('a9');
    expect(calls, ['GET /api/v1/appointments/a9']);
    expect(repo.findById('a9')!.name, '번개');
    expect(repo.isServerAppointment('a9'), isTrue);
  });

  test('내 이름 바꾸기는 PATCH /auth/me로 저장하고 앱의 내 이름도 바뀐다', () async {
    final (repo, calls) = await load({
      'PATCH /api/v1/auth/me': {'id': 'u-me', 'name': '예은2'},
    });
    await repo.client.updateProfile(name: '예은2');
    expect(calls, ['PATCH /api/v1/auth/me {"name":"예은2"}']);
    expect(repo.me.name, '예은2');
  });

  test('그룹 멤버는 방 멤버 API로 읽어 인원에 반영한다', () async {
    final (repo, _) = await load({
      'GET /api/v1/rooms': [room],
      'GET /api/v1/rooms/r1/members': [
        {'id': 'u-me', 'name': '예은', 'owner': true, 'avatarUrl': null},
        {'id': 'u-2', 'name': '도윤', 'owner': false, 'avatarUrl': null},
      ],
    });
    final group = repo.findGroup('r1')!;
    expect(group.members.map((m) => m.name), [repo.me.name, '도윤'], reason: '서버의 나는 앱의 나로 바뀐다');
    expect(repo.myGroups.map((g) => g.id), contains('r1'));
  });

  test('다시 읽으면 새로 들어온 참여자와 서버 벌칙이 반영된다', () async {
    final routes = <String, Object?>{
      'GET /api/v1/rooms': [room],
      'GET /api/v1/appointments': [appointment()],
    };
    final (repo, _) = await load(routes);
    routes['GET /api/v1/appointments'] = [
      {
        ...appointment(penalty: {'description': '커피 사기', 'lateThresholdMin': 'FIFTEEN', 'target': 'ALL_LATE'}),
        'members': [
          {'userId': 'u-me', 'name': '예은'},
          {'userId': 'u-2', 'name': '도윤'},
          {'userId': 'u-3', 'name': '서아'},
        ],
      },
    ];
    await repo.refresh();
    final a = repo.findById('a1')!;
    expect(a.participants.map((p) => p.name), contains('서아'));
    expect(a.penalty, '커피 사기');
    expect(a.lateThresholdMinutes, 15);
  });

  test('그룹 만들기는 POST /rooms, 그 안의 약속 만들기는 이름만 보낸다', () async {
    final (repo, calls) = await load({
      'POST /api/v1/rooms': {...room, 'id': 'r2', 'name': '스터디'},
      'POST /api/v1/rooms/r2/appointments': {...appointment(name: '금요일 회의'), 'id': 'a2', 'roomId': 'r2'},
    });
    final group = await repo.createGroup('스터디');
    expect(group.id, 'r2');
    final created = await repo.createAppointment(groupId: 'r2', name: '금요일 회의');

    expect(calls, ['POST /api/v1/rooms {"name":"스터디"}', 'POST /api/v1/rooms/r2/appointments {"name":"금요일 회의"}']);
    expect(created.id, 'a2', reason: '서버가 준 id로 상세를 연다');
    expect(repo.appointmentsIn('r2').map((a) => a.name), ['금요일 회의']);
    expect(repo.isServerAppointment('a2'), isTrue);
  });

  test('그룹 만들기가 실패하면 예외를 그대로 올려 화면이 입력을 지키게 한다', () async {
    final (repo, _) = await load({'POST /api/v1/rooms': http.Response(jsonEncode({'success': false, 'code': 'BAD_REQUEST'}), 400)});
    await expectLater(repo.createGroup('x' * 60), throwsA(isA<ApiException>()));
  });

  test('이름 바꾸기는 PATCH, 벌칙은 PUT(늦은 사람 전원)', () async {
    final (repo, calls) = await load({
      'GET /api/v1/rooms': [room],
      'GET /api/v1/appointments': [appointment()],
      'PATCH /api/v1/appointments/a1': appointment(name: '일요일 등산'),
      'PUT /api/v1/appointments/a1/penalty':
          appointment(penalty: {'description': '밥값 더 내기', 'lateThresholdMin': 'TEN', 'target': 'ALL_LATE'}),
    });

    await repo.rename('a1', '일요일 등산');
    await repo.setPenalty('a1', penalty: '밥값 더 내기', lateThresholdMinutes: 10);

    expect(calls, [
      'PATCH /api/v1/appointments/a1 {"name":"일요일 등산"}',
      'PUT /api/v1/appointments/a1/penalty {"description":"밥값 더 내기","lateThresholdMin":"TEN","target":"ALL_LATE"}',
    ]);
    final a = repo.findById('a1')!;
    expect(a.name, '일요일 등산');
    expect(a.penalty, '밥값 더 내기');
  });

  test('그룹 초대 링크는 서버 shareUrl, 초대 코드로 들어가면 그 방과 약속이 보인다', () async {
    final routes = <String, Object?>{
      'GET /api/v1/rooms': [room],
      'GET /api/v1/rooms/r1/invite': {'roomId': 'r1', 'inviteCode': 'c-1', 'shareUrl': 'https://gamgam.app/rooms/invite/c-1'},
    };
    final (repo, calls) = await load(routes);
    expect(await repo.groupInviteLink('r1'), 'https://gamgam.app/rooms/invite/c-1');

    const joined = {'id': 'r9', 'name': '밴드부', 'ownerId': 'u-2', 'memberCount': 3, 'createdAt': '2026-12-01T00:00:00Z'};
    routes['POST /api/v1/rooms/join'] = joined;
    routes['GET /api/v1/rooms'] = [room, joined];
    routes['GET /api/v1/appointments'] = [
      {...appointment(name: '합주'), 'id': 'a9', 'roomId': 'r9', 'hostId': 'u-2'},
    ];
    expect(await repo.joinGroup(' c-9 '), 'r9');
    expect(calls, contains('POST /api/v1/rooms/join {"inviteCode":"c-9"}'));
    expect(repo.appointmentsIn('r9').map((a) => a.name), ['합주']);
  });

  test('폐기된 초대 코드는 404로 거절된다', () async {
    final (repo, _) = await load({
      'POST /api/v1/rooms/join': http.Response(jsonEncode({'success': false, 'code': 'INVALID_INVITE_CODE'}), 404),
    });
    await expectLater(repo.joinGroup('old'), throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 404)));
  });

  test('추천 장소는 분류에 맞는 맥락으로 부르고 사진·분류·도보 시간을 읽는다', () async {
    final (repo, calls) = await load({
      'GET /api/v1/rooms': [room],
      'GET /api/v1/appointments': [appointment()],
      'GET /api/v1/appointments/a1/recommendations': [
        {
          'place': {'name': '성수다락', 'latitude': 37.5, 'longitude': 127.0, 'category': '양식', 'imageUrl': 'https://img/1.jpg'},
          'distanceMeters': 640,
          'estimatedWalkMinutes': 8,
          'source': 'ROOM_HISTORY',
        },
      ],
    });

    final [recommended] = await repo.recommendPlaces(appointmentId: 'a1', category: '친구와 식사');
    expect(calls.single, 'GET /api/v1/appointments/a1/recommendations?context=FRIENDS');
    expect((recommended.name, recommended.category, recommended.walkMinutes, recommended.imageUrl), ('성수다락', '양식', 8, 'https://img/1.jpg'));

    calls.clear();
    await repo.recommendPlaces(appointmentId: 'a1', category: '전체');
    expect(calls.single, 'GET /api/v1/appointments/a1/recommendations?context=ALL', reason: '약속 상세의 추천 목록');

    calls.clear();
    await repo.recommendPlaces(category: '카페');
    expect(calls, isEmpty, reason: '서버에 없는 분류는 아직 목업 장소를 쓴다');
  });

  test('약속 대표 이미지와 멤버 프로필 사진(내 사진 포함)을 읽는다 (#46)', () async {
    final json = appointment()
      ..['coverImageUrl'] = 'http://localhost:8080/api/v1/media/c1'
      ..['members'] = [
        {'userId': 'u-me', 'name': '예은', 'avatarUrl': 'http://localhost:8080/api/v1/media/me'},
        {'userId': 'u-2', 'name': '도윤', 'avatarUrl': 'http://localhost:8080/api/v1/media/m2'},
      ];
    final (repo, _) = await load({
      'GET /api/v1/rooms': [room],
      'GET /api/v1/appointments': [json],
    });
    final a = repo.findById('a1')!;
    expect(a.coverImageUrl, 'http://localhost:8080/api/v1/media/c1');
    expect(a.imageAsset, isNull, reason: '서버 약속에는 목업 썸네일을 넣지 않는다');
    expect({for (final p in a.participants) p.name: p.avatarUrl}, {
      '예은': 'http://localhost:8080/api/v1/media/me',
      '도윤': 'http://localhost:8080/api/v1/media/m2',
    });
  });

  test('서버 사진은 지금 접속한 서버 주소로 토큰을 붙여 읽고, 다른 주소에는 토큰을 보내지 않는다 (#46)', () async {
    final requests = <http.BaseRequest>[];
    final client = ApiClient(
      baseUrl: 'http://10.0.2.2:8080',
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/v1/auth/login') {
          return _ok({
            'accessToken': 'token',
            'user': {'id': 'u-me', 'name': '예은'},
          });
        }
        return http.Response.bytes([1, 2, 3], 200);
      }),
    );
    await client.login('a@gamgam.dev', 'password1');
    requests.clear();

    expect(await client.imageBytes('http://localhost:8080/api/v1/media/m1'), [1, 2, 3]);
    expect(requests.last.url.toString(), 'http://10.0.2.2:8080/api/v1/media/m1');
    expect(requests.last.headers['Authorization'], 'Bearer token');

    await client.imageBytes('https://example.com/a.png');
    expect(requests.last.url.toString(), 'https://example.com/a.png');
    expect(requests.last.headers.containsKey('Authorization'), isFalse);
  });
}

http.Response _ok(Object? data) =>
    http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200, headers: {'content-type': 'application/json'});
