import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/widgets/gam/gam_icon.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../data/mock/mock_data.dart';
import '../../data/models/place.dart';
import '../../data/repositories/appointment_repository.dart';
import 'appointment_page.dart';
import 'vote_messages.dart';

/// 추천 장소에서 하나 골라 돌려준다. 고르지 않으면 null.
typedef PickRecommendedPlace = Future<Place?> Function(BuildContext context);

/// 추천 장소 페이지를 "하나 고르기"로 연다. ⊕를 누르면 그 장소를 돌려주며 닫힌다.
/// [added]에 있는 이름은 이미 고른 것으로 보여준다.
Future<Place?> openRecommendPlaces(BuildContext context, {Set<String> added = const {}}) =>
    Navigator.of(context).push<Place>(MaterialPageRoute(builder: (_) => PlacePickerPage(added: added)));

/// 추천 장소. 분류를 고르거나 검색해서 장소를 고른다. (Figma 1720:17168, 검색 1573:22540)
/// [appointmentId]가 있으면 ⊕로 그 약속의 투표 후보에 바로 올리고(투표 중 "더보기"),
/// 없으면 하나 골라 돌려준다([openRecommendPlaces]).
/// 분류는 서버 추천(내가 저장한 장소·같은 방 장소 기록), 검색은 서버 장소 검색(카카오)을 쓴다.
/// 서버 추천 맥락이 없는 분류(데이트·카페 등)는 아직 목업 장소다.
class PlacePickerPage extends StatefulWidget {
  const PlacePickerPage({super.key, this.appointmentId, this.added = const {}});

  final String? appointmentId;
  final Set<String> added;

  @override
  State<PlacePickerPage> createState() => _PlacePickerPageState();
}

class _PlacePickerPageState extends State<PlacePickerPage> {
  final _query = TextEditingController();
  var _category = '친구와 식사';
  late Future<List<Place>> _places;

  /// 마지막으로 불러온 검색어. 같은 검색어로 다시 부르지 않는다.
  var _keyword = '';
  Timer? _typing;

  @override
  void initState() {
    super.initState();
    _places = _load();
    _query.addListener(() {
      setState(() {});
      // 글자를 칠 때마다 검색하지 않고 잠깐 멈추면 검색한다.
      _typing?.cancel();
      _typing = Timer(const Duration(milliseconds: 300), () {
        if (mounted && _query.text.trim() != _keyword) setState(() => _places = _load());
      });
    });
  }

  @override
  void dispose() {
    _typing?.cancel();
    _query.dispose();
    super.dispose();
  }

  /// 검색 결과의 데이터 출처(카카오). 결과와 함께 보여줘야 한다. 분류 추천이면 null.
  String? _attribution;

  Future<List<Place>> _load() {
    final repo = context.read<AppointmentRepository>();
    _keyword = _query.text.trim();
    _attribution = null;
    if (_keyword.isEmpty) return repo.recommendPlaces(appointmentId: widget.appointmentId, category: _category);
    // 장소 검색(`GET /places/search`). 서버에 검색 키가 없으면 503으로 "불러오지 못했어요"가 뜬다.
    return repo.searchPlaces(_keyword).then((result) {
      _attribution = result.attribution;
      return result.places;
    });
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.appointmentId;
    final added =
        id == null ? widget.added : {...?context.watch<AppointmentRepository>().findById(id)?.placeOptions.map((o) => o.value.name)};
    return PinkFrame(
      background: FrameBackground.white,
      child: Stack(children: [
        Column(children: [
          FrameTopBar(
            leading: GamIconButton('ic_arrow_left_dark', tooltip: '뒤로', onTap: () => Navigator.of(context).pop()),
            middle: Padding(padding: const EdgeInsets.only(left: 2), child: Text('추천 장소', style: GamText.body16)),
            // 현재 위치로 보기는 지도 담당 화면과 함께 붙인다.
            trailing: const Padding(padding: EdgeInsets.all(11), child: GamIcon('ic_crosshair', size: 22)),
          ),
          SizedBox(
            height: 70,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              itemCount: MockData.placeCategories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final category = MockData.placeCategories[i];
                final selected = _query.text.trim().isEmpty && category == _category;
                return GestureDetector(
                  onTap: () {
                    _query.clear();
                    setState(() {
                      _category = category;
                      _places = _load();
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? GamColors.pinkStrong : GamColors.surface,
                      borderRadius: BorderRadius.circular(29),
                    ),
                    // 글자 위아래 여백을 똑같이 나눠 칩 가운데에 오게 한다.
                    child: Text(
                      category,
                      style: GamText.body14.copyWith(
                        color: selected ? GamColors.text900 : GamColors.text300,
                        height: 1,
                        leadingDistribution: TextLeadingDistribution.even,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Place>>(
              future: _places,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Align(
                    alignment: Alignment.topCenter,
                    child: Padding(padding: EdgeInsets.only(top: 60), child: CircularProgressIndicator(color: GamColors.text400)),
                  );
                }
                // 검색 키가 없거나 서버에 닿지 못하면 빈 목록과 다르게 안내하고 다시 시도할 수 있게 한다.
                if (snapshot.hasError) {
                  return _Notice('장소를 불러오지 못했어요', action: '다시 시도', onAction: () => setState(() => _places = _load()));
                }
                final places = snapshot.requireData;
                if (places.isEmpty) {
                  return _Notice(_keyword.isEmpty ? '아직 추천할 장소가 없어요\n아래에서 검색해 추가해 보세요' : '찾는 장소가 없어요');
                }
                return ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 140),
                  children: [
                    for (final (i, place) in places.indexed)
                      PlaceListRow(
                        place: place,
                        divider: GamColors.lineSoft,
                        last: i == places.length - 1,
                        added: added.contains(place.name),
                        onAdd: () => _add(place),
                      ),
                    if (_attribution != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text('장소 정보 제공: $_attribution', textAlign: TextAlign.center, style: GamText.body13.copyWith(color: GamColors.text500)),
                      ),
                  ],
                );
              },
            ),
          ),
        ]),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 213,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white.withValues(alpha: 0), Colors.white.withValues(alpha: 0.9)],
                  stops: const [0.479, 0.896],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 30,
          child: SafeArea(
            top: false,
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: GamColors.surface,
                borderRadius: BorderRadius.circular(59),
                border: Border.all(color: GamColors.canvas),
              ),
              child: Row(children: [
                const GamIcon('ic_search_grey', size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _query,
                    textInputAction: TextInputAction.search,
                    style: GamText.body13,
                    cursorColor: GamColors.text900,
                    decoration: InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      hintText: '무엇을 추가하시겠어요?',
                      hintStyle: GamText.body13.copyWith(color: GamColors.text600),
                    ),
                  ),
                ),
                if (_query.text.isNotEmpty)
                  GestureDetector(
                    onTap: _query.clear,
                    child: const Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: GamIcon('ic_x', size: 22, color: GamColors.text400),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Future<void> _add(Place place) async {
    final id = widget.appointmentId;
    if (id == null) {
      Navigator.of(context).pop(place);
      return;
    }
    final repo = context.read<AppointmentRepository>();
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    // 투표 중 "선택항목 추가 허용"이 꺼져 있으면 약속장만 더한다.
    if (repo.findById(id)?.canAddPlaceOption(repo.me.id) == false) {
      messenger.showSnackBar(const SnackBar(content: Text('이 투표는 약속장만 후보를 추가할 수 있어요')));
      return;
    }
    try {
      await repo.addPlaceOption(id, place);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(voteErrorMessage(e))));
      return;
    }
    if (!mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('${place.name}을(를) 후보에 올렸어요')));
  }
}

/// 목록 자리에 띄우는 안내 문구. [action]이 있으면 아래에 누를 수 있는 글자를 둔다.
class _Notice extends StatelessWidget {
  const _Notice(this.text, {this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.only(top: 60),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(text, textAlign: TextAlign.center, style: GamText.body14.copyWith(color: GamColors.text600)),
            if (action != null)
              TextButton(onPressed: onAction, child: Text(action!, style: GamText.body14.copyWith(color: GamColors.text900))),
          ]),
        ),
      );
}
