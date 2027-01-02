import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../mock/mock_data.dart';
import '../models/appointment.dart';
import '../models/geo_point.dart';
import '../models/live_location.dart';
import '../models/participant.dart';
import '../models/poke_note.dart';
import 'live_location_repository.dart';

/// 와이어프레임 07~09 장면을 재현하는 시뮬레이션. 메모리에만 저장한다.
///
/// 시간은 빠르게 흘러간다: [tick]마다 [_minutesPerTick]분. (기본 0.5초 = 30초 → 1초 = 1분)
/// 약속 42분 전에서 시작해 약 1분이면 모두 도착한다. 콕 찌르기 쿨다운만은 실제 시간으로 센다.
class MockLiveLocationRepository extends LiveLocationRepository {
  MockLiveLocationRepository({String? meId, this.tick = const Duration(seconds: 2)}) : _meId = meId ?? MockData.me.id;

  final String _meId;
  final Duration tick;

  String get meId => _meId;

  static const _minutesPerTick = 0.5;
  static const _startBefore = Duration(minutes: 42);
  static const _replyDelay = Duration(seconds: 2);

  final _levels = <String, ShareLevel>{};
  final _sims = <String, _Sim>{};
  final _cooldowns = <String, DateTime>{};
  final _events = <String, StreamController<LiveEvent>>{};

  /// API 구현체는 현재 사용자의 좌표를 기기 GPS로 대체할 수 있다.
  bool usesDeviceLocationFor(String appointmentId) => false;

  /// 서버가 위치를 내려주는 약속. 친구 움직임·도착·콕 찌르기 연출을 꺼서 서버 값만 보여준다.
  bool isLiveFromServer(String appointmentId) => false;

  @override
  ShareLevel? shareLevelOf(String appointmentId) => _levels[appointmentId];

  @override
  Future<void> setShareLevel(String appointmentId, ShareLevel level) async {
    _levels[appointmentId] = level;
    final sim = _sims[appointmentId];
    if (sim != null) sim.session = _replace(sim.session, _meId, (p) => p.copyWith(shareLevel: level));
    notifyListeners();
  }

  /// 고른 공유 범위를 지워 "아직 안 정함"으로 되돌린다. 공유 끄기가 실패했을 때 쓴다.
  @protected
  void forgetShareLevel(String appointmentId) {
    _levels.remove(appointmentId);
    final sim = _sims[appointmentId];
    if (sim != null) sim.session = _replace(sim.session, _meId, (p) => p.copyWith(shareLevel: ShareLevel.recommended));
    notifyListeners();
  }

  @override
  LiveSession? session(String appointmentId) => _sims[appointmentId]?.session;

  @override
  void start(Appointment appointment) {
    final sim = _sims.putIfAbsent(appointment.id, () => _createSim(appointment));
    if (sim.finished || sim.timer != null) return;
    sim.timer = Timer.periodic(tick, (_) => _advance(sim));
  }

  @override
  void stop(String appointmentId) {
    final sim = _sims[appointmentId];
    sim?.timer?.cancel();
    sim?.timer = null;
  }

  @override
  void reset() {
    for (final sim in _sims.values) {
      sim.timer?.cancel();
    }
    _sims.clear();
    _levels.clear();
    _cooldowns.clear();
    notifyListeners();
  }

  /// 서버 지도 응답의 친구 위치를 반영한다.
  /// 응답에 없거나 좌표가 null인 친구(BASIC·OFF·60초 넘게 갱신 없음)는 마지막 위치가 남지 않게 지도에서 지운다.
  /// 내 위치는 기기 GPS로 따로 넣으므로 건드리지 않는다.
  void applyServerPositions(String appointmentId, Map<String, GeoPoint?> positions) {
    final sim = _sims[appointmentId];
    if (sim == null) return;
    sim.session = sim.session.copyWith(participants: [
      for (final participant in sim.session.participants)
        if (participant.id == _meId)
          participant
        // 출발 여부는 도착 현황이 정한다. 좌표가 보이면 공개 범위만 열어 둔다.
        else if (positions[participant.id] case final position?)
          participant.withPosition(position).copyWith(shareLevel: ShareLevel.close)
        else
          participant.withPosition(null),
    ]);
    notifyListeners();
  }

  /// 서버 도착 현황으로 참여자를 바꾼다. 서버 값을 앱 값으로 옮기는 일은 [ApiLiveLocationRepository]가 한다.
  @protected
  void updateParticipants(String appointmentId, LiveParticipant Function(LiveParticipant) change) {
    final sim = _sims[appointmentId];
    if (sim == null) return;
    sim.session = sim.session.copyWith(participants: [for (final p in sim.session.participants) change(p)]);
    notifyListeners();
  }

  /// 친구가 나를 콕 찔렀다(서버 알림). 오늘 콕 찌르기 횟수를 세고 받은 쪽지를 띄운다.
  @protected
  void receivePoke(String appointmentId, String fromId, PokeNote note) {
    final sim = _sims[appointmentId];
    final from = sim?.session.byId(fromId);
    final me = sim?.session.byId(_meId);
    if (sim == null || from == null || me == null) return;
    _countPoke(sim, _meId);
    notifyListeners();
    _controller(appointmentId).add(PokeReceived(Poke(from: from.participant, to: me.participant, note: note)));
  }

  /// 내가 찌른 친구가 빠른 답장을 보냈다(서버 알림).
  @protected
  void receiveReply(String appointmentId, String fromId, PokeReply reply) {
    final from = _sims[appointmentId]?.session.byId(fromId);
    if (from == null) return;
    _controller(appointmentId).add(PokeReplied(from.participant, reply));
  }

  /// 서버가 알려준 콕 찌르기 쿨다운 끝나는 시각. null이면 지금 바로 찌를 수 있다.
  @protected
  void setPokeCooldown(String appointmentId, String targetId, DateTime? until) {
    if (until == null) {
      _cooldowns.remove('$appointmentId/$targetId');
    } else {
      _cooldowns['$appointmentId/$targetId'] = until;
    }
  }

  void setTransport(String appointmentId, String participantId, Transport transport) {
    final sim = _sims[appointmentId];
    if (sim == null) return;
    sim.session = sim.session.copyWith(participants: [for (final participant in sim.session.participants) participant.id == participantId ? participant.copyWith(transport: transport) : participant]);
    notifyListeners();
  }

  /// 기기 GPS로 잰 위치. [departed]를 주지 않으면 위치가 잡힌 것만으로 출발한 것으로 본다(목업 GPS 데모).
  void setMeasuredLocation(String appointmentId, String participantId, GeoPoint position, Transport transport, int etaMinutes, {bool departed = true}) {
    final sim = _sims[appointmentId];
    if (sim == null) return;
    sim.session = sim.session.copyWith(participants: [for (final participant in sim.session.participants) participant.id == participantId ? participant.copyWith(position: position, transport: transport, departed: departed, etaMinutes: etaMinutes) : participant]);
    notifyListeners();
  }

  @override
  Stream<LiveEvent> events(String appointmentId) => _controller(appointmentId).stream;

  @override
  Duration pokeCooldownOf(String appointmentId, String targetId) {
    final until = _cooldowns['$appointmentId/$targetId'];
    if (until == null) return Duration.zero;
    final left = until.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  @override
  Future<void> poke(String appointmentId, String targetId, PokeNote note) async {
    final sim = _sims[appointmentId];
    // 도착한 사람과 쿨다운 중인 사람에게는 보내지 않는다.
    if (sim == null || (sim.session.byId(targetId)?.arrived ?? true) || pokeCooldownOf(appointmentId, targetId) > Duration.zero) return;
    _cooldowns['$appointmentId/$targetId'] = DateTime.now().add(pokeCooldown);
    _countPoke(sim, targetId);
    notifyListeners();
    // 서버 약속은 친구가 보낸 진짜 답장을 알림함에서 받는다.
    if (isLiveFromServer(appointmentId)) return;

    // 목업 연출: 상대가 알림에서 바로 답장한다.
    await Future.delayed(_replyDelay);
    final target = sim.session.byId(targetId);
    if (target == null || target.arrived) return;
    final PokeReply reply;
    if (!target.departed) {
      reply = PokeReply.leavingNow;
      sim.runners[targetId]!.departAfter = sim.elapsed;
    } else {
      reply = (target.etaMinutes ?? 99) <= 5 ? PokeReply.fiveMinutes : PokeReply.tenMinutes;
    }
    _controller(appointmentId).add(PokeReplied(target.participant, reply));
  }

  @override
  void dispose() {
    for (final sim in _sims.values) {
      sim.timer?.cancel();
    }
    for (final c in _events.values) {
      c.close();
    }
    super.dispose();
  }

  StreamController<LiveEvent> _controller(String appointmentId) => _events.putIfAbsent(appointmentId, () => StreamController<LiveEvent>.broadcast());

  _Sim _createSim(Appointment a) {
    if (isLiveFromServer(a.id)) return _serverSim(a);
    final destination = a.place?.location ?? GeoPoint.hongikUniv;
    final appointmentTime = a.time ?? DateTime.now().add(_startBefore);
    final start = appointmentTime.subtract(_startBefore);

    final others = a.participants.where((p) => p.id != _meId).toList();
    final roles = <String, _Role>{
      for (final p in a.participants) p.id: p.id == _meId ? _Role.me : _Role.friends[min(others.indexOf(p), _Role.friends.length - 1)],
    };

    final runners = <String, _Runner>{};
    final participants = <LiveParticipant>[];
    for (final p in a.participants) {
      final role = roles[p.id]!;
      final runner = _Runner(role, destination);
      runners[p.id] = runner;
      participants.add(LiveParticipant(
        participant: p,
        shareLevel: p.id == _meId ? (_levels[a.id] ?? ShareLevel.recommended) : role.shareLevel,
        transport: role.transport,
        departed: role.departAfter == null,
        position: runner.home,
        etaMinutes: role.travelMinutes,
        arrivedAt: role.arrivedBefore == null ? null : start.subtract(Duration(minutes: role.arrivedBefore!)),
        statusMessage: MockData.statusMessages[p.id],
      ));
      if (role.initialCooldown != null) _cooldowns['${a.id}/${p.id}'] = DateTime.now().add(role.initialCooldown!);
    }

    // 약속 당일 이미 오간 콕 찌르기 (09 "오늘 콕 찌르기 N번"용).
    final pokeCounts = <String, int>{if (others.isNotEmpty) others.first.id: 3, _meId: 1};

    return _Sim(
      incomingFrom: others.isEmpty ? null : others.first,
      runners: runners,
      session: LiveSession(
        appointmentId: a.id,
        destination: destination,
        appointmentTime: appointmentTime,
        now: start,
        participants: participants,
        pokeCounts: pokeCounts,
      ),
    );
  }

  /// 서버 약속: 실제 시계로 흐르고, 위치는 [applyServerPositions]로만 바뀐다.
  /// ETA·도착 시각·이동수단은 서버 응답에 없어서 비워 둔다. (내 것만 기기 GPS로 계산)
  _Sim _serverSim(Appointment a) {
    final destination = a.place?.location ?? GeoPoint.hongikUniv;
    return _Sim(
      incomingFrom: null,
      runners: {for (final p in a.participants) p.id: _Runner(_Role.me, destination)},
      session: LiveSession(
        appointmentId: a.id,
        destination: destination,
        appointmentTime: a.time ?? DateTime.now(),
        now: DateTime.now(),
        participants: [
          for (final p in a.participants)
            LiveParticipant(
              participant: p,
              shareLevel: p.id == _meId ? (_levels[a.id] ?? ShareLevel.recommended) : ShareLevel.basic,
              transport: Transport.walk,
            ),
        ],
      ),
    );
  }

  void _advance(_Sim sim) {
    if (isLiveFromServer(sim.session.appointmentId)) {
      sim.session = sim.session.copyWith(now: DateTime.now());
      notifyListeners();
      return;
    }
    sim.elapsed += _minutesPerTick;
    final now = sim.session.appointmentTime.subtract(_startBefore).add(Duration(seconds: (sim.elapsed * 60).round()));
    final events = <LiveEvent>[];

    final participants = [
      for (final p in sim.session.participants)
        if (p.arrived || (usesDeviceLocationFor(sim.session.appointmentId) && p.id == _meId)) p else _move(p, sim.runners[p.id]!, sim.elapsed, now, sim.session.destination, events),
    ];
    sim.session = sim.session.copyWith(now: now, participants: participants);

    // 목업 연출: 지도를 연 지 조금 지나면 친구가 나를 콕 찌른다.
    final from = sim.incomingFrom;
    final me = sim.session.byId(_meId);
    if (!sim.pokedMe && from != null && me != null && !me.arrived && sim.elapsed >= 2) {
      sim.pokedMe = true;
      _countPoke(sim, _meId);
      events.add(PokeReceived(Poke(from: from, to: me.participant, note: const PokeNote(card: NoteCard.heart, text: '어디쯤이야?'))));
    }

    if (sim.session.allArrived) {
      sim.finished = true;
      stop(sim.session.appointmentId);
      events.add(const AllArrived());
    }
    notifyListeners();
    final controller = _controller(sim.session.appointmentId);
    events.forEach(controller.add);
  }

  LiveParticipant _move(LiveParticipant p, _Runner r, double elapsed, DateTime now, GeoPoint destination, List<LiveEvent> events) {
    if (!p.departed) {
      if (r.departAfter == null || elapsed < r.departAfter!) return p;
      // 친구가 집을 나서면 방에 출발 알림. 위치 공유를 끈 사람은 알리지 않는다.
      if (p.id != _meId && p.shareLevel != ShareLevel.off) events.add(FriendDeparted(p.participant));
      return p.copyWith(departed: true);
    }
    r.remaining -= _minutesPerTick;
    if (r.remaining <= 0) return p.copyWith(arrivedAt: now, position: destination, etaMinutes: 0);
    return p.copyWith(
      position: r.home.lerp(destination, 1 - r.remaining / r.role.travelMinutes),
      etaMinutes: r.remaining.ceil(),
    );
  }

  void _countPoke(_Sim sim, String targetId) {
    final counts = Map.of(sim.session.pokeCounts);
    counts[targetId] = (counts[targetId] ?? 0) + 1;
    sim.session = sim.session.copyWith(pokeCounts: counts);
  }

  static LiveSession _replace(LiveSession s, String id, LiveParticipant Function(LiveParticipant) change) =>
      s.copyWith(participants: [for (final p in s.participants) p.id == id ? change(p) : p]);
}

class _Sim {
  _Sim({required this.session, required this.runners, required this.incomingFrom});

  LiveSession session;
  final Map<String, _Runner> runners;
  final Participant? incomingFrom;
  double elapsed = 0;
  Timer? timer;
  bool finished = false;
  bool pokedMe = false;
}

/// 참여자 한 명의 실제 움직임. 공개 범위와 상관없이 움직이고, 보여줄지는 화면이 정한다.
class _Runner {
  _Runner(this.role, GeoPoint destination)
      : remaining = role.travelMinutes.toDouble(),
        departAfter = role.departAfter,
        home = destination.offset(
          northMeters: role.distanceMeters * cos(role.bearing * pi / 180),
          eastMeters: role.distanceMeters * sin(role.bearing * pi / 180),
        );

  final _Role role;
  final GeoPoint home;
  double remaining;

  /// 시뮬레이션 시작 후 몇 분 뒤에 출발하는지. null이면 이미 출발.
  double? departAfter;
}

/// 와이어프레임 07 장면의 배역. 나 다음 순서의 친구부터 차례로 맡는다.
class _Role {
  const _Role({
    required this.transport,
    required this.travelMinutes,
    required this.bearing,
    this.shareLevel = ShareLevel.basic,
    this.departAfter,
    this.arrivedBefore,
    this.initialCooldown,
  });

  final Transport transport;
  final int travelMinutes;

  /// 목적지에서 본 출발지 방향(도).
  final double bearing;
  final ShareLevel shareLevel;
  final double? departAfter;

  /// 시뮬레이션 시작 몇 분 전에 이미 도착했는지.
  final int? arrivedBefore;
  final Duration? initialCooldown;

  double get distanceMeters =>
      travelMinutes *
      switch (transport) {
        Transport.walk => 70,
        Transport.bus => 110,
        Transport.car => 150,
        Transport.subway => 150,
      };

  /// 나(예은) — 걸어서 5분.
  static const me = _Role(transport: Transport.walk, travelMinutes: 5, bearing: 200);

  static const friends = [
    // 도윤 — 자동차로 18분, 가장 늦게 올 것 같은 사람.
    _Role(transport: Transport.car, travelMinutes: 18, bearing: 60),
    // 서아 — 이미 도착 (1등).
    _Role(transport: Transport.walk, travelMinutes: 0, bearing: 0, shareLevel: ShareLevel.close, arrivedBefore: 4),
    // 민준 — 집에 있음. 늦게 출발해서 약속 시간을 넘긴다. 콕 찌르기 쿨다운 중.
    _Role(transport: Transport.subway, travelMinutes: 40, bearing: 300, departAfter: 14, initialCooldown: Duration(minutes: 3, seconds: 12)),
    // 하린 — 위치 공유 꺼짐. 조용히 와서 도착만 알려진다.
    _Role(transport: Transport.subway, travelMinutes: 43, bearing: 120, shareLevel: ShareLevel.off),
    // 그 밖의 친구 — 걸어서 9분.
    _Role(transport: Transport.walk, travelMinutes: 9, bearing: 160),
    _Role(transport: Transport.bus, travelMinutes: 25, bearing: 270),
  ];
}
