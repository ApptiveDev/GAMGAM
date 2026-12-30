/// 앱에서 여는 바깥 주소. 비어 있으면 화면에서 "준비 중" 안내를 띄운다.
abstract final class AppLinks {
  /// "[GAMGAM] 의견 보내기" 구글폼. 지금은 오류신고와 기능 피드백이 같은 폼을 쓴다.
  static const _opinionForm = 'https://docs.google.com/forms/d/e/1FAIpQLSeANHM46mdcxYzl0qWEbPXV9u3W4SVm8fmTlc2pAFcXQmypog/viewform';

  /// 내정보 › 오류신고.
  static const errorReport = _opinionForm;

  /// 내정보 › 기능 피드백.
  static const feedback = _opinionForm;
}
