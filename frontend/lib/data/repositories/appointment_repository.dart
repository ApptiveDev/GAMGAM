import 'package:flutter/foundation.dart';

import '../models/appointment.dart';
import '../models/decision_template.dart';
import '../models/geo_point.dart';
import '../models/group.dart';
import '../models/participant.dart';
import '../models/place.dart';
import '../models/vote_settings.dart';

/// 화면은 이 인터페이스만 안다.
/// 서버에 있는 기능은 [ApiAppointmentRepository]가, 아직 없는 기능은 [MockAppointmentRepository]가 맡는다.
///
/// 읽기는 캐시된 값을 동기로, 쓰기는 서버 호출을 가정해 Future로 둔다.
/// 목록을 서버에서 읽는 상태. 화면은 불러오는 중·실패(다시 시도)를 정상적인 빈 목록과 구분해 보여준다.
enum LoadStatus { loading, ready, failed }

abstract class AppointmentRepository extends ChangeNotifier {
  /// 로그인한 사용자.
  Participant get me;

  /// 마지막 목록 읽기 결과. 목업은 늘 [LoadStatus.ready].
  LoadStatus get loadStatus => LoadStatus.ready;

  /// 내가 들어가 있는 그룹(폴더), 만든 순서대로.
  List<Group> get myGroups;

  Group? findGroup(String id);

  /// 그룹 안의 내 약속.
  List<Appointment> appointmentsIn(String groupId);

  /// 내가 참여 중인 약속 (최신 상태).
  List<Appointment> get myAppointments;

  Appointment? findById(String id);
  Appointment? findByInviteCode(String code);

  /// 내 그룹·약속 목록을 다시 받아온다. 다른 사람이 만든 약속이나 새 참여자를 앱 재시작 없이 보여준다.
  Future<void> refresh();

  /// 약속 하나를 서버에서 다시 읽는다(`GET /appointments/{id}`). 주소로 바로 들어와 목록에 없을 때도 쓴다.
  Future<void> refreshAppointment(String appointmentId);

  /// 시간·장소 상관없이 참여하기. 고르면 내 후보 투표는 지워지고 참여자가 된다.
  Future<void> setRegardless(String appointmentId, bool selected);

  /// 약속 상세를 열 때 투표 현황(후보·득표·투표 설정·마감 상태)을 다시 받아온다.
  Future<void> refreshVotes(String appointmentId);

  /// 확정 장소의 현재 날씨. 기온은 섭씨, code는 WMO 날씨 코드. 약속 시각의 예보가 아니다.
  /// 장소에 좌표가 없거나 날씨를 받아오지 못하면 null.
  Future<({double temperature, int code})?> weatherOf(String appointmentId);

  /// 추천 장소 페이지의 분류별 장소. "전체"는 약속 상세의 추천 목록에 쓴다.
  /// 분류별 장소. [appointmentId]가 있으면 같은 방에서 갔던 장소도 섞는다.
  /// 서버 추천이 없으면 빈 목록이고, 불러오지 못하면 예외를 던진다.
  Future<List<Place>> recommendPlaces({String? appointmentId, required String category});

  /// 장소·주소 검색(카카오). [near]가 있으면 그 근처부터 찾는다.
  /// [attribution]은 데이터 출처로, 결과와 함께 화면에 보여줘야 한다. 서버 검색 기능이 꺼져 있으면 예외(503).
  Future<({List<Place> places, String? attribution})> searchPlaces(String query, {GeoPoint? near});

  /// 초대 링크 (카카오톡 공유, 복사용).
  String inviteLink(Appointment appointment);

  Future<Group> createGroup(String name);

  /// 그룹 초대 링크. 팀 정책상 약속이 아니라 그룹(방)으로만 초대한다.
  Future<String> groupInviteLink(String groupId);

  /// 그룹 초대 코드로 들어가고 그 그룹 id를 돌려준다. 이미 들어가 있어도 성공이다.
  /// 잘못됐거나 재발급으로 폐기된 코드면 예외를 던진다.
  Future<String> joinGroup(String inviteCode);

  /// 이름만 정해서 그룹 안에 약속을 만든다. 시간·장소는 약속 상세에서 투표로 정한다.
  Future<Appointment> createAppointment({required String groupId, required String name});

  /// 템플릿·후보를 한 번에 넣어 만드는 기존 방식. 서버 POST /api/v1/appointments 와 같은 모양이다.
  Future<Appointment> create({
    required String name,
    required DecisionTemplate template,
    required List<DateTime> times,
    required List<Place> places,
  });

  Future<void> rename(String appointmentId, String name);

  /// 약속 대표사진 바꾸기(약속장만). [photo]가 null이면 기본 그림으로 되돌린다.
  Future<void> setCoverPhoto(String appointmentId, Uint8List? photo);

  /// 투표와 관계없이 약속에 참여한다. 이미 참여 중이어도 성공이다.
  Future<void> join(String appointmentId);

  /// 투표하기. 시간은 여러 개, 장소는 한 곳만 고른다.
  Future<void> voteTimes(String appointmentId, Set<String> optionIds);
  Future<void> votePlace(String appointmentId, String optionId);

  /// 다시 투표하기 — 내 표만 지운다.
  Future<void> clearMyTimeVotes(String appointmentId);
  Future<void> clearMyPlaceVotes(String appointmentId);

  Future<void> addTimeOption(String appointmentId, DateTime time);

  /// 시간 확정(약속장만). 서버 확정 API는 후보 id만 받는다.
  /// - 확정하기 페이지: 투표가 마감돼 후보를 더할 수 없으므로 기존 후보만 고른다 → 그 id로 확정.
  /// - "바로 정하기": 투표를 열지 않아 후보가 없다 → 후보로 추가해 받은 id로 확정.
  Future<void> decideTime(String appointmentId, DateTime time);

  /// 시간 "투표로 정하기" — 후보와 투표 설정을 한 번에 올려 투표를 연다.
  Future<void> startTimeVote(
    String appointmentId, {
    required List<DateTime> times,
    required VoteSettings settings,
    required VoteDuration duration,
  });
  Future<void> addPlaceOption(String appointmentId, Place place);

  /// 장소 "투표로 정하기" — 후보와 투표 설정을 한 번에 올려 투표를 연다.
  Future<void> startPlaceVote(
    String appointmentId, {
    required List<Place> places,
    required VoteSettings settings,
    required VoteDuration duration,
  });

  /// 장소 확정(약속장만). 서버 확정 API는 후보 id만 받는다.
  /// - 확정하기 페이지: 투표가 마감돼 후보를 더할 수 없으므로 기존 후보만 고른다 → 그 id로 확정.
  /// - "바로 정하기": 투표를 열지 않아 후보가 없다 → 후보로 추가해 받은 id로 확정.
  /// 이름이 같아도 좌표가 다르면 다른 후보다(서버 중복 기준과 같다).
  Future<void> decidePlace(String appointmentId, Place place);

  /// 시간·장소 투표 수정하기(약속장만, 마감 전). 고친 뒤의 후보 목록과 설정을 통째로 받는다.
  /// 전과 같은 후보는 표를 그대로 두고, 없어진 후보는 지우고, 새 후보는 더한다.
  /// 투표 설정은 이미 표가 있으면 바꿀 수 없다(서버 409). 그때는 후보만 고치고 false를 돌려준다.
  Future<bool> editTimeVote(
    String appointmentId, {
    required List<DateTime> times,
    required VoteSettings settings,
    required VoteDuration duration,
  });
  Future<bool> editPlaceVote(
    String appointmentId, {
    required List<Place> places,
    required VoteSettings settings,
    required VoteDuration duration,
  });

  /// 투표 종료하기(약속장만) — 더 받지 않고 "확정대기 중"이 된다.
  /// 확정은 약속장이 확정하기 페이지에서 고른 값으로 [decideTime]·[decidePlace]를 불러 한다.
  /// 시간·장소가 모두 정해지면 약속이 확정된다.
  Future<void> closeTimeVote(String appointmentId);
  Future<void> closePlaceVote(String appointmentId);

  Future<void> setPenalty(String appointmentId, {required String penalty, required int lateThresholdMinutes});

  /// 1위 후보로 확정. 방장만 할 수 있다.
  Future<void> confirm(String appointmentId);

  /// 09 "정산 완료" — 모두 도착한 약속을 지난 약속으로 넘긴다.
  Future<void> complete(String appointmentId, {required int lateCount});
}
