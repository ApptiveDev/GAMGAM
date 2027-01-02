import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/router/app_routes.dart';
import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/widgets/gam/gam_icon.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../core/widgets/gam/server_image.dart';
import '../../data/models/live_location.dart';
import '../../data/models/participant.dart';
import '../../data/repositories/appointment_repository.dart';
import '../../data/repositories/live_location_repository.dart';

/// 06 · 위치 공유 동의. 당일 지도에 처음 들어갈 때 한 번 보여준다.
/// "위치 공유 시작하기"를 누르면 공유 범위를 전체(`ALL`)로 저장하고 지도로 간다.
/// 누르지 않고 나가면 저장하지 않아 기본(`BASIC`)으로 공유되고, 다음에 들어올 때 다시 묻는다.
/// 범위를 바꾸거나 끄는 건 지도 메뉴·내정보의 위치 공유 설정([LocationSettingPage])에서 한다.
class LocationConsentPage extends StatefulWidget {
  const LocationConsentPage({super.key, required this.appointmentId});

  final String appointmentId;

  @override
  State<LocationConsentPage> createState() => _LocationConsentPageState();
}

class _LocationConsentPageState extends State<LocationConsentPage> {
  bool _saving = false;

  Future<void> _start() async {
    setState(() => _saving = true);
    try {
      await context.read<LiveLocationRepository>().setShareLevel(widget.appointmentId, ShareLevel.all);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('위치 공유를 시작하지 못했어요. 다시 시도해 주세요')));
      return;
    }
    if (mounted) context.pushReplacement(AppRoutes.liveMap(widget.appointmentId));
  }

  @override
  Widget build(BuildContext context) {
    final repository = context.watch<AppointmentRepository>();
    final a = repository.findById(widget.appointmentId);
    if (a == null) return const Scaffold(body: Center(child: Text('약속을 찾을 수 없어요.')));
    final groupName = a.groupId == null ? null : repository.findGroup(a.groupId!)?.name;
    final endsAt = a.sharingEndsAt;

    return PinkFrame(
      background: FrameBackground.white,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(children: [
            // 디자인에는 없지만 동의하지 않고 나갈 길이 필요하다. 나가면 저장하지 않아 다음에 다시 묻는다.
            Align(
              alignment: Alignment.centerLeft,
              child: Transform.translate(
                offset: const Offset(-10, 0),
                child: GamIconButton(
                  'ic_arrow_left_dark',
                  tooltip: '뒤로',
                  onTap: _saving ? null : () => context.canPop() ? context.pop() : context.go(AppRoutes.room(widget.appointmentId)),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a.name, style: GamText.title24.copyWith(fontSize: 28, color: GamColors.text900, letterSpacing: -0.3, height: 1.2)),
                  const SizedBox(height: 16),
                  Container(
                    height: 310,
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0x80BCBCBC)),
                    ),
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(5)),
                    child: CoverImage(a),
                  ),
                  const SizedBox(height: 20),
                  if (groupName != null) ...[
                    Text(groupName, style: GamText.title24.copyWith(fontWeight: FontWeight.w600, color: GamColors.text900, height: 1.2)),
                    const SizedBox(height: 16),
                  ],
                  if (endsAt != null) ...[
                    Text('${_hhmm(endsAt)}까지', style: GamText.regular13.copyWith(fontSize: 20, color: GamColors.text500, height: 1.2)),
                    const SizedBox(height: 16),
                  ],
                  _Members(a.participants),
                  const SizedBox(height: 20),
                  Text(
                    '지금부터 약속장소에 도착할때까지 약속 방 멤버들에게 위치가 공유됩니다.',
                    style: GamText.regular13.copyWith(color: GamColors.text500, height: 1.3),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _start,
                style: FilledButton.styleFrom(
                  backgroundColor: GamColors.pink,
                  disabledBackgroundColor: GamColors.pink.withValues(alpha: 0.5),
                  foregroundColor: GamColors.text900,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  // 데스크톱 웹은 기본으로 버튼을 촘촘하게(높이 32) 그리므로 Figma 높이 48로 고정한다.
                  visualDensity: VisualDensity.standard,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(51)),
                  textStyle: GamText.body16,
                ),
                child: const Text('위치 공유 시작하기'),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  static String _hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// 겹친 프로필 4개 + 검은 "N+". Figma 크기 38, 겹침 -8.6.
class _Members extends StatelessWidget {
  const _Members(this.participants);

  final List<Participant> participants;

  static const _size = 38.0;
  static const _step = _size - 8.595;
  static const _max = 4;

  @override
  Widget build(BuildContext context) {
    final shown = participants.take(_max).toList();
    final rest = participants.length - shown.length;
    final count = shown.length + (rest > 0 ? 1 : 0);
    if (count == 0) return const SizedBox.shrink();
    return SizedBox(
      width: _step * (count - 1) + _size,
      height: _size,
      child: Stack(children: [
        for (final (i, p) in shown.indexed)
          Positioned(
            left: _step * i,
            child: Container(
              width: _size,
              height: _size,
              clipBehavior: Clip.antiAlias,
              foregroundDecoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: GamColors.text800, width: 1.108)),
              decoration: const BoxDecoration(shape: BoxShape.circle, color: GamColors.surface),
              child: ProfileImage(p),
            ),
          ),
        if (rest > 0)
          Positioned(
            left: _step * shown.length,
            child: Container(
              width: _size,
              height: _size,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: GamColors.text900, shape: BoxShape.circle),
              child: Text('$rest+', style: GamText.body16.copyWith(fontSize: 17.4, color: Colors.white)),
            ),
          ),
      ]),
    );
  }
}
