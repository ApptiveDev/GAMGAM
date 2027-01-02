import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/photo/pick_photo.dart';
import '../../core/router/app_routes.dart';
import '../../core/widgets/gam/photo_edit.dart';
import '../../core/widgets/gam/server_image.dart';
import '../../data/api/api_client.dart';
import '../../data/api/auth_controller.dart';
import '../../data/repositories/appointment_repository.dart';
import 'auth_messages.dart';
import 'widgets/auth_field.dart';
import 'widgets/auth_layout.dart';

/// 회원가입. 가입하면 같은 정보로 바로 로그인하고, 라우터가 홈으로 보낸다.
class SignupPage extends StatefulWidget {
  const SignupPage({super.key, this.from});

  /// 로그인한 뒤 돌아갈 주소. 초대 링크로 들어왔을 때만 있다.
  final String? from;

  @override
  State<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends State<SignupPage> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();

  var _busy = false;

  /// 고른 프로필 사진. 고르지 않아도 가입할 수 있다.
  Uint8List? _photo;

  /// 한 번 제출해 본 뒤부터 칸 아래 에러를 보여 준다.
  var _tried = false;
  String? _serverError;

  /// 이미 가입된 이메일. 이메일 칸 아래에 보여 주고, 이메일을 고치면 지운다.
  String? _takenEmail;

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _email, _password]) {
      c.addListener(() => setState(() => _serverError = null));
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _email, _password]) {
      c.dispose();
    }
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  String? get _nameError => _tried ? AuthRules.name(_name.text) : null;
  String? get _emailError {
    if (_takenEmail != null && _takenEmail == _email.text.trim()) return authErrorMessage(const ApiException(409, null, null));
    return _tried ? AuthRules.email(_email.text) : null;
  }

  String? get _passwordError => _tried ? AuthRules.password(_password.text) : null;
  bool get _filled => _name.text.trim().isNotEmpty && _email.text.trim().isNotEmpty && _password.text.isNotEmpty;
  bool get _valid => AuthRules.name(_name.text) == null && AuthRules.email(_email.text) == null && AuthRules.password(_password.text) == null;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() => _tried = true);
    if (!_valid) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final email = _email.text.trim();
    final name = _name.text.trim();
    final photo = _photo;
    final auth = context.read<AuthController>();
    final repo = context.read<AppointmentRepository>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await auth.signup(email: email, password: _password.text, name: name);
      if (photo != null) unawaited(_uploadPhoto(auth, repo, messenger, name, photo));
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        if (e.statusCode == 409) {
          _takenEmail = email;
        } else {
          _serverError = authErrorMessage(e);
        }
      });
    } catch (e) {
      if (mounted) setState(() => _serverError = authErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 사진 올리기는 로그인해야 돼서 가입한 뒤에 한다. 화면은 이미 홈으로 넘어가 있으므로 이 화면의 상태를 쓰지 않는다.
  static Future<void> _uploadPhoto(
    AuthController auth,
    AppointmentRepository repo,
    ScaffoldMessengerState messenger,
    String name,
    Uint8List photo,
  ) async {
    try {
      await auth.updateProfile(name: name, photo: photo);
      await repo.refresh();
    } catch (_) {
      if (messenger.mounted) {
        messenger.showSnackBar(const SnackBar(content: Text('가입은 됐지만 프로필 사진을 올리지 못했어요. 내정보에서 다시 넣어 주세요')));
      }
    }
  }

  Future<void> _pickPhoto() async {
    final photo = await pickPhoto(context);
    if (photo != null && mounted) setState(() => _photo = photo);
  }

  @override
  Widget build(BuildContext context) => AutofillGroup(
        child: AuthLayout(
          greeting: 'Nice to\nmeet you.',
          message: '감감에서 쓸 이름과\n로그인할 이메일을 알려 주세요.',
          greetingTrailing: PhotoEdit(
            label: '프로필 사진 고르기',
            onTap: _busy ? null : _pickPhoto,
            child: ProfileCircle(
              child: switch (_photo) {
                final photo? => Image.memory(photo, fit: BoxFit.cover, gaplessPlayback: true),
                null => Image.asset(ServerImage.defaultAvatar, fit: BoxFit.cover),
              },
            ),
          ),
          fields: [
            AuthField(
              controller: _name,
              label: '이름',
              hint: '친구들이 부를 이름',
              error: _nameError,
              maxLength: 30,
              autofillHints: const [AutofillHints.nickname],
              onSubmitted: (_) => _emailFocus.requestFocus(),
            ),
            AuthField(
              controller: _email,
              focusNode: _emailFocus,
              label: '이메일',
              hint: 'gamgam@email.com',
              error: _emailError,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              onSubmitted: (_) => _passwordFocus.requestFocus(),
            ),
            AuthField(
              controller: _password,
              focusNode: _passwordFocus,
              label: '비밀번호',
              hint: '8자 이상',
              error: _passwordError,
              obscure: true,
              maxLength: 64,
              autofillHints: const [AutofillHints.newPassword],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
            ),
          ],
          actions: [
            AuthNotice(_serverError),
            AuthSubmitButton('가입하기', busy: _busy, onTap: _filled ? _submit : null),
            const SizedBox(height: 8),
            AuthSwitchLink(
              question: '이미 계정이 있나요?',
              action: '로그인',
              onTap: () => context.go(AppRoutes.loginFrom(widget.from)),
            ),
          ],
        ),
      );
}
