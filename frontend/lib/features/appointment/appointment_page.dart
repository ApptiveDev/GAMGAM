import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/photo/pick_photo.dart';
import '../../core/router/app_routes.dart';
import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/utils/date_text.dart';
import '../../core/widgets/gam/countdown_text.dart';
import '../../core/widgets/gam/gam_buttons.dart';
import '../../core/widgets/gam/gam_icon.dart';
import '../../core/widgets/gam/member_avatars.dart';
import '../../core/widgets/gam/photo_card.dart';
import '../../core/widgets/gam/photo_edit.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../core/widgets/gam/server_image.dart';
import '../../data/mock/mock_data.dart';
import '../../data/models/appointment.dart';
import '../../data/models/place.dart';
import '../../data/repositories/api_appointment_repository.dart';
import '../../data/repositories/appointment_repository.dart';
import '../../data/repositories/live_location_repository.dart';
import '../invite/copy_group_invite.dart';
import '../live_map/open_live_map.dart';
import 'confirm_page.dart';
import 'vote_messages.dart';
import 'place_vote_page.dart';
import 'time_vote_page.dart';
import 'widgets/arrival_row.dart';
import 'widgets/place_sheet.dart';
import 'widgets/vote_card.dart';
import 'widgets/time_sheet.dart';
import 'widgets/time_pick_parts.dart';

/// 약속 상세. 상태에 따라 네 가지로 보인다.
/// - 약속 생성 초기화면: 시간·장소 후보가 없다.
/// - 시간 및 장소 투표: 후보를 고르고 투표한다.
/// - 투표 종료 후 약속 확정화면: 시간·장소가 정해졌다.
/// - 약속 확정이후 화면 최종: 위치 공유 창(기본 약속 30분 전)부터. 지도·남은 시간·도착 현황.
class AppointmentPage extends StatefulWidget {
  const AppointmentPage({super.key, required this.appointmentId});

  final String appointmentId;

  @override
  State<AppointmentPage> createState() => _AppointmentPageState();
}

class _AppointmentPageState extends State<AppointmentPage> {
  /// 투표하기 전에 고른 후보.
  final _pickedTimes = <String>{};
  String? _pickedPlace;

  /// 추천 장소 "새로고침" 할 때마다 다음 묶음을 보여준다.
  var _recommendPage = 0;

  /// 배경 하늘색이 내용과 함께 위로 올라가도록 [PinkFrame]에 넘긴다.
  final _scroll = ScrollController();

  /// "약속 참여하기"를 보내는 중. 두 번 눌리지 않게 버튼을 잠근다.
  var _joining = false;

  /// 주소로 바로 들어와 목록에 없던 약속을 서버에서 받는 중.
  var _fetching = false;

  /// 화면을 보는 동안 다른 사람의 투표·참여·확정을 다시 읽는 간격.
  static const _refreshEvery = Duration(seconds: 5);
  Timer? _refreshTimer;
  var _refreshing = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _open();
    _startRefreshing();
    // 앱이 뒤로 가 있는 동안은 멈추고, 돌아오면 바로 한 번 읽는다.
    _lifecycle = AppLifecycleListener(
      onHide: () => _refreshTimer?.cancel(),
      onShow: () {
        _refresh();
        _startRefreshing();
      },
    );
  }

  void _startRefreshing() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(_refreshEvery, (_) => _refresh());
  }

  /// 지금 보이는 화면일 때만 약속과 투표 현황을 다시 읽는다. 앞 요청이 안 끝났거나 끝난 약속이면 건너뛴다.
  Future<void> _refresh() async {
    if (_refreshing || _fetching || !mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final repo = context.read<AppointmentRepository>();
    if (repo.findById(widget.appointmentId)?.isCompleted ?? true) return;
    _refreshing = true;
    try {
      await repo.refreshAppointment(widget.appointmentId);
      if (mounted) await repo.refreshVotes(widget.appointmentId);
    } finally {
      _refreshing = false;
    }
    if (mounted) _dropRemovedPicks(repo.findById(widget.appointmentId));
  }

  /// 고르는 사이 약속장이 지운 후보는 선택에서도 뺀다. 남겨 두면 투표가 거절된다.
  void _dropRemovedPicks(Appointment? a) {
    if (a == null) return;
    final times = {for (final o in a.timeOptions) o.id};
    final placeGone = _pickedPlace != null && !a.placeOptions.any((o) => o.id == _pickedPlace);
    if (times.containsAll(_pickedTimes) && !placeGone) return;
    setState(() {
      _pickedTimes.retainAll(times);
      if (placeGone) _pickedPlace = null;
    });
  }

  /// 약속을 서버에서 다시 읽고(`GET /appointments/{id}`) 투표 현황을 받는다.
  /// 목록에 없으면(링크로 바로 들어옴) 받는 동안 "찾을 수 없어요" 대신 로딩을 보여준다.
  Future<void> _open() async {
    final repo = context.read<AppointmentRepository>();
    final missing = repo.findById(widget.appointmentId) == null;
    if (missing) setState(() => _fetching = true);
    await repo.refreshAppointment(widget.appointmentId);
    if (!mounted) return;
    if (missing) setState(() => _fetching = false);
    await repo.refreshVotes(widget.appointmentId);
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _lifecycle.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<AppointmentRepository>();
    final a = repo.findById(widget.appointmentId);
    if (a == null) {
      return _fetching ? const PinkFrame(child: Center(child: CircularProgressIndicator(color: Colors.white))) : const _MissingAppointment();
    }
    final now = DateTime.now();
    // 위치 공유 창이 열린 뒤부터 당일 화면(지도·남은 시간·도착 현황)으로 바뀐다.
    final startsAt = a.sharingStartsAt;
    final live = a.isConfirmed && startsAt != null && !now.isBefore(startsAt);

    return PinkFrame(
      scrollWith: _scroll,
      // 뒤로가기 줄도 내용과 함께 스크롤되어, 위로 올라가는 내용이 그 밑에 가려지지 않는다.
      child: ListView(
        controller: _scroll,
        padding: const EdgeInsets.only(bottom: 48),
        children: [
          FrameTopBar(
            leading: GamIconButton('ic_arrow_left', tooltip: '뒤로', onTap: () => context.canPop() ? context.pop() : context.go(AppRoutes.home)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Header(appointment: a, live: live),
              const SizedBox(height: 36),
              if (live) ..._liveSections(a) else ..._sections(a),
              if (live) ..._joinSection(a, gap: 40),
            ]),
          ),
        ],
      ),
    );
  }

  List<Widget> _sections(Appointment a) {
    final host = a.isHost(context.read<AppointmentRepository>().me.id);
    // 수정은 약속장만, 후보가 있고 아직 마감 전인 투표에서만 한다(마감되면 서버가 후보 변경을 막는다).
    final editTime = host && a.isVotingTime && !a.timeVoteClosed && a.timeOptions.isNotEmpty;
    final editPlace = host && a.isVotingPlace && !a.placeVoteClosed && a.placeOptions.isNotEmpty;
    return [
      DetailSection(
        title: '시간',
        subtitle: a.isVotingTime && !a.timeVoteClosed ? _VoteTiming.of(a.timeVoteStartedAt, a.timeVoteEndsAt) : null,
        trailing: editTime ? _VoteMenu(onShare: () => _Header._copyInvite(context, a), onEdit: () => _editTime(a)) : null,
        child: a.isVotingTime ? _timeVote(a) : _TimeCard(time: a.time),
      ),
      const SizedBox(height: 26),
      DetailSection(
        title: '장소',
        subtitle: a.isVotingPlace && !a.placeVoteClosed ? _VoteTiming.of(a.placeVoteStartedAt, a.placeVoteEndsAt) : null,
        trailing: editPlace ? _VoteMenu(onShare: () => _Header._copyInvite(context, a), onEdit: () => _editPlace(a)) : null,
        child: a.isVotingPlace ? _placeVote(a) : _PlaceCard(appointmentId: a.id, place: a.place),
      ),
      if (a.penalty != null) ...[
        const SizedBox(height: 26),
        DetailSection(title: '벌칙', child: _PenaltyCard(appointment: a)),
      ],
      if (a.isCoordinating && (a.isVotingTime || a.isVotingPlace) && !a.isHost(context.read<AppointmentRepository>().me.id)) ...[
        const SizedBox(height: 20),
        _RegardlessButton(appointment: a, onTap: (selected) => _send(() => context.read<AppointmentRepository>().setRegardless(a.id, selected))),
      ],
      ..._joinSection(a, gap: a.isCoordinating ? 36 : 68),
      if (a.isVotingPlace) ...[
        const SizedBox(height: 36),
        _recommendations(a),
      ],
    ];
  }

  /// "약속 참여하기". 아직 참여하지 않은 방 멤버에게만, 끝난 약속이 아니면 보인다.
  List<Widget> _joinSection(Appointment a, {required double gap}) {
    if (a.isCompleted || a.hasMember(context.read<AppointmentRepository>().me.id)) return const [];
    return [
      SizedBox(height: gap),
      Center(
        child: PillButton(
          _joining ? '참여하는 중…' : '약속 참여하기',
          style: PillStyle.light,
          textStyle: GamText.button12,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
          onTap: _joining ? null : () => _join(a),
        ),
      ),
    ];
  }

  Future<void> _join(Appointment a) async {
    setState(() => _joining = true);
    var message = '약속에 참여했어요';
    try {
      await context.read<AppointmentRepository>().join(a.id);
    } catch (e) {
      message = joinErrorMessage(e);
    }
    if (!mounted) return;
    setState(() => _joining = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// 시간 수정하기: "투표로 정하기" 페이지를 지금 후보·설정으로 열어 고친다.
  Future<void> _editTime(Appointment a) async {
    final repo = context.read<AppointmentRepository>();
    final draft = await openTimeVotePage(
      context,
      title: '시간 수정하기',
      initialTimes: [for (final o in a.timeOptions) o.value],
      initialSettings: a.timeVoteSettings,
      initialDuration: a.timeVoteDuration,
    );
    if (draft == null || !mounted) return;
    await _saveEdit(() => repo.editTimeVote(a.id, times: draft.times, settings: draft.settings, duration: draft.duration));
  }

  /// 장소 수정하기. [_editTime]과 같다.
  Future<void> _editPlace(Appointment a) async {
    final repo = context.read<AppointmentRepository>();
    final draft = await openPlaceVotePage(
      context,
      title: '장소 수정하기',
      initialPlaces: [for (final o in a.placeOptions) o.value],
      initialSettings: a.placeVoteSettings,
      initialDuration: a.placeVoteDuration,
    );
    if (draft == null || !mounted) return;
    await _saveEdit(() => repo.editPlaceVote(a.id, places: draft.places, settings: draft.settings, duration: draft.duration));
  }

  /// 수정을 저장한다. 표가 있어 설정만 못 바꿨거나(false) 저장에 실패하면 안내를 띄운다.
  Future<void> _saveEdit(Future<bool> Function() run) async {
    String? message;
    try {
      if (!await run()) message = '이미 투표한 사람이 있어서 투표 설정은 바꾸지 못했어요';
    } catch (_) {
      message = '수정하지 못했어요. 잠시 후 다시 시도해 주세요';
    }
    if (message == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  bool _isServerAppointment(Appointment a) => switch (context.read<AppointmentRepository>()) {
        final ApiAppointmentRepository repo => repo.isServerAppointment(a.id),
        _ => false,
      };

  List<Widget> _liveSections(Appointment a) {
    final session = context.watch<LiveLocationRepository>().session(a.id);
    final arrivedIds = {...?session?.participants.where((p) => p.arrived).map((p) => p.id)};
    return [
      Container(
        padding: const EdgeInsets.only(bottom: 32),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: GamColors.cardBorder))),
        child: Column(children: [
          DetailSection(title: '시간', titlePadding: 5, child: _TimeCard(time: a.time, countdown: true)),
          const SizedBox(height: 26),
          DetailSection(title: '장소', titlePadding: 5, child: _PlaceCard(appointmentId: a.id, place: a.place)),
          if (a.penalty != null) ...[
            const SizedBox(height: 26),
            DetailSection(title: '벌칙', titlePadding: 5, child: _PenaltyCard(appointment: a)),
          ],
        ]),
      ),
      const SizedBox(height: 32),
      Row(children: [
        Text('${arrivedIds.length}명 도착', style: GamText.section16),
        const SizedBox(width: 10),
        Text('총 ${a.participants.length}명', style: GamText.name15.copyWith(color: GamColors.text600.withValues(alpha: 0.6))),
      ]),
      const SizedBox(height: 40),
      // 지도를 아직 안 열어 당일 현황이 없으면, 목업 약속만 목업 메시지를 보여준다.
      // 서버 약속은 비워 둔다(내 id가 목업과 같아 가짜 메시지가 내 프로필에 붙는다). 지도를 열면 서버 메시지로 채워진다.
      ArrivalRow(
        participants: a.participants,
        arrivedIds: arrivedIds,
        messages: session?.statusMessages ?? (_isServerAppointment(a) ? const {} : MockData.statusMessages),
      ),
    ];
  }

  Widget _timeVote(Appointment a) {
    final host = a.isHost(context.read<AppointmentRepository>().me.id);
    if (a.awaitsTimeConfirm) {
      final t = a.timeOptions.any((o) => o.voteCount > 0) ? a.time : null;
      return PendingConfirmCard(
        leader: t == null ? null : PendingTimeLabel(date: DateText.date(t), time: DateText.time(t)),
        onConfirm: host ? () => _confirmTime(a) : null,
      );
    }
    if (a.timeOptions.isEmpty) {
      return EmptyVoteCard(title: '언제로 할까요?', subtitle: '함께 가능한 시간을 찾아보세요.', action: '시간 정하기', onTap: () => _addTime(a));
    }
    final repo = context.read<AppointmentRepository>();
    final me = repo.me.id;
    return VoteCard(
      rows: [
        for (final o in a.timeOptions)
          VoteRow(id: o.id, label: VoteOptionLabel.time(DateText.dateTime(o.value)), votes: o.voteCount, mine: o.votedBy(me)),
      ],
      hasVoted: a.timeOptions.any((o) => o.votedBy(me)),
      selected: _pickedTimes,
      onSelect: (id) => setState(() {
        if (_pickedTimes.remove(id)) return;
        // 복수선택이 꺼져 있으면 하나만 고른다.
        if (!a.timeVoteSettings.multiple) _pickedTimes.clear();
        _pickedTimes.add(id);
      }),
      // 실패하면 고른 후보를 그대로 둬서 다시 누를 수 있게 한다.
      onVote: () async {
        if (await _send(() => repo.voteTimes(a.id, {..._pickedTimes})) && mounted) setState(_pickedTimes.clear);
      },
      onAdd: a.canAddTimeOption(me) ? () => _addTimeOption(a) : null,
      onClose: host ? () => _close(a, time: true) : null,
      onRevote: () => _send(() => repo.clearMyTimeVotes(a.id)),
      pendingVoters: a.pendingVotersOf(a.timeOptions),
      participantCount: a.participants.length,
    );
  }

  Widget _placeVote(Appointment a) {
    final host = a.isHost(context.read<AppointmentRepository>().me.id);
    if (a.awaitsPlaceConfirm) {
      final p = a.placeOptions.any((o) => o.voteCount > 0) ? a.place : null;
      return PendingConfirmCard(
        leader: p == null ? null : VoteOptionLabel.place(p),
        onConfirm: host ? () => _confirmPlace(a) : null,
      );
    }
    if (a.placeOptions.isEmpty) {
      return EmptyVoteCard(
        title: '어디서 만날까요?',
        subtitle: '우리에게 맞는 장소를 찾아보세요.',
        action: '장소 정하기',
        onTap: () => _decidePlace(a),
      );
    }
    final repo = context.read<AppointmentRepository>();
    final me = repo.me.id;
    return VoteCard(
      rows: [
        for (final o in a.placeOptions) VoteRow(id: o.id, label: VoteOptionLabel.place(o.value), votes: o.voteCount, mine: o.votedBy(me)),
      ],
      hasVoted: a.placeOptions.any((o) => o.votedBy(me)),
      selected: {if (_pickedPlace != null) _pickedPlace!},
      onSelect: (id) => setState(() => _pickedPlace = id),
      onVote: () async {
        if (await _send(() => repo.votePlace(a.id, _pickedPlace!)) && mounted) setState(() => _pickedPlace = null);
      },
      onAdd: a.canAddPlaceOption(me) ? () => _addPlaceOption(a) : null,
      onClose: host ? () => _close(a, time: false) : null,
      onRevote: () => _send(() => repo.clearMyPlaceVotes(a.id)),
      pendingVoters: a.pendingVotersOf(a.placeOptions),
      participantCount: a.participants.length,
    );
  }

  /// 약속 상세의 추천 장소: 서버 추천 "전체"(내 저장 장소 + 같은 방에서 갔던 장소). 한 번 받아 두고 새로고침으로 4개씩 넘긴다.
  Future<List<Place>>? _recommended;

  Widget _recommendations(Appointment a) {
    const perPage = 4;
    _recommended ??= context.read<AppointmentRepository>().recommendPlaces(appointmentId: a.id, category: '전체');
    return FutureBuilder<List<Place>>(
      future: _recommended,
      builder: (context, snapshot) {
        final all = snapshot.data ?? const <Place>[];
        final start = all.isEmpty ? 0 : (_recommendPage * perPage) % all.length;
        final shown = [for (var i = 0; i < perPage && i < all.length; i++) all[(start + i) % all.length]];
        return _recommendationList(a, shown, loading: snapshot.connectionState != ConnectionState.done, more: all.length > perPage);
      },
    );
  }

  Widget _recommendationList(Appointment a, List<Place> shown, {required bool loading, required bool more}) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 7, 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('추천 장소', style: GamText.section16),
              const SizedBox(height: 8),
              Text('이 약속 기준', style: GamText.caption12),
            ]),
          ),
          GestureDetector(
            onTap: () => context.push(AppRoutes.pickPlace(a.id)),
            child: Text('더보기', style: GamText.body13.copyWith(color: GamColors.text500, height: 1.3)),
          ),
        ]),
      ),
      const SizedBox(height: 20),
      // 서버 추천이 없거나(새 방) 불러오지 못하면 안내만 둔다. 더보기에서 분류·검색으로 찾을 수 있다.
      if (!loading && shown.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text('아직 추천할 장소가 없어요. 더보기에서 검색해 보세요', style: GamText.body13.copyWith(color: GamColors.text500)),
        ),
      for (final (i, place) in shown.indexed)
        PlaceListRow(
          place: place,
          last: i == shown.length - 1,
          divider: GamColors.cardBorder,
          onAdd: () => _addPlace(a, place),
        ),
      if (more) ...[
        const SizedBox(height: 10),
        PillButton(
          '새로고침',
          style: PillStyle.light,
          textStyle: GamText.button12,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 14),
          onTap: () => setState(() => _recommendPage++),
        ),
      ],
    ]);
  }

  /// 시간 정하기. 약속장은 바로 정하기/투표로 정하기 중 고르고, 참여자는 투표로만 정한다(확정은 약속장만).
  Future<void> _addTime(Appointment a) async {
    final repo = context.read<AppointmentRepository>();
    final method = a.isHost(repo.me.id) ? await showDecideMethodSheet(context) : DecideMethod.vote;
    if (method == null || !mounted) return;
    switch (method) {
      case DecideMethod.direct:
        final time = await showDecideTimeSheet(context);
        if (time != null) await _decide(() => repo.decideTime(a.id, time));
      case DecideMethod.vote:
        final draft = await openTimeVotePage(context, initialDuration: a.timeVoteDuration);
        if (draft != null) await _send(() => repo.startTimeVote(a.id, times: draft.times, settings: draft.settings, duration: draft.duration));
    }
  }

  /// 투표 중 후보 하나 더하기.
  Future<void> _addTimeOption(Appointment a) async {
    final last = a.timeOptions.lastOrNull?.value;
    final time = await showDecideTimeSheet(context, title: '항목 추가', initial: last?.add(const Duration(days: 1)));
    if (time == null || !mounted) return;
    await _send(() => context.read<AppointmentRepository>().addTimeOption(a.id, time));
  }

  /// 투표하기·후보 추가·투표 시작을 서버에 보낸다. 거절되면(마감·권한·중복 등) 이유를 띄우고 false.
  Future<bool> _send(Future<void> Function() run) async {
    try {
      await run();
      return true;
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(voteErrorMessage(e))));
      return false;
    }
  }

  /// 장소 정하기. 시간과 같이 약속장은 바로 정하기/투표로 정하기 중 고르고, 참여자는 투표로만 정한다.
  Future<void> _decidePlace(Appointment a) async {
    final repo = context.read<AppointmentRepository>();
    final method = a.isHost(repo.me.id) ? await showDecideMethodSheet(context) : DecideMethod.vote;
    if (method == null || !mounted) return;
    switch (method) {
      case DecideMethod.direct:
        final place = await showDecidePlaceSheet(context);
        if (place != null) await _decide(() => repo.decidePlace(a.id, place));
      case DecideMethod.vote:
        final draft = await openPlaceVotePage(context, initialDuration: a.placeVoteDuration);
        if (draft != null) await _send(() => repo.startPlaceVote(a.id, places: draft.places, settings: draft.settings, duration: draft.duration));
    }
  }

  /// 투표 중 장소 후보 하나 더하기. 시간의 "항목 추가"와 같이 장소 시트를 연다.
  Future<void> _addPlaceOption(Appointment a) async {
    final place = await showDecidePlaceSheet(context, title: '항목 추가');
    if (place == null || !mounted) return;
    await _addPlace(a, place);
  }

  Future<void> _addPlace(Appointment a, Place place) async {
    final repo = context.read<AppointmentRepository>();
    if (!a.canAddPlaceOption(repo.me.id)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('이 투표는 약속장만 후보를 추가할 수 있어요')));
      return;
    }
    if (!await _send(() => repo.addPlaceOption(a.id, place)) || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${place.name}을(를) 후보에 올렸어요')));
  }

  /// 확정하기(약속장만): 후보 중 하나를 고르거나 다른 시간을 직접 정해 확정한다.
  Future<void> _confirmTime(Appointment a) async {
    ConfirmOption<DateTime> option(DateTime t, [int votes = 0]) =>
        ConfirmOption(value: t, label: VoteOptionLabel.time(DateText.dateTime(t)), text: DateText.dateTime(t), votes: votes);
    final repo = context.read<AppointmentRepository>();
    final time = await openConfirmPage<DateTime>(
      context,
      options: [for (final o in a.timeOptions) option(o.value, o.voteCount)],
      participantCount: a.participants.length,
    );
    if (time != null) await _decide(() => repo.decideTime(a.id, time));
  }

  Future<void> _confirmPlace(Appointment a) async {
    ConfirmOption<Place> option(Place p, [int votes = 0]) => ConfirmOption(value: p, label: VoteOptionLabel.place(p), text: p.name, votes: votes);
    final repo = context.read<AppointmentRepository>();
    final place = await openConfirmPage<Place>(
      context,
      options: [for (final o in a.placeOptions) option(o.value, o.voteCount)],
      participantCount: a.participants.length,
    );
    if (place != null) await _decide(() => repo.decidePlace(a.id, place));
  }

  /// 시간·장소를 확정한다. 서버가 거절하면(이미 지난 시간 등) 안내를 띄운다.
  Future<void> _decide(Future<void> Function() run) async {
    try {
      await run();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('확정하지 못했어요. 잠시 후 다시 시도해 주세요')));
    }
  }

  /// 투표 종료하기(약속장만). 확인을 받고 "확정대기 중"으로 넘긴다.
  Future<void> _close(Appointment a, {required bool time}) async {
    final repo = context.read<AppointmentRepository>();
    if (!await confirmCloseVote(context)) return;
    try {
      if (time) {
        await repo.closeTimeVote(a.id);
      } else {
        await repo.closePlaceVote(a.id);
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('투표를 종료하지 못했어요. 잠시 후 다시 시도해 주세요')));
    }
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.appointment, required this.live});

  final Appointment appointment;
  final bool live;

  @override
  Widget build(BuildContext context) {
    final a = appointment;
    final me = context.read<AppointmentRepository>().me.id;
    final host = a.isHost(me);
    final status = switch (a.status) {
      AppointmentStatus.coordinating => '조율중',
      AppointmentStatus.confirmed => '확정',
      AppointmentStatus.completed => '완료',
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        _CoverPhoto(appointment: a, editable: host),
        const SizedBox(width: 17),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 27),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(a.name, style: GamText.title20, maxLines: 2, overflow: TextOverflow.ellipsis)),
                // 이름 바꾸기는 약속장만 한다(서버도 약속장만 받는다).
                if (host) ...[
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => context.push(AppRoutes.rename(a.id)),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                      decoration: BoxDecoration(
                        color: GamColors.blueChip,
                        borderRadius: BorderRadius.circular(25),
                        border: Border.all(color: GamColors.blueChipBorder, width: 1.3),
                      ),
                      child: Text('변경', style: GamText.meta11.copyWith(color: Colors.white)),
                    ),
                  ),
                ],
              ]),
              const SizedBox(height: 16),
              MemberAvatars(a.participants),
            ]),
          ),
        ),
      ]),
      const SizedBox(height: 10),
      MetaLine(
        leading: const GamIcon('ic_calendar_clock', size: 16),
        // 방 멤버는 참여 전에도 약속을 본다. 투표하거나 "약속 참여하기"를 누르면 참여자가 된다.
        parts: [status, '${a.participants.length}명 참여', if (!a.hasMember(me)) '나는 참여 전'],
      ),
      const SizedBox(height: 16),
      SizedBox(
        height: 52,
        child: Row(children: [
          GestureDetector(
            onTap: () => _copyInvite(context, a),
            child: const Tooltip(message: '초대 링크 복사', child: GamIcon('ic_share', size: 22)),
          ),
          const SizedBox(width: 26),
          // 디자인에는 메뉴 내용이 없다. 벌칙은 시간·장소가 둘 다 정해지기 전까지 약속장만 정한다.
          if (host && a.isCoordinating)
            PopupMenuButton<void>(
              tooltip: '더보기',
              padding: EdgeInsets.zero,
              itemBuilder: (_) => [
                PopupMenuItem(onTap: () => context.push(AppRoutes.penalty(a.id)), child: Text(a.penalty == null ? '벌칙 정하기' : '벌칙 바꾸기')),
              ],
              child: const GamIcon('ic_dots_vertical', size: 22),
            )
          else
            const GamIcon('ic_dots_vertical', size: 22),
          const Spacer(),
          if (live)
            PillButton(
              '지도에서 보기',
              icon: const GamIcon('ic_map_pin', size: 24),
              textStyle: GamText.button12.copyWith(color: GamColors.text800),
              padding: const EdgeInsets.fromLTRB(14, 13, 16, 13),
              onTap: () => openLiveMap(context, a.id),
            ),
        ]),
      ),
    ]);
  }

  static void _copyInvite(BuildContext context, Appointment a) => copyGroupInvite(context, a.groupId);
}

/// 약속 대표사진. 약속장이 누르면 앨범에서 골라 바꾼다(서버도 약속장만 받는다).
/// 이미 넣은 사진이 있으면 다시 고를지 기본 그림으로 되돌릴지 먼저 묻는다.
class _CoverPhoto extends StatefulWidget {
  const _CoverPhoto({required this.appointment, required this.editable});

  final Appointment appointment;
  final bool editable;

  @override
  State<_CoverPhoto> createState() => _CoverPhotoState();
}

class _CoverPhotoState extends State<_CoverPhoto> {
  var _saving = false;

  Future<void> _edit() async {
    if (widget.appointment.coverImageUrl != null) {
      final reset = await showModalBottomSheet<bool>(context: context, builder: (_) => const _CoverPhotoSheet());
      if (reset == null || !mounted) return;
      if (reset) return _save(null);
    }
    final photo = await pickPhoto(context);
    if (photo != null && mounted) await _save(photo);
  }

  Future<void> _save(Uint8List? photo) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      await context.read<AppointmentRepository>().setCoverPhoto(widget.appointment.id, photo);
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('대표사진을 바꾸지 못했어요. 잠시 후 다시 시도해 주세요')));
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final card = PhotoCard(image: CoverImage(widget.appointment), width: 122, height: 133.349);
    if (!widget.editable) return card;
    return PhotoEdit(label: '대표사진 바꾸기', busy: _saving, onTap: _edit, badgeOffset: const Offset(4, 4), child: card);
  }
}

/// 다시 고르기면 false, 기본 그림으로 되돌리기면 true로 닫힌다.
class _CoverPhotoSheet extends StatelessWidget {
  const _CoverPhotoSheet();

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text('대표사진', style: GamText.section16.copyWith(fontSize: 18)),
            const SizedBox(height: 12),
            for (final (label, reset) in [('앨범에서 고르기', false), ('기본 그림으로 되돌리기', true)])
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(label, style: GamText.name15),
                onTap: () => Navigator.of(context).pop(reset),
              ),
          ]),
        ),
      );
}

/// 투표 중인 섹션 제목 아래 "방금 전 · 30분 후 종료". 남은 시간이 줄어들도록 30초마다 다시 그린다.
/// Figma: 11 Medium #666666, 행간 130%, 가운데 점은 11 Black #999999, 간격 3.
class _VoteTiming extends StatefulWidget {
  const _VoteTiming({required this.startedAt, required this.endsAt});

  /// 투표 설정을 저장하기 전(시각을 모름)이면 null.
  static Widget? of(DateTime? startedAt, DateTime? endsAt) =>
      startedAt == null || endsAt == null ? null : _VoteTiming(startedAt: startedAt, endsAt: endsAt);

  final DateTime startedAt;
  final DateTime endsAt;

  @override
  State<_VoteTiming> createState() => _VoteTimingState();
}

class _VoteTimingState extends State<_VoteTiming> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final text = GamText.meta11.copyWith(height: 1.3);
    return Row(children: [
      Text(DateText.ago(widget.startedAt, now: now), style: text),
      const SizedBox(width: 3),
      Text('·', style: GamText.dot11),
      const SizedBox(width: 3),
      Text(DateText.endsIn(widget.endsAt, now: now), style: text),
    ]);
  }
}

/// 시간·장소 섹션 제목 오른쪽 ··· 메뉴(약속장만). 공유하기·수정하기·삭제하기. (Figma 수정 버튼)
/// 삭제하기는 전체 삭제인지 선택 삭제인지 디자인 확인 전이라 아직 안내만 띄운다.
///
/// Figma 그림자(box-shadow 0 0 4 rgba(33,33,33,.2))는 PopupMenuButton의 elevation으로 낼 수 없어서
/// 메뉴 상자를 직접 그려 ··· 아래에 띄운다. 바깥을 누르면 닫힌다.
class _VoteMenu extends StatefulWidget {
  const _VoteMenu({required this.onShare, required this.onEdit});

  final VoidCallback onShare;
  final VoidCallback onEdit;

  @override
  State<_VoteMenu> createState() => _VoteMenuState();
}

class _VoteMenuState extends State<_VoteMenu> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();

  /// 메뉴를 닫고 고른 항목을 실행한다.
  void _pick(VoidCallback action) {
    _portal.hide();
    action();
  }

  @override
  Widget build(BuildContext context) => CompositedTransformTarget(
        link: _link,
        child: OverlayPortal(
          controller: _portal,
          overlayChildBuilder: (_) => Stack(children: [
            Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _portal.hide)),
            // Figma: 메뉴 오른쪽 끝이 ··· 아이콘 오른쪽보다 1 안쪽, 위는 아이콘 바로 아래. 아이콘 둘레 여백 4를 뺀다.
            CompositedTransformFollower(
              link: _link,
              targetAnchor: Alignment.bottomRight,
              followerAnchor: Alignment.topRight,
              offset: const Offset(-5, -3),
              child: _menu(),
            ),
          ]),
          child: Tooltip(
            message: '더보기',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _portal.toggle,
              child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.more_horiz, size: 24, color: GamColors.text900)),
            ),
          ),
        ),
      );

  /// Figma 항목 글자: Pretendard Regular 14, 행간 100%, 자간 -0.25, #2C2E30.
  static final _itemText = GamText.body16.copyWith(fontSize: 14, fontWeight: FontWeight.w400, letterSpacing: -0.25, color: const Color(0xFF2C2E30));

  /// Figma: 너비 124, 항목 높이 46(전체 138), 여백 0, 모서리 16, 흰 바탕, 그림자 0 0 4 rgba(33,33,33,.2).
  /// 항목은 안쪽 여백 16, 누르는 동안 #F4F5F7.
  Widget _menu() => Container(
        width: 124,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [BoxShadow(color: Color(0x33212121), blurRadius: 4)],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (label, action) in [
                ('공유하기', widget.onShare),
                ('수정하기', widget.onEdit),
                ('삭제하기', () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('삭제하기는 준비 중이에요')))),
              ])
                InkWell(
                  onTap: () => _pick(action),
                  highlightColor: GamColors.pickPage,
                  splashFactory: NoSplash.splashFactory,
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.all(16),
                    alignment: Alignment.centerLeft,
                    child: Text(label, style: _itemText),
                  ),
                ),
            ]),
          ),
        ),
      );
}

/// 정해진 시간. 위치 공유 시간이면 오른쪽 아래에 남은 시간.
class _TimeCard extends StatelessWidget {
  const _TimeCard({required this.time, this.countdown = false});

  final DateTime? time;
  final bool countdown;

  @override
  Widget build(BuildContext context) {
    final t = time;
    return InfoCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text(t == null ? '아직 정하지 않았어요' : DateText.date(t), style: GamText.body14),
        ),
        if (t != null) ...[
          const SizedBox(height: 4),
          Text(DateText.time(t), style: GamText.regular13),
        ],
        if (countdown && t != null) ...[
          const SizedBox(height: 16),
          Row(mainAxisAlignment: MainAxisAlignment.end, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Text('Time Left', style: GamText.regular12.copyWith(color: GamColors.text400)),
            ),
            const SizedBox(width: 8),
            Flexible(child: CountdownText(target: t, style: GamText.matrix(36, color: GamColors.text900))),
          ]),
        ],
      ]),
    );
  }
}

/// 정해진 장소 + 현재 날씨. 날씨를 받아오지 못하면 날씨 칸을 숨긴다.
/// 정한 벌칙. 디자인 없음: 장소 카드와 같은 모양으로 벌칙과 지각 기준을 보여준다. (팀 정책: 늦은 사람 전원)
class _PenaltyCard extends StatelessWidget {
  const _PenaltyCard({required this.appointment});

  final Appointment appointment;

  @override
  Widget build(BuildContext context) => InfoCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text(appointment.penalty!, style: GamText.body14),
          ),
          const SizedBox(height: 4),
          Text('${appointment.lateThresholdMinutes}분 넘게 늦은 사람 모두', style: GamText.regular13),
        ]),
      );
}

class _PlaceCard extends StatefulWidget {
  const _PlaceCard({required this.appointmentId, required this.place});

  final String appointmentId;
  final Place? place;

  @override
  State<_PlaceCard> createState() => _PlaceCardState();
}

class _PlaceCardState extends State<_PlaceCard> {
  late var _weather = _load();

  /// 다시 그릴 때마다 부르지 않도록, 장소가 바뀔 때만 새로 받아온다.
  @override
  void didUpdateWidget(_PlaceCard old) {
    super.didUpdateWidget(old);
    if (old.place?.name != widget.place?.name) _weather = _load();
  }

  Future<({double temperature, int code})?> _load() async =>
      widget.place == null ? null : context.read<AppointmentRepository>().weatherOf(widget.appointmentId);

  @override
  Widget build(BuildContext context) {
    final p = widget.place;
    return InfoCard(
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text(p?.name ?? '아직 정하지 않았어요', style: GamText.body14),
            ),
            if (p != null) ...[
              const SizedBox(height: 4),
              Text(
                p.address.isNotEmpty ? p.address : p.description,
                style: GamText.regular13,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ]),
        ),
        if (p != null)
          FutureBuilder(
            future: _weather,
            builder: (context, snapshot) {
              final weather = snapshot.data;
              if (weather == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(left: 32),
                child: Column(children: [
                  _WeatherIcon(weather.code),
                  const SizedBox(height: 3),
                  Text('${weather.temperature.round()}°C', style: GamText.regular12.copyWith(color: GamColors.text800)),
                ]),
              );
            },
          ),
      ]),
    );
  }
}

/// WMO 날씨 코드별 아이콘. 흐림은 Figma 아이콘, 나머지는 디자인 아이콘이 없어 Flutter 기본 아이콘을 쓴다.
class _WeatherIcon extends StatelessWidget {
  const _WeatherIcon(this.code);

  final int code;

  @override
  Widget build(BuildContext context) {
    final icon = switch (code) {
      0 => Icons.wb_sunny_outlined,
      >= 1 && <= 3 => null,
      45 || 48 => Icons.foggy,
      >= 51 && <= 67 || >= 80 && <= 82 => Icons.umbrella_outlined,
      >= 71 && <= 77 || 85 || 86 => Icons.ac_unit,
      >= 95 => Icons.thunderstorm_outlined,
      _ => null,
    };
    return icon == null ? const GamIcon('ic_cloud', size: 22) : Icon(icon, size: 22, color: GamColors.text800);
  }
}

/// 추천 장소·장소 정하기 목록의 한 줄: 썸네일 + 이름 + 분류 · 도보, 오른쪽 (+).
class PlaceListRow extends StatelessWidget {
  const PlaceListRow({super.key, required this.place, required this.onAdd, required this.divider, this.last = false, this.added = false});

  final Place place;
  final VoidCallback onAdd;
  final Color divider;
  final bool last;
  final bool added;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 8),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: divider))),
        child: Row(children: [
          Expanded(child: VoteOptionLabel.place(place)),
          GestureDetector(
            onTap: added ? null : onAdd,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: added ? const GamIcon('ic_check', size: 20) : const GamIcon('ic_circle_plus', size: 20),
            ),
          ),
        ]),
      );
}

/// 시간·장소 상관없이 참여하기. 디자인 없음: 투표 대신 "언제 어디든 좋아요"로 참여한다.
/// 서버에서 후보 투표와 함께 고를 수 없어 고르면 내 투표가 지워진다.
class _RegardlessButton extends StatelessWidget {
  const _RegardlessButton({required this.appointment, required this.onTap});

  final Appointment appointment;
  final ValueChanged<bool> onTap;

  @override
  Widget build(BuildContext context) {
    final me = context.read<AppointmentRepository>().me.id;
    final selected = appointment.regardlessIds.contains(me);
    return GestureDetector(
      onTap: () => onTap(!selected),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          PickCheck(on: selected),
          const SizedBox(width: 8),
          Expanded(child: Text('시간·장소 상관없이 참여할게요', style: GamText.body14)),
        ]),
      ),
    );
  }
}

class _MissingAppointment extends StatelessWidget {
  const _MissingAppointment();

  @override
  Widget build(BuildContext context) => PinkFrame(
        child: Column(children: [
          FrameTopBar(leading: GamIconButton('ic_arrow_left', tooltip: '뒤로', onTap: () => context.go(AppRoutes.home))),
          Expanded(child: Center(child: Text('약속을 찾을 수 없어요.', style: GamText.body16))),
        ]),
      );
}
