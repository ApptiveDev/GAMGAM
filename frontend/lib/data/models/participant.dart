class Participant {
  const Participant({required this.id, required this.name, this.hasApp = true, this.avatarAsset, this.avatarUrl});

  final String id;
  final String name;

  /// 웹 링크로만 들어와서 아직 앱이 없는 참여자. 05 확정 화면의 설치 현황에 쓴다.
  final bool hasApp;

  /// 프로필 사진 (앱 번들 이미지). 없으면 이름 첫 글자를 보여준다.
  final String? avatarAsset;

  /// 서버 프로필 사진(`avatarUrl`). 없으면 null.
  final String? avatarUrl;

  /// 아바타 원 안에 들어가는 한 글자.
  String get initial => name.isEmpty ? '?' : String.fromCharCode(name.runes.first);
}
