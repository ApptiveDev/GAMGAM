import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/widgets/gam/gam_buttons.dart';
import '../../core/widgets/gam/gam_icon.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../data/models/geo_point.dart';
import '../../data/models/place.dart';
import 'widgets/pick_map_view.dart';

/// 지도에서 위치를 골라 장소로 돌려준다. 확인을 누르면 고른 장소, 뒤로 가면 null. (Figma 장소정하기_지도)
/// [initial]에 좌표가 있으면 그 자리에서, 없으면 내 위치에서 시작한다.
Future<Place?> openPlaceMapPage(BuildContext context, {Place? initial}) =>
    Navigator.of(context).push<Place>(MaterialPageRoute(builder: (_) => PlaceMapPage(initial: initial)));

class PlaceMapPage extends StatefulWidget {
  const PlaceMapPage({super.key, this.initial});

  final Place? initial;

  @override
  State<PlaceMapPage> createState() => _PlaceMapPageState();
}

class _PlaceMapPageState extends State<PlaceMapPage> {
  final _camera = PickMapCamera();
  late GeoPoint _center = widget.initial?.location ?? GeoPoint.hongikUniv;
  GeoPoint? _me;

  /// 지도를 한 번이라도 움직였는지. 움직이기 전에는 [PlaceMapPage.initial]을 그대로 보여준다.
  var _moved = false;

  @override
  void initState() {
    super.initState();
    _locate(focus: widget.initial?.location == null);
  }

  /// 내 위치를 받아 파란 점을 찍는다. [focus]면 지도도 그리로 옮긴다.
  Future<void> _locate({required bool focus}) async {
    final me = await _currentPosition();
    if (!mounted) return;
    if (me == null) {
      if (focus) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('현재 위치를 가져오지 못했어요')));
      return;
    }
    setState(() => _me = me);
    if (focus) _camera.moveTo(me);
  }

  Future<GeoPoint?> _currentPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high));
      return GeoPoint(p.latitude, p.longitude);
    } catch (_) {
      return null;
    }
  }

  /// 지금 핀이 가리키는 장소.
  /// 좌표 → 장소명·주소 변환 API가 아직 없어서 이름은 "선택한 위치", 설명은 좌표로 둔다.
  Place get _picked {
    final initial = widget.initial;
    if (!_moved && initial != null && initial.location != null) return initial;
    return Place(
      name: '선택한 위치',
      description: '${_center.latitude.toStringAsFixed(4)}, ${_center.longitude.toStringAsFixed(4)}',
      location: _center,
    );
  }

  @override
  Widget build(BuildContext context) {
    final picked = _picked;
    return PinkFrame(
      background: FrameBackground.white,
      child: Column(children: [
        Expanded(
          child: Stack(children: [
            PickMapView(
              initialCenter: _center,
              myLocation: _me,
              camera: _camera,
              onCenterChanged: (center) => setState(() {
                _center = center;
                _moved = true;
              }),
            ),
            const Center(child: _CenterPin()),
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Row(children: [
                  _RoundButton(icon: 'ic_arrow_left_dark', tooltip: '뒤로', onTap: () => Navigator.of(context).pop()),
                  const Spacer(),
                  _RoundButton(
                    icon: 'ic_search_grey',
                    tooltip: '장소 검색',
                    onTap: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('장소 검색은 준비 중이에요'))),
                  ),
                ]),
              ),
            ),
            Positioned(
              right: 20,
              bottom: 24,
              child: _RoundButton(icon: 'ic_crosshair', tooltip: '현재 위치', onTap: () => _locate(focus: true)),
            ),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(picked.name, style: GamText.title20.copyWith(color: GamColors.text900), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 12),
              Text(
                picked.address.isNotEmpty ? picked.address : picked.description,
                style: GamText.body16.copyWith(color: GamColors.text400, fontWeight: FontWeight.w400),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 40),
              PillButton(
                '확인',
                expand: true,
                padding: const EdgeInsets.symmetric(vertical: 18),
                textStyle: GamText.body16,
                onTap: () => Navigator.of(context).pop(picked),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// 화면 가운데 고정 핀: "선택 위치" 말풍선 + 줄기 + 분홍 점. 분홍 점 가운데가 지도 가운데에 오도록 위로 올린다.
class _CenterPin extends StatelessWidget {
  const _CenterPin();

  static const _dot = 20.0;
  static const _stem = 14.0;
  static const _label = 34.0;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Transform.translate(
          // 전체 높이의 가운데 → 점의 가운데로 옮긴다.
          offset: const Offset(0, -(_label + _stem) / 2),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // alignment를 주면 상자가 화면 가로로 늘어나서, Row(min)로 글자 폭만큼만 잡고 세로 가운데에 둔다.
            Container(
              height: _label,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(color: GamColors.pink, borderRadius: BorderRadius.circular(_label / 2)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [Text('선택 위치', style: GamText.body13)]),
            ),
            Container(width: 2, height: _stem, color: GamColors.pink),
            Container(
              width: _dot,
              height: _dot,
              alignment: Alignment.center,
              decoration: const BoxDecoration(shape: BoxShape.circle, color: GamColors.pink),
              child: Container(width: 6, height: 6, color: Colors.white),
            ),
          ]),
        ),
      );
}

/// 지도 위에 떠 있는 흰 원형 버튼(50×50).
class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap});

  final String icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 50,
            height: 50,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              boxShadow: [BoxShadow(color: Color(0x33212121), blurRadius: 4)],
            ),
            child: GamIcon(icon, size: 24),
          ),
        ),
      );
}
