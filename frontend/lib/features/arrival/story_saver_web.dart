import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// 웹: 사진 앨범이 없으니 PNG 파일로 내려받는다.
Future<void> saveStoryImage(Uint8List png, String name) async {
  final blob = web.Blob([png.toJS].toJS, web.BlobPropertyBag(type: 'image/png'));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = '$name.png';
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
}

/// 웹은 파일로 내려받는다.
const storySavedMessage = '이미지를 내려받았어요';
