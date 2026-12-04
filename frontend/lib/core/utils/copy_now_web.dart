import 'package:web/web.dart' as web;

/// 숨긴 textarea에 글자를 넣고 선택해 브라우저 예전 복사(`execCommand('copy')`)를 부른다.
/// 클립보드 API가 없는 http 주소와 iOS Safari에서도, 탭 처리 안에서 바로 부르면 복사된다.
bool copyTextNow(String text) {
  final body = web.document.body;
  if (body == null) return false;
  final area = web.document.createElement('textarea') as web.HTMLTextAreaElement
    ..value = text
    ..readOnly = true;
  // 화면에 보이지 않게 두되, iOS가 확대하지 않도록 글자 크기는 16px.
  area.style
    ..position = 'fixed'
    ..top = '0'
    ..left = '0'
    ..opacity = '0'
    ..fontSize = '16px';
  body.append(area);
  try {
    area
      ..focus()
      ..select()
      ..setSelectionRange(0, text.length);
    return web.document.execCommand('copy');
  } catch (_) {
    return false;
  } finally {
    area.remove();
  }
}
