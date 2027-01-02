import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// 서버 응답이 성공이 아닐 때. [code]는 서버 ApiResponse의 에러 코드다.
class ApiException implements Exception {
  const ApiException(this.statusCode, this.code, this.message);

  final int statusCode;
  final String? code;
  final String? message;

  @override
  String toString() => 'ApiException($statusCode, $code, $message)';
}

/// 로그인한 사용자. 서버 user id는 앱 목업의 참여자 id와 다르다.
class ApiUser {
  const ApiUser({required this.id, required this.name, this.email, this.avatarUrl});

  final String id;
  final String name;
  final String? email;

  /// 서버 프로필 사진. 없으면 null.
  final String? avatarUrl;
}

/// Spring Boot API를 부르는 공용 클라이언트.
///
/// 로그인 화면에서 [login]·[signup]으로 토큰을 받는다. 토큰은 메모리에만 들고 있어서 앱을 다시 켜면 다시 로그인한다.
/// 개발할 때 `--dart-define=DEV_AUTO_LOGIN=true`로 켜면 예전처럼 개발용 계정으로 자동 로그인한다.
/// 로컬 서버는 H2 메모리 DB라 켤 때마다 비어 있으므로, 자동 로그인이 안 되면 먼저 가입한다.
class ApiClient {
  ApiClient({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        baseUrl = baseUrl ?? _defaultBaseUrl;

  final http.Client _client;
  final String baseUrl;

  /// 개발용 자동 로그인. 끄면 로그인하지 않은 요청은 서버에 보내지 않고 401로 끝낸다.
  static const devAutoLogin = bool.fromEnvironment('DEV_AUTO_LOGIN');

  static const devEmail = 'yeeun@gamgam.dev';
  static const devPassword = 'gamgam-dev-1234';
  static const devName = '예은';

  String? _token;
  ApiUser? _user;
  Future<void>? _login;

  /// 로그인하거나 로그아웃되거나 토큰이 만료됐을 때 불린다. [AuthController]가 화면에 알린다.
  VoidCallback? onSessionChanged;

  /// 로그인한 사용자. 로그인 전이거나 실패했으면 null.
  ApiUser? get user => _user;

  /// `--dart-define=API_BASE_URL=...`로 지정한 주소. 예: `flutter run -d chrome --dart-define=API_BASE_URL=http://localhost:8080`
  static const _apiBaseUrl = String.fromEnvironment('API_BASE_URL');

  /// 요청 경로에 이미 `/api/v1`이 들어 있으므로 기본 주소에는 붙이지 않는다.
  static String get _defaultBaseUrl {
    if (_apiBaseUrl.isNotEmpty) return _apiBaseUrl.endsWith('/') ? _apiBaseUrl.substring(0, _apiBaseUrl.length - 1) : _apiBaseUrl;
    // 배포된 웹은 Nginx가 프론트와 API를 같은 주소로 내주므로 지금 접속한 주소로 부른다.
    if (kIsWeb) return Uri.base.origin;
    return Platform.isAndroid ? 'http://10.0.2.2:8080' : 'http://localhost:8080';
  }

  Future<dynamic> get(String path) => _send('GET', path);
  Future<dynamic> post(String path, [Object? body]) => _send('POST', path, body);
  Future<dynamic> put(String path, [Object? body]) => _send('PUT', path, body);
  Future<dynamic> patch(String path, [Object? body]) => _send('PATCH', path, body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  /// 서버에 올린 사진(`GET /media/{id}`)을 읽는다. 사진은 방 멤버만 볼 수 있어 토큰이 필요하다.
  /// 서버가 주는 주소는 서버 쪽 기본 주소(localhost 등)라서 `/api/v1/media/` 뒤 id만 떼어 지금 [baseUrl]로 부른다.
  /// 우리 서버가 아닌 주소에는 토큰을 보내지 않는다.
  Future<Uint8List> imageBytes(String url) async {
    final media = url.indexOf('/api/v1/media/');
    if (media < 0) {
      final response = await _client.get(Uri.parse(url));
      if (response.statusCode != 200) throw ApiException(response.statusCode, null, null);
      return response.bodyBytes;
    }
    await ensureLoggedIn();
    final request = http.Request('GET', Uri.parse('$baseUrl${url.substring(media)}'));
    if (_token != null) request.headers['Authorization'] = 'Bearer $_token';
    final response = await http.Response.fromStream(await _client.send(request));
    if (response.statusCode != 200) throw ApiException(response.statusCode, null, null);
    return response.bodyBytes;
  }

  Future<ApiUser> login(String email, String password) async {
    final data = await _request('POST', '/api/v1/auth/login', {'email': email, 'password': password});
    final json = data as Map<String, dynamic>;
    _setSession(json['accessToken'] as String, _userFrom(json['user'] as Map<String, dynamic>));
    return _user!;
  }

  /// 가입만 한다. 토큰은 [login]으로 받는다.
  Future<void> signup({required String email, required String password, required String name}) =>
      _request('POST', '/api/v1/auth/signup', {'email': email, 'password': password, 'name': name});

  Future<ApiUser> me() async => _userFrom(await _send('GET', '/api/v1/auth/me') as Map<String, dynamic>);

  /// 사진 올리기(`POST /media`, 5MB 이하 JPG·PNG). 돌려받은 주소를 약속 대표사진이나 프로필 사진으로 저장해야 다른 사람도 볼 수 있다.
  Future<String> uploadPhoto(Uint8List photo) async =>
      (await _send('POST', '/api/v1/media', photo) as Map<String, dynamic>)['url'] as String;

  /// 내 이름·프로필 사진 바꾸기(`PATCH /auth/me`, 이름 2~30자). [photo]가 없으면 서버가 지금 사진을 그대로 둔다.
  /// 바뀐 값을 지금 세션에 반영해 화면이 다시 그린다.
  Future<void> updateProfile({required String name, Uint8List? photo}) async {
    final account = _user?.id;
    final avatarUrl = photo == null ? null : await uploadPhoto(photo);
    // 사진을 올리는 사이 로그아웃하거나 다른 계정으로 바꿨으면 그 계정을 건드리지 않는다.
    if (_user?.id != account) return;
    final json = await _send('PATCH', '/api/v1/auth/me', {'name': name, if (avatarUrl != null) 'avatarUrl': avatarUrl});
    if (_user?.id == account) _setSession(_token, _userFrom(json as Map<String, dynamic>));
  }

  /// 서버의 내 정보(`GET /auth/me`)로 이름을 새로 읽는다. 다른 기기에서 바꾼 이름도 반영된다.
  Future<void> refreshMe() async => _setSession(_token, await me());

  /// 서버 토큰은 상태가 없어서 서버 응답과 상관없이 내 쪽 토큰을 버린다.
  Future<void> logout() async {
    try {
      if (_token != null) await _request('POST', '/api/v1/auth/logout');
    } catch (_) {
      // 서버가 꺼져 있어도 로그아웃은 된다.
    }
    _setSession(null, null);
  }

  /// 동시에 여러 번 불려도 로그인은 한 번만 한다. 실패하면 다음 요청에서 다시 시도한다.
  Future<void> ensureLoggedIn() {
    if (_token != null) return Future.value();
    if (!devAutoLogin) return Future.error(const ApiException(401, 'AUTHENTICATION_REQUIRED', '로그인이 필요해요.'));
    return _login ??= _loginAsDevUser().whenComplete(() => _login = null);
  }

  Future<void> _loginAsDevUser() async {
    try {
      await login(devEmail, devPassword);
    } on ApiException catch (e) {
      if (e.statusCode >= 500) rethrow;
      await signup(email: devEmail, password: devPassword, name: devName);
      await login(devEmail, devPassword);
    }
  }

  void _setSession(String? token, ApiUser? user) {
    _token = token;
    _user = user;
    onSessionChanged?.call();
  }

  static ApiUser _userFrom(Map<String, dynamic> json) => ApiUser(
        id: json['id'] as String,
        name: json['name'] as String,
        email: json['email'] as String?,
        avatarUrl: json['avatarUrl'] as String?,
      );

  /// 바꾸는 요청(GET이 아닌 것)을 보낼 때와 끝날 때마다 늘어난다.
  /// 조회하는 사이 이 값이 달라졌으면 그 조회 결과는 바꾸기 전 것일 수 있다.
  int get writeCount => _writeCount;
  var _writeCount = 0;

  Future<dynamic> _send(String method, String path, [Object? body]) async {
    if (method == 'GET') return _sendOnce(method, path);
    _writeCount++;
    try {
      return await _sendOnce(method, path, body);
    } finally {
      _writeCount++;
    }
  }

  Future<dynamic> _sendOnce(String method, String path, [Object? body]) async {
    await ensureLoggedIn();
    try {
      return await _request(method, path, body);
    } on ApiException catch (e) {
      if (e.statusCode != 401) rethrow;
      // 토큰이 만료됐다. 자동 로그인이면 한 번만 다시 로그인하고, 아니면 로그인 화면으로 돌아간다.
      _setSession(null, null);
      if (!devAutoLogin) rethrow;
      await ensureLoggedIn();
      return _request(method, path, body);
    }
  }

  Future<dynamic> _request(String method, String path, [Object? body]) async {
    final uri = Uri.parse('$baseUrl$path');
    final http.BaseRequest request;
    if (body is Uint8List) {
      // 사진은 JSON이 아니라 파일(multipart의 file)로 보낸다.
      request = http.MultipartRequest(method, uri)..files.add(http.MultipartFile.fromBytes('file', body, filename: 'photo.jpg'));
    } else {
      request = http.Request(method, uri);
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        (request as http.Request).body = jsonEncode(body);
      }
    }
    if (_token != null) request.headers['Authorization'] = 'Bearer $_token';
    final response = await http.Response.fromStream(await _client.send(request));
    final json = response.body.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = json is Map<String, dynamic> ? json : const <String, dynamic>{};
      throw ApiException(response.statusCode, error['code'] as String?, error['message'] as String?);
    }
    return json is Map<String, dynamic> ? json['data'] : null;
  }
}
