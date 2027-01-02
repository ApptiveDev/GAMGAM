import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

/// 앨범에서 사진 한 장을 골라 서버에 올릴 JPG로 돌려준다. 고르지 않았거나 열 수 없는 사진이면 null.
/// 열 수 없는 사진이면 안내도 띄운다.
Future<Uint8List?> pickPhoto(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      // 아주 큰 사진을 그대로 펼치면 메모리를 많이 쓰므로 고를 때 한 번 줄인다.
      maxWidth: 2048,
      maxHeight: 2048,
      // 위치 같은 사진 정보는 쓰지 않는다. 끄면 iOS가 앨범 전체 권한을 묻지 않는다.
      requestFullMetadata: false,
    );
    return file == null ? null : await toUploadJpeg(await file.readAsBytes());
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('사진을 불러오지 못했어요. 다른 사진으로 다시 시도해 주세요')));
    return null;
  }
}

/// 긴 변의 최대 길이. 화면에서 가장 크게 쓰는 곳(폭 430)의 약 3배다.
const _maxSide = 1280;

/// 서버는 5MB까지 받지만, 앞단 Nginx의 기본 제한(1MB)에도 걸리지 않게 한다.
const _maxBytes = 900 * 1024;

/// 사진을 똑바로 세우고 줄여 JPG로 만든다.
/// 서버는 사진을 다시 저장하며 회전 정보(EXIF)를 버리므로, 그대로 올리면 휴대폰으로 찍은 세로 사진이 눕는다.
/// Flutter가 사진을 열 때 회전을 적용하므로 연 그림을 새로 그려서 보낸다.
Future<Uint8List> toUploadJpeg(Uint8List source) async {
  final codec = await ui.instantiateImageCodec(source);
  final original = (await codec.getNextFrame()).image;
  codec.dispose();

  final scale = min(1.0, _maxSide / max(original.width, original.height));
  final width = max(1, (original.width * scale).round());
  final height = max(1, (original.height * scale).round());
  final target = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());

  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    // JPG에는 투명이 없어서 투명한 PNG는 흰 바탕에 그린다.
    ..drawRect(target, Paint()..color = Colors.white)
    ..drawImageRect(
      original,
      Rect.fromLTWH(0, 0, original.width.toDouble(), original.height.toDouble()),
      target,
      Paint()..filterQuality = FilterQuality.medium,
    );
  final picture = recorder.endRecording();
  final resized = await picture.toImage(width, height);
  final pixels = await resized.toByteData(format: ui.ImageByteFormat.rawRgba);
  original.dispose();
  picture.dispose();
  resized.dispose();

  // 압축은 오래 걸려서 화면이 멈추지 않게 따로 돌린다(웹은 같은 곳에서 돈다).
  return compute(_encode, (width: width, height: height, rgba: pixels!.buffer.asUint8List()));
}

Uint8List _encode(({int width, int height, Uint8List rgba}) photo) {
  final image = img.Image.fromBytes(
    width: photo.width,
    height: photo.height,
    bytes: photo.rgba.buffer,
    bytesOffset: photo.rgba.offsetInBytes,
    numChannels: 4,
  );
  var quality = 85;
  var jpeg = img.encodeJpg(image, quality: quality);
  while (jpeg.length > _maxBytes && quality > 40) {
    quality -= 15;
    jpeg = img.encodeJpg(image, quality: quality);
  }
  return jpeg;
}
