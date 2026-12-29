import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/models/appointment.dart';
import '../../../data/models/participant.dart';
import '../../../data/repositories/api_appointment_repository.dart';
import '../../../data/repositories/appointment_repository.dart';

/// 서버에 올린 사진. 로그인 토큰을 붙여 읽고([ApiClient.imageBytes]), 없거나 못 읽으면 [fallback] 그림을 보여준다.
/// 한 번 읽은 사진은 앱을 켜 둔 동안 기억해서 화면을 다시 그려도 깜빡이지 않는다.
class ServerImage extends StatefulWidget {
  const ServerImage({super.key, required this.url, required this.fallback, this.fit = BoxFit.cover});

  final String? url;

  /// 앱 번들 그림 경로.
  final String fallback;
  final BoxFit fit;

  /// 대표 이미지가 없을 때 쓰는 디자인 기본 그림(쥐).
  static const defaultCover = 'assets/figma/default_cover.png';

  /// 프로필 사진이 없을 때 쓰는 디자인 기본 그림(고양이 스티커).
  static const defaultAvatar = 'assets/figma/default_avatar.png';

  static final _cache = <String, Future<Uint8List>>{};

  /// 스토리를 이미지로 저장하기 전에 사진을 미리 읽어 둔다. 실패해도 기본 그림으로 그리므로 오류는 버린다.
  static Future<void> preload(BuildContext context, Iterable<String?> urls) {
    final repository = context.read<AppointmentRepository>();
    return Future.wait([
      for (final url in urls.nonNulls) _load(repository, url).then((_) {}, onError: (_) {}),
    ]);
  }

  static Future<Uint8List> _load(AppointmentRepository repository, String url) {
    if (repository is! ApiAppointmentRepository) return Future.error(StateError('서버에 연결하지 않았어요'));
    return _cache[url] ??= repository.client.imageBytes(url)..catchError((Object _) {
      // 다음에 다시 시도한다.
      _cache.remove(url);
      return Uint8List(0);
    });
  }

  @override
  State<ServerImage> createState() => _ServerImageState();
}

class _ServerImageState extends State<ServerImage> {
  Future<Uint8List>? _bytes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bytes ??= _start();
  }

  @override
  void didUpdateWidget(ServerImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _bytes = _start();
  }

  Future<Uint8List>? _start() {
    final url = widget.url;
    return url == null ? null : ServerImage._load(context.read<AppointmentRepository>(), url);
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Image.asset(widget.fallback, fit: widget.fit);
    final bytes = _bytes;
    if (bytes == null) return fallback;
    return FutureBuilder<Uint8List>(
      future: bytes,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (snapshot.hasError || (snapshot.connectionState == ConnectionState.done && (data == null || data.isEmpty))) return fallback;
        if (data == null) return const SizedBox.expand();
        return Image.memory(data, fit: widget.fit, gaplessPlayback: true, errorBuilder: (_, __, ___) => fallback);
      },
    );
  }
}

/// 약속 대표 이미지. 서버 사진 → 앱 번들 사진 → 기본 쥐 그림 순으로 쓴다.
class CoverImage extends StatelessWidget {
  const CoverImage(this.appointment, {super.key});

  final Appointment appointment;

  @override
  Widget build(BuildContext context) =>
      ServerImage(url: appointment.coverImageUrl, fallback: appointment.imageAsset ?? ServerImage.defaultCover);
}

/// 원 안의 프로필 사진. 서버 사진 → 앱 번들 사진 → 기본 고양이 스티커 순으로 쓴다.
class ProfileImage extends StatelessWidget {
  const ProfileImage(this.participant, {super.key});

  final Participant participant;

  @override
  Widget build(BuildContext context) {
    final asset = participant.avatarAsset;
    if (participant.avatarUrl == null && asset != null) return Image.asset(asset, fit: BoxFit.cover);
    return ServerImage(url: participant.avatarUrl, fallback: ServerImage.defaultAvatar);
  }
}
