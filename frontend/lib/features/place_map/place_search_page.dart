import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/widgets/gam/gam_icon.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../data/api/api_client.dart';
import '../../data/models/geo_point.dart';
import '../../data/models/place.dart';
import '../../data/repositories/appointment_repository.dart';

/// 장소·주소 검색. 결과를 누르면 그 장소, 뒤로 가면 null.
/// [near]가 있으면 그 근처부터 찾는다(지도 화면의 지금 가운데).
/// 디자인이 없어 장소 정하기 지도와 같은 흰 바탕·둥근 입력칸으로 맞췄다.
Future<Place?> openPlaceSearch(BuildContext context, {GeoPoint? near}) =>
    Navigator.of(context).push<Place>(MaterialPageRoute(builder: (_) => PlaceSearchPage(near: near)));

/// 장소 검색이 실패했을 때 보여줄 문구.
String placeSearchErrorMessage(Object error) {
  if (error is! ApiException) return '서버에 연결하지 못했어요. 잠시 후 다시 시도해 주세요';
  return switch (error.code) {
    // 서버에 카카오 검색 키가 없거나 카카오가 장애일 때.
    'PROVIDER_UNAVAILABLE' => '장소 검색을 지금 쓸 수 없어요.\n지도를 움직여 직접 골라 주세요',
    'BAD_REQUEST' || 'VALIDATION_ERROR' => '검색어를 확인해 주세요',
    _ => '잠시 문제가 생겼어요. 조금 뒤에 다시 시도해 주세요',
  };
}

class PlaceSearchPage extends StatefulWidget {
  const PlaceSearchPage({super.key, this.near});

  final GeoPoint? near;

  @override
  State<PlaceSearchPage> createState() => _PlaceSearchPageState();
}

class _PlaceSearchPageState extends State<PlaceSearchPage> {
  final _query = TextEditingController();
  var _loading = false;

  /// 검색하기 전이면 null.
  List<Place>? _results;
  String? _attribution;
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await context.read<AppointmentRepository>().searchPlaces(query, near: widget.near);
      if (!mounted) return;
      setState(() {
        _results = result.places;
        _attribution = result.attribution;
      });
    } catch (e) {
      if (mounted) setState(() => _error = placeSearchErrorMessage(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => PinkFrame(
        background: FrameBackground.white,
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 20, 8),
              child: Row(children: [
                GamIconButton('ic_arrow_left_dark', tooltip: '뒤로', onTap: () => Navigator.of(context).pop()),
                const SizedBox(width: 4),
                Expanded(child: _field()),
              ]),
            ),
            Expanded(child: _body()),
          ]),
        ),
      );

  /// 둥근 회색 입력칸. 키보드의 검색 버튼이나 돋보기로 찾는다. 서버는 검색어를 100자까지 받는다.
  Widget _field() => Container(
        height: 48,
        padding: const EdgeInsets.only(left: 18, right: 6),
        decoration: BoxDecoration(color: GamColors.pickPage, borderRadius: BorderRadius.circular(24)),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _query,
              autofocus: true,
              textInputAction: TextInputAction.search,
              inputFormatters: [LengthLimitingTextInputFormatter(100)],
              onSubmitted: (_) => _search(),
              style: GamText.body16,
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '장소·주소 검색',
                hintStyle: GamText.body16.copyWith(color: GamColors.text400),
              ),
            ),
          ),
          GamIconButton('ic_search_grey', tooltip: '검색', onTap: _search),
        ]),
      );

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final error = _error;
    if (error != null) return _Message(error);
    final results = _results;
    if (results == null) return const _Message('장소 이름이나 주소를 입력해 주세요');
    if (results.isEmpty) return const _Message('검색 결과가 없어요');
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      children: [
        for (final place in results) _ResultRow(place: place, onTap: () => Navigator.of(context).pop(place)),
        if (_attribution case final attribution?)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(attribution, textAlign: TextAlign.center, style: GamText.caption12.copyWith(color: GamColors.text400)),
          ),
      ],
    );
  }
}

/// 결과 한 줄: 이름, 그 아래 "분류 · 주소".
class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.place, required this.onTap});

  final Place place;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final meta = [if (place.category.isNotEmpty) place.category, if (place.address.isNotEmpty) place.address].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: GamColors.cardBorder))),
        child: Row(children: [
          const GamIcon('ic_map_pin', size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(place.name, style: GamText.body16, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(meta, style: GamText.regular13, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(32, 48, 32, 0),
        child: Align(
          alignment: Alignment.topCenter,
          child: Text(text, textAlign: TextAlign.center, style: GamText.body14.copyWith(color: GamColors.text400, height: 1.5)),
        ),
      );
}
