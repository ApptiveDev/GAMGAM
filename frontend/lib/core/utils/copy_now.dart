/// 버튼을 누른 바로 그 순간에 글자를 복사한다. 웹에서만 동작하고, 그 밖에서는 false.
///
/// http 개발 주소(휴대폰에서 PC IP로 접속)에서는 브라우저가 클립보드 API를 막고, Flutter의 Clipboard는
/// 비동기라 누른 순간이 지나 대체 복사도 실패한다. 웹에서는 탭 처리 안에서 바로 불러야 성공한다.
library;

export 'copy_now_stub.dart' if (dart.library.js_interop) 'copy_now_web.dart';
