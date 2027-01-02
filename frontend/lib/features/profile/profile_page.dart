import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/config/app_links.dart';
import '../../core/photo/pick_photo.dart';
import '../../core/router/app_routes.dart';
import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/widgets/gam/gam_icon.dart';
import '../../core/widgets/gam/photo_edit.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../core/widgets/gam/server_image.dart';
import '../../data/api/auth_controller.dart';
import '../../data/models/participant.dart';
import '../../data/repositories/appointment_repository.dart';
import '../../data/repositories/live_location_repository.dart';

/// 내정보 탭. Figma "마이페이지".
/// 프로필(서버 `GET/PATCH /auth/me`), 의견보내기(구글폼), 약관. 디자인에 없는 방별 위치 공유·로그아웃은 ⋮ 메뉴에 둔다.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _scroll = ScrollController();

  /// 프로필을 저장하는 중. 사진을 올리는 동안 두 번 누르지 않게 버튼을 잠근다.
  var _saving = false;

  /// Figma는 상단 바 42를 비운 화면 기준이다. 기기 상단 바가 더 높으면 그만큼 내린다. (메인화면과 같음)
  static const _figmaStatusBar = 42.0;

  @override
  void initState() {
    super.initState();
    // 다른 기기에서 바꾼 이름도 보이게 열 때 서버에서 다시 읽는다.
    context.read<AuthController>().refreshMe().catchError((_) {});
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  void _notReady(String name) => _toast('$name 준비 중이에요');

  /// 구글폼을 새 창(앱에서는 브라우저)으로 연다.
  Future<void> _openForm(String name, String url) async {
    if (url.isEmpty) return _notReady(name);
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      // 아래에서 안내한다.
    }
    if (!opened && mounted) _toast('페이지를 열지 못했어요. 잠시 후 다시 시도해 주세요');
  }

  /// 사진과 이름을 고친다. 이름은 서버 규칙대로 2~30자.
  Future<void> _editProfile(Participant me) async {
    final edit = await showDialog<_ProfileEdit>(context: context, builder: (_) => _ProfileDialog(me: me));
    if (edit == null || (edit.name == me.name && edit.photo == null) || !mounted) return;
    final repo = context.read<AppointmentRepository>();
    setState(() => _saving = true);
    try {
      await context.read<AuthController>().updateProfile(name: edit.name, photo: edit.photo);
      // 약속·그룹의 참여자 목록에 있는 내 사진과 이름도 새로 읽는다.
      unawaited(repo.refresh());
    } catch (_) {
      if (mounted) _toast('프로필을 바꾸지 못했어요. 잠시 후 다시 시도해 주세요');
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _openLocationSharing() async {
    final id = await showModalBottomSheet<String>(
      context: context,
      // 탭 안에 띄우면 떠 있는 하단 바가 시트를 가린다.
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) => const _LocationSharingSheet(),
    );
    if (id != null && mounted) context.push(AppRoutes.locationSetting(id));
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>(); // 이름이 바뀌면 다시 그린다.
    final me = context.watch<AppointmentRepository>().me;
    final top = 45 + (MediaQuery.paddingOf(context).top - _figmaStatusBar).clamp(0.0, double.infinity);

    return PinkFrame(
      // Figma: 256부터 572 높이 판의 14.9%~46.8%에서 회보라색으로 바뀐다.
      fadeStart: 0.337,
      fadeEnd: 0.517,
      scrollWith: _scroll,
      child: SingleChildScrollView(
        controller: _scroll,
        // 아래 150은 떠 있는 하단 바 자리.
        padding: EdgeInsets.fromLTRB(20, top, 20, 150),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _TopRow(onLocationSharing: _openLocationSharing, onLogout: () => context.read<AuthController>().logout()),
          const SizedBox(height: 31),
          _ProfileHead(me: me, email: auth.user?.email),
          const SizedBox(height: 42),
          Row(children: [
            Expanded(
              child: _HeadButton(
                _saving ? '저장하는 중…' : '프로필 수정',
                fill: GamColors.blueChip,
                border: GamColors.blueChipBorder,
                textColor: Colors.white,
                onTap: _saving ? null : () => _editProfile(me),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _HeadButton('공유하기', fill: Colors.white, textColor: const Color(0xFF2C2E30), onTap: () => _notReady('공유하기는')),
            ),
          ]),
          const SizedBox(height: 33),
          _MenuSection(title: '의견보내기', items: [
            ('오류신고', () => _openForm('오류신고는', AppLinks.errorReport)),
            ('기능 피드백', () => _openForm('기능 피드백은', AppLinks.feedback)),
          ]),
          const SizedBox(height: 25),
          _MenuSection(title: '정보', items: [
            for (final name in ['서비스 이용약관', '개인정보 처리방침', '위치 기반 서비스 이용약관']) (name, () => _notReady('$name은')),
          ]),
        ]),
      ),
    );
  }
}

/// 로고 · ⋮ 메뉴.
class _TopRow extends StatelessWidget {
  const _TopRow({required this.onLocationSharing, required this.onLogout});

  final VoidCallback onLocationSharing;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 40,
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const SizedBox(width: 40, height: 40, child: Center(child: GamIcon('logo_gamgam', size: 32))),
          PopupMenuButton<VoidCallback>(
            tooltip: '더보기',
            padding: EdgeInsets.zero,
            position: PopupMenuPosition.under,
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              PopupMenuItem(value: onLocationSharing, child: Text('방별 위치 공유', style: GamText.body14)),
              PopupMenuItem(value: onLogout, child: Text('로그아웃', style: GamText.body14)),
            ],
            // 아이콘은 Figma 위치(오른쪽 끝)에 두고 누르는 자리만 40으로 넓힌다.
            child: const SizedBox(width: 40, height: 40, child: Align(alignment: Alignment.centerRight, child: GamIcon('ic_more_vertical', size: 22))),
          ),
        ]),
      );
}

/// 프로필 사진 · 이름 · 이메일. Figma의 "@아이디"는 서버에 아이디가 없어 로그인 이메일을 보여준다.
class _ProfileHead extends StatelessWidget {
  const _ProfileHead({required this.me, this.email});

  final Participant me;
  final String? email;

  @override
  Widget build(BuildContext context) => Column(children: [
        ProfileCircle(child: ProfileImage(me)),
        const SizedBox(height: 22),
        Text(me.name, textAlign: TextAlign.center, style: GamText.title20.copyWith(letterSpacing: -0.85)),
        if (email != null) ...[
          const SizedBox(height: 10),
          Text(
            email!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GamText.body14.copyWith(fontWeight: FontWeight.w400, color: const Color(0xFFBCDBEF)),
          ),
        ],
      ]);
}

/// 마우스를 올리거나 누르는 동안 살짝 어두워지는 색.
const _hover = Color(0x0D212121);
const _pressed = Color(0x1A212121);

/// 프로필 아래 알약 버튼 둘 (높이 44).
class _HeadButton extends StatelessWidget {
  const _HeadButton(this.label, {required this.fill, required this.textColor, required this.onTap, this.border});

  final String label;
  final Color fill;
  final Color? border;
  final Color textColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final border = this.border;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(40),
        boxShadow: border == null ? const [BoxShadow(color: Color(0x14000000), blurRadius: 2)] : null,
      ),
      child: Material(
        color: fill,
        shape: StadiumBorder(side: border == null ? BorderSide.none : BorderSide(color: border, width: 1.4)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: _hover,
          highlightColor: _pressed,
          child: SizedBox(height: 44, child: Center(child: Text(label, style: GamText.body14.copyWith(color: textColor)))),
        ),
      ),
    );
  }
}

/// 제목 + 회색 카드 안의 줄 목록.
class _MenuSection extends StatelessWidget {
  const _MenuSection({required this.title, required this.items});

  final String title;
  final List<(String, VoidCallback)> items;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text(title, style: GamText.section16)),
        const SizedBox(height: 16),
        Material(
          color: const Color(0x82D0D2DC),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: const BorderSide(color: GamColors.cardBorder)),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (i, (label, onTap)) in items.indexed) ...[
              if (i > 0) const Divider(height: 1, thickness: 1, indent: 15, endIndent: 15, color: Color(0xFFCCCED9)),
              InkWell(
                onTap: onTap,
                hoverColor: _hover,
                highlightColor: _pressed,
                child: Padding(
                  // Figma: 카드 위아래 16, 줄 사이 14.
                  padding: EdgeInsets.fromLTRB(16, i == 0 ? 17 : 14, 16, i == items.length - 1 ? 17 : 14),
                  child: Row(children: [
                    Expanded(child: Text(label, style: GamText.body14)),
                    const GamIcon('ic_chevron_right_17', size: 16.902),
                  ]),
                ),
              ),
            ],
          ]),
        ),
      ]);
}

/// 디자인 없음: 확정된 약속마다 위치 공유 범위를 보여주고, 누르면 그 약속의 설정 화면으로 간다.
class _LocationSharingSheet extends StatelessWidget {
  const _LocationSharingSheet();

  @override
  Widget build(BuildContext context) {
    final upcoming = context.watch<AppointmentRepository>().myAppointments.where((a) => a.isConfirmed).toList();
    final live = context.watch<LiveLocationRepository>();
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text('방별 위치 공유', style: GamText.section16.copyWith(fontSize: 18)),
            const SizedBox(height: 10),
            Text('약속 시간 앞뒤로 정해진 시간(기본 30분 전 ~ 30분 후)에만 켜져요.', style: GamText.regular12.copyWith(height: 1.4)),
            const SizedBox(height: 12),
            if (upcoming.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text('확정된 약속이 없어요.', style: GamText.body14)),
            for (final a in upcoming)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(a.name, style: GamText.name15),
                subtitle: Text(live.shareLevelOf(a.id)?.title ?? '아직 안 정함 · 기본으로 보여요', style: GamText.regular12.copyWith(height: 1.6)),
                trailing: const GamIcon('ic_chevron_right_17', size: 16.902),
                onTap: () => Navigator.of(context).pop(a.id),
              ),
          ]),
        ),
      ),
    );
  }
}

/// 프로필 수정 창에서 저장한 값. 사진을 새로 고르지 않았으면 [photo]는 null.
typedef _ProfileEdit = ({String name, Uint8List? photo});

class _ProfileDialog extends StatefulWidget {
  const _ProfileDialog({required this.me});

  final Participant me;

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final _name = TextEditingController(text: widget.me.name)..addListener(() => setState(() {}));
  Uint8List? _photo;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _valid => _name.text.trim().length >= 2;

  Future<void> _pickPhoto() async {
    final photo = await pickPhoto(context);
    if (photo != null && mounted) setState(() => _photo = photo);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: GamColors.surface,
        scrollable: true,
        title: Text('사진과 이름 바꾸기', style: GamText.section16.copyWith(fontSize: 18)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          PhotoEdit(
            label: '프로필 사진 고르기',
            onTap: _pickPhoto,
            child: ProfileCircle(
              child: switch (_photo) {
                final photo? => Image.memory(photo, fit: BoxFit.cover, gaplessPlayback: true),
                null => ProfileImage(widget.me),
              },
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _name,
            maxLength: 30,
            // 테마 커서가 흰색이라 밝은 창에서는 안 보인다.
            cursorColor: GamColors.text900,
            decoration: const InputDecoration(hintText: '2~30자'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('취소')),
          TextButton(
            onPressed: _valid ? () => Navigator.of(context).pop<_ProfileEdit>((name: _name.text.trim(), photo: _photo)) : null,
            child: const Text('저장'),
          ),
        ],
      );
}
