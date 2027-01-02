import 'package:flutter/material.dart';

import '../../theme/gam_colors.dart';

/// 눌러서 바꿀 수 있는 사진. 오른쪽 아래에 카메라 표시를 얹고, [busy]면 사진 위에 진행 표시를 띄운다.
class PhotoEdit extends StatelessWidget {
  const PhotoEdit({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.busy = false,
    this.badgeOffset = Offset.zero,
  });

  /// 마우스를 올리거나 화면 읽기를 쓸 때 나오는 이름.
  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final bool busy;

  /// 카메라 표시를 사진의 오른쪽 아래 모서리에서 밖으로 내보내는 거리.
  final Offset badgeOffset;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: label,
        child: Semantics(
          button: true,
          enabled: !busy,
          child: MouseRegion(
            cursor: busy ? SystemMouseCursors.basic : SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: busy ? null : onTap,
              child: Stack(clipBehavior: Clip.none, children: [
                child,
                if (busy)
                  const Positioned.fill(
                    child: Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.4, color: GamColors.pink))),
                  ),
                Positioned(
                  right: -badgeOffset.dx,
                  bottom: -badgeOffset.dy,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: GamColors.cardOutline),
                    ),
                    child: const Icon(Icons.photo_camera_outlined, size: 16, color: GamColors.text800),
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// 프로필 사진 동그라미(81). 내정보 상단·프로필 수정·가입 화면이 같이 쓴다.
class ProfileCircle extends StatelessWidget {
  const ProfileCircle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: 81,
        height: 81,
        clipBehavior: Clip.antiAlias,
        decoration: const BoxDecoration(shape: BoxShape.circle, color: GamColors.surface),
        foregroundDecoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: GamColors.text800)),
        child: child,
      );
}
