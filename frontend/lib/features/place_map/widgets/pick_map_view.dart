import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../../data/models/geo_point.dart';

/// 지도 밖 버튼(현재 위치)에서 카메라를 움직일 때 쓴다. 지도 SDK 타입은 노출하지 않는다.
class PickMapCamera {
  _PickMapViewState? _state;

  void moveTo(GeoPoint point) => _state?._moveTo(point);
}

/// 장소 정하기 지도의 지도 부분. 지도 SDK는 이 파일에서만 쓴다.
/// 카카오맵으로 바꿀 때(#23)는 이 위젯의 속만 갈아끼우면 된다.
///
/// 고르는 위치는 늘 화면 가운데다. 핀은 지도 밖에서 가운데에 그리고, 지도가 움직이면 [onCenterChanged]로 알린다.
class PickMapView extends StatefulWidget {
  const PickMapView({
    super.key,
    required this.initialCenter,
    required this.onCenterChanged,
    this.myLocation,
    this.camera,
  });

  final GeoPoint initialCenter;
  final ValueChanged<GeoPoint> onCenterChanged;

  /// 파란 점으로 보여줄 내 위치. 모르면 null.
  final GeoPoint? myLocation;
  final PickMapCamera? camera;

  @override
  State<PickMapView> createState() => _PickMapViewState();
}

class _PickMapViewState extends State<PickMapView> {
  final _controller = MapController();
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    widget.camera?._state = this;
  }

  @override
  void didUpdateWidget(covariant PickMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.camera != widget.camera) {
      oldWidget.camera?._state = null;
      widget.camera?._state = this;
    }
  }

  @override
  void dispose() {
    if (widget.camera?._state == this) widget.camera?._state = null;
    _controller.dispose();
    super.dispose();
  }

  void _moveTo(GeoPoint point) {
    if (_ready) _controller.move(_latLng(point), _controller.camera.zoom < 16 ? 16 : _controller.camera.zoom);
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.myLocation;
    return FlutterMap(
      mapController: _controller,
      options: MapOptions(
        initialCenter: _latLng(widget.initialCenter),
        initialZoom: 17,
        backgroundColor: const Color(0xFFE9E7E3),
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
        onMapReady: () => _ready = true,
        onPositionChanged: (camera, _) => widget.onCenterChanged(GeoPoint(camera.center.latitude, camera.center.longitude)),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'app.gamgam',
        ),
        if (me != null) MarkerLayer(markers: [Marker(point: _latLng(me), width: 36, height: 36, child: const _MyLocationDot())]),
        // 타일 출처 표시(OSM 이용 조건). 오른쪽 아래는 현재 위치 버튼 자리라 왼쪽 아래에 둔다.
        const RichAttributionWidget(
          alignment: AttributionAlignment.bottomLeft,
          attributions: [TextSourceAttribution('OpenStreetMap contributors')],
        ),
      ],
    );
  }

  static LatLng _latLng(GeoPoint p) => LatLng(p.latitude, p.longitude);
}

/// 내 위치: 연한 파란 원 안의 흰 테두리 파란 점.
class _MyLocationDot extends StatelessWidget {
  const _MyLocationDot();

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x406FAEFF)),
        alignment: Alignment.center,
        child: Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF6FAEFF),
            border: Border.all(color: Colors.white, width: 2),
          ),
        ),
      );
}
