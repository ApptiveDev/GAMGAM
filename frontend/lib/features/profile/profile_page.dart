import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/router/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/avatar.dart';
import '../../data/api/auth_controller.dart';
import '../../data/repositories/appointment_repository.dart';
import '../../data/repositories/live_location_repository.dart';

/// 내정보 탭. 내 이름(서버 `GET/PATCH /auth/me`)·로그아웃·방별 위치 공유 설정.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  @override
  void initState() {
    super.initState();
    // 다른 기기에서 바꾼 이름도 보이게 열 때마다 서버에서 다시 읽는다.
    context.read<AuthController>().refreshMe().catchError((_) {});
  }

  /// 디자인 없음: 이름 옆 "바꾸기"를 누르면 입력 창을 띄운다. 서버 규칙대로 2~30자.
  Future<void> _rename(String current) async {
    final name = await showDialog<String>(context: context, builder: (_) => _NameDialog(current: current));
    if (name == null || name == current || !mounted) return;
    try {
      await context.read<AuthController>().rename(name);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이름을 바꾸지 못했어요. 2~30자로 다시 시도해 주세요')));
    }
  }

  @override
  Widget build(BuildContext context) {
    context.watch<AuthController>(); // 이름이 바뀌면 다시 그린다.
    final repo = context.watch<AppointmentRepository>();
    final live = context.watch<LiveLocationRepository>();
    final me = repo.me;
    final upcoming = repo.myAppointments.where((a) => a.isConfirmed).toList();

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
          children: [
            const Text('내정보', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: AppColors.textTitle)),
            const SizedBox(height: 24),
            Row(children: [
              Avatar(me, size: 56),
              const SizedBox(width: 14),
              Expanded(child: Text(me.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
              TextButton(onPressed: () => _rename(me.name), child: const Text('바꾸기')),
            ]),
            const SizedBox(height: 12),
            // 디자인 없음: 로그아웃하면 앞 계정의 약속·지도 데이터를 지우고 로그인 화면으로 간다.
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(onPressed: () => context.read<AuthController>().logout(), child: const Text('로그아웃')),
            ),
            const SizedBox(height: 20),
            const Text('방별 위치 공유', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textSub)),
            const SizedBox(height: 4),
            const Text('약속 시간 앞뒤로 정해진 시간(기본 30분 전 ~ 30분 후)에만 켜져요.', style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            const SizedBox(height: 6),
            if (upcoming.isEmpty) const Text('확정된 약속이 없어요.', style: TextStyle(color: AppColors.textMuted)),
            for (final a in upcoming)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(a.name),
                subtitle: Text(live.shareLevelOf(a.id)?.title ?? '아직 안 정함 · 기본으로 보여요'),
                trailing: const Icon(Icons.chevron_right, color: AppColors.textMuted),
                onTap: () => context.push(AppRoutes.locationSetting(a.id)),
              ),
          ],
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.current});

  final String current;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.current)..addListener(() => setState(() {}));

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _valid => _name.text.trim().length >= 2;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('이름 바꾸기'),
        content: TextField(controller: _name, autofocus: true, maxLength: 30, decoration: const InputDecoration(hintText: '2~30자')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('취소')),
          TextButton(onPressed: _valid ? () => Navigator.of(context).pop(_name.text.trim()) : null, child: const Text('저장')),
        ],
      );
}
