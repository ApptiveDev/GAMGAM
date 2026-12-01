import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';

import '../api/api_client.dart';
import '../models/appointment.dart';
import '../models/geo_point.dart';
import '../models/live_location.dart';
import 'mock_live_location_repository.dart';

/// 서버 약속은 위치 API(PUT /location, GET /map)와 도착 현황(GET /attendance)으로 그리고, 나머지는 목업 시뮬레이션을 쓴다.
///
/// 서버가 아직 주지 않는 것: 친구의 공유 범위(BASIC·CLOSE 구분), 콕 찌르기 횟수.
class ApiLiveLocationRepository extends MockLiveLocationRepository {
  ApiLiveLocationRepository({super.meId, required ApiClient client, bool Function(String appointmentId)? isServerAppointment})
      : _client = client,
        _isServerAppointment = isServerAppointment ?? ((_) => false);

  final ApiClient _client;
  final bool Function(String) _isServerAppointment;
  final _timers = <String, Timer>{};

  /// 목업 데모 약속. 서버에는 없지만 내 위치만 기기 GPS로 보여준다.
  static const _gpsDemoId = 'a-donggi';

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
  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  /// 3초마다: 내 위치를 올리고 친구 위치를 받은 뒤, 도착 현황을 받는다.
  /// 내 GPS를 못 받아도 도착 현황(친구 상태·ETA·도착)은 받는다.
  Future<void> _sync(String appointmentId) async {
    final mine = await _currentPosition();
    if (mine != null) await _syncLocation(appointmentId, mine);
    if (!isLiveFromServer(appointmentId)) return;
    try {
      applyAttendance(appointmentId, await _client.get('/api/v1/appointments/$appointmentId/attendance') as Map<String, dynamic>);
    } catch (_) {
      // 공유 시간(약속 30분 전 ~ 30분 후) 밖이거나 서버가 꺼져 있으면 다음 주기에 다시 시도한다.
    }
  }

  Future<void> _syncLocation(String appointmentId, Position mine) async {
    final speedKmh = math.max(0.0, mine.speed * 3.6);
    final transport = Transport.fromSpeedKmh(speedKmh);
    final point = GeoPoint(mine.latitude, mine.longitude);
    final destination = session(appointmentId)?.destination;
    if (destination != null) setMeasuredLocation(appointmentId, meId, point, transport, _etaMinutes(point, destination, mine.speed));
    if (!isLiveFromServer(appointmentId)) return;

    try {
      final level = shareLevelOf(appointmentId) ?? ShareLevel.recommended;
      // 예전 /rooms/{id}/... 경로는 호환용으로만 남아 있다.
      await _client.put('/api/v1/appointments/$appointmentId/location', {
        'latitude': mine.latitude,
        'longitude': mine.longitude,
        'sharingEnabled': level != ShareLevel.off,
        'shareLevel': level.name.toUpperCase(),
        'speedKmh': math.min(speedKmh, 500),
        'transport': transport.name.toUpperCase(),
      });
      final data =
          await _client.get('/api/v1/appointments/$appointmentId/map?latitude=${mine.latitude}&longitude=${mine.longitude}') as Map<String, dynamic>;
      applyServerPositions(appointmentId, mapPositions(data));
    } catch (_) {
      // 공유 시간 밖이거나 서버가 꺼져 있으면 다음 주기에 다시 시도한다.
    }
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

  /// 지도 응답에서 친구 위치만 꺼낸다. 내 위치는 기기 GPS로 넣으므로 뺀다.
  /// 좌표를 숨긴 사람(BASIC·OFF)은 null로 둔다.
  static Map<String, GeoPoint?> mapPositions(Map<String, dynamic> data) => {
        for (final item in (data['participants'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>())
          if (item['self'] != true)
            item['id'] as String: switch ((item['latitude'] as num?, item['longitude'] as num?)) {
              (final lat?, final lng?) => GeoPoint(lat.toDouble(), lng.toDouble()),
              _ => null,
            },
      };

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
    const earthRadius = 6371000.0;
    final lat1 = from.latitude * math.pi / 180;
    final lat2 = to.latitude * math.pi / 180;
    final dLat = (to.latitude - from.latitude) * math.pi / 180;
    final dLon = (to.longitude - from.longitude) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) + math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
    final distance = earthRadius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    final speed = speedMetersPerSecond < 0.8 ? 1.4 : speedMetersPerSecond;
    return (distance / speed / 60).ceil();
  }
}
