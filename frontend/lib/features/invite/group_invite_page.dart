import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/router/app_routes.dart';
import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/widgets/gam/gam_buttons.dart';
import '../../core/widgets/gam/gam_icon.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../data/api/api_client.dart';
import '../../data/repositories/appointment_repository.dart';

/// 그룹 초대 링크(`/rooms/invite/{code}`)로 들어온 화면. "참여하기"를 누르면 그룹에 들어가 그 그룹으로 간다.
/// 로그인 전이면 로그인·가입을 거쳐 이 화면으로 돌아온다. Figma에 없는 화면이라 이름 입력 화면 모양을 따른다.
class GroupInvitePage extends StatefulWidget {
  const GroupInvitePage({super.key, required this.code});

  final String code;

  @override
  State<GroupInvitePage> createState() => _GroupInvitePageState();
}

class _GroupInvitePageState extends State<GroupInvitePage> {
  var _joining = false;

  /// 폐기됐거나 잘못된 코드. 다시 눌러도 소용없으니 버튼 대신 홈으로 가는 길만 둔다.
  var _invalid = false;

  /// 서버 초대 코드는 36자 UUID다. 그보다 짧은 16진수·하이픈이면 복사하다 끝이 잘린 링크로 본다.
  bool get _truncated => RegExp(r'^[0-9a-fA-F-]{8,35}$').hasMatch(widget.code);

  Future<void> _join() async {
    setState(() => _joining = true);
    try {
      final groupId = await context.read<AppointmentRepository>().joinGroup(widget.code);
      if (mounted) context.go(AppRoutes.group(groupId));
    } catch (e) {
      if (!mounted) return;
      final invalid = e is ApiException && e.statusCode == 404;
      setState(() {
        _joining = false;
        _invalid = invalid;
      });
      if (!invalid) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('그룹에 들어가지 못했어요. 잠시 후 다시 시도해 주세요')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => PinkFrame(
        fadeStart: 0.082,
        fadeEnd: 0.464,
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const GamIcon('logo_gamgam', size: 40),
                const SizedBox(height: 28),
                Text(
                  !_invalid
                      ? '그룹에 초대받았어요'
                      : _truncated
                          ? '링크가 잘렸어요'
                          : '만료된 초대 링크예요',
                  textAlign: TextAlign.center,
                  style: GamText.title20.copyWith(color: GamColors.onBlueTitle),
                ),
                const SizedBox(height: 12),
                Text(
                  !_invalid
                      ? '참여하면 그룹의 약속을 보고 투표할 수 있어요.'
                      : _truncated
                          ? '초대 링크의 끝부분이 빠졌어요.\n링크 전체를 다시 복사해서 열어 주세요.'
                          : '초대 링크가 바뀌었거나 잘못됐어요.\n그룹 멤버에게 새 링크를 받아 주세요.',
                  textAlign: TextAlign.center,
                  style: GamText.body14.copyWith(color: GamColors.onBlueSoft),
                ),
                const SizedBox(height: 40),
                if (_invalid)
                  PillButton('홈으로', style: PillStyle.light, onTap: () => context.go(AppRoutes.home))
                else
                  PillButton(_joining ? '들어가는 중…' : '참여하기', onTap: _joining ? null : _join),
              ]),
            ),
          ),
        ),
      );
}
