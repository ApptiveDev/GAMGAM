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
/// 지금은 목업 장소 목록이고, 나중에 현재 위치 기준 주변 장소 검색이 들어온다.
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

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<Place> get _places {
    final keyword = _query.text.trim();
    if (keyword.isNotEmpty) {
      return [
        for (final (place, _) in MockData.nearbyPlaces)
          if (place.name.contains(keyword) || place.category.contains(keyword)) place,
      ];
    }
    return [
      for (final (place, tags) in MockData.nearbyPlaces)
        if (tags.contains(_category)) place,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.appointmentId;
    final added =
        id == null ? widget.added : {...?context.watch<AppointmentRepository>().findById(id)?.placeOptions.map((o) => o.value.name)};
    final places = _places;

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
                    setState(() => _category = category);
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
            child: places.isEmpty
                ? Padding(
                    padding: const EdgeInsets.only(top: 60),
                    child: Text('찾는 장소가 없어요', style: GamText.body14.copyWith(color: GamColors.text600)),
                  )
                : ListView(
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
                    ],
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
