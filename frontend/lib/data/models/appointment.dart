import '../../core/utils/date_text.dart';
import 'decision_template.dart';
import 'participant.dart';
import 'place.dart';
import 'vote_option.dart';
import 'vote_settings.dart';

enum AppointmentStatus { coordinating, confirmed, completed }

/// 약속 하나 = 방 하나.
class Appointment {
  const Appointment({
    required this.id,
    required this.name,
    required this.template,
    required this.hostId,
    required this.inviteCode,
    required this.participants,
    this.status = AppointmentStatus.coordinating,
    this.timeOptions = const [],
    this.placeOptions = const [],
    this.confirmedTime,
    this.confirmedPlace,
    this.penalty,
    this.lateThresholdMinutes = 10,
    this.penaltyAgreedIds = const [],
    this.lateCount = 0,
    this.groupId,
    this.imageAsset,
    this.coverImageUrl,
    this.createdAt,
    this.timeVoteSettings = const VoteSettings(),
    this.placeVoteSettings = const VoteSettings(),
    this.timeVoteClosed = false,
    this.placeVoteClosed = false,
    this.timeVoteDuration = VoteDuration.min30,
    this.placeVoteDuration = VoteDuration.min30,
    this.timeVoteStartedAt,
    this.timeVoteEndsAt,
    this.placeVoteStartedAt,
    this.placeVoteEndsAt,
    this.regardlessIds = const [],
    this.sharingMinutesBefore = 30,
    this.sharingMinutesAfter = 30,
  });

  final String id;
  final String name;
  final DecisionTemplate template;
  final String hostId;
  final String inviteCode;
  final List<Participant> participants;
  final AppointmentStatus status;

  /// 투표 후보. 투표하지 않는 항목은 후보가 1개(=주최자가 정한 값)다.
  final List<TimeOption> timeOptions;
  final List<PlaceOption> placeOptions;

  final DateTime? confirmedTime;
  final Place? confirmedPlace;

  /// 지각 벌칙. null이면 아직 안 정함, '벌칙 없음'도 하나의 값.
  final String? penalty;
  final int lateThresholdMinutes;
  final List<String> penaltyAgreedIds;

  /// 지난 약속의 지각자 수.
  final int lateCount;

  /// 이 약속이 들어 있는 그룹(폴더). 서버에 그룹 API가 생기기 전에는 앱에서만 정한다.
  final String? groupId;

  /// 약속 썸네일 (앱 번들 이미지).
  final String? imageAsset;

  /// 서버 대표 이미지(`coverImageUrl`). 서버에 올린 사진이라 [ServerImage]로 토큰을 붙여 읽는다. 없으면 null.
  final String? coverImageUrl;

  /// 그룹 안 "최근 만든 순" 정렬에 쓴다.
  final DateTime? createdAt;

  /// 시간 투표 설정 (복수선택·익명·후보 추가 허용).
  final VoteSettings timeVoteSettings;

  /// 장소 투표 설정.
  final VoteSettings placeVoteSettings;

  /// 약속장이 "투표 종료하기"를 눌렀다. 확정하기 전까지 "확정대기 중"으로 보여준다.
  final bool timeVoteClosed;
  final bool placeVoteClosed;

  /// 투표 진행 시간. 시간·장소 투표가 따로 정한다(백엔드 `PUT /polls/{type}`·디자인과 같음).
  final VoteDuration timeVoteDuration;
  final VoteDuration placeVoteDuration;

  /// 투표를 연(설정을 저장한) 시각과 마감 시각. 섹션 제목 아래 "방금 전 · 30분 후 종료"에 쓴다. 설정 전이면 null.
  final DateTime? timeVoteStartedAt;
  final DateTime? timeVoteEndsAt;
  final DateTime? placeVoteStartedAt;
  final DateTime? placeVoteEndsAt;

  /// 시간·장소 상관없이 참여한 사람. 투표하지 않아도 참여자다(서버에서는 후보 투표와 함께 고를 수 없다).
  final List<String> regardlessIds;

  /// 위치 공유 창: 약속 [sharingMinutesBefore]분 전부터 [sharingMinutesAfter]분 후까지.
  /// 서버 `locationSharing`(startMinutesBefore·maxMinutesAfter)을 따르고, 기본은 서버와 같은 전후 30분이다.
  /// 창 밖에서는 서버가 위치·지도·도착 요청을 거절한다.
  final int sharingMinutesBefore;
  final int sharingMinutesAfter;

  /// "약속 30분 전부터 30분 후까지"
  String get sharingWindowText => '약속 ${DateText.minutes(sharingMinutesBefore)} 전부터 ${DateText.minutes(sharingMinutesAfter)} 후까지';

  DateTime? get sharingStartsAt => confirmedTime?.subtract(Duration(minutes: sharingMinutesBefore));
  DateTime? get sharingEndsAt => confirmedTime?.add(Duration(minutes: sharingMinutesAfter));

  bool get isCoordinating => status == AppointmentStatus.coordinating;
  bool get isConfirmed => status == AppointmentStatus.confirmed;
  bool get isCompleted => status == AppointmentStatus.completed;

  bool isHost(String userId) => hostId == userId;
  /// 실제로 참여한 사람인지. 방 멤버는 참여 전에도 약속을 볼 수 있고, 투표하거나 상관없이 참여하면 참여자가 된다.
  bool hasMember(String userId) => participants.any((p) => p.id == userId);

  /// 시간·장소를 투표로 정하는 중인지. 둘 중 하나라도 아직 안 정해졌으면 true.
  bool get isVotingTime => isCoordinating && confirmedTime == null;
  bool get isVotingPlace => isCoordinating && confirmedPlace == null;

  /// 투표는 끝났고 약속장의 확정을 기다리는 중.
  bool get awaitsTimeConfirm => isVotingTime && timeVoteClosed;
  bool get awaitsPlaceConfirm => isVotingPlace && placeVoteClosed;

  /// 투표 중 후보를 더할 수 있는지. "선택항목 추가 허용"이 꺼져 있으면 약속장만 더한다.
  bool canAddTimeOption(String userId) => isHost(userId) || timeVoteSettings.allowAdd;

  /// 장소 투표가 아직 없으면 누구나 첫 후보를 올릴 수 있다.
  bool canAddPlaceOption(String userId) => isHost(userId) || placeOptions.isEmpty || placeVoteSettings.allowAdd;

  /// 이 후보 목록에 아직 한 표도 안 던진 사람 수.
  int pendingVotersOf<T>(List<VoteOption<T>> options) {
    final voted = options.expand((o) => o.voterIds).toSet();
    return participants.where((p) => !voted.contains(p.id)).length;
  }

  /// 확정 전이면 현재 1위 후보를 보여준다.
  DateTime? get time => confirmedTime ?? _leader(timeOptions)?.value;
  Place? get place => confirmedPlace ?? _leader(placeOptions)?.value;

  /// 투표가 필요한 항목에 아직 한 표도 안 던진 사람 수.
  int get pendingVoterCount {
    if (!isCoordinating || !template.hasVote) return 0;
    final voted = <String>{
      if (template.votesTime) ...timeOptions.expand((o) => o.voterIds),
      if (template.votesPlace) ...placeOptions.expand((o) => o.voterIds),
    };
    return participants.where((p) => !voted.contains(p.id)).length;
  }

  /// 지금이 위치 공유 창([sharingStartsAt]~[sharingEndsAt]) 안인지.
  bool isSharingLocation(DateTime now) {
    final start = sharingStartsAt, end = sharingEndsAt;
    if (!isConfirmed || start == null || end == null) return false;
    return !now.isBefore(start) && now.isBefore(end);
  }

  static VoteOption<T>? _leader<T>(List<VoteOption<T>> options) {
    if (options.isEmpty) return null;
    return options.reduce((a, b) => b.voteCount > a.voteCount ? b : a);
  }

  Appointment copyWith({
    String? name,
    List<Participant>? participants,
    AppointmentStatus? status,
    List<TimeOption>? timeOptions,
    List<PlaceOption>? placeOptions,
    DateTime? confirmedTime,
    Place? confirmedPlace,
    String? penalty,
    int? lateThresholdMinutes,
    List<String>? penaltyAgreedIds,
    int? lateCount,
    String? groupId,
    String? imageAsset,
    String? coverImageUrl,
    // 대표사진을 없애고 기본 그림으로 되돌린다. coverImageUrl의 null은 "그대로"라는 뜻이라 따로 받는다.
    bool clearCover = false,
    VoteSettings? timeVoteSettings,
    VoteSettings? placeVoteSettings,
    bool? timeVoteClosed,
    bool? placeVoteClosed,
    VoteDuration? timeVoteDuration,
    VoteDuration? placeVoteDuration,
    DateTime? timeVoteStartedAt,
    DateTime? timeVoteEndsAt,
    DateTime? placeVoteStartedAt,
    DateTime? placeVoteEndsAt,
    List<String>? regardlessIds,
  }) =>
      Appointment(
        id: id,
        name: name ?? this.name,
        template: template,
        hostId: hostId,
        inviteCode: inviteCode,
        participants: participants ?? this.participants,
        status: status ?? this.status,
        timeOptions: timeOptions ?? this.timeOptions,
        placeOptions: placeOptions ?? this.placeOptions,
        confirmedTime: confirmedTime ?? this.confirmedTime,
        confirmedPlace: confirmedPlace ?? this.confirmedPlace,
        penalty: penalty ?? this.penalty,
        lateThresholdMinutes: lateThresholdMinutes ?? this.lateThresholdMinutes,
        penaltyAgreedIds: penaltyAgreedIds ?? this.penaltyAgreedIds,
        lateCount: lateCount ?? this.lateCount,
        groupId: groupId ?? this.groupId,
        imageAsset: imageAsset ?? this.imageAsset,
        coverImageUrl: clearCover ? null : coverImageUrl ?? this.coverImageUrl,
        createdAt: createdAt,
        timeVoteSettings: timeVoteSettings ?? this.timeVoteSettings,
        placeVoteSettings: placeVoteSettings ?? this.placeVoteSettings,
        timeVoteClosed: timeVoteClosed ?? this.timeVoteClosed,
        placeVoteClosed: placeVoteClosed ?? this.placeVoteClosed,
        timeVoteDuration: timeVoteDuration ?? this.timeVoteDuration,
        placeVoteDuration: placeVoteDuration ?? this.placeVoteDuration,
        timeVoteStartedAt: timeVoteStartedAt ?? this.timeVoteStartedAt,
        timeVoteEndsAt: timeVoteEndsAt ?? this.timeVoteEndsAt,
        placeVoteStartedAt: placeVoteStartedAt ?? this.placeVoteStartedAt,
        placeVoteEndsAt: placeVoteEndsAt ?? this.placeVoteEndsAt,
        regardlessIds: regardlessIds ?? this.regardlessIds,
        sharingMinutesBefore: sharingMinutesBefore,
        sharingMinutesAfter: sharingMinutesAfter,
      );
}
