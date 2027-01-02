import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../api/api_client.dart';
import '../models/appointment.dart';
import '../models/geo_point.dart';
import '../models/live_location.dart';
import '../models/poke_note.dart';
import 'mock_live_location_repository.dart';

/// 서버 약속은 위치 API(PUT /location, GET /map)와 도착 현황(GET /attendance)으로 그리고, 나머지는 목업 시뮬레이션을 쓴다.
///
/// 서버가 아직 주지 않는 것: 친구의 공유 범위(BASIC·CLOSE 구분), 콕 찌르기 횟수.
class ApiLiveLocationRepository extends MockLiveLocationRepository {
  ApiLiveLocationRepository({
    super.meId,
    required ApiClient client,
    bool Function(String appointmentId)? isServerAppointment,
    @visibleForTesting Future<Position?> Function()? locate,
  })  : _client = client,
        _isServerAppointment = isServerAppointment ?? ((_) => false),
        _locate = locate;

  final ApiClient _client;
  final bool Function(String) _isServerAppointment;

  /// 테스트에서 기기 GPS 대신 쓸 위치. 비우면 [_currentPosition].
  final Future<Position?> Function()? _locate;
  final _timers = <String, Timer>{};

  /// 약속별로 지도를 처음 열었을 때의 내 위치. 여기서 [_departMeters] 넘게 움직이면 출발로 본다.
  final _origins = <String, GeoPoint>{};

  /// 약속별로 마지막에 신고한 내 상태(EN_ROUTE·ARRIVED)와 신고한 시각.
  final _reported = <String, (String, DateTime)>{};

  /// 목업 데모 약속. 서버에는 없지만 내 위치만 기기 GPS로 보여준다.
  static const _gpsDemoId = 'a-donggi';

  /// GPS 오차를 감안한 출발·도착 판정 거리.
  static const _departMeters = 100.0;
  static const _arriveMeters = 50.0;

  /// 서버는 5분 넘게 갱신이 없는 ETA를 지우므로, 이동 중이면 이 간격으로 다시 신고한다.
  static const _etaRefresh = Duration(seconds: 30);

  /// 쪽지 내용 없이 온 콕 찌르기(예전 앱)는 이 기본 쪽지로 보여준다. 목업에서 친구가 나를 찌를 때와 같은 쪽지.
  static const _defaultNote = PokeNote(card: NoteCard.heart, text: '어디쯤이야?');

  /// 이미 띄운 콕 찌르기·답장 알림. 읽음 처리가 실패해도 다시 띄우지 않는다.
  final _seenPokes = <String>{};

  /// 약속별로 마지막에 보낸 위치 업로드. 공유를 끌 때 이게 끝나기를 기다린다.
  final _uploads = <String, Future<dynamic>>{};

  /// 약속별 친구 핀의 서버 갱신 시각. [_pinTtl]이 지나면 핀을 지운다.
  final _pinTimes = <String, Map<String, DateTime>>{};

  /// 서버도 60초 넘게 갱신 없는 위치는 숨긴다.
  static const _pinTtl = Duration(seconds: 60);

  @override
  bool usesDeviceLocationFor(String appointmentId) => appointmentId == _gpsDemoId || isLiveFromServer(appointmentId);

  @override
  bool isLiveFromServer(String appointmentId) => _isServerAppointment(appointmentId);

  @override
  void start(Appointment appointment) {
    super.start(appointment);
    if (usesDeviceLocationFor(appointment.id)) {
      _sync(appointment.id);
      _timers.putIfAbsent(appointment.id, () => Timer.periodic(const Duration(seconds: 3), (_) => _sync(appointment.id)));
    }
  }

  @override
  void stop(String appointmentId) {
    _timers.remove(appointmentId)?.cancel();
    super.stop(appointmentId);
  }

  @override
  void reset() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _origins.clear();
    _reported.clear();
    _seenPokes.clear();
    _uploads.clear();
    _pinTimes.clear();
    super.reset();
  }

  @override
  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  /// 위치 공유를 끈다(`DELETE /location`). GPS 없이도 보낸다.
  /// 새 업로드는 바로 멈추고, 이미 보내는 중인 업로드가 끝난 뒤 해제해서 늦게 도착한 업로드가 공유를 다시 켜지 않게 한다.
  /// 해제에 실패하면 이전 범위로 되돌리고 예외를 그대로 던진다(화면이 재시도를 안내한다).
  @override
  Future<void> setShareLevel(String appointmentId, ShareLevel level) async {
    if (level != ShareLevel.off || !isLiveFromServer(appointmentId)) return super.setShareLevel(appointmentId, level);
    final before = shareLevelOf(appointmentId);
    await super.setShareLevel(appointmentId, level);
    try {
      await _uploads[appointmentId]?.then((_) {}, onError: (_) {});
      await _client.delete('/api/v1/appointments/$appointmentId/location');
    } catch (_) {
      // 원래 고르지 않았던(나중에 정하기) 사람은 고르지 않은 상태로 되돌려, 다음에 다시 묻게 한다.
      if (before == null) {
        forgetShareLevel(appointmentId);
      } else {
        await super.setShareLevel(appointmentId, before);
      }
      rethrow;
    }
  }

  /// 다음 주기를 기다리지 않고 한 번 동기화한다. 테스트용.
  @visibleForTesting
  Future<void> syncNow(String appointmentId) => _sync(appointmentId);

  /// 3초마다: 내 위치를 올리고 친구 위치를 받은 뒤, 도착 현황을 받는다.
  /// 내 GPS를 못 받아도 도착 현황(친구 상태·ETA·도착)은 받는다.
  Future<void> _sync(String appointmentId) async {
    final mine = await (_locate ?? _currentPosition)();
    if (mine != null) await _syncLocation(appointmentId, mine);
    if (!isLiveFromServer(appointmentId)) return;
    try {
      applyAttendance(appointmentId, await _client.get('/api/v1/appointments/$appointmentId/attendance') as Map<String, dynamic>);
    } catch (_) {
      // 공유 시간(약속 30분 전 ~ 30분 후) 밖이거나 서버가 꺼져 있으면 다음 주기에 다시 시도한다.
    }
    await _syncPokes(appointmentId);
    _expirePins(appointmentId);
  }

  /// 콕 찌르기 보내기(`POST /members/{id}/poke`). 꾸민 쪽지(카드·문구·스티커)를 같이 보낸다.
  /// 5분 쿨다운에 걸리면(429, 다른 기기에서 이미 찌름) 서버 쿨다운을 따른다.
  @override
  Future<void> poke(String appointmentId, String targetId, PokeNote note) async {
    if (!isLiveFromServer(appointmentId)) return super.poke(appointmentId, targetId, note);
    try {
      await _client.post('/api/v1/appointments/$appointmentId/members/$targetId/poke', noteToJson(note));
    } on ApiException catch (e) {
      if (e.statusCode == 429) {
        setPokeCooldown(appointmentId, targetId, DateTime.now().add(pokeCooldown));
        notifyListeners();
      }
      return;
    } catch (_) {
      return;
    }
    // 쿨다운·오늘 콕 찌르기 횟수는 목업과 같이 센다. 서버 약속이라 가짜 답장은 보내지 않는다.
    await super.poke(appointmentId, targetId, note);
  }

  /// 알림함(`GET /notifications`)에서 이 약속의 안 읽은 알림을 띄우고 읽음 처리한다.
  /// - 콕 찌르기(POKE): 받은 쪽지로 띄운다. 지도를 늦게 열어 여러 개 쌓여 있으면 가장 최근 것 하나만.
  /// - 빠른 답장(REPLY): 내가 찌른 친구의 답장을 토스트로 띄운다. 친구마다 가장 최근 것 하나만.
  Future<void> _syncPokes(String appointmentId) async {
    try {
      final unread = [
        for (final n in (await _client.get('/api/v1/notifications') as List<dynamic>).cast<Map<String, dynamic>>())
          if (n['appointmentId'] == appointmentId && n['readAt'] == null && !_seenPokes.contains(n['id'])) n,
      ];
      if (unread.isEmpty) return;
      // 서버는 최신순으로 준다.
      final repliers = <String>{};
      for (final n in unread) {
        final from = _localId(n['senderId'] as String);
        final reply = _enumOf(PokeReply.values, n['reply']);
        if (n['type'] == 'REPLY' && reply != null && repliers.add(from)) receiveReply(appointmentId, from, reply);
      }
      final pokes = unread.where((n) => n['type'] != 'REPLY');
      if (pokes.isNotEmpty) receivePoke(appointmentId, _localId(pokes.first['senderId'] as String), noteFromJson(pokes.first));
      for (final n in unread) {
        final id = n['id'] as String;
        _seenPokes.add(id);
        unawaited(_client.put('/api/v1/notifications/$id/read').then((_) {}, onError: (_) {}));
      }
    } catch (_) {
      // 서버가 꺼져 있으면 다음 주기에 다시 확인한다.
    }
  }

  Future<void> _syncLocation(String appointmentId, Position mine) async {
    final speedKmh = math.max(0.0, mine.speed * 3.6);
    final transport = Transport.fromSpeedKmh(speedKmh);
    final point = GeoPoint(mine.latitude, mine.longitude);
    final destination = session(appointmentId)?.destination;
    final eta = destination == null ? null : _etaMinutes(point, destination, mine.speed);
    if (!isLiveFromServer(appointmentId)) {
      if (eta != null) setMeasuredLocation(appointmentId, meId, point, transport, eta);
      return;
    }

    final origin = _origins.putIfAbsent(appointmentId, () => point);
    final arrived = destination != null && _distanceMeters(point, destination) <= _arriveMeters;
    final departed = arrived || _reported.containsKey(appointmentId) || _distanceMeters(origin, point) >= _departMeters;
    if (eta != null) setMeasuredLocation(appointmentId, meId, point, transport, eta, departed: departed);
    await _reportMyState(appointmentId, arrived: arrived, departed: departed, transport: transport, etaMinutes: eta);

    try {
      final level = shareLevelOf(appointmentId) ?? ShareLevel.recommended;
      // 공유를 껐으면 내 위치는 올리지 않고(해제는 setShareLevel이 DELETE로 했다) 친구 위치만 받는다.
      if (level != ShareLevel.off) {
        // 예전 /rooms/{id}/... 경로는 호환용으로만 남아 있다.
        final upload = _client.put('/api/v1/appointments/$appointmentId/location', {
          'latitude': mine.latitude,
          'longitude': mine.longitude,
          'sharingEnabled': true,
          'shareLevel': level.name.toUpperCase(),
          'speedKmh': math.min(speedKmh, 500),
          'transport': transport.name.toUpperCase(),
        });
        _uploads[appointmentId] = upload;
        await upload;
      }
      final data =
          await _client.get('/api/v1/appointments/$appointmentId/map?latitude=${mine.latitude}&longitude=${mine.longitude}') as Map<String, dynamic>;
      _applyPins(appointmentId, data['participants'], updatedKey: 'updatedAt');
    } catch (_) {
      // 공유 시간 밖이거나 서버가 꺼져 있으면 다음 주기에 다시 시도한다.
    }
  }

  /// 서버는 본인 신고(`PUT /attendance/me`)로만 상태를 바꾼다. 지도를 연 동안 기기 GPS로 대신 신고한다.
  /// - 처음 위치에서 [_departMeters] 넘게 움직이면 EN_ROUTE(+이동수단·ETA). ETA가 지워지지 않게 [_etaRefresh]마다 다시 보낸다.
  /// - 목적지 [_arriveMeters] 안이면 ARRIVED. 도착 뒤 다른 상태를 보내면 서버가 도착 시각을 지우므로 더 보내지 않는다.
  /// 서버는 상태 메시지까지 통째로 덮어쓰므로, 도착 현황에서 받아 둔 내 메시지를 같이 보낸다.
  Future<void> _reportMyState(
    String appointmentId, {
    required bool arrived,
    required bool departed,
    required Transport transport,
    int? etaMinutes,
  }) async {
    final last = _reported[appointmentId];
    if (last?.$1 == 'ARRIVED' || !departed) return;
    final state = arrived ? 'ARRIVED' : 'EN_ROUTE';
    if (last != null && last.$1 == state && DateTime.now().difference(last.$2) < _etaRefresh) return;
    try {
      await _client.put('/api/v1/appointments/$appointmentId/attendance/me', {
        'state': state,
        if (state == 'EN_ROUTE') 'transport': _serverTransport(transport),
        if (state == 'EN_ROUTE' && etaMinutes != null) 'etaMinutes': math.min(etaMinutes, 1440),
        'statusMessage': session(appointmentId)?.byId(meId)?.statusMessage,
      });
      _reported[appointmentId] = (state, DateTime.now());
    } catch (_) {
      // 공유 시간 밖이면 다음 주기에 다시 시도한다.
    }
  }

  /// 앱 이동수단 → 서버(WALK·BICYCLE·CAR·TRANSIT·OTHER).
  static String _serverTransport(Transport transport) => switch (transport) {
        Transport.walk => 'WALK',
        Transport.bus || Transport.subway => 'TRANSIT',
        Transport.car => 'CAR',
      };

  /// 앱 쪽지 → 서버 요청 본문. 스티커는 붙인 순서(아래→위)대로 보낸다.
  @visibleForTesting
  static Map<String, dynamic> noteToJson(PokeNote note) => {
        'card': _serverName(note.card),
        'text': note.text,
        'stickers': [
          for (final s in note.stickers)
            {'type': _serverName(s.sticker), 'dx': s.dx, 'dy': s.dy, 'scale': s.scale, 'rotation': s.rotation},
        ],
      };

  /// 서버 알림 → 앱 쪽지. 카드가 없으면 쪽지 없이 찌른 것이라 [_defaultNote]를 쓴다.
  /// 앱이 모르는 카드·스티커(새 버전에서 추가된 것)는 기본 카드로 바꾸거나 뺀다.
  @visibleForTesting
  static PokeNote noteFromJson(Map<String, dynamic> json) {
    if (json['card'] == null) return _defaultNote;
    final stickers = (json['stickers'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    return PokeNote(
      card: _enumOf(NoteCard.values, json['card']) ?? NoteCard.airmail,
      text: json['text'] as String?,
      stickers: [
        for (final (i, s) in stickers.indexed)
          if (_enumOf(NoteSticker.values, s['type']) case final sticker?)
            PlacedSticker(
              id: i,
              sticker: sticker,
              dx: (s['dx'] as num).toDouble(),
              dy: (s['dy'] as num).toDouble(),
              scale: (s['scale'] as num).toDouble(),
              rotation: (s['rotation'] as num).toDouble(),
            ),
      ],
    );
  }

  /// 앱 enum 이름(musicalNotes) → 서버 enum 이름(MUSICAL_NOTES).
  static String _serverName(Enum value) => value.name.replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]}').toUpperCase();

  static T? _enumOf<T extends Enum>(List<T> values, Object? serverName) {
    for (final value in values) {
      if (_serverName(value) == serverName) return value;
    }
    return null;
  }

  /// 도착 현황(`GET /attendance`)을 반영한다: 상태·ETA·도착 시각·이동수단·상태 메시지·지각 여부·콕 찌르기 쿨다운.
  /// 위치는 지도 응답([applyServerPositions])이 맡는다. 내 ETA·출발 여부는 기기 GPS로 계산한 값을 지킨다.
  void applyAttendance(String appointmentId, Map<String, dynamic> data) {
    final items = {
      for (final item in (data['participants'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>()) _localId(item['id'] as String): item,
    };
    updateParticipants(appointmentId, (p) {
      final item = items[p.id];
      if (item == null) return p;
      final mine = p.id == meId;
      final state = item['state'] as String?;
      final arrivedAt = _time(item['arrivedAt']);
      return LiveParticipant(
        participant: p.participant,
        // 서버는 공유 여부만 알려준다. 친구가 공유를 끄면 "공유 꺼짐", 다시 켜면 기본으로 돌린다. 내 범위는 내가 고른 값.
        shareLevel: mine
            ? p.shareLevel
            : item['sharingEnabled'] == false
                ? ShareLevel.off
                : (p.shareLevel == ShareLevel.off ? ShareLevel.basic : p.shareLevel),
        transport: _transport(item['transport'] as String?) ?? p.transport,
        departed: (mine && p.departed) || state == 'EN_ROUTE' || state == 'ARRIVED',
        position: p.position,
        etaMinutes: mine ? p.etaMinutes : item['etaMinutes'] as int?,
        arrivedAt: state == 'ARRIVED' ? (arrivedAt ?? DateTime.now()) : null,
        statusMessage: item['statusMessage'] as String?,
        late: item['late'] as bool?,
      );
    });
    for (final MapEntry(key: id, value: item) in items.entries) {
      if (id != meId) setPokeCooldown(appointmentId, id, _time(item['nextPokeAt']));
    }
    // 앱을 다시 켜면 신고 기록이 없다. 서버에 이미 출발·도착으로 있으면 그대로 이어서, 도착을 이동 중으로 되돌리지 않게 한다.
    final myState = items[meId]?['state'];
    if (!_reported.containsKey(appointmentId) && (myState == 'EN_ROUTE' || myState == 'ARRIVED')) {
      _reported[appointmentId] = (myState as String, DateTime(0));
    }
    _applyPins(appointmentId, data['participants'], updatedKey: 'locationUpdatedAt');
  }

  /// 서버 사용자 id 중 로그인한 나는 앱의 [meId]로 바꾼다. 화면은 [meId]로 나를 찾는다.
  String _localId(String serverUserId) => serverUserId == _client.user?.id ? meId : serverUserId;

  DateTime? _time(Object? json) => json == null ? null : DateTime.parse(json as String).toLocal();

  /// 서버 이동수단(WALK·BICYCLE·CAR·TRANSIT·OTHER) → 앱. 앱에 자전거·기타가 없어 걷기로 둔다.
  static Transport? _transport(String? value) => switch (value) {
        'WALK' || 'BICYCLE' || 'OTHER' => Transport.walk,
        'TRANSIT' => Transport.bus,
        'CAR' => Transport.car,
        _ => null,
      };

  /// 서버가 준 친구 좌표로 핀을 갱신한다. 지도 응답과 도착 현황이 같은 규칙으로 좌표를 공개해서 둘 다 쓴다.
  /// 도착 현황은 내 GPS가 없어도 받으므로, 내 GPS가 끊겨도 친구 핀이 멈춘 채 남지 않는다.
  /// 내 핀은 기기 GPS로 넣으므로 뺀다. 좌표를 숨긴 사람(BASIC·OFF·60초 넘게 갱신 없음)은 지운다.
  void _applyPins(String appointmentId, Object? participants, {required String updatedKey}) {
    final times = _pinTimes.putIfAbsent(appointmentId, () => {});
    final positions = <String, GeoPoint?>{};
    for (final item in (participants as List<dynamic>? ?? []).cast<Map<String, dynamic>>()) {
      final id = _localId(item['id'] as String);
      if (id == meId || item['self'] == true) continue;
      final point = switch ((item['latitude'] as num?, item['longitude'] as num?)) {
        (final lat?, final lng?) => GeoPoint(lat.toDouble(), lng.toDouble()),
        _ => null,
      };
      positions[id] = point;
      if (point == null) {
        times.remove(id);
      } else {
        times[id] = _time(item[updatedKey]) ?? DateTime.now();
      }
    }
    applyServerPositions(appointmentId, positions);
  }

  /// 마지막 갱신에서 [_pinTtl]이 지난 친구 핀을 지운다. 서버 응답을 못 받아도(서버 꺼짐) 오래된 핀이 남지 않게 한다.
  void _expirePins(String appointmentId) {
    final times = _pinTimes[appointmentId];
    if (times == null) return;
    final now = DateTime.now();
    final stale = {
      for (final MapEntry(key: id, value: updatedAt) in times.entries)
        if (now.difference(updatedAt) > _pinTtl) id,
    };
    if (stale.isEmpty) return;
    times.removeWhere((id, _) => stale.contains(id));
    updateParticipants(appointmentId, (p) => stale.contains(p.id) ? p.withPosition(null) : p);
  }

  /// 기기 GPS. 권한이 없거나 GPS를 못 쓰는 환경(데스크톱·테스트)이면 null. 그래도 도착 현황은 받는다.
  Future<Position?> _currentPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
      return await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
    } catch (_) {
      return null;
    }
  }

  int _etaMinutes(GeoPoint from, GeoPoint to, double speedMetersPerSecond) {
    final speed = speedMetersPerSecond < 0.8 ? 1.4 : speedMetersPerSecond;
    return (_distanceMeters(from, to) / speed / 60).ceil();
  }

  /// 두 지점 사이 직선거리(m).
  static double _distanceMeters(GeoPoint from, GeoPoint to) {
    const earthRadius = 6371000.0;
    final lat1 = from.latitude * math.pi / 180;
    final lat2 = to.latitude * math.pi / 180;
    final dLat = (to.latitude - from.latitude) * math.pi / 180;
    final dLon = (to.longitude - from.longitude) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) + math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
    return earthRadius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }
}
