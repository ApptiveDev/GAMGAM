import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/utils/copy_now.dart';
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
    // 웹은 먼저 바로 복사를 시도한다(링크를 받는 사이 누른 순간이 지나면 실패할 수 있다).
    if (!copyTextNow(link)) await Clipboard.setData(ClipboardData(text: link));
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
        content: _LinkField(link: link),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialog).pop(), child: const Text('닫기')),
          TextButton(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              final navigator = Navigator.of(dialog);
              // 누른 순간 바로 복사해야 http 주소·iOS Safari에서도 된다. await보다 먼저 부른다.
              if (copyTextNow(link)) {
                messenger.showSnackBar(const SnackBar(content: Text('그룹 초대 링크를 복사했어요')));
                navigator.pop();
                return;
              }
              try {
                await Clipboard.setData(ClipboardData(text: link));
                messenger.showSnackBar(const SnackBar(content: Text('그룹 초대 링크를 복사했어요')));
                navigator.pop();
              } catch (_) {
                messenger.showSnackBar(const SnackBar(content: Text('복사하지 못했어요. 링크 칸을 길게 눌러 복사해 주세요')));
              }
            },
            child: const Text('복사'),
          ),
        ],
      ),
    );

/// 링크를 담은 읽기 전용 입력칸. 누르면 링크 전체가 선택된다.
/// 글자를 손으로 고르다 끝이 잘리는 일을 막고(잘린 코드는 "만료"로 거절된다), 클립보드가 막힌 http 개발 주소에서도
/// 브라우저 자체의 복사(길게 누르기·Ctrl+C)로 옮길 수 있게 한다.
class _LinkField extends StatefulWidget {
  const _LinkField({required this.link});

  final String link;

  @override
  State<_LinkField> createState() => _LinkFieldState();
}

class _LinkFieldState extends State<_LinkField> {
  late final _controller = TextEditingController(text: widget.link);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _selectAll() => _controller.selection = TextSelection(baseOffset: 0, extentOffset: widget.link.length);

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          controller: _controller,
          readOnly: true,
          autofocus: true,
          minLines: 1,
          maxLines: 4,
          style: const TextStyle(fontSize: 13),
          decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
          onTap: _selectAll,
          // 앱 자체 복사 메뉴는 같은 클립보드 API를 써서 막힌 환경에선 실패한다. 웹에서는 브라우저 기본 메뉴(복사)를 쓴다.
          contextMenuBuilder: null,
        ),
        const SizedBox(height: 8),
        const Text('칸을 누르면 링크 전체가 선택돼요. 길게 눌러 복사하세요.', style: TextStyle(fontSize: 12)),
      ]);

  @override
  void initState() {
    super.initState();
    // 창이 뜨자마자 전체를 선택해 둔다.
    WidgetsBinding.instance.addPostFrameCallback((_) => _selectAll());
  }
}
