import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../data/repositories/appointment_repository.dart';

/// 그룹 초대 링크를 복사한다. 약속 화면의 공유도 그 약속이 든 그룹으로 초대한다(팀 정책: 그룹 초대만).
Future<void> copyGroupInvite(BuildContext context, String? groupId) async {
  final repo = context.read<AppointmentRepository>();
  final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
  try {
    if (groupId == null) throw StateError('그룹이 없는 약속');
    final link = await repo.groupInviteLink(groupId);
    await Clipboard.setData(ClipboardData(text: link));
    messenger.showSnackBar(const SnackBar(content: Text('그룹 초대 링크를 복사했어요')));
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('초대 링크를 만들지 못했어요. 잠시 후 다시 시도해 주세요')));
  }
}
