import 'dart:typed_data';

import 'package:gal/gal.dart';

/// 앱: 사진 앨범에 저장한다. 권한이 없으면 [Gal]이 먼저 묻고, 거절하면 [GalException]을 던진다.
Future<void> saveStoryImage(Uint8List png, String name) => Gal.putImageBytes(png, name: name);

/// 앱은 사진 앨범에 저장한다.
const storySavedMessage = '사진에 저장했어요';
