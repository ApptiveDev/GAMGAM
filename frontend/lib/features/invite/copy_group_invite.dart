import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../data/repositories/appointment_repository.dart';

/// 그룹 초대 링크를 복사한다. 약속 화면의 공유도 그 약속이 든 그룹으로 초대한다(팀 정책: 그룹 초대만).
Future<void> copyGroupInvite(BuildContext context, String? groupId) async {
  final repo = context.read<AppointmentRepository>();
  final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
  final String link;
  try {
    if (groupId == null) throw StateError('그룹이 없는 약속');
    link = await repo.groupInviteLink(groupId);
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('초대 링크를 만들지 못했어요. 잠시 후 다시 시도해 주세요')));
    return;
  }
  try {
    await Clipboard.setData(ClipboardData(text: link));
    messenger.showSnackBar(const SnackBar(content: Text('그룹 초대 링크를 복사했어요')));
  } catch (_) {
    // 웹에서 https가 아닌 주소(개발용 IP 등)는 클립보드가 막혀 있고, 링크를 받아 오느라 누른 순간이 지나
    // 대체 복사도 실패한다. 링크를 보여주고 새로 누르는 "복사" 버튼으로 다시 복사하게 한다.
    if (context.mounted) await _showLink(context, link);
  }
}

Future<void> _showLink(BuildContext context, String link) => showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('그룹 초대 링크'),
        content: SelectableText(link),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(), child: const Text('닫기')),
          TextButton(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final navigator = Navigator.of(dialog);
              try {
                await Clipboard.setData(ClipboardData(text: link));
                messenger.showSnackBar(const SnackBar(content: Text('그룹 초대 링크를 복사했어요')));
                navigator.pop();
              } catch (_) {
                messenger.showSnackBar(const SnackBar(content: Text('복사하지 못했어요. 링크를 길게 눌러 직접 복사해 주세요')));
              }
            },
            child: const Text('복사'),
          ),
        ],
      ),
    );
