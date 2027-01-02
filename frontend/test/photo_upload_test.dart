import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamgam/app.dart';
import 'package:gamgam/core/photo/pick_photo.dart';
import 'package:gamgam/data/api/api_client.dart';
import 'package:gamgam/data/repositories/api_appointment_repository.dart';
import 'package:gamgam/data/repositories/mock_live_location_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// 약속 대표사진·프로필 사진: 고르기 → 올릴 JPG 만들기 → `POST /media` → 주소 저장.
void main() {
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher.views.first;
    view.physicalSize = const Size(360 * 3, 760 * 3);
    view.devicePixelRatio = 3;
  });

  group('올릴 JPG 만들기', () {
    testWidgets('휴대폰 세로 사진(EXIF 회전)을 똑바로 세우고 회전 정보는 남기지 않는다', (tester) async {
      // 저장된 그림은 가로 60×40이고 왼쪽이 빨강. "시계 방향으로 90도 돌려 보라"(6)는 정보가 있다.
      final source = img.Image(width: 60, height: 40);
      img.fill(source, color: img.ColorRgb8(0, 0, 255));
      img.fillRect(source, x1: 0, y1: 0, x2: 29, y2: 39, color: img.ColorRgb8(255, 0, 0));
      source.exif.imageIfd.orientation = 6;

      final result = await tester.runAsync(() => toUploadJpeg(img.encodeJpg(source, quality: 100)));
      final out = img.decodeJpg(result!)!;
      expect((out.width, out.height), (40, 60));
      expect(out.exif.imageIfd.hasOrientation, isFalse);
      expect(out.getPixel(20, 5).r, greaterThan(200), reason: '왼쪽이던 빨강이 위로 온다');
      expect(out.getPixel(20, 55).b, greaterThan(200));
    });

    testWidgets('큰 사진은 긴 변 1280, 900KB 이하로 줄인다', (tester) async {
      final source = img.Image(width: 2000, height: 1000);
      var seed = 7;
      for (final p in source) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        p.setRgb(seed >> 8 & 255, seed >> 12 & 255, seed >> 16 & 255);
      }
      final result = await tester.runAsync(() => toUploadJpeg(img.encodeJpg(source, quality: 95)));
      final out = img.decodeJpg(result!)!;
      expect((out.width, out.height), (1280, 640));
      expect(result.length, lessThanOrEqualTo(900 * 1024));
    });

    testWidgets('투명한 PNG는 흰 바탕의 JPG가 된다', (tester) async {
      final result = await tester.runAsync(() => toUploadJpeg(img.encodePng(img.Image(width: 10, height: 10, numChannels: 4))));
      expect(result!.sublist(0, 2), [0xFF, 0xD8]);
      expect(img.decodeJpg(result)!.getPixel(5, 5).r, greaterThan(250));
    });
  });

  group('서버', () {
    test('대표사진은 올린 주소를 저장하고, 서버에 있던 카드 글·모양을 함께 보낸다', () async {
      final server = _Server()..appointment.addAll({'cardText': '등산 가자', 'cardStyle': 'blue'});
      final repo = await server.repository();
      await repo.setCoverPhoto('a1', _jpeg);

      expect(server.uploads.single, _jpeg);
      expect(server.appearance, {'coverImageUrl': _photoUrl, 'cardText': '등산 가자', 'cardStyle': 'blue'});
      expect(repo.findById('a1')!.coverImageUrl, _photoUrl);

      await repo.setCoverPhoto('a1', null);
      expect(server.uploads, hasLength(1), reason: '되돌릴 때는 올릴 사진이 없다');
      expect(server.appearance, {'coverImageUrl': null, 'cardText': '등산 가자', 'cardStyle': 'blue'});
      expect(repo.findById('a1')!.coverImageUrl, isNull);
    });

    test('프로필 사진은 올린 주소를 이름과 함께 저장한다', () async {
      final server = _Server();
      final repo = await server.repository();
      await repo.client.updateProfile(name: '예은2', photo: _jpeg);
      expect(server.profile, {'name': '예은2', 'avatarUrl': _photoUrl});
      expect((repo.me.name, repo.me.avatarUrl), ('예은2', _photoUrl));
    });

    test('사진을 올리는 사이 로그아웃하면 프로필을 저장하지 않는다', () async {
      final server = _Server();
      final repo = await server.repository();
      server.onUpload = repo.client.logout;
      await repo.client.updateProfile(name: '예은2', photo: _jpeg);
      expect(server.profile, isNull);
      expect(repo.client.user, isNull);
    });
  });

  group('화면', () {
    late _Picker picker;
    setUp(() => ImagePickerPlatform.instance = picker = _Picker());

    /// 사진 변환은 실제 시간이 걸리는 일이라 [done]이 될 때까지 실제로 기다린다.
    Future<void> waitFor(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(done(), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> open(WidgetTester tester, _Server server, String location, {bool loggedIn = true}) async {
      final repo = await server.repository(loggedIn: loggedIn);
      final live = MockLiveLocationRepository(meId: repo.me.id);
      addTearDown(live.dispose);
      await tester.pumpWidget(GamgamApp(repository: repo, liveRepository: live, initialLocation: location));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }

    bool picked() => find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage).evaluate().isNotEmpty;

    testWidgets('약속장은 약속 화면에서 대표사진을 넣고, 다시 누르면 기본 그림으로 되돌린다', (tester) async {
      final server = _Server();
      await open(tester, server, '/appointments/a1');
      await tester.tap(find.byTooltip('대표사진 바꾸기'));
      await waitFor(tester, () => server.appearance != null);
      expect(server.appearance!['coverImageUrl'], _photoUrl);
      expect(img.decodeJpg(server.uploads.single), isNotNull);

      await tester.tap(find.byTooltip('대표사진 바꾸기'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('기본 그림으로 되돌리기'));
      await waitFor(tester, () => server.appearance!['coverImageUrl'] == null);
      expect(picker.calls, 1);
    });

    testWidgets('약속장이 아니면 대표사진을 바꿀 수 없다', (tester) async {
      await open(tester, _Server()..appointment['hostId'] = 'u-2', '/appointments/a1');
      expect(find.text('토요일 등산'), findsOneWidget);
      expect(find.byTooltip('대표사진 바꾸기'), findsNothing);
    });

    testWidgets('사진을 고르지 않고 닫으면 아무것도 보내지 않는다', (tester) async {
      picker.bytes = null;
      final server = _Server();
      await open(tester, server, '/appointments/a1');
      await tester.tap(find.byTooltip('대표사진 바꾸기'));
      await waitFor(tester, () => picker.calls == 1);
      expect(server.uploads, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('열 수 없는 파일이면 안내한다', (tester) async {
      picker.bytes = Uint8List.fromList(utf8.encode('not a photo'));
      final server = _Server();
      await open(tester, server, '/appointments/a1');
      await tester.tap(find.byTooltip('대표사진 바꾸기'));
      await waitFor(tester, () => find.textContaining('사진을 불러오지 못했어요').evaluate().isNotEmpty);
      expect(server.uploads, isEmpty);
    });

    testWidgets('약속을 만들 때 고른 사진을 만든 약속에 넣는다', (tester) async {
      final server = _Server();
      await open(tester, server, '/groups/r1/new');
      await tester.tap(find.byTooltip('대표사진 고르기'));
      await waitFor(tester, picked);
      expect(server.uploads, isEmpty, reason: '만들기를 누르기 전에는 올리지 않는다');
      await tester.enterText(find.byType(TextField), '토요일 등산');
      await tester.pump();
      await tester.tap(find.text('만들기'));
      await waitFor(tester, () => find.byTooltip('대표사진 바꾸기').evaluate().isNotEmpty);
      expect(server.created, 1);
      expect(server.appearance!['coverImageUrl'], _photoUrl);
    });

    testWidgets('사진만 실패하면 약속은 한 번만 만들고 약속 화면에서 알려 준다', (tester) async {
      final server = _Server()..failUpload = true;
      await open(tester, server, '/groups/r1/new');
      await tester.tap(find.byTooltip('대표사진 고르기'));
      await waitFor(tester, picked);
      await tester.enterText(find.byType(TextField), '토요일 등산');
      await tester.pump();
      await tester.tap(find.text('만들기'));
      await waitFor(tester, () => find.byTooltip('대표사진 바꾸기').evaluate().isNotEmpty);
      expect(server.created, 1);
      expect(find.textContaining('사진을 올리지 못했어요'), findsOneWidget);
    });

    testWidgets('내정보에서 프로필 사진만 바꿀 수 있다', (tester) async {
      final server = _Server();
      await open(tester, server, '/profile');
      await tester.tap(find.text('프로필 수정'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byTooltip('프로필 사진 고르기'));
      await waitFor(tester, picked);
      await tester.tap(find.text('저장'));
      await waitFor(tester, () => server.profile != null);
      expect(server.profile, {'name': '예은', 'avatarUrl': _photoUrl});
      expect(find.text('프로필 수정'), findsOneWidget);
    });

    for (final fails in [false, true]) {
      testWidgets('가입할 때 고른 사진을 가입 뒤에 올린다${fails ? ' (실패해도 가입은 된다)' : ''}', (tester) async {
        final server = _Server()..failUpload = fails;
        await open(tester, server, '/signup', loggedIn: false);
        await tester.tap(find.byTooltip('프로필 사진 고르기'));
        await waitFor(tester, picked);
        for (final (i, text) in ['예은', 'a@gamgam.dev', 'password1'].indexed) {
          await tester.enterText(find.byType(TextField).at(i), text);
        }
        await tester.pump();
        await tester.ensureVisible(find.text('가입하기'));
        await tester.tap(find.text('가입하기'));
        await waitFor(tester, () => fails ? find.textContaining('가입은 됐지만').evaluate().isNotEmpty : server.profile != null);
        expect(find.byTooltip('프로필 사진 고르기'), findsNothing, reason: '홈으로 넘어간다');
        expect(server.profile, fails ? isNull : {'name': '예은', 'avatarUrl': _photoUrl});
      });
    }
  });
}

const _photoUrl = 'http://localhost:8080/api/v1/media/m1';
final _jpeg = img.encodeJpg(img.Image(width: 4, height: 4));

class _Picker extends ImagePickerPlatform with MockPlatformInterfaceMixin {
  Uint8List? bytes = _jpeg;
  var calls = 0;

  @override
  Future<XFile?> getImageFromSource({required ImageSource source, ImagePickerOptions options = const ImagePickerOptions()}) async {
    calls++;
    return bytes == null ? null : XFile.fromData(bytes!, name: 'photo.jpg');
  }
}

/// 사진에 필요한 만큼만 흉내 내는 서버.
class _Server {
  final appointment = <String, dynamic>{
    'id': 'a1',
    'roomId': 'r1',
    'name': '토요일 등산',
    'template': 'BOTH',
    'status': 'COORDINATING',
    'hostId': 'u-me',
    'createdAt': '2026-12-02T00:00:00Z',
    'members': [
      {'userId': 'u-me', 'name': '예은'},
    ],
    'candidatesTime': <Object>[],
    'candidatesPlace': <Object>[],
    'coverImageUrl': null,
    'cardText': null,
    'cardStyle': null,
  };
  final user = <String, dynamic>{'id': 'u-me', 'name': '예은'};

  final uploads = <Uint8List>[];
  Map<String, dynamic>? appearance;
  Map<String, dynamic>? profile;
  var created = 0;
  var failUpload = false;
  Future<void> Function()? onUpload;

  Future<ApiAppointmentRepository> repository({bool loggedIn = true}) async {
    final client = ApiClient(client: MockClient(_handle), baseUrl: 'http://localhost:8080');
    if (loggedIn) await client.login('a@gamgam.dev', 'password1');
    final repo = ApiAppointmentRepository(client: client);
    await repo.load();
    return repo;
  }

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    switch ('${request.method} $path') {
      case 'POST /auth/login':
        return _ok({'accessToken': 'token', 'user': user});
      case 'GET /auth/me':
        return _ok(user);
      case 'PATCH /auth/me':
        profile = jsonDecode(request.body) as Map<String, dynamic>;
        return _ok(user..addAll(profile!));
      case 'GET /rooms':
        return _ok([
          {'id': 'r1', 'name': '앱티브', 'ownerId': 'u-me', 'memberCount': 1, 'createdAt': '2026-12-01T00:00:00Z'},
        ]);
      case 'GET /appointments':
        return _ok([appointment]);
      case 'GET /appointments/a1':
        return _ok(appointment);
      case 'POST /rooms/r1/appointments':
        created++;
        return _ok(appointment);
      case 'PUT /appointments/a1/appearance':
        appearance = jsonDecode(request.body) as Map<String, dynamic>;
        return _ok(appointment..addAll(appearance!));
      case 'POST /media':
        if (failUpload) return http.Response(jsonEncode({'code': 'BAD_REQUEST'}), 400);
        expect(request.headers['content-type'], startsWith('multipart/form-data'));
        expect(request.headers['Authorization'], 'Bearer token');
        uploads.add(_filePart(request.bodyBytes));
        await onUpload?.call();
        return _ok({'id': 'm1', 'url': _photoUrl, 'contentType': 'image/jpeg', 'size': 1});
      case 'GET /media/m1':
        return http.Response.bytes(_jpeg, 200);
      default:
        return request.method == 'GET' && !path.endsWith('/votes') ? _ok(<Object>[]) : http.Response('{}', path.startsWith('/auth') ? 200 : 404);
    }
  }

  /// multipart 본문에서 `file` 파트의 내용만 꺼낸다.
  static Uint8List _filePart(Uint8List body) {
    final text = latin1.decode(body);
    expect(text, contains('name="file"; filename="photo.jpg"'));
    return body.sublist(text.indexOf('\r\n\r\n') + 4, text.lastIndexOf('\r\n--'));
  }

  static http.Response _ok(Object? data) => http.Response.bytes(utf8.encode(jsonEncode({'success': true, 'data': data})), 200);
}
