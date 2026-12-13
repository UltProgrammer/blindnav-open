import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';
import '../models.dart';
import 'remote_backend.dart';
import 'session_service.dart';

class AuthService {
  AuthService(this.storage);
  final FlutterSecureStorage storage;
  static const _accountsKey = 'blindnav.local.accounts.v1';
  static const _sessionKey = 'blindnav.local.session.v1';
  static const _assignmentsKey = 'blindnav.local.assignments.v1';

  static const demoUsers = <AppUser>[
    AppUser(
        id: 'user-amina',
        name: 'Amina Hassan',
        role: UserRole.visuallyImpaired),
    AppUser(
        id: 'user-youssef',
        name: 'Youssef Ali',
        role: UserRole.visuallyImpaired,
        status: 'Walking'),
    AppUser(id: 'guide-nour', name: 'Nour Khaled', role: UserRole.guide),
    AppUser(id: 'guide-samir', name: 'Samir Adel', role: UserRole.guide),
  ];
  static const _demoCredentials = <String, ({String secret, UserRole role})>{
    'amina': (secret: '2468', role: UserRole.visuallyImpaired),
    'youssef': (secret: '13579', role: UserRole.visuallyImpaired),
    'nour': (secret: 'NourDemo1!', role: UserRole.guide),
    'samir': (secret: 'SamirDemo1!', role: UserRole.guide),
  };

  static String? passwordProblem(String value) {
    if (value.length < 8) return 'Use at least 8 characters.';
    if (!RegExp(r'[0-9]').hasMatch(value)) {
      return 'Include at least one number.';
    }
    if (!RegExp(r'[A-Z]').hasMatch(value)) {
      return 'Include at least one capital letter.';
    }
    if (!RegExp(r'[a-z]').hasMatch(value)) {
      return 'Include at least one small letter.';
    }
    if (!RegExp(r'[^A-Za-z0-9]').hasMatch(value)) {
      return 'Include at least one special character.';
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> _accounts() async {
    final raw = await storage.read(key: _accountsKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  Future<List<AppUser>> users() async {
    if (RemoteBackend.instance.isConfigured) {
      return RemoteBackend.instance.fetchUsers();
    }
    return [...demoUsers, ...(await _accounts()).map(_userFrom)];
  }
  AppUser _userFrom(Map<String, dynamic> row) => AppUser(
      id: row['id'] as String,
      name: (row['displayName'] ?? row['name']) as String,
      role:
          row['role'] == 'guide' ? UserRole.guide : UserRole.visuallyImpaired);
  String _hash(String salt, String secret) =>
      sha256.convert(utf8.encode('$salt:$secret')).toString();

  Future<AppUser> register(
      {required String account,
      required String name,
      required String secret,
      required UserRole role}) async {
    if (RemoteBackend.instance.isConfigured) {
      final user = await RemoteBackend.instance.register(
          account: account, name: name, secret: secret, role: role);
      await _saveSession(user);
      return user;
    }
    final id = account.trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_.-]{3,32}$').hasMatch(id)) {
      throw Exception(
          'Account name must be 3–32 letters, numbers, dots, underscores or hyphens.');
    }
    if (role == UserRole.guide) {
      final issue = passwordProblem(secret);
      if (issue != null) throw Exception(issue);
    } else if (!RegExp(r'^\d{4,6}$').hasMatch(secret)) {
      throw Exception('Create a 4 to 6 digit PIN.');
    }
    if (_demoCredentials.containsKey(id) ||
        (await _accounts())
            .any((u) => (u['name'] as String).toLowerCase() == id)) {
      throw Exception('That account name is already registered.');
    }
    final salt = const Uuid().v4();
    final user = AppUser(
        id: 'local-${const Uuid().v4()}',
        name: name.trim().isEmpty ? id : name.trim(),
        role: role);
    final accounts = await _accounts();
    accounts.add({
      'id': user.id,
      'name': user.name,
      'displayName': name.trim().isEmpty ? id : name.trim(),
      'role': role == UserRole.guide ? 'guide' : 'visually_impaired',
      'salt': salt,
      'secretHash': _hash(salt, secret)
    });
    await storage.write(key: _accountsKey, value: jsonEncode(accounts));
    await _saveSession(user);
    return user;
  }

  Future<AppUser> signIn(String account, String secret,
      {required UserRole role}) async {
    if (RemoteBackend.instance.isConfigured) {
      final user = await RemoteBackend.instance
          .signIn(account, secret, role: role);
      await _saveSession(user);
      return user;
    }
    final normalized = account.trim().toLowerCase();
    final demo = _demoCredentials[normalized];
    if (demo != null && demo.role == role && demo.secret == secret) {
      final user = demoUsers.firstWhere((u) =>
          u.id == '${role == UserRole.guide ? 'guide' : 'user'}-$normalized');
      await _saveSession(user);
      return user;
    }
    for (final row in await _accounts()) {
      if ((row['name'] as String).toLowerCase() == normalized &&
          row['role'] ==
              (role == UserRole.guide ? 'guide' : 'visually_impaired') &&
          row['secretHash'] == _hash(row['salt'] as String, secret)) {
        final user = _userFrom(row);
        await _saveSession(user);
        return user;
      }
    }
    throw Exception('Account, password or PIN was not recognized.');
  }

  Future<void> _saveSession(AppUser user) async {
    await storage.write(
        key: _sessionKey,
        value: jsonEncode({
          'id': user.id,
          'name': user.name,
          'role': user.role == UserRole.guide ? 'guide' : 'visually_impaired'
        }));
    await SessionService(storage).markAuthenticated();
  }

  Future<AppUser?> restore() async {
    if (!await SessionService(storage).isValid()) return null;
    final raw = await storage.read(key: _sessionKey);
    if (raw == null) return null;
    try {
      final s = jsonDecode(raw) as Map<String, dynamic>;
      for (final user in await users()) {
        if (user.id == s['id']) return user;
      }
    } catch (_) {}
    return null;
  }

  Future<void> signOut() async {
    await storage.delete(key: _sessionKey);
    await SessionService(storage).clear();
  }

  Future<Map<String, Set<String>>> readAssignments() async {
    if (RemoteBackend.instance.isConfigured) {
      return RemoteBackend.instance.fetchAssignments();
    }
    final raw = await storage.read(key: _assignmentsKey);
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, Set<String>.from(v as List)));
    } catch (_) {
      return {};
    }
  }

  Future<void> writeAssignments(Map<String, Set<String>> links) async =>
      storage.write(
          key: _assignmentsKey,
          value: jsonEncode(links.map((k, v) => MapEntry(k, v.toList()))));
}
