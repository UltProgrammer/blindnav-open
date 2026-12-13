import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:csv/csv.dart';
import '../models.dart';

class DaqService {
  Database? _db;
  Future<Database> get db async => _db ??= await openDatabase(
          p.join(await getDatabasesPath(), 'blindnav_open.db'),
          version: 1, onCreate: (d, _) async {
        await d.execute(
            'CREATE TABLE events(id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, kind TEXT NOT NULL, payload TEXT NOT NULL)');
      });
  Future<void> log(String kind, Map<String, dynamic> payload) async =>
      (await db).insert('events', {
        'at': DateTime.now().toUtc().toIso8601String(),
        'kind': kind,
        'payload': jsonEncode(payload)
      });
  Future<List<Map<String, Object?>>> rows({String? userId}) async {
    final all = await (await db).query('events', orderBy: 'at ASC');
    if (userId == null) return all;
    return all.where((row) {
      try {
        final payload =
            jsonDecode(row['payload'] as String) as Map<String, dynamic>;
        return payload['userId'] == userId;
      } catch (_) {
        return false;
      }
    }).toList();
  }

  Future<String> exportJson({String? userId}) async =>
      const JsonEncoder.withIndent('  ').convert(await rows(userId: userId));
  Future<String> exportCsv({String? userId}) async {
    final data = await rows(userId: userId);
    return const ListToCsvConverter().convert([
      ['id', 'at', 'kind', 'payload'],
      ...data.map((r) => [r['id'], r['at'], r['kind'], r['payload']])
    ]);
  }
}

class PriorityQueue {
  final List<MessageItem> _items = [];
  void add(MessageItem item) {
    item.urgent ? _items.insert(0, item) : _items.add(item);
  }

  MessageItem? take() => _items.isEmpty ? null : _items.removeAt(0);
  int get length => _items.length;
}
