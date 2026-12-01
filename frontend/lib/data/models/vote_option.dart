import 'place.dart';

/// 시간·장소 투표 후보 하나.
class VoteOption<T> {
  const VoteOption({required this.id, required this.value, this.voterIds = const [], int? voteCount}) : _voteCount = voteCount;

  final String id;
  final T value;

  /// 투표한 사람. 익명 투표면 서버가 숨겨서 비어 있거나 나만 들어 있다.
  final List<String> voterIds;

  /// 서버가 센 득표 수. 익명 투표는 [voterIds]로 셀 수 없어서 이 값을 쓴다. 목업은 null.
  final int? _voteCount;

  int get voteCount => _voteCount ?? voterIds.length;
  bool votedBy(String userId) => voterIds.contains(userId);

  /// 투표자가 바뀌면 서버가 센 수는 더 맞지 않으니 버리고 [voterIds]로 다시 센다.
  VoteOption<T> copyWith({List<String>? voterIds}) =>
      VoteOption(id: id, value: value, voterIds: voterIds ?? this.voterIds, voteCount: voterIds == null ? _voteCount : null);
}

typedef TimeOption = VoteOption<DateTime>;
typedef PlaceOption = VoteOption<Place>;
