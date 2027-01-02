import 'dart:typed_data';

import '../api/api_client.dart';
import '../models/appointment.dart';
import '../models/decision_template.dart';
import '../models/geo_point.dart';
import '../models/group.dart';
import '../models/participant.dart';
import '../models/place.dart';
import '../models/vote_option.dart';
import '../models/vote_settings.dart';
import '../mock/mock_data.dart';
import 'appointment_repository.dart';
import 'mock_appointment_repository.dart';

/// Spring Boot API를 읽는 기본 저장소입니다. 서버가 꺼져 있으면 목업 목록만 보여줍니다.
class ApiAppointmentRepository extends MockAppointmentRepository {
  ApiAppointmentRepository({ApiClient? client})
      : client = client ?? ApiClient(),
        super(seed: false) {
    load();
  }

  /// 로그인한 계정. 화면은 [me]의 id로 나를 찾으므로 id는 고정하고 이름만 계정 이름을 쓴다.
  /// 서버 응답의 내 user id는 [_localId]가 이 id로 바꾼다.
  @override
  Participant get me => Participant(id: MockData.me.id, name: client.user?.name ?? '나', avatarUrl: client.user?.avatarUrl);

  var _loadStatus = LoadStatus.ready;

  @override
  LoadStatus get loadStatus => _loadStatus;

  /// 로그아웃·계정 변경 때마다 늘린다. 앞 계정으로 보낸 요청이 늦게 끝나면 이 값이 달라 결과를 버린다.
  var _generation = 0;

  /// 앞 계정의 약속·그룹·서버 id를 모두 지운다. 다음 계정은 빈 상태에서 [load]한다.
  void reset() {
    _generation++;
    _serverIds.clear();
    _serverRoomIds.clear();
    _loadStatus = LoadStatus.ready;
    clearAll();
  }

  final ApiClient client;

  /// 방 생성·초대 API가 붙기 전까지 로컬 서버가 제공하는 방은 이것 하나뿐이다.
  static const demoRoomId = 'demo-room';

  final _serverIds = <String>{};
  final _serverRoomIds = <String>{};

  /// 서버에 있는 약속인지. 당일 지도는 서버 약속일 때만 위치 API를 부른다.
  bool isServerAppointment(String appointmentId) => _serverIds.contains(appointmentId);

  /// 서버에 있는 방(그룹)인지. 목업 그룹 안에서는 약속을 서버에 만들 수 없다.
  bool isServerGroup(String groupId) => _serverRoomIds.contains(groupId);

  /// 내 방과 약속 목록을 서버에서 다시 읽는다. 앱을 켤 때, 앱으로 돌아올 때, 탭을 옮길 때 부른다.
  /// 다른 사람이 만든 약속·새로 들어온 참여자가 앱을 다시 시작하지 않아도 보이게 한다.
  Future<void> load() async {
    // 로그인 전(앱을 막 켰을 때)에는 부를 수 없다. 로그인하면 앱이 다시 부른다.
    if (client.user == null && !ApiClient.devAutoLogin) return;
    final generation = _generation;
    var failed = false;
    _setStatus(LoadStatus.loading);
    try {
      final rooms = await client.get('/api/v1/rooms') as List<dynamic>;
      if (generation != _generation) return;
      final ids = _mergeRooms(rooms.cast<Map<String, dynamic>>());
      await _loadMembers(ids, generation);
    } catch (_) {
      failed = true;
    }
    try {
      final data = await client.get('/api/v1/appointments') as List<dynamic>;
      if (generation != _generation) return;
      _merge(data.cast<Map<String, dynamic>>().map(_fromJson));
    } catch (_) {
      failed = true;
    }
    if (generation == _generation) _setStatus(failed ? LoadStatus.failed : LoadStatus.ready);
  }

  void _setStatus(LoadStatus status) {
    if (_loadStatus == status) return;
    _loadStatus = status;
    notifyListeners();
  }

  @override
  Future<void> refresh() => load();

  /// 방 안의 약속은 참여 전이어도 볼 수 있다(서버 `GET /appointments`가 내 방들의 약속을 준다).
  /// 참여했는지는 [Appointment.hasMember]로 화면에서 구분한다.
  @override
  List<Appointment> get myAppointments => [for (final id in _serverIds) if (findById(id) case final a?) a];

  /// 약속 하나 다시 읽기(`GET /appointments/{id}`). 주소로 바로 들어와 아직 목록에 없으면 이걸로 받는다.
  @override
  Future<void> refreshAppointment(String appointmentId) async {
    try {
      final json = await _readLatest('/api/v1/appointments/$appointmentId');
      if (json != null) _merge([_fromJson(json)]);
    } catch (_) {
      // 없는 약속이거나 내 방이 아니면 화면이 "찾을 수 없어요"를 보여준다.
    }
  }

  /// 조회하는 사이 내가 투표하거나 참여했으면 옛 결과가 새 화면을 덮지 않게 버리고 다시 읽는다.
  /// 계정이 바뀌었거나 계속 겹치면 null. 응답이 없으면 10초 뒤 포기한다.
  Future<Map<String, dynamic>?> _readLatest(String path) async {
    final generation = _generation;
    for (var i = 0; i < 3; i++) {
      final writes = client.writeCount;
      final json = await client.get(path).timeout(const Duration(seconds: 10)) as Map<String, dynamic>;
      if (generation != _generation) return null;
      if (writes == client.writeCount) return json;
    }
    return null;
  }

  /// 상관없이 참여하기(`PUT …/votes/regardless`). 응답이 투표 현황 전체라 그대로 반영한다.
  @override
  Future<void> setRegardless(String appointmentId, bool selected) async {
    if (!isServerAppointment(appointmentId)) return super.setRegardless(appointmentId, selected);
    _applyVotes(
      appointmentId,
      await client.put('/api/v1/appointments/$appointmentId/votes/regardless', {'selected': selected}) as Map<String, dynamic>,
    );
  }

  /// 방을 그룹으로 넣고 그 id들을 돌려준다. 이미 멤버를 받아 둔 그룹은 멤버를 그대로 둔다.
  List<String> _mergeRooms(Iterable<Map<String, dynamic>> rooms) {
    final groups = rooms.map(_group).toList();
    _serverRoomIds.addAll(groups.map((g) => g.id));
    mergeServerGroups(groups);
    return [for (final g in groups) g.id];
  }

  /// 방 응답에는 인원 수만 있어서 멤버는 [_loadMembers]로 따로 받는다. 받기 전에는 아는 멤버(없으면 나)만 둔다.
  Group _group(Map<String, dynamic> json) {
    final id = json['id'] as String;
    return Group(
      id: id,
      name: json['name'] as String,
      members: findGroup(id)?.members ?? [me],
      createdAt: _instant(json['createdAt']) ?? DateTime.now(),
    );
  }

  /// 방마다 멤버(`GET /rooms/{id}/members`)를 받아 그룹 인원·아바타에 쓴다. 하나가 실패해도 나머지는 반영한다.
  Future<void> _loadMembers(List<String> roomIds, [int? generation]) async {
    final results = await Future.wait([
      for (final id in roomIds)
        client.get('/api/v1/rooms/$id/members').then<List<dynamic>?>((data) => data as List<dynamic>, onError: (_) => null),
    ]);
    if (generation != null && generation != _generation) return;
    final groups = <Group>[];
    for (final (i, data) in results.indexed) {
      final group = findGroup(roomIds[i]);
      if (data == null || group == null) continue;
      final others = [
        for (final m in data.cast<Map<String, dynamic>>())
          if (_localId(m['id'] as String) != me.id)
            Participant(id: m['id'] as String, name: m['name'] as String, avatarUrl: m['avatarUrl'] as String?),
      ];
      // 내 방이므로 나는 늘 넣는다. 빠지면 내 그룹 목록에서 사라진다.
      groups.add(group.copyWith(members: [me, ...others]));
    }
    if (groups.isNotEmpty) mergeServerGroups(groups);
  }

  /// 그룹 만들기 = 방 만들기(`POST /rooms`). 실패하면 화면이 입력을 그대로 두고 안내한다.
  @override
  Future<Group> createGroup(String name) async {
    final json = await client.post('/api/v1/rooms', {'name': name}) as Map<String, dynamic>;
    _mergeRooms([json]);
    return findGroup(json['id'] as String)!;
  }

  /// 그룹 초대 링크(`GET /rooms/{id}/invite`). 처음 부르면 서버가 코드를 만든다.
  @override
  Future<String> groupInviteLink(String groupId) async {
    if (!isServerGroup(groupId)) return super.groupInviteLink(groupId);
    final json = await client.get('/api/v1/rooms/$groupId/invite') as Map<String, dynamic>;
    return json['shareUrl'] as String;
  }

  /// 초대 코드로 방 가입(`POST /rooms/join`). 방의 약속도 보이도록 목록을 다시 읽는다.
  @override
  Future<String> joinGroup(String inviteCode) async {
    final json = await client.post('/api/v1/rooms/join', {'inviteCode': inviteCode.trim()}) as Map<String, dynamic>;
    _mergeRooms([json]);
    await load();
    return json['id'] as String;
  }

  /// 그룹 안 약속 만들기. 이름만 보낸다. 템플릿을 보내면 서버가 후보를 2개 이상 요구해서(#42)
  /// 이름만 보내야 시간·장소 후보가 빈 조율 중 약속이 생기고, 후보는 약속 상세에서 투표로 정한다.
  @override
  Future<Appointment> createAppointment({required String groupId, required String name}) async {
    if (!isServerGroup(groupId)) return super.createAppointment(groupId: groupId, name: name);
    final json = await client.post('/api/v1/rooms/$groupId/appointments', {'name': name}) as Map<String, dynamic>;
    final appointment = _fromJson(json);
    _merge([appointment]);
    return findById(appointment.id)!;
  }

  /// 투표와 관계없이 약속에 참여하기(`PUT /appointments/{id}/members/me`). 방 멤버면 되고 확정된 약속도 된다.
  @override
  Future<void> join(String appointmentId) async {
    if (!isServerAppointment(appointmentId)) return super.join(appointmentId);
    final server = _fromJson(await client.put('/api/v1/appointments/$appointmentId/members/me') as Map<String, dynamic>);
    updateFromServer(
      appointmentId,
      (a) => a.copyWith(
        status: server.status,
        participants: server.participants,
        confirmedTime: server.confirmedTime,
        confirmedPlace: server.confirmedPlace,
      ),
    );
  }

  /// 약속 이름 바꾸기(`PATCH /appointments/{id}`, 약속장만).
  @override
  Future<void> rename(String appointmentId, String name) async {
    if (!isServerAppointment(appointmentId)) return super.rename(appointmentId, name);
    final server = _fromJson(await client.patch('/api/v1/appointments/$appointmentId', {'name': name}) as Map<String, dynamic>);
    updateFromServer(appointmentId, (a) => a.copyWith(name: server.name));
  }

  /// 약속 대표사진 바꾸기: 사진을 올리고(`POST /media`) 그 주소를 저장한다(`PUT /appointments/{id}/appearance`, 약속장만).
  /// 서버는 보내지 않은 카드 글·모양을 지우므로, 저장하기 직전 값을 읽어 함께 보낸다.
  @override
  Future<void> setCoverPhoto(String appointmentId, Uint8List? photo) async {
    if (!isServerAppointment(appointmentId)) return super.setCoverPhoto(appointmentId, photo);
    final url = photo == null ? null : await client.uploadPhoto(photo);
    final path = '/api/v1/appointments/$appointmentId';
    final current = await client.get(path) as Map<String, dynamic>;
    final server = _fromJson(await client.put('$path/appearance', {
      'coverImageUrl': url,
      'cardText': current['cardText'],
      'cardStyle': current['cardStyle'],
    }) as Map<String, dynamic>);
    updateFromServer(
      appointmentId,
      (a) => a.copyWith(coverImageUrl: server.coverImageUrl, clearCover: server.coverImageUrl == null),
    );
  }

  /// 벌칙 정하기(`PUT /appointments/{id}/penalty`). 약속장만, 시간·장소가 둘 다 정해지기 전까지.
  /// 대상은 팀 정책대로 늦은 사람 전원(ALL_LATE)이고, 지각 기준은 서버가 5·10·15분만 받는다.
  @override
  Future<void> setPenalty(String appointmentId, {required String penalty, required int lateThresholdMinutes}) async {
    if (!isServerAppointment(appointmentId)) {
      return super.setPenalty(appointmentId, penalty: penalty, lateThresholdMinutes: lateThresholdMinutes);
    }
    final json = await client.put('/api/v1/appointments/$appointmentId/penalty', {
      'description': penalty,
      'lateThresholdMin': _thresholdName(lateThresholdMinutes),
      'target': 'ALL_LATE',
    }) as Map<String, dynamic>;
    final server = _fromJson(json);
    updateFromServer(appointmentId, (a) => a.copyWith(penalty: server.penalty, lateThresholdMinutes: server.lateThresholdMinutes));
  }

  static const _thresholds = {5: 'FIVE', 10: 'TEN', 15: 'FIFTEEN'};

  /// 추천 장소 분류 칩 → 서버 추천 맥락. 서버에 없는 분류(데이트·카페 등)는 아직 목업 장소를 보여준다.
  static const _placeContexts = {'전체': 'ALL', '선배와 식사': 'SENIOR', '동료': 'COLLEAGUES', '친구와 식사': 'FRIENDS', '최근 추가한 장소': 'RECENT'};

  /// 추천 장소(`GET …/recommendations`). 내가 저장한 장소와 같은 방의 장소 기록에서 고른다.
  /// 도보 시간은 서버가 직선거리로 계산한 참고값이다.
  @override
  Future<List<Place>> recommendPlaces({String? appointmentId, required String category}) async {
    final context = _placeContexts[category];
    if (context == null) return super.recommendPlaces(appointmentId: appointmentId, category: category);
    final base = appointmentId != null && isServerAppointment(appointmentId)
        ? '/api/v1/appointments/$appointmentId/recommendations'
        : '/api/v1/places/recommendations';
    final data = await client.get('$base?context=$context') as List<dynamic>;
    return [
      for (final r in data.cast<Map<String, dynamic>>())
        _place(r['place'] as Map<String, dynamic>, walkMinutes: r['estimatedWalkMinutes'] as int?),
    ];
  }

  /// 서버가 받는 값 중 가장 가까운 지각 기준.
  String _thresholdName(int minutes) =>
      _thresholds[_thresholds.keys.reduce((a, b) => (a - minutes).abs() <= (b - minutes).abs() ? a : b)]!;

  @override
  Future<void> refreshVotes(String appointmentId) async {
    if (!isServerAppointment(appointmentId)) return;
    try {
      final json = await _readLatest('/api/v1/appointments/$appointmentId/votes');
      if (json != null) _applyVotes(appointmentId, json);
    } catch (_) {
      // 받아오지 못하면 목록에서 읽어 둔 값을 그대로 보여준다.
    }
  }

  /// 정산 완료(`POST /complete`, 약속장만·확정된 약속만). 응답의 상태(COMPLETED)를 반영한다.
  /// 지각 수는 서버에 없는 값이라 앱에만 남긴다.
  @override
  Future<void> complete(String appointmentId, {required int lateCount}) async {
    if (!isServerAppointment(appointmentId)) return super.complete(appointmentId, lateCount: lateCount);
    final server = _fromJson(await client.post('/api/v1/appointments/$appointmentId/complete') as Map<String, dynamic>);
    updateFromServer(appointmentId, (a) => a.copyWith(status: server.status, lateCount: lateCount));
  }

  /// 장소·주소 검색(`GET /places/search`). 약속과 상관없는 API라 늘 서버에 묻는다.
  @override
  Future<({List<Place> places, String? attribution})> searchPlaces(String query, {GeoPoint? near}) async {
    final params = {
      'query': query,
      if (near != null) 'latitude': '${near.latitude}',
      if (near != null) 'longitude': '${near.longitude}',
    };
    final data = await client.get('/api/v1/places/search?${Uri(queryParameters: params).query}') as Map<String, dynamic>;
    return (
      places: [for (final item in (data['items'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>()) _place(item)],
      attribution: data['attribution'] as String?,
    );
  }

  @override
  Future<({double temperature, int code})?> weatherOf(String appointmentId) async {
    if (!isServerAppointment(appointmentId)) return super.weatherOf(appointmentId);
    try {
      final json = await client.get('/api/v1/appointments/$appointmentId/weather') as Map<String, dynamic>;
      return (temperature: (json['temperatureCelsius'] as num).toDouble(), code: json['weatherCode'] as int);
    } catch (_) {
      // 서버 날씨 기능이 꺼져 있거나(503) 장소에 좌표가 없으면(400) 날씨를 보여주지 않는다.
      return null;
    }
  }

  /// 투표하기·다시 투표하기(`PUT /votes/{type}`). 고른 후보로 내 선택을 통째로 바꾸고, 빈 목록이면 내 표를 지운다.
  /// 응답이 투표 현황 전체라 그대로 반영한다.
  @override
  Future<void> voteTimes(String appointmentId, Set<String> optionIds) async {
    if (!isServerAppointment(appointmentId)) return super.voteTimes(appointmentId, optionIds);
    await _vote(appointmentId, 'time', optionIds);
  }

  @override
  Future<void> votePlace(String appointmentId, String optionId) async {
    if (!isServerAppointment(appointmentId)) return super.votePlace(appointmentId, optionId);
    await _vote(appointmentId, 'place', {optionId});
  }

  @override
  Future<void> clearMyPlaceVotes(String appointmentId) async {
    if (!isServerAppointment(appointmentId)) return super.clearMyPlaceVotes(appointmentId);
    await _vote(appointmentId, 'place', const {});
  }

  // clearMyTimeVotes는 voteTimes(빈 목록)를 부르므로 따로 두지 않는다.

  Future<void> _vote(String appointmentId, String type, Set<String> candidateIds) async => _applyVotes(
        appointmentId,
        await client.put('/api/v1/appointments/$appointmentId/votes/$type', {'candidateIds': [...candidateIds]}) as Map<String, dynamic>,
      );

  /// 투표 중 후보 하나 더하기(항목 추가·추천 장소 ⊕). 응답이 투표 현황 전체라 그대로 반영한다.
  @override
  Future<void> addTimeOption(String appointmentId, DateTime time) async {
    if (!isServerAppointment(appointmentId)) return super.addTimeOption(appointmentId, time);
    _applyVotes(appointmentId, await client.post('/api/v1/appointments/$appointmentId/time-candidates', _timeJson(time)) as Map<String, dynamic>);
  }

  @override
  Future<void> addPlaceOption(String appointmentId, Place place) async {
    if (!isServerAppointment(appointmentId)) return super.addPlaceOption(appointmentId, place);
    _applyVotes(appointmentId, await client.post('/api/v1/appointments/$appointmentId/place-candidates', _placeJson(place)) as Map<String, dynamic>);
  }

  /// 투표로 정하기(✓). 후보를 하나씩 올린 뒤 투표 설정을 저장한다.
  /// 서버는 설정을 저장한 때부터 진행 시간을 세고, 설정 전 투표는 기한이 없어서 기본값이라도 꼭 저장한다(API 명세).
  @override
  Future<void> startTimeVote(
    String appointmentId, {
    required List<DateTime> times,
    required VoteSettings settings,
    required VoteDuration duration,
  }) async {
    if (!isServerAppointment(appointmentId)) {
      return super.startTimeVote(appointmentId, times: times, settings: settings, duration: duration);
    }
    final existing = findById(appointmentId)?.timeOptions.map((o) => o.value).toSet() ?? {};
    for (final t in times.where((t) => !existing.contains(t))) {
      await client.post('/api/v1/appointments/$appointmentId/time-candidates', _timeJson(t));
    }
    await _savePoll(appointmentId, 'TIME', settings, duration, changed: true);
    await refreshVotes(appointmentId);
  }

  @override
  Future<void> startPlaceVote(
    String appointmentId, {
    required List<Place> places,
    required VoteSettings settings,
    required VoteDuration duration,
  }) async {
    if (!isServerAppointment(appointmentId)) {
      return super.startPlaceVote(appointmentId, places: places, settings: settings, duration: duration);
    }
    final existing = findById(appointmentId)?.placeOptions.map((o) => o.value).toList() ?? [];
    for (final p in places.where((p) => !existing.any((e) => _samePlace(e, p)))) {
      await client.post('/api/v1/appointments/$appointmentId/place-candidates', _placeJson(p));
    }
    await _savePoll(appointmentId, 'PLACE', settings, duration, changed: true);
    await refreshVotes(appointmentId);
  }

  Map<String, dynamic> _timeJson(DateTime time) => {'time': time.toUtc().toIso8601String()};

  @override
  Future<void> closeTimeVote(String appointmentId) async {
    if (!isServerAppointment(appointmentId)) return super.closeTimeVote(appointmentId);
    _applyVotes(appointmentId, await client.post('/api/v1/appointments/$appointmentId/polls/TIME/close') as Map<String, dynamic>);
  }

  @override
  Future<void> closePlaceVote(String appointmentId) async {
    if (!isServerAppointment(appointmentId)) return super.closePlaceVote(appointmentId);
    _applyVotes(appointmentId, await client.post('/api/v1/appointments/$appointmentId/polls/PLACE/close') as Map<String, dynamic>);
  }

  @override
  Future<void> decideTime(String appointmentId, DateTime time) async {
    if (!isServerAppointment(appointmentId)) return super.decideTime(appointmentId, time);
    final existing = findById(appointmentId)?.timeOptions.where((o) => o.value == time).firstOrNull;
    final id = existing?.id ??
        await _addCandidate(appointmentId, 'time-candidates', _timeJson(time), 'timeOptions');
    _applyConfirmed(appointmentId, await client.post('/api/v1/appointments/$appointmentId/confirm/time', {'candidateId': id}) as Map<String, dynamic>);
  }

  @override
  Future<void> decidePlace(String appointmentId, Place place) async {
    if (!isServerAppointment(appointmentId)) return super.decidePlace(appointmentId, place);
    final existing = findById(appointmentId)?.placeOptions.where((o) => _samePlace(o.value, place)).firstOrNull;
    final id = existing?.id ?? await _addCandidate(appointmentId, 'place-candidates', _placeJson(place), 'placeOptions');
    _applyConfirmed(appointmentId, await client.post('/api/v1/appointments/$appointmentId/confirm/place', {'candidateId': id}) as Map<String, dynamic>);
  }

  @override
  Future<bool> editTimeVote(
    String appointmentId, {
    required List<DateTime> times,
    required VoteSettings settings,
    required VoteDuration duration,
  }) async {
    if (!isServerAppointment(appointmentId)) {
      return super.editTimeVote(appointmentId, times: times, settings: settings, duration: duration);
    }
    final a = findById(appointmentId)!;
    final path = '/api/v1/appointments/$appointmentId/time-candidates';
    // 시간을 고친 후보는 "옛 후보 삭제 + 새 후보 추가"가 된다. 서버도 고친 후보의 표는 취소하므로 결과가 같다.
    for (final o in a.timeOptions.where((o) => !times.contains(o.value))) {
      await client.delete('$path/${o.id}');
    }
    for (final t in times.where((t) => !a.timeOptions.any((o) => o.value == t))) {
      await client.post(path, _timeJson(t));
    }
    final saved = await _savePoll(appointmentId, 'TIME', changed: !a.timeVoteSettings.sameAs(settings) || a.timeVoteDuration != duration, settings, duration);
    await refreshVotes(appointmentId);
    return saved;
  }

  @override
  Future<bool> editPlaceVote(
    String appointmentId, {
    required List<Place> places,
    required VoteSettings settings,
    required VoteDuration duration,
  }) async {
    if (!isServerAppointment(appointmentId)) {
      return super.editPlaceVote(appointmentId, places: places, settings: settings, duration: duration);
    }
    final a = findById(appointmentId)!;
    final path = '/api/v1/appointments/$appointmentId/place-candidates';
    for (final o in a.placeOptions.where((o) => !places.any((p) => _samePlace(p, o.value)))) {
      await client.delete('$path/${o.id}');
    }
    for (final p in places.where((p) => !a.placeOptions.any((o) => _samePlace(p, o.value)))) {
      await client.post(path, _placeJson(p));
    }
    final saved = await _savePoll(appointmentId, 'PLACE', changed: !a.placeVoteSettings.sameAs(settings) || a.placeVoteDuration != duration, settings, duration);
    await refreshVotes(appointmentId);
    return saved;
  }

  /// 투표 설정이 바뀌었으면 저장한다. 서버는 저장한 때부터 진행 시간을 다시 센다.
  /// 이미 표가 있으면 서버가 409로 거절해서 false.
  Future<bool> _savePoll(String appointmentId, String type, VoteSettings settings, VoteDuration duration, {required bool changed}) async {
    if (!changed) return true;
    try {
      await client.put('/api/v1/appointments/$appointmentId/polls/$type', {
        'multipleSelection': settings.multiple,
        'anonymous': settings.anonymous,
        'allowAddingOptions': settings.allowAdd,
        'durationMinutes': duration.duration.inMinutes,
      });
      return true;
    } on ApiException catch (e) {
      if (e.statusCode == 409) return false;
      rethrow;
    }
  }

  /// 서버 중복 기준과 같게 이름과 좌표가 모두 같아야 같은 장소다. "스타벅스" 여러 지점을 가린다.
  bool _samePlace(Place a, Place b) =>
      a.name == b.name && a.location?.latitude == b.location?.latitude && a.location?.longitude == b.location?.longitude;

  /// 후보를 추가하고 새로 생긴 후보 id를 돌려준다. 응답은 후보 전체 목록이라 추가 전과 비교해 찾는다.
  Future<String> _addCandidate(String appointmentId, String path, Map<String, dynamic> body, String optionsKey) async {
    final a = findById(appointmentId)!;
    final before = {...a.timeOptions.map((o) => o.id), ...a.placeOptions.map((o) => o.id)};
    final json = await client.post('/api/v1/appointments/$appointmentId/$path', body) as Map<String, dynamic>;
    _applyVotes(appointmentId, json);
    return (json[optionsKey] as List<dynamic>)
        .map((o) => (o as Map<String, dynamic>)['candidateId'] as String)
        .firstWhere((id) => !before.contains(id));
  }

  /// 확정 응답(`AppointmentResponse`)에서 확정된 시간·장소와 약속 상태만 반영한다.
  void _applyConfirmed(String appointmentId, Map<String, dynamic> json) {
    final server = _fromJson(json);
    updateFromServer(
      appointmentId,
      (a) => a.copyWith(status: server.status, confirmedTime: server.confirmedTime, confirmedPlace: server.confirmedPlace),
    );
  }

  /// 투표 현황 응답(`AppointmentVotingResponse`)을 약속에 반영한다. 조회·종료 API가 같은 모양으로 돌려준다.
  void _applyVotes(String appointmentId, Map<String, dynamic> json) {
    final timePoll = json['timePoll'] as Map<String, dynamic>?;
    final placePoll = json['placePoll'] as Map<String, dynamic>?;
    final timeOptions = (json['timeOptions'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final placeOptions = (json['placeOptions'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final participating = json['participating'] as bool?;
    updateFromServer(
      appointmentId,
      (a) => a.copyWith(
        status: _status(json['status'] as String),
        // 투표하거나 상관없이 참여하면 서버가 참여자로 넣고, 표를 모두 지우면 뺀다(약속장은 그대로).
        participants: participating == null || participating == a.hasMember(me.id) || (!participating && a.isHost(me.id))
            ? null
            : participating
                ? [...a.participants, me]
                : a.participants.where((p) => p.id != me.id).toList(),
        regardlessIds: json.containsKey('regardlessParticipantIds') ? _userIds(json['regardlessParticipantIds']) : null,
        timeOptions: _keepOrder(a.timeOptions, [
          for (final o in timeOptions)
            TimeOption(
              id: o['candidateId'] as String,
              value: DateTime.parse(o['time'] as String).toLocal(),
              voterIds: _optionVoters(o),
              voteCount: o['voteCount'] as int?,
            ),
        ]),
        placeOptions: _keepOrder(a.placeOptions, [
          for (final o in placeOptions)
            PlaceOption(
              id: o['candidateId'] as String,
              value: _place(o['place'] as Map<String, dynamic>),
              voterIds: _optionVoters(o),
              voteCount: o['voteCount'] as int?,
            ),
        ]),
        timeVoteSettings: timePoll == null ? null : _settings(timePoll),
        placeVoteSettings: placePoll == null ? null : _settings(placePoll),
        // 종료됐지만 아직 확정 전(CLOSED)이면 "확정대기 중"으로 보여준다.
        timeVoteClosed: timePoll == null ? null : timePoll['state'] == 'CLOSED',
        placeVoteClosed: placePoll == null ? null : placePoll['state'] == 'CLOSED',
        timeVoteDuration: timePoll == null ? null : _duration(timePoll),
        placeVoteDuration: placePoll == null ? null : _duration(placePoll),
        timeVoteStartedAt: _instant(timePoll?['startedAt']),
        timeVoteEndsAt: _instant(timePoll?['endsAt']),
        placeVoteStartedAt: _instant(placePoll?['startedAt']),
        placeVoteEndsAt: _instant(placePoll?['endsAt']),
      ),
    );
  }

  DateTime? _instant(Object? json) => json == null ? null : DateTime.parse(json as String).toLocal();

  @override
  Future<Appointment> create({
    required String name,
    required DecisionTemplate template,
    required List<DateTime> times,
    required List<Place> places,
  }) async {
    final data = await client.post('/api/v1/rooms/$demoRoomId/appointments', {
      'name': name,
      'template': _templateName(template),
      'candidatesTime': template.votesTime ? times.map((time) => time.toUtc().toIso8601String()).toList() : [],
      'confirmedTime': template.votesTime ? null : times.firstOrNull?.toUtc().toIso8601String(),
      'candidatesPlace': template.votesPlace ? places.map(_placeJson).toList() : [],
      'confirmedPlace': template.votesPlace ? null : (places.isEmpty ? null : _placeJson(places.first)),
    });
    final appointment = _fromJson(data as Map<String, dynamic>);
    _merge([appointment]);
    return appointment;
  }

  void _merge(Iterable<Appointment> appointments) {
    final list = appointments.toList();
    _serverIds.addAll(list.map((a) => a.id));
    mergeServerAppointments(list);
  }

  Map<String, dynamic> _placeJson(Place place) => {
        'name': place.name,
        'latitude': place.location?.latitude,
        'longitude': place.location?.longitude,
        if (place.address.isNotEmpty) 'address': place.address,
        if (place.category.isNotEmpty) 'category': place.category,
        'providerId': place.providerId,
        'mapUrl': place.mapUrl,
        if (place.imageUrl != null) 'imageUrl': place.imageUrl,
      };

  /// 서버 user id 중 로그인한 나는 앱의 [me]로 바꿔 넣는다. 화면은 [me]의 id로 나를 찾는다.
  String _localId(String serverUserId) => serverUserId == client.user?.id ? me.id : serverUserId;

  List<String> _userIds(Object? json) => [for (final id in json as List<dynamic>? ?? []) _localId(id as String)];

  /// 익명 투표면 서버가 투표자를 숨기고 내가 투표했는지만 알려준다(`votedByMe`). 그때는 나만 넣어 둔다.
  List<String> _optionVoters(Map<String, dynamic> option) {
    final ids = _userIds(option['voterIds']);
    return ids.isEmpty && option['votedByMe'] == true ? [me.id] : ids;
  }

  /// 투표 응답은 득표순이다. 투표 카드에서 줄이 움직이지 않게 지금 보이는 순서(등록순)를 지키고, 새 후보는 뒤에 붙인다.
  /// 확정하기 페이지는 따로 득표순으로 보여준다.
  List<VoteOption<T>> _keepOrder<T>(List<VoteOption<T>> current, List<VoteOption<T>> server) {
    final byId = {for (final o in server) o.id: o};
    return [
      for (final o in current)
        if (byId.remove(o.id) case final kept?) kept,
      ...byId.values,
    ];
  }

  /// 후보별 투표자. 서버는 `{candidateId: [userId]}`로 주고, 익명 투표면 빈 객체다.
  Map<String, List<String>> _voters(Object? json) => {
        for (final MapEntry(:key, :value) in (json as Map<String, dynamic>? ?? {}).entries) key: _userIds(value),
      };

  VoteSettings _settings(Map<String, dynamic> poll) => VoteSettings(
        multiple: poll['multipleSelection'] as bool? ?? false,
        anonymous: poll['anonymous'] as bool? ?? false,
        allowAdd: poll['allowAddingOptions'] as bool? ?? true,
      );

  /// 설정을 저장한 시각과 마감 시각의 차이. 설정 전이거나 고를 수 있는 값이 아니면 null.
  VoteDuration? _duration(Map<String, dynamic> poll) {
    final startedAt = poll['startedAt'] as String?;
    final endsAt = poll['endsAt'] as String?;
    if (startedAt == null || endsAt == null) return null;
    final length = DateTime.parse(endsAt).difference(DateTime.parse(startedAt));
    return VoteDuration.values.where((d) => d.duration == length).firstOrNull;
  }

  Appointment _fromJson(Map<String, dynamic> json) {
    final candidatesTime = (json['candidatesTime'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final candidatesPlace = (json['candidatesPlace'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final timeVoters = _voters(json['timeVotes']);
    final placeVoters = _voters(json['placeVotes']);
    final members = (json['members'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final others = [
      for (final m in members)
        if (_localId(m['userId'] as String) != me.id)
          Participant(id: m['userId'] as String, name: m['name'] as String, avatarUrl: m['avatarUrl'] as String?),
    ];
    // 내 프로필 사진도 members에 있다.
    final mine = members.where((m) => _localId(m['userId'] as String) == me.id).firstOrNull;
    final myAvatar = mine?['avatarUrl'] as String?;
    // 참여자는 서버 members(약속장·투표한 사람·상관없이 참여한 사람)뿐이다. 방 멤버라도 참여 전이면 나를 넣지 않는다.
    // members가 아예 없는 예전 응답만 나를 참여자로 본다.
    final joined = !json.containsKey('members') || members.any((m) => _localId(m['userId'] as String) == me.id);
    final hostId = json['hostId'] as String?;
    final penalty = json['penalty'] as Map<String, dynamic>?;
    return Appointment(
      id: json['id'] as String,
      name: json['name'] as String,
      template: _template(json['template'] as String),
      hostId: hostId == null ? me.id : _localId(hostId),
      inviteCode: json['inviteCode'] as String? ?? json['id'] as String,
      participants: [if (joined) myAvatar == null ? me : Participant(id: me.id, name: me.name, avatarUrl: myAvatar), ...others],
      status: _status(json['status'] as String),
      // 후보 id는 서버가 준 candidateId를 그대로 쓴다. 수정·삭제·확정 API가 이 id를 받는다.
      timeOptions: [
        for (final c in candidatesTime)
          TimeOption(
            id: c['candidateId'] as String,
            value: DateTime.parse(c['time'] as String).toLocal(),
            voterIds: timeVoters[c['candidateId']] ?? const [],
          ),
      ],
      placeOptions: [
        for (final c in candidatesPlace)
          PlaceOption(
            id: c['candidateId'] as String,
            value: _place(c['place'] as Map<String, dynamic>),
            voterIds: placeVoters[c['candidateId']] ?? const [],
          ),
      ],
      confirmedTime: json['confirmedTime'] == null ? null : DateTime.parse(json['confirmedTime'] as String).toLocal(),
      confirmedPlace: json['confirmedPlace'] == null ? null : _place(json['confirmedPlace'] as Map<String, dynamic>),
      penalty: penalty?['description'] as String?,
      lateThresholdMinutes: _thresholdMinutes(penalty?['lateThresholdMin']),
      groupId: json['roomId'] as String?,
      coverImageUrl: json['coverImageUrl'] as String?,
      createdAt: _instant(json['createdAt']),
      sharingMinutesBefore: (json['locationSharing'] as Map<String, dynamic>?)?['startMinutesBefore'] as int? ?? 30,
      sharingMinutesAfter: (json['locationSharing'] as Map<String, dynamic>?)?['maxMinutesAfter'] as int? ?? 30,
    );
  }

  int _thresholdMinutes(Object? name) =>
      _thresholds.entries.where((e) => e.value == name).firstOrNull?.key ?? 10; // Appointment 기본값과 같다.

  Place _place(Map<String, dynamic> json, {int? walkMinutes}) {
    final latitude = json['latitude'] as num?;
    final longitude = json['longitude'] as num?;
    return Place(
      name: json['name'] as String,
      location: latitude == null || longitude == null ? null : GeoPoint(latitude.toDouble(), longitude.toDouble()),
      address: json['address'] as String? ?? '',
      category: json['category'] as String? ?? '',
      providerId: json['providerId'] as String?,
      mapUrl: json['mapUrl'] as String?,
      imageUrl: json['imageUrl'] as String?,
      walkMinutes: walkMinutes,
    );
  }

  DecisionTemplate _template(String value) => switch (value) {
        'TIME_ONLY' => DecisionTemplate.voteTime,
        'PLACE_ONLY' => DecisionTemplate.votePlace,
        'BOTH' => DecisionTemplate.voteBoth,
        _ => DecisionTemplate.hostDecides,
      };

  String _templateName(DecisionTemplate value) => switch (value) {
        DecisionTemplate.voteTime => 'TIME_ONLY',
        DecisionTemplate.votePlace => 'PLACE_ONLY',
        DecisionTemplate.voteBoth => 'BOTH',
        DecisionTemplate.hostDecides => 'ALL',
      };

  AppointmentStatus _status(String value) => switch (value) {
        'CONFIRMED' => AppointmentStatus.confirmed,
        'COMPLETED' => AppointmentStatus.completed,
        _ => AppointmentStatus.coordinating,
      };
}
