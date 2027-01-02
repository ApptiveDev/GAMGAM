import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/data/api/api_client.dart';
import 'package:gamgam/data/models/appointment.dart';
import 'package:gamgam/data/models/decision_template.dart';
import 'package:gamgam/data/models/geo_point.dart';
import 'package:gamgam/data/models/live_location.dart';
import 'package:gamgam/data/models/participant.dart';
import 'package:gamgam/data/models/place.dart';
import 'package:gamgam/data/models/poke_note.dart';
import 'package:gamgam/data/repositories/api_live_location_repository.dart';
import 'package:gamgam/data/repositories/mock_appointment_repository.dart';
import 'package:gamgam/data/repositories/mock_live_location_repository.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  /// 확정된 서버 약속. 앱에서 나는 me-local, 서버에서 나는 u-me다.
  final appointment = Appointment(
    id: 'a1',
    name: '토요일 등산',
    template: DecisionTemplate.hostDecides,
    hostId: 'me-local',
    inviteCode: 'A1',
    status: AppointmentStatus.confirmed,
    confirmedTime: DateTime.utc(2026, 12, 2, 10).toLocal(),
    participants: const [
      Participant(id: 'me-local', name: '예은'),
      Participant(id: 'u-2', name: '도윤'),
      Participant(id: 'u-3', name: '서아'),
      Participant(id: 'u-4', name: '민준'),
    ],
  );

  /// 로그인과 도착 현황만 있는 가짜 서버. 테스트에는 GPS가 없어 위치·지도 요청은 오지 않는다.
  Future<ApiLiveLocationRepository> startWith(Map<String, dynamic> attendance, List<String> calls) async {
    http.Response ok(Object? data) =>
        http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200, headers: {'content-type': 'application/json'});
    final client = ApiClient(
      client: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        return switch (request.url.path) {
          '/api/v1/auth/login' => ok({
              'accessToken': 'token',
              'user': {'id': 'u-me', 'name': '예은'},
            }),
          _ => ok(attendance),
        };
      }),
    );
    await client.login('a@gamgam.dev', 'password1');
    final live = ApiLiveLocationRepository(meId: 'me-local', client: client, isServerAppointment: (_) => true);
    addTearDown(live.dispose);
    live.start(appointment);
    await pumpEventQueue();
    return live;
  }

  test('도착 현황을 받아 상태·ETA·도착·메시지·지각·콕 찌르기 쿨다운을 반영한다', () async {
    final calls = <String>[];
    final live = await startWith({
      'appointmentId': 'a1',
      'participants': [
        {'id': 'u-me', 'state': 'EN_ROUTE', 'statusMessage': '곧 가요', 'sharingEnabled': true},
        {'id': 'u-2', 'state': 'ARRIVED', 'arrivedAt': '2026-12-02T10:00:30Z', 'late': true, 'sharingEnabled': true},
        {
          'id': 'u-3',
          'state': 'EN_ROUTE',
          'transport': 'TRANSIT',
          'etaMinutes': 12,
          'sharingEnabled': true,
          'nextPokeAt': DateTime.now().add(const Duration(minutes: 3)).toUtc().toIso8601String(),
        },
        {'id': 'u-4', 'state': 'NOT_DEPARTED', 'sharingEnabled': false},
      ],
    }, calls);

    expect(calls, contains('GET /api/v1/appointments/a1/attendance'));
    final s = live.session('a1')!;

    // 서버의 내 id(u-me)를 앱의 내 id로 바꿔 반영한다.
    expect(s.byId('me-local')!.statusMessage, '곧 가요');
    expect(s.byId('me-local')!.departed, isTrue);

    final arrived = s.byId('u-2')!;
    expect(arrived.arrived, isTrue);
    expect(arrived.arrivedAt, DateTime.utc(2026, 12, 2, 10, 0, 30).toLocal());
    expect(arrived.late, isTrue);

    final moving = s.byId('u-3')!;
    expect(moving.status, LiveStatus.moving);
    expect(moving.transport, Transport.bus);
    expect(moving.etaMinutes, 12);
    expect(live.pokeCooldownOf('a1', 'u-3'), greaterThan(Duration.zero));

    final off = s.byId('u-4')!;
    expect(off.status, LiveStatus.sharingOff);
    expect(live.pokeCooldownOf('a1', 'u-4'), Duration.zero);

    expect(s.statusMessages, {'me-local': '곧 가요'});
  });
  test('내 GPS가 없어도 도착 현황 좌표로 친구 핀을 갱신하고, 숨기거나 60초 지난 좌표는 지운다 (#43)', () async {
    final now = DateTime.now().toUtc();
    final live = await startWith({
      'participants': [
        // 내 핀은 기기 GPS로 넣으므로 서버 좌표는 쓰지 않는다.
        {'id': 'u-me', 'state': 'EN_ROUTE', 'latitude': 37.1, 'longitude': 127.1, 'locationUpdatedAt': now.toIso8601String()},
        {'id': 'u-2', 'state': 'EN_ROUTE', 'sharingEnabled': true, 'latitude': 37.2, 'longitude': 127.2, 'locationUpdatedAt': now.toIso8601String()},
        // 12월 1일 명세: BASIC은 다른 참여자에게 좌표를 주지 않는다.
        {'id': 'u-3', 'state': 'EN_ROUTE', 'sharingEnabled': true, 'latitude': null, 'longitude': null},
        // 서버가 좌표를 줬더라도 마지막 갱신이 2분 전이면 지운다.
        {
          'id': 'u-4',
          'state': 'NOT_DEPARTED',
          'sharingEnabled': true,
          'latitude': 37.4,
          'longitude': 127.4,
          'locationUpdatedAt': now.subtract(const Duration(minutes: 2)).toIso8601String(),
        },
      ],
    }, []);

    final s = live.session('a1')!;
    expect(s.byId('me-local')!.position, isNull);
    expect(s.byId('u-2')!.position!.latitude, 37.2);
    expect(s.byId('u-2')!.visibleOnMap, isTrue);
    expect(s.byId('u-3')!.position, isNull);
    expect(s.byId('u-4')!.position, isNull);
  });

  test('좌표가 없거나 응답에서 빠진 친구는 마지막 위치를 지우고, 내 위치는 그대로 둔다', () {
    final appointments = MockAppointmentRepository();
    final live = MockLiveLocationRepository(meId: appointments.me.id, tick: const Duration(hours: 1));
    addTearDown(live.dispose);
    final appointment = appointments.findById('a-hongdae')!;
    live.start(appointment);

    final before = live.session(appointment.id)!;
    final friends = before.participants.where((p) => p.id != appointments.me.id).toList();
    expect(friends.length, greaterThanOrEqualTo(3));
    final [shown, hidden, missing, ...] = friends;

    live.applyServerPositions(appointment.id, {shown.id: const GeoPoint(37.5, 127.0), hidden.id: null});

    final after = live.session(appointment.id)!;
    expect(after.byId(shown.id)!.position!.latitude, 37.5);
    expect(after.byId(hidden.id)!.position, isNull);
    expect(after.byId(missing.id)!.position, isNull);
    expect(after.byId(appointments.me.id)!.position, before.byId(appointments.me.id)!.position);
  });

  group('내 상태 신고 (GPS로 대신 PUT /attendance/me)', () {
    const destination = GeoPoint(37.5572, 126.9245);
    final atDestination = Appointment(
      id: 'a1',
      name: '토요일 등산',
      template: DecisionTemplate.hostDecides,
      hostId: 'me-local',
      inviteCode: 'A1',
      status: AppointmentStatus.confirmed,
      confirmedTime: DateTime.now().add(const Duration(minutes: 20)),
      confirmedPlace: const Place(name: '홍대입구역', location: destination),
      participants: const [Participant(id: 'me-local', name: '예은'), Participant(id: 'u-2', name: '도윤')],
    );

    Position at(double latitude, double longitude) => Position(
          latitude: latitude,
          longitude: longitude,
          timestamp: DateTime.now(),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 1.2,
          speedAccuracy: 0,
        );

    /// [myState]는 서버 도착 현황에 있는 내 상태. 위치는 [moveTo]로 바꾸고 [ApiLiveLocationRepository.syncNow]로 한 번씩 돌린다.
    /// 내 상태 신고 요청만 "state transport eta message" 꼴로 [reports]에 남긴다.
    Future<(ApiLiveLocationRepository, void Function(Position))> start(List<String> reports, {String myState = 'NOT_DEPARTED'}) async {
      var position = at(destination.latitude - 0.009, destination.longitude); // 목적지에서 약 1km 남쪽
      http.Response ok(Object? data) =>
          http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200, headers: {'content-type': 'application/json'});
      final client = ApiClient(
        client: MockClient((request) async {
          if (request.url.path == '/api/v1/auth/login') {
            return ok({
              'accessToken': 'token',
              'user': {'id': 'u-me', 'name': '예은'},
            });
          }
          if (request.url.path.endsWith('/attendance/me')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            reports.add('${body['state']} ${body['transport']} ${body['etaMinutes']} ${body['statusMessage']}');
          }
          return ok({
            'participants': [
              {'id': 'u-me', 'state': myState, 'statusMessage': '곧 가요', 'sharingEnabled': true},
            ],
          });
        }),
      );
      await client.login('a@gamgam.dev', 'password1');
      final live = ApiLiveLocationRepository(
        meId: 'me-local',
        client: client,
        isServerAppointment: (_) => true,
        locate: () async => position,
      );
      addTearDown(live.dispose);
      live.start(atDestination);
      await pumpEventQueue();
      return (live, (Position next) => position = next);
    }

    test('100m 넘게 움직이면 이동 중, 목적지 50m 안이면 도착을 한 번만 신고한다', () async {
      final reports = <String>[];
      final (live, moveTo) = await start(reports);
      expect(reports, isEmpty, reason: '처음 위치에서는 출발 전이라 신고하지 않는다');
      expect(live.session('a1')!.byId('me-local')!.departed, isFalse);

      moveTo(at(destination.latitude - 0.0075, destination.longitude)); // 처음 위치에서 약 170m
      await live.syncNow('a1');
      expect(reports.single, startsWith('EN_ROUTE WALK '));
      expect(reports.single, endsWith(' 곧 가요'), reason: '서버가 메시지를 덮어쓰므로 받아 둔 메시지를 같이 보낸다');
      expect(live.session('a1')!.byId('me-local')!.departed, isTrue);

      await live.syncNow('a1');
      expect(reports, hasLength(1), reason: '30초 안에는 같은 상태를 다시 보내지 않는다');

      moveTo(at(destination.latitude + 0.0002, destination.longitude)); // 목적지에서 약 22m
      await live.syncNow('a1');
      expect(reports.last, 'ARRIVED null null 곧 가요');

      await live.syncNow('a1');
      expect(reports, hasLength(2), reason: '도착 뒤에는 더 보내지 않는다');
    });

    test('앱을 다시 켜도 서버에 이미 도착이면 이동 중으로 되돌리지 않는다', () async {
      final reports = <String>[];
      final (live, moveTo) = await start(reports, myState: 'ARRIVED');

      moveTo(at(destination.latitude - 0.0075, destination.longitude));
      await live.syncNow('a1');
      expect(reports, isEmpty);
    });
  });

  group('콕 찌르기', () {
    /// 콕 찌르기·알림함만 있는 가짜 서버. [cooldown]이면 콕 찌르기를 429로 거절한다.
    /// [inbox]는 서버 알림함(최신순). 받은 요청은 [calls]에 남는다.
    /// 지도 화면처럼 [start] 바로 다음에 받은 쪽지를 듣기 시작해 [received]에, 답장은 [replies]에 모은다.
    /// 콕 찌르기 요청 본문은 [pokeBodies]에 남는다.
    Future<ApiLiveLocationRepository> start(
      List<String> calls, {
      bool cooldown = false,
      List<Map<String, dynamic>> inbox = const [],
      List<Poke>? received,
      List<PokeReplied>? replies,
      List<Object?>? pokeBodies,
    }) async {
      http.Response ok(Object? data) =>
          http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200, headers: {'content-type': 'application/json'});
      final client = ApiClient(
        client: MockClient((request) async {
          final path = request.url.path;
          calls.add('${request.method} $path');
          if (path.endsWith('/poke')) pokeBodies?.add(jsonDecode(request.body));
          return switch (path) {
            '/api/v1/auth/login' => ok({
                'accessToken': 'token',
                'user': {'id': 'u-me', 'name': '예은'},
              }),
            '/api/v1/notifications' => ok(inbox),
            _ when path.endsWith('/poke') && cooldown =>
              http.Response(jsonEncode({'success': false, 'code': 'POKE_COOLDOWN'}), 429),
            _ => ok({'participants': <Object>[]}),
          };
        }),
      );
      await client.login('a@gamgam.dev', 'password1');
      final live = ApiLiveLocationRepository(meId: 'me-local', client: client, isServerAppointment: (_) => true);
      addTearDown(live.dispose);
      live.start(appointment);
      final sub = live.events('a1').listen((e) {
        if (e case PokeReceived(:final poke)) received?.add(poke);
        if (e case PokeReplied()) replies?.add(e);
      });
      addTearDown(sub.cancel);
      await pumpEventQueue();
      return live;
    }

    const note = PokeNote(card: NoteCard.grid, text: '빨리 와');

    test('보내면 꾸민 쪽지를 담아 콕 찌르기를 요청하고 쿨다운이 시작된다', () async {
      final calls = <String>[];
      final bodies = <Object?>[];
      final live = await start(calls, pokeBodies: bodies);

      await live.poke(
        'a1',
        'u-2',
        note.copyWith(stickers: const [
          PlacedSticker(id: 0, sticker: NoteSticker.musicalNotes, dx: 0.3, dy: 0.6, scale: 1.2, rotation: 0.5),
        ]),
      );

      expect(calls, contains('POST /api/v1/appointments/a1/members/u-2/poke'));
      expect(bodies.single, {
        'card': 'GRID',
        'text': '빨리 와',
        'stickers': [
          {'type': 'MUSICAL_NOTES', 'dx': 0.3, 'dy': 0.6, 'scale': 1.2, 'rotation': 0.5},
        ],
      });
      expect(live.pokeCooldownOf('a1', 'u-2'), greaterThan(const Duration(minutes: 4)));
      expect(live.session('a1')!.pokeCounts['u-2'], 1);
    });

    test('서버가 쿨다운(429)으로 거절하면 보낸 횟수는 세지 않고 쿨다운만 따른다', () async {
      final live = await start([], cooldown: true);

      await live.poke('a1', 'u-2', note);

      expect(live.pokeCooldownOf('a1', 'u-2'), greaterThan(Duration.zero));
      expect(live.session('a1')!.pokeCounts['u-2'], isNull);
    });

    test('받은 쪽지는 서버가 준 카드·문구·스티커로 띄운다', () async {
      final received = <Poke>[];
      await start([], received: received, inbox: [
        {
          'id': 'n1',
          'appointmentId': 'a1',
          'senderId': 'u-2',
          'recipientId': 'u-me',
          'readAt': null,
          'type': 'POKE',
          'card': 'CONFETTI',
          'text': '어디야',
          'stickers': [
            {'type': 'HEART_ON_FIRE', 'dx': 0.2, 'dy': 0.8, 'scale': 0.5, 'rotation': -1},
            {'type': 'NEW_STICKER', 'dx': 0.5, 'dy': 0.5, 'scale': 1, 'rotation': 0},
            {'type': 'TWO_HEARTS', 'dx': 1, 'dy': 0, 'scale': 2, 'rotation': 0},
          ],
        },
      ]);

      final note = received.single.note;
      // 앱이 모르는 카드·스티커(새 버전에서 추가)는 기본 카드로 바꾸고 스티커는 뺀다.
      expect(note.card, NoteCard.airmail);
      expect(note.text, '어디야');
      expect([for (final s in note.stickers) s.sticker], [NoteSticker.heartOnFire, NoteSticker.twoHearts]);
      expect((note.stickers.first.dx, note.stickers.first.dy, note.stickers.first.scale, note.stickers.first.rotation), (0.2, 0.8, 0.5, -1.0));
    });

    test('쪽지 내용 없이 찌른 알림(예전 앱)은 기본 쪽지로 띄운다', () async {
      final received = <Poke>[];
      await start([], received: received, inbox: [
        {'id': 'n1', 'appointmentId': 'a1', 'senderId': 'u-2', 'recipientId': 'u-me', 'readAt': null, 'type': 'POKE', 'card': null},
      ]);

      expect(received.single.note.card, NoteCard.heart);
      expect(received.single.note.text, '어디쯤이야?');
    });

    test('빠른 답장 알림은 쪽지가 아니라 답장으로 띄우고, 친구마다 가장 최근 답장 하나만 띄운다', () async {
      final calls = <String>[];
      final received = <Poke>[];
      final replies = <PokeReplied>[];
      await start(calls, received: received, replies: replies, inbox: [
        {'id': 'r2', 'appointmentId': 'a1', 'senderId': 'u-2', 'readAt': null, 'type': 'REPLY', 'replyToId': 'p2', 'reply': 'LEAVING_NOW'},
        {'id': 'r1', 'appointmentId': 'a1', 'senderId': 'u-2', 'readAt': null, 'type': 'REPLY', 'replyToId': 'p1', 'reply': 'TEN_MINUTES'},
        {'id': 'r0', 'appointmentId': 'a1', 'senderId': 'u-3', 'readAt': null, 'type': 'REPLY', 'replyToId': 'p0', 'reply': 'FIVE_MINUTES'},
      ]);

      expect(received, isEmpty);
      expect([for (final r in replies) (r.from.id, r.reply)], [('u-2', PokeReply.leavingNow), ('u-3', PokeReply.fiveMinutes)]);
      expect(calls, containsAll(['PUT /api/v1/notifications/r2/read', 'PUT /api/v1/notifications/r1/read', 'PUT /api/v1/notifications/r0/read']));
    });

    test('알림함의 안 읽은 콕 찌르기를 한 번만 띄우고 읽음 처리한다', () async {
      final calls = <String>[];
      final received = <Poke>[];
      final live = await start(calls, received: received, inbox: [
        {'id': 'n2', 'appointmentId': 'a1', 'senderId': 'u-3', 'recipientId': 'u-me', 'readAt': null},
        {'id': 'n1', 'appointmentId': 'a1', 'senderId': 'u-2', 'recipientId': 'u-me', 'readAt': null},
        {'id': 'n0', 'appointmentId': 'other', 'senderId': 'u-2', 'recipientId': 'u-me', 'readAt': null},
      ]);

      // 다음 주기에도 같은 알림이 안 읽은 채로 오지만(읽음 처리가 늦어도) 다시 띄우지 않는다.
      await live.syncNow('a1');
      await pumpEventQueue();

      // 쌓여 있으면 가장 최근(n2) 하나만 띄운다. 다른 약속(n0)은 건드리지 않는다.
      expect(received.single.from.id, 'u-3');
      expect(received.single.to.id, 'me-local');
      expect(received.single.note.text, '어디쯤이야?');
      expect(calls, containsAll(['PUT /api/v1/notifications/n2/read', 'PUT /api/v1/notifications/n1/read']));
      expect(calls, isNot(contains('PUT /api/v1/notifications/n0/read')));
    });
  });

  group('위치 공유 끄기 (#43)', () {
    /// 위치 업로드는 [upload]가 끝날 때까지 붙잡아 둔다. [deleteFails]면 해제 요청이 500으로 실패한다.
    /// 위치·도착 현황·지도 요청은 "PUT /location"처럼 경로 끝만 [calls]에 남긴다.
    Future<ApiLiveLocationRepository> start(
      List<String> calls,
      Completer<void> upload, {
      bool deleteFails = false,
      ShareLevel? level = ShareLevel.close,
    }) async {
      http.Response ok(Object? data) =>
          http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200, headers: {'content-type': 'application/json'});
      final client = ApiClient(
        client: MockClient((request) async {
          final path = request.url.path;
          if (path == '/api/v1/auth/login') {
            return ok({
              'accessToken': 'token',
              'user': {'id': 'u-me', 'name': '예은'},
            });
          }
          final short = '${request.method} /${path.split('/').last}';
          calls.add(short);
          if (short == 'PUT /location') {
            await upload.future;
            calls.add('PUT /location 끝');
          }
          if (short == 'DELETE /location' && deleteFails) return http.Response(jsonEncode({'success': false, 'code': 'INTERNAL'}), 500);
          return ok({'participants': <Object>[]});
        }),
      );
      await client.login('a@gamgam.dev', 'password1');
      final live = ApiLiveLocationRepository(
        meId: 'me-local',
        client: client,
        isServerAppointment: (_) => true,
        locate: () async => Position(
          latitude: 37.5,
          longitude: 126.9,
          timestamp: DateTime.now(),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        ),
      );
      addTearDown(live.dispose);
      if (level != null) await live.setShareLevel('a1', level);
      live.start(appointment);
      return live;
    }

    test('끄면 보내는 중인 업로드가 끝난 뒤 해제하고, 그 뒤로는 내 위치를 올리지 않는다', () async {
      final calls = <String>[];
      final upload = Completer<void>();
      final live = await start(calls, upload);
      await pumpEventQueue();
      expect(calls, contains('PUT /location'), reason: '지도를 열자마자 위치 업로드가 시작된다');

      final off = live.setShareLevel('a1', ShareLevel.off);
      await pumpEventQueue();
      expect(calls, isNot(contains('DELETE /location')), reason: '업로드가 끝나기 전에는 해제하지 않는다');

      upload.complete();
      await off;
      expect(calls.indexOf('DELETE /location'), greaterThan(calls.indexOf('PUT /location 끝')));
      expect(live.shareLevelOf('a1'), ShareLevel.off);

      calls.clear();
      await live.syncNow('a1');
      expect(calls, isNot(contains('PUT /location')));
      expect(calls, contains('GET /map'), reason: '공유를 꺼도 친구 위치는 계속 받는다');
    });

    test('해제에 실패하면 이전 범위로 되돌리고 실패를 알린다', () async {
      final upload = Completer<void>()..complete();
      final live = await start([], upload, deleteFails: true);
      await pumpEventQueue();

      await expectLater(live.setShareLevel('a1', ShareLevel.off), throwsA(isA<ApiException>()));
      expect(live.shareLevelOf('a1'), ShareLevel.close);
    });

    test('범위를 고른 적 없이 해제에 실패하면 고르지 않은 상태로 둬서 다음에 다시 묻는다', () async {
      final upload = Completer<void>()..complete();
      final live = await start([], upload, deleteFails: true, level: null);
      await pumpEventQueue();

      await expectLater(live.setShareLevel('a1', ShareLevel.off), throwsA(isA<ApiException>()));
      expect(live.shareLevelOf('a1'), isNull);
    });
  });
}
