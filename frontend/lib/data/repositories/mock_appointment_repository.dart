import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../mock/mock_data.dart';
import '../models/appointment.dart';
import '../models/decision_template.dart';
import '../models/geo_point.dart';
import '../models/group.dart';
import '../models/participant.dart';
import '../models/place.dart';
import '../models/vote_option.dart';
import '../models/vote_settings.dart';
import 'appointment_repository.dart';

/// 메모리에만 저장하는 목업. 앱을 껐다 켜면 초기화된다.
class MockAppointmentRepository extends AppointmentRepository {
  /// [seed]가 false면 목업 약속·그룹 없이 빈 상태로 시작한다. 서버 저장소([ApiAppointmentRepository])가 쓴다.
  MockAppointmentRepository({DateTime? now, bool seed = true})
      : _groups = {if (seed) for (final g in MockData.groups(now ?? DateTime.now())) g.id: g},
        _items = {if (seed) for (final a in MockData.appointments(now ?? DateTime.now())) a.id: a};

  final Map<String, Group> _groups;
  final Map<String, Appointment> _items;
  final _random = Random();

  static const _latency = Duration(milliseconds: 250);
  static const _linkBase = 'https://gamgam.app/invite';

  @override
  Participant get me => MockData.me;

  @override
  List<Group> get myGroups => _groups.values.where((g) => g.members.any((m) => m.id == me.id)).toList()
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  @override
  Group? findGroup(String id) => _groups[id];

  @override
  List<Appointment> appointmentsIn(String groupId) => myAppointments.where((a) => a.groupId == groupId).toList();

  @override
  List<Appointment> get myAppointments => _items.values.where((a) => a.hasMember(me.id)).toList();

  @override
  Appointment? findById(String id) => _items[id];

  @override
  Appointment? findByInviteCode(String code) {
    final normalized = code.trim().toUpperCase();
    for (final a in _items.values) {
      if (a.inviteCode == normalized) return a;
    }
    return null;
  }

  @override
  String inviteLink(Appointment appointment) => '$_linkBase/${appointment.inviteCode}';

  @override
  Future<Group> createGroup(String name) async {
    await Future.delayed(_latency);
    final group = Group(id: 'g-${DateTime.now().microsecondsSinceEpoch}', name: name, members: [me], createdAt: DateTime.now());
    _groups[group.id] = group;
    notifyListeners();
    return group;
  }

  /// 목업 그룹은 그룹 id를 초대 코드로 쓴다.
  @override
  Future<String> groupInviteLink(String groupId) async => 'https://gamgam.app/rooms/invite/$groupId';

  @override
  Future<String> joinGroup(String inviteCode) async {
    await Future.delayed(_latency);
    final group = _groups[inviteCode.trim()];
    // 서버와 같은 모양으로 거절한다.
    if (group == null) throw const ApiException(404, 'INVALID_INVITE_CODE', '잘못된 초대 코드예요.');
    if (!group.members.any((m) => m.id == me.id)) _groups[group.id] = group.copyWith(members: [...group.members, me]);
    notifyListeners();
    return group.id;
  }

  @override
  Future<Appointment> createAppointment({required String groupId, required String name}) async {
    await Future.delayed(_latency);
    final group = _groups[groupId];
    final images = MockData.appointmentImages;
    final appointment = Appointment(
      id: 'a-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      groupId: groupId,
      imageAsset: images[_items.length % images.length],
      createdAt: DateTime.now(),
      template: DecisionTemplate.voteBoth,
      hostId: me.id,
      inviteCode: _newInviteCode(),
      // 그룹 멤버가 모두 들어와 있는 것으로 본다.
      participants: group?.members ?? [me],
    );
    _items[appointment.id] = appointment;
    notifyListeners();
    return appointment;
  }

  @override
  Future<Appointment> create({
    required String name,
    required DecisionTemplate template,
    required List<DateTime> times,
    required List<Place> places,
  }) async {
    await Future.delayed(_latency);
    final id = 'a-${DateTime.now().microsecondsSinceEpoch}';
    final appointment = Appointment(
      id: id,
      name: name,
      template: template,
      hostId: me.id,
      inviteCode: _newInviteCode(),
      // 목업 연출: 링크를 받은 친구들이 이미 들어와 있다고 가정.
      participants: [me, ...MockData.friends],
      timeOptions: [for (final (i, t) in times.indexed) TimeOption(id: 't$i', value: t)],
      placeOptions: [for (final (i, p) in places.indexed) PlaceOption(id: 'p$i', value: p)],
      createdAt: DateTime.now(),
    );
    _items[id] = appointment;
    notifyListeners();
    return appointment;
  }

  @override
  Future<void> rename(String appointmentId, String name) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) => a.copyWith(name: name));
  }

  /// 목업은 사진을 올릴 곳이 없어 바꿨다는 표시만 남긴다.
  @override
  Future<void> setCoverPhoto(String appointmentId, Uint8List? photo) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) => a.copyWith(coverImageUrl: photo == null ? null : 'mock-cover', clearCover: photo == null));
  }

  @override
  Future<void> join(String appointmentId) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) => a.hasMember(me.id) ? a : a.copyWith(participants: [...a.participants, me]));
  }

  @override
  Future<void> voteTimes(String appointmentId, Set<String> optionIds) async {
    _update(appointmentId, (a) => a.copyWith(timeOptions: [
          for (final o in a.timeOptions)
            o.copyWith(voterIds: [...o.voterIds.where((id) => id != me.id), if (optionIds.contains(o.id)) me.id]),
        ]));
  }

  @override
  Future<void> votePlace(String appointmentId, String optionId) async {
    _update(appointmentId, (a) => a.copyWith(
          placeOptions: [
            for (final o in a.placeOptions)
              o.copyWith(voterIds: [
                ...o.voterIds.where((id) => id != me.id),
                if (o.id == optionId) me.id,
              ]),
          ],
        ));
  }

  @override
  Future<void> clearMyTimeVotes(String appointmentId) => voteTimes(appointmentId, const {});

  @override
  Future<void> clearMyPlaceVotes(String appointmentId) async {
    _update(appointmentId, (a) => a.copyWith(placeOptions: [
          for (final o in a.placeOptions) o.copyWith(voterIds: o.voterIds.where((id) => id != me.id).toList()),
        ]));
  }

  @override
  Future<void> addTimeOption(String appointmentId, DateTime time) async {
    _update(appointmentId, (a) => a.copyWith(
          timeOptions: [...a.timeOptions, TimeOption(id: 't${a.timeOptions.length}-${time.millisecondsSinceEpoch}', value: time)],
        ));
  }

  @override
  Future<void> decideTime(String appointmentId, DateTime time) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) {
      final existing = a.timeOptions.where((o) => o.value == time);
      final options = existing.isEmpty ? [...a.timeOptions, TimeOption(id: 't-${time.millisecondsSinceEpoch}', value: time)] : a.timeOptions;
      return _settle(a.copyWith(timeOptions: options, confirmedTime: time));
    });
  }

  @override
  Future<void> startTimeVote(
    String appointmentId, {
    required List<DateTime> times,
    required VoteSettings settings,
    required VoteDuration duration,
  }) async {
    await Future.delayed(_latency);
    final now = DateTime.now();
    _update(appointmentId, (a) => a.copyWith(
          timeOptions: [for (final t in times) TimeOption(id: 't-${t.millisecondsSinceEpoch}', value: t)],
          timeVoteSettings: settings,
          timeVoteDuration: duration,
          timeVoteStartedAt: now,
          timeVoteEndsAt: now.add(duration.duration),
        ));
  }

  @override
  Future<void> addPlaceOption(String appointmentId, Place place) async {
    _update(appointmentId, (a) => a.placeOptions.any((o) => o.value.name == place.name)
        ? a
        : a.copyWith(placeOptions: [...a.placeOptions, PlaceOption(id: 'p${a.placeOptions.length}-${place.name.hashCode}', value: place)]));
  }

  @override
  Future<void> startPlaceVote(
    String appointmentId, {
    required List<Place> places,
    required VoteSettings settings,
    required VoteDuration duration,
  }) async {
    await Future.delayed(_latency);
    final now = DateTime.now();
    _update(appointmentId, (a) => a.copyWith(
          placeOptions: [for (final (i, p) in places.indexed) PlaceOption(id: 'p$i-${p.name.hashCode}', value: p)],
          placeVoteSettings: settings,
          placeVoteDuration: duration,
          placeVoteStartedAt: now,
          placeVoteEndsAt: now.add(duration.duration),
        ));
  }

  @override
  Future<void> decidePlace(String appointmentId, Place place) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) {
      final existing = a.placeOptions.any((o) => o.value.name == place.name);
      final options = existing
          ? a.placeOptions
          : [...a.placeOptions, PlaceOption(id: 'p-${place.name.hashCode}', value: place)];
      return _settle(a.copyWith(placeOptions: options, confirmedPlace: place));
    });
  }

  @override
  Future<bool> editTimeVote(
    String appointmentId, {
    required List<DateTime> times,
    required VoteSettings settings,
    required VoteDuration duration,
  }) async {
    await Future.delayed(_latency);
    var saved = true;
    _update(appointmentId, (a) {
      final options = [
        for (final t in times) a.timeOptions.where((o) => o.value == t).firstOrNull ?? TimeOption(id: 't-${t.millisecondsSinceEpoch}', value: t),
      ];
      // 서버와 같게: 표가 남아 있으면 설정은 바꾸지 않고, 바꿔 저장하면 진행 시간을 지금부터 다시 센다.
      final changed = !a.timeVoteSettings.sameAs(settings) || a.timeVoteDuration != duration;
      saved = !changed || options.every((o) => o.voteCount == 0);
      final now = DateTime.now();
      return a.copyWith(
        timeOptions: options,
        timeVoteSettings: saved ? settings : null,
        timeVoteDuration: saved ? duration : null,
        timeVoteStartedAt: saved && changed ? now : null,
        timeVoteEndsAt: saved && changed ? now.add(duration.duration) : null,
      );
    });
    return saved;
  }

  @override
  Future<bool> editPlaceVote(
    String appointmentId, {
    required List<Place> places,
    required VoteSettings settings,
    required VoteDuration duration,
  }) async {
    await Future.delayed(_latency);
    var saved = true;
    _update(appointmentId, (a) {
      final options = [
        for (final (i, p) in places.indexed)
          a.placeOptions.where((o) => o.value.name == p.name).firstOrNull ?? PlaceOption(id: 'p$i-${p.name.hashCode}', value: p),
      ];
      final changed = !a.placeVoteSettings.sameAs(settings) || a.placeVoteDuration != duration;
      saved = !changed || options.every((o) => o.voteCount == 0);
      final now = DateTime.now();
      return a.copyWith(
        placeOptions: options,
        placeVoteSettings: saved ? settings : null,
        placeVoteDuration: saved ? duration : null,
        placeVoteStartedAt: saved && changed ? now : null,
        placeVoteEndsAt: saved && changed ? now.add(duration.duration) : null,
      );
    });
    return saved;
  }

  @override
  Future<void> closeTimeVote(String appointmentId) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) => a.copyWith(timeVoteClosed: true));
  }

  @override
  Future<void> closePlaceVote(String appointmentId) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) => a.copyWith(placeVoteClosed: true));
  }

  /// 시간·장소가 모두 정해졌으면 약속을 확정한다.
  Appointment _settle(Appointment a) =>
      a.confirmedTime != null && a.confirmedPlace != null ? a.copyWith(status: AppointmentStatus.confirmed) : a;

  @override
  Future<void> setPenalty(String appointmentId, {required String penalty, required int lateThresholdMinutes}) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) => a.copyWith(
          penalty: penalty,
          lateThresholdMinutes: lateThresholdMinutes,
          // 벌칙을 바꾸면 동의를 처음부터 다시 받는다. 정한 사람은 동의한 것으로 본다.
          penaltyAgreedIds: [me.id],
        ));
  }

  /// 목업은 메모리에 있는 값이 늘 최신이라 다시 받아올 것이 없다.
  @override
  Future<void> refreshVotes(String appointmentId) async {}

  @override
  Future<void> refresh() async {}

  @override
  Future<void> refreshAppointment(String appointmentId) async {}

  @override
  Future<void> setRegardless(String appointmentId, bool selected) async {
    _update(appointmentId, (a) {
      final regardless = [...a.regardlessIds.where((id) => id != me.id), if (selected) me.id];
      final voted = a.timeOptions.any((o) => o.votedBy(me.id)) || a.placeOptions.any((o) => o.votedBy(me.id));
      final joined = selected || voted || a.isHost(me.id);
      return a.copyWith(
        regardlessIds: regardless,
        // 서버와 같게: 상관없이 참여는 후보 투표와 함께 고를 수 없다.
        timeOptions: selected ? [for (final o in a.timeOptions) o.copyWith(voterIds: o.voterIds.where((id) => id != me.id).toList())] : null,
        placeOptions: selected ? [for (final o in a.placeOptions) o.copyWith(voterIds: o.voterIds.where((id) => id != me.id).toList())] : null,
        participants: joined
            ? (a.hasMember(me.id) ? a.participants : [...a.participants, me])
            : a.participants.where((p) => p.id != me.id).toList(),
      );
    });
  }

  @override
  Future<List<Place>> recommendPlaces({String? appointmentId, required String category}) async => [
        for (final (place, tags) in MockData.nearbyPlaces)
          if (category == '전체' || tags.contains(category)) place,
      ];

  /// 목업은 디자인 시안과 같은 흐림 28°C.
  @override
  Future<({double temperature, int code})?> weatherOf(String appointmentId) async => (temperature: 28.0, code: 3);

  /// 목업은 추천 장소 중 이름·분류에 검색어가 들어간 것.
  @override
  Future<({List<Place> places, String? attribution})> searchPlaces(String query, {GeoPoint? near}) async => (
        places: [
          for (final (place, _) in MockData.nearbyPlaces)
            if (place.name.contains(query) || place.category.contains(query)) place,
        ],
        attribution: null,
      );

  @override
  Future<void> confirm(String appointmentId) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) => a.copyWith(status: AppointmentStatus.confirmed, confirmedTime: a.time, confirmedPlace: a.place));
  }

  @override
  Future<void> complete(String appointmentId, {required int lateCount}) async {
    await Future.delayed(_latency);
    _update(appointmentId, (a) => a.copyWith(status: AppointmentStatus.completed, lateCount: lateCount));
  }

  /// 서버에서 받은 약속을 기존 목업 상태에 합친다.
  /// 서버가 아직 모르는 값(투표 현황)은 앱에 있던 값을 그대로 둔다. 사진은 서버 대표 이미지([Appointment.coverImageUrl])를 쓴다.
  void mergeServerAppointments(Iterable<Appointment> appointments) {
    for (final server in appointments) {
      final local = _items[server.id];
      // 서버가 방(roomId)을 알려주면 그 그룹에 넣는다. 모르면 앱에 있던 그룹, 그것도 없으면 첫 그룹.
      _items[server.id] = local == null
          ? server.copyWith(groupId: server.groupId ?? myGroups.firstOrNull?.id)
          : Appointment(
              id: server.id,
              name: server.name,
              template: server.template,
              // 참여자·방장은 서버가 늘 알려주므로 다시 읽을 때마다 서버 값으로 바꾼다(새로 들어온 사람 반영).
              hostId: server.hostId,
              inviteCode: local.inviteCode,
              participants: server.participants,
              status: server.status,
              timeOptions: local.timeOptions.isEmpty ? server.timeOptions : local.timeOptions,
              placeOptions: local.placeOptions.isEmpty ? server.placeOptions : local.placeOptions,
              confirmedTime: server.confirmedTime ?? local.confirmedTime,
              confirmedPlace: server.confirmedPlace ?? local.confirmedPlace,
              penalty: server.penalty ?? local.penalty,
              lateThresholdMinutes: server.penalty == null ? local.lateThresholdMinutes : server.lateThresholdMinutes,
              penaltyAgreedIds: local.penaltyAgreedIds,
              lateCount: local.lateCount,
              groupId: server.groupId ?? local.groupId,
              imageAsset: local.imageAsset,
              coverImageUrl: server.coverImageUrl,
              createdAt: local.createdAt,
              timeVoteSettings: local.timeVoteSettings,
              placeVoteSettings: local.placeVoteSettings,
              timeVoteClosed: local.timeVoteClosed,
              placeVoteClosed: local.placeVoteClosed,
              timeVoteDuration: local.timeVoteDuration,
              placeVoteDuration: local.placeVoteDuration,
              timeVoteStartedAt: local.timeVoteStartedAt,
              timeVoteEndsAt: local.timeVoteEndsAt,
              placeVoteStartedAt: local.placeVoteStartedAt,
              placeVoteEndsAt: local.placeVoteEndsAt,
              regardlessIds: local.regardlessIds,
              sharingMinutesBefore: server.sharingMinutesBefore,
              sharingMinutesAfter: server.sharingMinutesAfter,
            );
    }
    notifyListeners();
  }

  /// 로그아웃·계정 변경 때 앞 계정의 약속·그룹을 모두 지운다.
  @protected
  void clearAll() {
    _items.clear();
    _groups.clear();
    notifyListeners();
  }

  /// 서버에서 받은 방을 그룹으로 넣는다. 같은 id면 이름 등을 서버 값으로 바꾼다.
  @protected
  void mergeServerGroups(Iterable<Group> groups) {
    for (final g in groups) {
      _groups[g.id] = g;
    }
    notifyListeners();
  }

  /// 서버에서 받은 값으로 약속 하나를 바꾼다. [mergeServerAppointments]와 달리 앱에 있던 후보를 남기지 않는다.
  @protected
  void updateFromServer(String id, Appointment Function(Appointment) change) => _update(id, change);

  void _update(String id, Appointment Function(Appointment) change) {
    final current = _items[id];
    if (current == null) return;
    _items[id] = change(current);
    notifyListeners();
  }

  String _newInviteCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return List.generate(6, (_) => chars[_random.nextInt(chars.length)]).join();
  }
}
