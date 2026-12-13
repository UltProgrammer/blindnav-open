import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../models.dart';

class RemoteBackend {
  RemoteBackend._();
  static final RemoteBackend instance = RemoteBackend._();

  static const _urlKey = 'blindnav.server.url.v1';
  static const _compiledUrl = String.fromEnvironment('API_BASE_URL');

  String _baseUrl = _normalize(_compiledUrl);

  String get baseUrl => _baseUrl;
  bool get isConfigured => _baseUrl.isNotEmpty;

  static String _normalize(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  Future<void> init(FlutterSecureStorage storage) async {
    final saved = await storage.read(key: _urlKey);
    if (saved != null && saved.trim().isNotEmpty) {
      _baseUrl = _normalize(saved);
    } else if (_compiledUrl.isNotEmpty) {
      _baseUrl = _normalize(_compiledUrl);
    }
  }

  Future<void> setBaseUrl(FlutterSecureStorage storage, String url) async {
    final normalized = _normalize(url);
    _baseUrl = normalized;
    if (normalized.isEmpty) {
      await storage.delete(key: _urlKey);
    } else {
      await storage.write(key: _urlKey, value: normalized);
    }
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('$_baseUrl$path');
    return query == null ? uri : uri.replace(queryParameters: query);
  }

  Map<String, dynamic> _decode(http.Response res) {
    final body = res.body.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(res.body) as Map);
    if (res.statusCode >= 400) {
      throw Exception(body['error'] ?? 'Server error (${res.statusCode})');
    }
    return body;
  }

  static AppUser userFromJson(Map<String, dynamic> j) => AppUser(
        id: j['id'] as String,
        name: j['name'] as String,
        role:
            j['role'] == 'guide' ? UserRole.guide : UserRole.visuallyImpaired,
        status: (j['status'] as String?) ?? 'Online',
      );

  static RemoteCommandRequest commandFromJson(Map<String, dynamic> j) {
    final req = RemoteCommandRequest(
      id: j['id'] as String,
      userId: j['userId'] as String,
      guideId: j['guideId'] as String,
      command: j['command'] as String,
      senderId: j['senderId'] as String,
      at: DateTime.tryParse('${j['at'] ?? ''}') ?? DateTime.now(),
    );
    req.handled = j['handled'] == true;
    req.response = j['response'] as String?;
    return req;
  }

  Future<bool> checkHealth() async {
    if (!isConfigured) return false;
    final res =
        await http.get(_uri('/health')).timeout(const Duration(seconds: 8));
    final body = _decode(res);
    return body['ok'] == true;
  }

  Future<List<AppUser>> fetchUsers() async {
    final res =
        await http.get(_uri('/users')).timeout(const Duration(seconds: 10));
    final body = _decode(res);
    return ((body['users'] as List?) ?? [])
        .map((e) => userFromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<AppUser> register({
    required String account,
    required String name,
    required String secret,
    required UserRole role,
  }) async {
    final res = await http
        .post(
          _uri('/auth/register'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'account': account,
            'name': name,
            'secret': secret,
            'role': role == UserRole.guide ? 'guide' : 'visually_impaired',
          }),
        )
        .timeout(const Duration(seconds: 10));
    final body = _decode(res);
    return userFromJson(Map<String, dynamic>.from(body['user'] as Map));
  }

  Future<AppUser> signIn(
    String account,
    String secret, {
    required UserRole role,
  }) async {
    final res = await http
        .post(
          _uri('/auth/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'account': account,
            'secret': secret,
            'role': role == UserRole.guide ? 'guide' : 'visually_impaired',
          }),
        )
        .timeout(const Duration(seconds: 10));
    final body = _decode(res);
    return userFromJson(Map<String, dynamic>.from(body['user'] as Map));
  }

  Future<Map<String, Set<String>>> fetchAssignments() async {
    final res = await http
        .get(_uri('/assignments'))
        .timeout(const Duration(seconds: 10));
    final body = _decode(res);
    final raw = Map<String, dynamic>.from((body['links'] as Map?) ?? {});
    return raw.map((k, v) => MapEntry(k, Set<String>.from(v as List)));
  }

  Future<void> saveAssignments(String userId, List<String> guideIds) async {
    final res = await http
        .put(
          _uri('/assignments/${Uri.encodeComponent(userId)}'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'guideIds': guideIds}),
        )
        .timeout(const Duration(seconds: 10));
    _decode(res);
  }

  Future<Telemetry> fetchTelemetry(String userId) async {
    final res = await http
        .get(_uri('/telemetry/${Uri.encodeComponent(userId)}'))
        .timeout(const Duration(seconds: 10));
    final body = _decode(res);
    return Telemetry.fromJson(
        Map<String, dynamic>.from(body['telemetry'] as Map));
  }

  Future<void> pushTelemetry(
      String userId, Map<String, dynamic> payload) async {
    final res = await http
        .post(
          _uri('/telemetry/${Uri.encodeComponent(userId)}'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 10));
    _decode(res);
  }

  Future<RemoteCommandRequest> sendCommand({
    required String userId,
    required String guideId,
    required String senderId,
    required String command,
  }) async {
    final res = await http
        .post(
          _uri('/commands'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'userId': userId,
            'guideId': guideId,
            'senderId': senderId,
            'command': command,
          }),
        )
        .timeout(const Duration(seconds: 10));
    final body = _decode(res);
    return commandFromJson(Map<String, dynamic>.from(body['command'] as Map));
  }

  Future<List<RemoteCommandRequest>> fetchCommands(String userId,
      {bool pendingOnly = false}) async {
    final res = await http
        .get(_uri('/commands', {
          'userId': userId,
          if (pendingOnly) 'pending': 'true',
        }))
        .timeout(const Duration(seconds: 10));
    final body = _decode(res);
    return ((body['commands'] as List?) ?? [])
        .map((e) => commandFromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> respondToCommand(String commandId, String response) async {
    final res = await http
        .post(
          _uri('/commands/${Uri.encodeComponent(commandId)}/respond'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'response': response}),
        )
        .timeout(const Duration(seconds: 10));
    _decode(res);
  }

  Future<List<MessageItem>> fetchMessages(
      {required String userId, String? guideId}) async {
    final res = await http
        .get(_uri('/messages', {
          'userId': userId,
          if (guideId != null) 'guideId': guideId,
        }))
        .timeout(const Duration(seconds: 10));
    final body = _decode(res);
    return ((body['messages'] as List?) ?? []).map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      return MessageItem(
        '${m['from'] ?? 'User'}',
        '${m['text'] ?? ''}',
        urgent: m['urgent'] == true,
        at: DateTime.tryParse('${m['at'] ?? ''}') ?? DateTime.now(),
      );
    }).toList();
  }

  Future<void> sendMessage({
    required String userId,
    required String guideId,
    required String senderId,
    required String from,
    required String text,
    bool urgent = false,
  }) async {
    final res = await http
        .post(
          _uri('/messages'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'userId': userId,
            'guideId': guideId,
            'senderId': senderId,
            'from': from,
            'text': text,
            'urgent': urgent,
          }),
        )
        .timeout(const Duration(seconds: 10));
    _decode(res);
  }
}
