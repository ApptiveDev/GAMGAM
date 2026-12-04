import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/appointment_repository.dart';
import '../../theme/gam_colors.dart';
import '../../theme/gam_text.dart';

/// 약속·그룹 목록 위에 붙이는 읽기 상태 줄. 정상(빈 목록 포함)이면 아무것도 그리지 않는다.
/// - 불러오는 중: 작은 동그라미
/// - 실패: "약속을 불러오지 못했어요" + 다시 시도 (서버가 꺼졌거나 연결이 끊김)
class LoadStatusBar extends StatelessWidget {
  const LoadStatusBar({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<AppointmentRepository>();
    return switch (repo.loadStatus) {
      LoadStatus.ready => const SizedBox.shrink(),
      LoadStatus.loading => const Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: GamColors.text400))),
        ),
      LoadStatus.failed => Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(children: [
            Expanded(child: Text('약속을 불러오지 못했어요', style: GamText.body14.copyWith(color: GamColors.text600))),
            TextButton(onPressed: repo.refresh, child: Text('다시 시도', style: GamText.body14.copyWith(color: GamColors.text900))),
          ]),
        ),
    };
  }
}
