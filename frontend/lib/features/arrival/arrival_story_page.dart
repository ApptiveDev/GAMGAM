import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gal/gal.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/router/app_routes.dart';
import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/widgets/gam/gam_icon.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../core/widgets/gam/server_image.dart';
import '../../data/models/appointment.dart';
import '../../data/models/live_location.dart';
import '../../data/models/participant.dart';
import '../../data/repositories/appointment_repository.dart';
import '../../data/repositories/live_location_repository.dart';
import 'story_saver_io.dart' if (dart.library.js_interop) 'story_saver_web.dart';

/// 09 · 약속 종료 스토리. 모두 도착하면 당일 지도에서 연다.
/// 1장 모임시간 종료 → 2장 지각자(없으면 건너뜀) → 3장 도착 순위 탑 5. 화면 왼쪽·오른쪽을 눌러 넘긴다.
/// 닫으면 약속장은 정산 완료(`POST /complete`) 후 홈, 참여자는 바로 홈으로 간다.
class ArrivalStoryPage extends StatefulWidget {
  const ArrivalStoryPage({super.key, required this.appointmentId});

  final String appointmentId;

  @override
  State<ArrivalStoryPage> createState() => _ArrivalStoryPageState();
}

/// 지각한 사람과 늦은 시간.
/// 서버가 판정했으면([LiveParticipant.late]) 그 값을 쓰고, 없으면 도착 시각이 약속 시각을 넘었는지로 본다.
typedef Latecomer = (LiveParticipant, Duration);

List<Latecomer> latecomersOf(LiveSession s) => [
      for (final p in s.arrivalOrder)
        if (p.late ?? p.arrivedAt!.isAfter(s.appointmentTime))
          (p, _atLeastOneSecond(p.arrivedAt!.difference(s.appointmentTime))),
    ]..sort((a, b) => b.$2.compareTo(a.$2));

Duration _atLeastOneSecond(Duration d) => d < const Duration(seconds: 1) ? const Duration(seconds: 1) : d;

/// "17초나!! 지각함", "3분이나!! 지각함", "1시간 5분이나!! 지각함"
String lateText(Duration d) {
  final hours = d.inHours, minutes = d.inMinutes % 60;
  final String amount;
  if (hours > 0) {
    amount = minutes > 0 ? '$hours시간 $minutes분이나' : '$hours시간이나';
  } else if (minutes > 0) {
    amount = '$minutes분이나';
  } else {
    amount = '${d.inSeconds}초나';
  }
  return '$amount!! 지각함';
}

enum _Story { ended, late, top5 }

class _ArrivalStoryPageState extends State<ArrivalStoryPage> {
  final _card = GlobalKey();
  var _index = 0;
  var _busy = false;

  @override
  Widget build(BuildContext context) {
    final appointments = context.watch<AppointmentRepository>();
    final a = appointments.findById(widget.appointmentId);
    final session = context.watch<LiveLocationRepository>().session(widget.appointmentId);
    if (a == null) return const Scaffold(body: Center(child: Text('약속을 찾을 수 없어요.')));
    if (session == null || !session.allArrived) return _NotYet(appointmentId: a.id);

    final late = latecomersOf(session);
    final stories = [_Story.ended, if (late.isNotEmpty) _Story.late, _Story.top5];
    final index = min(_index, stories.length - 1);
    final story = stories[index];

    return Scaffold(
      backgroundColor: GamColors.pink,
      body: Padding(
        padding: const EdgeInsets.all(PinkFrame.inset),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(PinkFrame.radius),
          child: LayoutBuilder(
            builder: (context, box) => Stack(children: [
              // 저장·공유하는 이미지: 배경·로고·내용. 진행 막대·닫기·아래 버튼은 뺀다.
              Positioned.fill(
                child: RepaintBoundary(
                  key: _card,
                  child: DecoratedBox(
                    decoration: BoxDecoration(gradient: story == _Story.ended ? _radial : _linear),
                    child: SafeArea(
                      child: Stack(children: [
                        const Positioned(left: 20, top: 27 + 4 + 6, child: _Logo()),
                        Positioned.fill(
                          child: switch (story) {
                            _Story.ended => _EndedStory(appointment: a),
                            _Story.late => _LateStory(appointment: a, late: late),
                            _Story.top5 => _Top5Story(appointment: a, order: session.arrivalOrder),
                          },
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
              // 왼쪽 절반은 이전, 오른쪽 절반은 다음 장.
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) => setState(() {
                    final current = min(_index, stories.length - 1);
                    _index = d.localPosition.dx < box.maxWidth / 2 ? max(0, current - 1) : min(stories.length - 1, current + 1);
                  }),
                ),
              ),
              SafeArea(
                child: Column(children: [
                  _Progress(count: stories.length, index: index),
                  // 로고와 같은 32 높이 줄. 누르는 영역(44)은 줄 밖으로 조금 넘친다.
                  SizedBox(
                    height: 32,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: OverflowBox(
                        maxHeight: 44,
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: GamIconButton('ic_story_x', tooltip: '닫기', onTap: _busy ? null : () => _close(a, late.length)),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  _BottomBar(
                    onDownload: _busy ? null : () => _download(index),
                    onShare: _busy ? null : (origin) => _share(index, origin),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// 약속장은 정산 완료 후 홈으로. 실패하면 스토리에 남아 다시 닫을 수 있게 한다.
  /// 이미 완료된 약속은 다시 정산하면 서버가 거절하므로 홈으로만 보낸다.
  Future<void> _close(Appointment a, int lateCount) async {
    final repository = context.read<AppointmentRepository>();
    if (!a.isHost(repository.me.id) || a.isCompleted) {
      context.go(AppRoutes.home);
      return;
    }
    setState(() => _busy = true);
    try {
      await repository.complete(a.id, lateCount: lateCount);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('정산하지 못했어요. 잠시 후 다시 시도해 주세요');
      return;
    }
    if (mounted) context.go(AppRoutes.home);
  }

  /// 지금 보고 있는 카드를 PNG로 찍는다. 프로필 사진이 아직 오는 중이면 그 자리는 비어 찍힌다.
  Future<Uint8List> _capture() async {
    final boundary = _card.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  Future<void> _download(int index) => _run(() async {
        await saveStoryImage(await _capture(), 'gamgam_story_${index + 1}');
        if (mounted) _toast(storySavedMessage);
      }, onError: (e) => e is GalException && e.type == GalExceptionType.permissionDenied ? '사진 접근을 허용해 주세요' : '저장하지 못했어요. 다시 시도해 주세요');

  Future<void> _share(int index, Rect origin) => _run(() async {
        final file = XFile.fromData(await _capture(), mimeType: 'image/png', name: 'gamgam_story_${index + 1}.png');
        await SharePlus.instance.share(ShareParams(files: [file], sharePositionOrigin: origin));
      }, onError: (_) => '공유하지 못했어요. 다시 시도해 주세요');

  Future<void> _run(Future<void> Function() action, {required String Function(Object) onError}) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) _toast(onError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));

  /// 1장: 가운데가 진한 파란 방사형.
  static const _radial = RadialGradient(
    center: Alignment(0, -0.198),
    radius: 1.35,
    colors: [Color(0xFF118CD5), Color(0xFF2A96D7), Color(0xFF439FD9), Color(0xFF74B3DE), Color(0xFFA6C6E2), Color(0xFFD7D9E6)],
    stops: [0, 0.125, 0.25, 0.5, 0.75, 1],
  );

  /// 2·3장: 위가 파랗고 아래로 회보라. Figma는 -21%~72% 구간이라 0% 지점 색을 미리 섞어 둔다.
  static final _linear = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color.lerp(const Color(0xFF118CD5), GamColors.canvas, 0.2266)!, GamColors.canvas],
    stops: const [0, 0.7165],
  );
}

/// 진행 막대. 지금 장만 밝다. 위 14, 좌우 20, 막대 사이 8.
class _Progress extends StatelessWidget {
  const _Progress({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
        child: Row(children: [
          for (var i = 0; i < count; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Container(
                height: 3,
                decoration: BoxDecoration(
                  color: i == index ? const Color(0xFFE1EFF9) : const Color(0xFF8BB5D5),
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
            ),
          ],
        ]),
      );
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) => SvgPicture.asset('assets/figma/logo_gamgam_line.svg', width: 65.25, height: 11.76);
}

/// 아래 바: 다운로드 원 버튼 + 분홍 "공유" 버튼.
class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.onDownload, required this.onShare});

  final VoidCallback? onDownload;
  final void Function(Rect origin)? onShare;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(20),
        child: Row(children: [
          Semantics(
            button: true,
            label: '이미지 저장',
            child: GestureDetector(
              onTap: onDownload,
              child: Container(
                padding: const EdgeInsets.all(8.444),
                decoration: BoxDecoration(
                  color: const Color(0x63888991),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF9B9DA8), width: 1.5),
                ),
                child: const GamIcon('ic_download', size: 20),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Builder(
              builder: (button) => GestureDetector(
                onTap: onShare == null
                    ? null
                    : () {
                        final box = button.findRenderObject()! as RenderBox;
                        onShare!(box.localToGlobal(Offset.zero) & box.size);
                      },
                child: Container(
                  height: 38,
                  decoration: BoxDecoration(color: const Color(0xFFF46AFF), borderRadius: BorderRadius.circular(37)),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const GamIcon('ic_share_arrow', size: 21),
                    const SizedBox(width: 8),
                    Text('공유', style: GamText.body16.copyWith(fontSize: 15, color: Colors.white, letterSpacing: -0.3)),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      );
}

/// 위쪽 진행 막대·로고 줄 높이(27 + 32). 2·3장 내용은 이 아래부터 놓는다.
const _topBarHeight = 59.0;

/// 1장: "토요일 등산 약속의 / 모임시간 종료". 가운데보다 37 위.
class _EndedStory extends StatelessWidget {
  const _EndedStory({required this.appointment});

  final Appointment appointment;

  @override
  Widget build(BuildContext context) {
    final style = GamText.title24.copyWith(fontSize: 36, fontWeight: FontWeight.w600, letterSpacing: -0.3, height: 1.3);
    return Align(
      alignment: const Alignment(0, -0.1),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 34),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('${appointment.name}의', textAlign: TextAlign.center, style: style),
          Text('모임시간 종료', textAlign: TextAlign.center, style: style),
        ]),
      ),
    );
  }
}

/// 흰 타원 말풍선. 글자 둘레로 가로 37, 세로 30 여백.
class _OvalBubble extends StatelessWidget {
  const _OvalBubble(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 37, vertical: 30),
        decoration: const ShapeDecoration(
          color: Colors.white,
          shape: OvalBorder(side: BorderSide(color: GamColors.text900, width: 1.8)),
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: GamText.body16.copyWith(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.3),
        ),
      );
}

/// 2장: 벌칙 말풍선, 지각자 스티커 묶음, 가장 늦은 사람 이름과 늦은 시간.
class _LateStory extends StatelessWidget {
  const _LateStory({required this.appointment, required this.late});

  final Appointment appointment;
  final List<Latecomer> late;

  @override
  Widget build(BuildContext context) {
    final penalty = appointment.penalty;
    final (latest, duration) = late.first;
    final others = late.length - 1;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: _topBarHeight + 90, bottom: 78),
      child: Column(children: [
        if (penalty != null && penalty != '벌칙 없음') ...[_OvalBubble(penalty), const SizedBox(height: 26)],
        _LateStickers(people: [for (final (p, _) in late.take(3)) p.participant]),
        const SizedBox(height: 26),
        Text(
          others > 0 ? '${latest.participant.name} 외 $others명' : latest.participant.name,
          textAlign: TextAlign.center,
          style: GamText.body16.copyWith(fontSize: 20, fontWeight: FontWeight.w600, letterSpacing: -0.3, height: 1.3),
        ),
        const SizedBox(height: 3),
        Text(lateText(duration), style: GamText.regular13.copyWith(fontSize: 14, letterSpacing: -0.3, height: 1.3)),
      ]),
    );
  }
}

/// 프로필 원과 WOW·말풍선·폭죽 스티커. Figma 348×244 묶음의 1·2·3명 배치를 그대로 옮겼다.
/// [people]의 첫 사람(가장 늦은 사람)이 가장 큰 원이다.
class _LateStickers extends StatelessWidget {
  const _LateStickers({required this.people});

  final List<Participant> people;

  @override
  Widget build(BuildContext context) {
    final pieces = switch (people.length) {
      1 => _one(people),
      2 => _two(people),
      _ => _three(people),
    };
    return SizedBox(width: 348, height: 244, child: ClipRect(child: pieces));
  }

  /// 6538:5025 — 묶음이 (43, 10)에서 시작한다.
  static Widget _one(List<Participant> p) => Stack(clipBehavior: Clip.none, children: [
        _at(43 + 128.07, 10 + 96.2, 0, _avatar(p[0], 118.874, 2.972, GamColors.text800)),
        _at(43 + 158.39, 10 + 155.64 + 1, -6.14, _wow(196.081, 201.902)),
        _at(43 + 60.1, 10 + 60.1, -30.1, _bubble(87.954, 125.329, 93.579, Offset.zero)),
        _at(43 + 200.73, 10 + 59.43, 0, _popper(60.788, 62.501)),
      ]);

  /// 6538:5042 — 묶음 전체가 8.14° 기울어 있다. 묶음 가운데는 (193.46, 135.01).
  static Widget _two(List<Participant> p) => Stack(clipBehavior: Clip.none, children: [
        Positioned(
          left: 193.46 - 337.968 / 2,
          top: 135.01 - 256.728 / 2,
          child: Transform.rotate(
            angle: _rad(8.14),
            child: SizedBox(
              width: 337.968,
              height: 256.728,
              child: Stack(clipBehavior: Clip.none, children: [
                _at(80.3, 173.3, 15.69, _avatar(p[1], 80, 2, GamColors.text800)),
                _at(153.0, 99.0, -30.31, _avatar(p[0], 110, 2.75, GamColors.text800)),
                _at(157.65, 175.35 + 1, -6.14, _wow(190.316, 195.966)),
                _at(70.97, 117.58, 2.6, _bubble(80.108, 114.148, 85.231, const Offset(-2.5, -3))),
                _at(224.9, 95.2, -12.31, _popper(58.356, 60)),
              ]),
            ),
          ),
        ),
      ]);

  /// 6504:19274 — 묶음이 (39, -6)에서 시작한다.
  static Widget _three(List<Participant> p) => Stack(clipBehavior: Clip.none, children: [
        _at(39 + 76.47, -6 + 170.47, -40.18, _avatar(p[2], 74.467, 2, GamColors.text900)),
        _at(39 + 163.0, -6 + 199.7, 39.59, _avatar(p[1], 82, 2, GamColors.text900)),
        _at(39 + 85 + 29.18, -6 + 179.72 + 30, 0, _popper(58.356, 60)),
        _at(39 + 153.0, -6 + 99.0, 0, _avatar(p[0], 118, 3, GamColors.text900)),
        _at(39 + 203.6, -6 + 140.8 + 1, -6.14, _wow(190.316, 195.966)),
        _at(39 + 69.3, -6 + 112.3, 8.14, _bubble(80.108, 114.148, 85.231, const Offset(-2.5, -3))),
      ]);

  static double _rad(double degrees) => degrees * pi / 180;

  /// 가운데를 ([x], [y])에 두고 [degrees]만큼 돌린다.
  static Widget _at(double x, double y, double degrees, (Size, Widget) piece) {
    final (size, child) = piece;
    return Positioned(
      left: x - size.width / 2,
      top: y - size.height / 2,
      width: size.width,
      height: size.height,
      child: Transform.rotate(angle: _rad(degrees), child: child),
    );
  }

  static (Size, Widget) _avatar(Participant p, double size, double border, Color color) => (
        Size.square(size),
        Container(
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: color, width: border)),
          decoration: const BoxDecoration(shape: BoxShape.circle, color: GamColors.surface),
          child: ProfileImage(p),
        ),
      );

  static (Size, Widget) _wow(double w, double h) => (Size(w, h), Image.asset('assets/figma/story_wow.png', fit: BoxFit.fill));

  static (Size, Widget) _popper(double w, double h) => (Size(w, h), Image.asset('assets/figma/story_popper.png', fit: BoxFit.fill));

  /// 말풍선 그림은 [clip] 크기 네모 밖을 잘라낸다. 안쪽 그림은 -12.62° 돌아 있다.
  static (Size, Widget) _bubble(double clip, double w, double h, Offset offset) => (
        Size.square(clip),
        ClipRect(
          child: OverflowBox(
            maxWidth: w,
            maxHeight: h,
            child: Transform.translate(
              offset: offset,
              child: Transform.rotate(
                angle: _rad(-12.62),
                child: Image.asset('assets/figma/story_bubble.png', width: w, height: h, fit: BoxFit.cover),
              ),
            ),
          ),
        ),
      );
}

/// 3장: "토요일 등산 약속의 탑 5"와 도착 순위.
class _Top5Story extends StatelessWidget {
  const _Top5Story({required this.appointment, required this.order});

  final Appointment appointment;
  final List<LiveParticipant> order;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.only(top: _topBarHeight + 66, bottom: 78),
        child: Column(children: [
          _OvalBubble('${appointment.name}의 탑 5'),
          const SizedBox(height: 42),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Column(children: [
              for (final (i, p) in order.take(5).indexed) ...[
                if (i > 0) const SizedBox(height: 10),
                _RankRow(rank: i + 1, participant: p.participant),
              ],
            ]),
          ),
        ]),
      );
}

class _RankRow extends StatelessWidget {
  const _RankRow({required this.rank, required this.participant});

  final int rank;
  final Participant participant;

  @override
  Widget build(BuildContext context) => Row(children: [
        Container(
          width: 33,
          height: 33,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: GamColors.text900, width: 1.375),
          ),
          child: Text('$rank', style: GamText.body16.copyWith(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.244)),
        ),
        const SizedBox(width: 40),
        Container(
          width: 62.103,
          height: 62.103,
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(width: 1.5)),
          decoration: const BoxDecoration(shape: BoxShape.circle, color: GamColors.surface),
          child: ProfileImage(participant),
        ),
        const SizedBox(width: 26),
        Expanded(
          child: Text(
            participant.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GamText.body16.copyWith(letterSpacing: -0.266),
          ),
        ),
      ]);
}

class _NotYet extends StatelessWidget {
  const _NotYet({required this.appointmentId});

  final String appointmentId;

  @override
  Widget build(BuildContext context) => PinkFrame(
        background: FrameBackground.white,
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: GamIconButton('ic_arrow_left_dark', tooltip: '뒤로', onTap: () => context.go(AppRoutes.room(appointmentId))),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('아직 다 모이지 않았어요', style: GamText.title24.copyWith(color: GamColors.text900)),
                const SizedBox(height: 10),
                Text('모두 도착하면 오늘의 스토리를 보여드릴게요.', style: GamText.regular13.copyWith(fontSize: 14)),
              ]),
            ),
          ]),
        ),
      );
}
