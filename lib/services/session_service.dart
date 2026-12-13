import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SessionService {
  SessionService(this.storage);
  final FlutterSecureStorage storage;
  static const validity = Duration(days: 7);
  static const _stamp = 'lastAuthenticatedAt';
  Future<bool> isValid({DateTime? now}) async {
    final raw = await storage.read(key: _stamp);
    final parsed = raw == null ? null : DateTime.tryParse(raw);
    final current = now ?? DateTime.now().toUtc();
    return sessionIsValid(parsed, current);
  }

  Future<void> markAuthenticated({DateTime? now}) => storage.write(
      key: _stamp, value: (now ?? DateTime.now().toUtc()).toIso8601String());
  Future<void> clear() => storage.delete(key: _stamp);
}

bool sessionIsValid(DateTime? authenticatedAt, DateTime now) =>
    authenticatedAt != null &&
    !authenticatedAt.isAfter(now) &&
    now.difference(authenticatedAt) < SessionService.validity;

String normalizeVoicePin(String input) {
  const words = {
    'zero': '0',
    'oh': '0',
    'one': '1',
    'two': '2',
    'to': '2',
    'three': '3',
    'four': '4',
    'for': '4',
    'five': '5',
    'six': '6',
    'seven': '7',
    'eight': '8',
    'ate': '8',
    'nine': '9'
  };
  final out = StringBuffer();
  for (final token in input
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .split(RegExp(r'\s+'))) {
    if (RegExp(r'^\d+$').hasMatch(token)) {
      out.write(token);
    } else if (words.containsKey(token)) {
      out.write(words[token]);
    }
  }
  return out.toString();
}

bool validVoicePin(String input) =>
    RegExp(r'^\d{4,6}$').hasMatch(normalizeVoicePin(input));
