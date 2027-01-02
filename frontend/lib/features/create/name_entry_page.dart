import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/photo/pick_photo.dart';
import '../../core/router/app_routes.dart';
import '../../core/theme/gam_colors.dart';
import '../../core/theme/gam_text.dart';
import '../../core/widgets/gam/gam_buttons.dart';
import '../../core/widgets/gam/photo_card.dart';
import '../../core/widgets/gam/photo_edit.dart';
import '../../core/widgets/gam/pink_frame.dart';
import '../../core/widgets/gam/server_image.dart';
import '../../data/api/api_client.dart';
import '../../data/repositories/appointment_repository.dart';

/// 그룹 폴더(방) 생성화면 / 그룹 → + 버튼 → 약속 생성화면.
/// 이름 하나만 받는 화면이라 약속 이름 "변경"에도 같이 쓴다.
class NameEntryPage extends StatefulWidget {
  const NameEntryPage.group({super.key})
      : _kind = _Kind.group,
        groupId = null,
        appointmentId = null;

  const NameEntryPage.appointment({super.key, required String this.groupId})
      : _kind = _Kind.appointment,
        appointmentId = null;

  const NameEntryPage.rename({super.key, required String this.appointmentId})
      : _kind = _Kind.rename,
        groupId = null;

  final _Kind _kind;
  final String? groupId;
  final String? appointmentId;

  @override
  State<NameEntryPage> createState() => _NameEntryPageState();
}

enum _Kind { group, appointment, rename }

class _NameEntryPageState extends State<NameEntryPage> {
  late final TextEditingController _name;
  var _saving = false;

  /// 약속을 만들 때 고른 대표사진. 고르지 않으면 기본 그림이다.
  Uint8List? _photo;

  @override
  void initState() {
    super.initState();
    final current = widget._kind == _Kind.rename ? context.read<AppointmentRepository>().findById(widget.appointmentId!)?.name : null;
    _name = TextEditingController(text: current)..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _title => switch (widget._kind) {
        _Kind.group => '그룹 이름을 지정하세요',
        _Kind.appointment || _Kind.rename => '약속 이름을 지정하세요',
      };

  String get _hint => widget._kind == _Kind.group ? '앱티브' : '토요일 등산';

  Future<void> _submit() async {
    final name = _name.text.trim();
    if (name.isEmpty || _saving) return;
    setState(() => _saving = true);
    final repo = context.read<AppointmentRepository>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      switch (widget._kind) {
        case _Kind.group:
          final group = await repo.createGroup(name);
          if (mounted) context.pushReplacement(AppRoutes.group(group.id));
        case _Kind.appointment:
          // 서버가 돌려준 약속 id로 상세를 연다.
          final appointment = await repo.createAppointment(groupId: widget.groupId!, name: name);
          // 약속은 이미 만들어졌으므로 사진만 실패하면 약속으로 들어가서 알려 준다.
          if (_photo case final photo?) {
            try {
              await repo.setCoverPhoto(appointment.id, photo);
            } catch (_) {
              messenger.showSnackBar(const SnackBar(content: Text('약속은 만들었지만 사진을 올리지 못했어요. 약속 화면에서 다시 넣어 주세요')));
            }
          }
          if (mounted) context.pushReplacement(AppRoutes.room(appointment.id));
        case _Kind.rename:
          await repo.rename(widget.appointmentId!, name);
          if (mounted) context.pop();
      }
    } catch (e) {
      // 실패하면 쓴 이름을 그대로 두고 다시 누를 수 있게 한다.
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorMessage(e))));
    }
  }

  Future<void> _pickPhoto() async {
    final photo = await pickPhoto(context);
    if (photo != null && mounted) setState(() => _photo = photo);
  }

  String _errorMessage(Object error) => switch (error) {
        ApiException(statusCode: 403) => widget._kind == _Kind.rename ? '약속장만 이름을 바꿀 수 있어요' : '이 그룹에 약속을 만들 수 없어요',
        ApiException(statusCode: 400) => '이름은 50자까지 쓸 수 있어요',
        _ => '저장하지 못했어요. 잠시 후 다시 시도해 주세요',
      };

  @override
  Widget build(BuildContext context) => PinkFrame(
        fadeStart: 0.082,
        fadeEnd: 0.464,
        child: SafeArea(
            child: Align(
              // 대표사진이 있으면 위에서부터 놓는다. 가운데에 두면 제목이 Figma 자리(위에서 200)보다 내려가 밝은 배경에서 안 보인다.
              alignment: widget._kind == _Kind.appointment ? Alignment.topCenter : Alignment.center,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(19, widget._kind == _Kind.appointment ? 12 : 0, 19, 0),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (widget._kind == _Kind.appointment) ...[
                    PhotoEdit(
                      label: '대표사진 고르기',
                      onTap: _saving ? null : _pickPhoto,
                      badgeOffset: const Offset(8, 8),
                      child: PhotoCard(
                        image: switch (_photo) {
                          final photo? => Image.memory(photo, fit: BoxFit.cover, gaplessPlayback: true),
                          null => Image.asset(ServerImage.defaultCover, fit: BoxFit.cover),
                        },
                      ),
                    ),
                    const SizedBox(height: 28),
                  ],
                  Text(_title, style: GamText.title20.copyWith(color: GamColors.onBlueTitle)),
                  const SizedBox(height: 54),
                  TextField(
                    controller: _name,
                    autofocus: true,
                    maxLength: 50,
                    textAlign: TextAlign.center,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    style: GamText.title24,
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: _hint,
                      hintStyle: GamText.title24.copyWith(color: Colors.white.withValues(alpha: 0.45)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                      enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: GamColors.nameUnderline, width: 1.3)),
                      focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Colors.white, width: 1.3)),
                    ),
                  ),
                  const SizedBox(height: 58),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    PillButton('취소', style: PillStyle.outline, onTap: () => context.pop()),
                    const SizedBox(width: 20),
                    PillButton(
                      switch (widget._kind) {
                        _Kind.rename => '변경',
                        _ => _saving && _photo != null ? '만드는 중…' : '만들기',
                      },
                      onTap: _name.text.trim().isEmpty || _saving ? null : _submit,
                    ),
                  ]),
                ]),
              ),
            ),
        ),
      );
}
