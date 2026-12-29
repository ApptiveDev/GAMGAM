import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/router/app_routes.dart';
import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/widgets/gam/countdown_text.dart';
import '../../core/widgets/gam/gam_icon.dart';
import '../../core/widgets/gam/load_status_bar.dart';
import '../../core/widgets/gam/photo_card.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../core/widgets/gam/server_image.dart';
import '../../data/models/appointment.dart';
import '../../data/repositories/appointment_repository.dart';
import '../shell/main_shell.dart';

/// 메인화면. 사과 위에 가장 가까운 약속까지 남은 시간, 아래에서 약속 카드가 올라온다.
/// 스크롤하면 카드 판이 올라오고 사과·"Hello" 문구·로고가 흐려지다가 사라진다.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _scroll = ScrollController();

  /// 첫 줄 카드가 화면 아래에서 이만큼만 보인다. (Figma: 748 높이에서 카드 시작 609)
  static const _peek = 139.0;

  /// 카드 판(Figma 572 높이)이 첫 줄 카드보다 이만큼 위에서 시작한다. 판 위쪽은 투명해서
  /// 처음 화면에서는 사과가 비치고, 스크롤하면 판이 올라오며 사과를 덮는다.
  static const _panelLead = 117.0;

  /// Figma는 상단 바 42를 비운 화면 기준이다. 기기 상단 바가 더 높으면 그만큼 모두 내린다.
  static const _figmaStatusBar = 42.0;

  static const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<AppointmentRepository>();
    final now = DateTime.now();
    // 카운트다운은 내가 참여한 약속만 센다. 방 멤버라 볼 수만 있는 약속은 빼는다.
    final next = _nextAppointment(repo.myAppointments.where((a) => a.hasMember(repo.me.id)).toList(), now);
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    final fade = (1 - offset / 220).clamp(0.0, 1.0);

    return PinkFrame(
      fadeEnd: 0,
      child: LayoutBuilder(builder: (context, box) {
        final gridTop = box.maxHeight - _peek;
        // 아래 수치는 Figma 메인화면(카드 348 안 좌표) 그대로다. 상단 바가 Figma보다 높은 기기만 그만큼 내린다.
        final dy = (MediaQuery.paddingOf(context).top - _figmaStatusBar).clamp(0.0, double.infinity);
        return Stack(children: [
          // 사과
          Positioned(
            left: box.maxWidth / 2 + 123 - 475,
            top: dy + 94,
            width: 950,
            height: 534.375,
            // 스크롤하면 문구와 함께 흐려지다가 완전히 사라진다.
            child: Opacity(opacity: fade, child: Image.asset('assets/figma/apple.gif', fit: BoxFit.cover)),
          ),
          // 로고 · 메뉴 (Figma: 위 45, 왼쪽 17, 오른쪽 23)
          Positioned(
            top: dy + 45,
            left: 17,
            right: 23,
            child: Opacity(
              opacity: fade,
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const SizedBox(width: 40, height: 40, child: Center(child: GamIcon('logo_gamgam', size: 32))),
                const GamIcon('ic_more_vertical', size: 22),
              ]),
            ),
          ),
          // 인사 (Figma: 위 116, 왼쪽 26)
          Positioned(
            top: dy + 116,
            left: 26,
            child: Opacity(
              opacity: fade,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // 한글 이름은 Matrix 글꼴에 없어 깨져 보이므로 Figma 최신 메인화면처럼 문구를 고정한다(디자이너 요청).
                Text('Hello,\nthere.', style: GamText.matrix(40).copyWith(height: 1.2)),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(_weekdays[now.weekday - 1], style: GamText.body16.copyWith(color: GamColors.onBlueSoft)),
                ),
              ]),
            ),
          ),
          // 카운트다운 (Figma: 위 385, 오른쪽 14)
          Positioned(
            top: dy + 385,
            right: 14,
            width: 200,
            child: Opacity(opacity: fade, child: _NextAppointment(appointment: next)),
          ),
          // 약속 카드 판
          Positioned.fill(
            child: SingleChildScrollView(
              controller: _scroll,
              child: Column(children: [
                SizedBox(height: gridTop - _panelLead),
                _CardPanel(
                  minHeight: box.maxHeight - (gridTop - _panelLead),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, _panelLead, 20, 150),
                    child: Column(children: [
                      const LoadStatusBar(),
                      AppointmentGrid(children: [
                        for (final a in _sorted(repo.myAppointments))
                          AppointmentGridItem(
                            name: a.name,
                            image: CoverImage(a),
                            voting: a.isCoordinating,
                            onTap: () => context.push(AppRoutes.room(a.id)),
                          ),
                        AddAppointmentItem(onTap: () => pickGroupThenCreate(context)),
                      ]),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
          // 카드 판 스크롤 영역이 카운트다운을 덮고 있어 "더보기 >"가 눌리지 않았다.
          // 카운트다운이 보일 때만 그 자리에 누르는 층을 올린다(스크롤해서 흐려지면 치운다).
          if (next != null && fade > 0.5)
            Positioned(
              top: dy + 385,
              right: 14,
              width: 200,
              height: 100,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => context.push(AppRoutes.room(next.id)),
              ),
            ),
        ]);
      }),
    );
  }

  /// 아직 시작 안 한 확정 약속 중 가장 가까운 것.
  static Appointment? _nextAppointment(List<Appointment> all, DateTime now) {
    final upcoming = all.where((a) => a.isConfirmed && a.confirmedTime != null && a.confirmedTime!.isAfter(now)).toList()
      ..sort((a, b) => a.confirmedTime!.compareTo(b.confirmedTime!));
    return upcoming.firstOrNull;
  }

  /// 약속 전(가까운 순) → 지난 약속(최근 순).
  static List<Appointment> _sorted(List<Appointment> all) {
    final far = DateTime(9999);
    int byTime(Appointment a, Appointment b) => (a.time ?? far).compareTo(b.time ?? far);
    return [
      ...all.where((a) => !a.isCompleted).toList()..sort(byTime),
      ...all.where((a) => a.isCompleted).toList()..sort((a, b) => byTime(b, a)),
    ];
  }
}

class _NextAppointment extends StatelessWidget {
  const _NextAppointment({required this.appointment});

  final Appointment? appointment;

  @override
  Widget build(BuildContext context) {
    final a = appointment;
    final soft = GamText.body14.copyWith(fontSize: 15, color: GamColors.onBlueSoft, fontWeight: FontWeight.w400);
    if (a == null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text('예정된 약속이 없어요', style: soft),
        const SizedBox(height: 4),
        Text('--:--:--', style: GamText.matrix(48)),
      ]);
    }
    return GestureDetector(
      onTap: () => context.push(AppRoutes.room(a.id)),
      behavior: HitTestBehavior.opaque,
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text.rich(
          TextSpan(children: [
            TextSpan(text: '${a.name} ', style: soft.copyWith(fontWeight: FontWeight.w700)),
            const TextSpan(text: '약속까지'),
          ]),
          style: soft,
          textAlign: TextAlign.right,
        ),
        const SizedBox(height: 4),
        CountdownText(target: a.confirmedTime!, style: GamText.matrix(48)),
        const SizedBox(height: 10),
        Text('더보기 >', style: GamText.body14.copyWith(color: GamColors.onBlueSoft)),
      ]),
    );
  }
}

/// 약속 카드 판. Figma "Component 77"처럼 572 높이에 걸쳐 투명 → 회보라색으로 천천히 바뀌고
/// (14.9% 까지 투명, 46.8%부터 회보라색) 바뀐다. 그 아래는 회보라색이다.
/// Figma의 배경 흐림(10)은 투명한 위쪽에서는 보이지 않아 뺐다. 넣으면 판 윗선에서 사과가 갑자기 흐려져 경계가 생긴다.
class _CardPanel extends StatelessWidget {
  const _CardPanel({required this.child, required this.minHeight});

  final Widget child;
  final double minHeight;

  static const _height = 572.0;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Stack(children: [
          const Positioned.fill(top: _height, child: ColoredBox(color: GamColors.canvas)),
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: _height,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00D7D9E6), GamColors.canvas],
                  stops: [0.14948, 0.46766],
                ),
              ),
            ),
          ),
          child,
        ]),
      );
}
