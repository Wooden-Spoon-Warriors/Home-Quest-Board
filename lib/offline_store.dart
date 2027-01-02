import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Encrypted, family-scoped cache and durable mutation outbox.
/// Only ordinary table CRUD is queued. Privileged RPCs (gold/rewards) stay online.
class OfflineStore {
  OfflineStore._();
  static final OfflineStore instance = OfflineStore._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  bool _syncing = false;
  String _syncStatusKey(String userId) => 'family_guild.$userId.sync_status';

  Future<Map<String, dynamic>> readSyncStatus(String userId) async {
    final raw = await _storage.read(key: _syncStatusKey(userId));
    if (raw == null) return {};
    try { return Map<String, dynamic>.from(jsonDecode(raw) as Map); } catch (_) { return {}; }
  }

  Future<void> _writeSyncStatus(String userId, Map<String, dynamic> status) =>
      _storage.write(key: _syncStatusKey(userId), value: jsonEncode(status));

  String _prefix(String userId, String familyId) =>
      'family_guild.$userId.$familyId';
  String _familyKey(String userId) => 'family_guild.$userId.family_id';
  String _tableKey(String userId, String familyId, String table) =>
      '${_prefix(userId, familyId)}.$table';
  String _queueKey(String userId, String familyId) =>
      '${_prefix(userId, familyId)}.outbox';

  String newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<void> saveFamilyId(String userId, String familyId) =>
      _storage.write(key: _familyKey(userId), value: familyId);
  Future<String?> readFamilyId(String userId) =>
      _storage.read(key: _familyKey(userId));

  Future<void> saveRows(String userId, String familyId, String table,
      List<Map<String, dynamic>> rows) async {
    final key = _tableKey(userId, familyId, table);
    await _storage.write(key: key, value: jsonEncode(rows));
    await _storage.write(key: '$key.saved_at',
        value: DateTime.now().millisecondsSinceEpoch.toString());
  }

  Future<List<Map<String, dynamic>>?> readRows(
      String userId, String familyId, String table) async {
    final key = _tableKey(userId, familyId, table);
    final raw = await _storage.read(key: key);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.map((row) => Map<String, dynamic>.from(row as Map)).toList();
    } catch (_) {
      await _storage.delete(key: key);
      return null;
    }
  }

  Future<DateTime?> lastSavedAt(
      String userId, String familyId, String table) async {
    final value = await _storage.read(key: '${_tableKey(userId, familyId, table)}.saved_at');
    final milliseconds = int.tryParse(value ?? '');
    return milliseconds == null ? null : DateTime.fromMillisecondsSinceEpoch(milliseconds);
  }

  Future<List<Map<String, dynamic>>> _readQueue(String userId, String familyId) async {
    final raw = await _storage.read(key: _queueKey(userId, familyId));
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((item) => Map<String, dynamic>.from(item as Map)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeQueue(String userId, String familyId,
      List<Map<String, dynamic>> queue) =>
      _storage.write(key: _queueKey(userId, familyId), value: jsonEncode(queue));

  Future<int> pendingCount(String userId, String familyId) async =>
      (await _readQueue(userId, familyId))
          .where((item) => item['status'] != 'synced').length;

  Future<Map<String, int>> queueSummary(String userId, String familyId) async {
    final queue = await _readQueue(userId, familyId);
    return {
      'pending': queue.where((item) => item['status'] == 'pending').length,
      'conflicts': queue.where((item) => item['status'] == 'conflict').length,
      'errors': queue.where((item) => item['status'] == 'error').length,
    };
  }

  Future<List<Map<String, dynamic>>> queueIssues(String userId, String familyId) async =>
      (await _readQueue(userId, familyId))
          .where((item) => item['status'] == 'conflict' || item['status'] == 'error')
          .map((item) => Map<String, dynamic>.from(item)).toList();

  Future<void> resolveIssue(String userId, String familyId, String queueId,
      {required bool keepLocal}) async {
    final queue = await _readQueue(userId, familyId);
    final index = queue.indexWhere((item) => item['queue_id'] == queueId);
    if (index < 0) return;
    final item = queue[index];
    final server = item['server'] is Map
        ? Map<String, dynamic>.from(item['server'] as Map)
        : null;
    if (!keepLocal) {
      queue.removeAt(index);
      final cached = await readRows(userId, familyId, item['table'].toString());
      if (cached != null) {
        cached.removeWhere((row) => row['id']?.toString() == item['id'].toString());
        if (server != null) cached.add(server);
        await saveRows(userId, familyId, item['table'].toString(), cached);
      }
    } else {
      if (server == null && item['operation'] != 'insert') {
        item['operation'] = 'insert';
        item['data'] = <String, dynamic>{
          ...Map<String, dynamic>.from(item['base'] as Map? ?? {}),
          ...Map<String, dynamic>.from(item['data'] as Map? ?? {}),
          'id': item['id'],
        };
        item['base'] = null;
      } else if (server != null) {
        item['base'] = server;
      }
      item['status'] = 'pending';
      item.remove('server');
      item.remove('error');
    }
    await _writeQueue(userId, familyId, queue);
  }

  Future<void> queueMutation({
    required String userId,
    required String familyId,
    required String table,
    required String operation,
    required String id,
    Map<String, dynamic>? data,
    Map<String, dynamic>? base,
  }) async {
    final queue = await _readQueue(userId, familyId);
    final previous = queue.where((item) =>
        item['id'] == id && item['table'] == table &&
        item['status'] == 'pending').toList();
    if (previous.isNotEmpty) {
      final last = previous.last;
      if (last['operation'] == 'insert' && operation == 'delete') {
        queue.removeWhere((item) => item['id'] == id && item['table'] == table);
      } else if (last['operation'] == 'insert' && operation == 'update') {
        last['data'] = <String, dynamic>{
          ...Map<String, dynamic>.from(last['data'] as Map),
          ...?data,
        };
        await _writeQueue(userId, familyId, queue);
      } else if (last['operation'] == 'update' && operation == 'update') {
        last['data'] = <String, dynamic>{
          ...Map<String, dynamic>.from(last['data'] as Map),
          ...?data,
        };
        await _writeQueue(userId, familyId, queue);
      } else if (last['operation'] == 'update' && operation == 'delete') {
        last['operation'] = 'delete';
        last['data'] = null;
        await _writeQueue(userId, familyId, queue);
      } else {
        queue.add({
          'queue_id': newId(), 'table': table, 'operation': operation, 'id': id,
          'data': data, 'base': base, 'status': 'pending',
          'queued_at': DateTime.now().toUtc().toIso8601String(),
        });
        await _writeQueue(userId, familyId, queue);
      }
    } else {
      queue.add({
        'queue_id': newId(), 'table': table, 'operation': operation, 'id': id,
        'data': data, 'base': base, 'status': 'pending',
        'queued_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _writeQueue(userId, familyId, queue);
    }
    final cached = await readRows(userId, familyId, table);
    if (cached != null) {
      cached.removeWhere((row) => row['id']?.toString() == id);
      if (operation != 'delete' && data != null) {
        final local = operation == 'update' && base != null
            ? <String, dynamic>{...base, ...data}
            : Map<String, dynamic>.from(data);
        cached.add(local);
      }
      await saveRows(userId, familyId, table, cached);
    }
  }

  Future<List<Map<String, dynamic>>> overlayPending(
      String userId, String familyId, String table,
      List<Map<String, dynamic>> serverRows) async {
    final rows = serverRows.map((row) => Map<String, dynamic>.from(row)).toList();
    final queue = await _readQueue(userId, familyId);
    for (final item in queue.where((item) =>
        item['table'] == table && item['status'] != 'synced')) {
      final id = item['id'].toString();
      rows.removeWhere((row) => row['id']?.toString() == id);
      if (item['operation'] != 'delete' && item['data'] is Map) {
        final local = item['operation'] == 'update' && item['base'] is Map
            ? <String, dynamic>{...Map<String, dynamic>.from(item['base'] as Map),
                ...Map<String, dynamic>.from(item['data'] as Map)}
            : Map<String, dynamic>.from(item['data'] as Map);
        rows.add(local);
      }
    }
    return rows;
  }

  bool isNetworkFailure(Object error) {
    final message = error.toString().toLowerCase();
    return message.contains('socketexception') ||
        message.contains('failed host lookup') ||
        message.contains('network is unreachable') ||
        message.contains('connection refused') ||
        message.contains('connection reset') ||
        message.contains('timed out') ||
        message.contains('timeoutexception') ||
        message.contains('clientexception') ||
        message.contains('failed to fetch') ||
        message.contains('network request failed') ||
        message.contains('connection closed before full header') ||
        message.contains('xmlhttprequest error') ||
        message.contains('no address associated with hostname');
  }

  bool _equivalent(dynamic a, dynamic b) {
    if (a == b) return true;
    if (a is num && b is num) return a == b;
    if (a is String && b is String) {
      final da = DateTime.tryParse(a);
      final db = DateTime.tryParse(b);
      if (da != null && db != null) return da.isAtSameMomentAs(db);
      return a == b;
    }
    if (a is Map && b is Map) {
      final left = Map<String, dynamic>.from(a);
      final right = Map<String, dynamic>.from(b);
      return _same(left, right);
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_equivalent(a[i], b[i])) return false;
      }
      return true;
    }
    return false;
  }

  bool _same(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (a.length != b.length || !a.keys.every(b.containsKey)) return false;
    for (final key in a.keys) {
      if (!_equivalent(a[key], b[key])) return false;
    }
    return true;
  }

  bool _containsPatch(Map<String, dynamic> remote, Map<String, dynamic> patch) {
    for (final entry in patch.entries) {
      if (entry.key == 'id') continue;
      if (!_equivalent(remote[entry.key], entry.value)) return false;
    }
    return true;
  }

  /// Replays queued CRUD in order. Updates/deletes are applied only if the
  /// server row still matches the version originally edited; otherwise flagged.
  Future<void> syncPending(String userId, String familyId) async {
    if (_syncing) return;
    _syncing = true;
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentUser?.id != userId) return;
      final queue = await _readQueue(userId, familyId);
      var changed = false;
      for (final item in queue) {
        if (item['status'] != 'pending') continue;
        final table = item['table'].toString();
        final operation = item['operation'].toString();
        final id = item['id'].toString();
        try {
          if (operation == 'insert') {
            final existing = await client.from(table).select().eq('id', id).maybeSingle();
            if (existing == null) {
              await client.from(table).insert(Map<String, dynamic>.from(item['data'] as Map));
            }
          } else {
            final remote = await client.from(table).select().eq('id', id).maybeSingle();
            final base = Map<String, dynamic>.from(item['base'] as Map? ?? {});
            if (operation == 'delete' && remote == null) {
              // The delete may have succeeded just before a connection dropped.
              item['status'] = 'synced';
              item['synced_at'] = DateTime.now().toUtc().toIso8601String();
              changed = true;
              continue;
            }
            if (operation == 'update' && remote != null &&
                _containsPatch(Map<String, dynamic>.from(remote),
                    Map<String, dynamic>.from(item['data'] as Map))) {
              // The update already reached the server before the connection dropped.
              item['status'] = 'synced';
              item['synced_at'] = DateTime.now().toUtc().toIso8601String();
              changed = true;
              continue;
            }
            if (remote == null || !_same(Map<String, dynamic>.from(remote), base)) {
              item['status'] = 'conflict';
              item['server'] = remote == null ? null : Map<String, dynamic>.from(remote);
              item['conflict_at'] = DateTime.now().toUtc().toIso8601String();
              changed = true;
              continue;
            }
            if (operation == 'update') {
              final update = Map<String, dynamic>.from(item['data'] as Map)..remove('id');
              final updated = await client.from(table).update(update).eq('id', id).select('id');
              if (updated.isEmpty) throw StateError('The server did not accept this update.');
            } else if (operation == 'delete') {
              final deleted = await client.from(table).delete().eq('id', id).select('id');
              if (deleted.isEmpty) throw StateError('The server did not accept this deletion.');
            }
          }
          item['status'] = 'synced';
          item['synced_at'] = DateTime.now().toUtc().toIso8601String();
          changed = true;
        } catch (error) {
          if (isNetworkFailure(error)) {
            // Stop at the first network failure to preserve mutation order.
            break;
          }
          item['status'] = 'error';
          item['error'] = error.toString();
          changed = true;
        }
      }
      if (changed) {
        queue.removeWhere((item) => item['status'] == 'synced');
        await _writeQueue(userId, familyId, queue);
      }
    } finally {
      _syncing = false;
    }
  }

  Timer? _syncTimer;
  Timer? _googleSyncTimer;
  String? _timerUserId;
  String? _timerFamilyId;

  void startAutomaticSync(String userId, String familyId) {
    if (_timerUserId == userId && _timerFamilyId == familyId && _syncTimer != null) return;
    _syncTimer?.cancel();
    _timerUserId = userId;
    _timerFamilyId = familyId;
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      syncPending(userId, familyId);
    });
    _googleSyncTimer?.cancel();
    _syncGoogleCalendar(userId);
    _googleSyncTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      _syncGoogleCalendar(userId);
    });
    syncPending(userId, familyId);
  }

  Future<void> _syncGoogleCalendar(String userId) async {
    final client = Supabase.instance.client;
    if (client.auth.currentUser?.id != userId) return;
    try {
      final response = await client.functions.invoke(
        'google-calendar-sync', body: {'action': 'sync'});
      final data = Map<String, dynamic>.from(response.data as Map);
      final results = (data['results'] as List? ?? [])
          .whereType<Map>()
          .map((result) => Map<String, dynamic>.from(result))
          .toList();
      if (results.isEmpty) {
        throw StateError(data['error']?.toString() ??
            'Google Calendar returned no sync results.');
      }
      final failed = results.where((result) => result['error'] != null).toList();
      if (data['success'] != true || failed.isNotEmpty) {
        throw StateError(failed.isNotEmpty
            ? failed.map((result) => result['error'].toString()).join('; ')
            : 'Google Calendar sync did not complete successfully.');
      }

      final skipped = results.where((result) => result['skipped'] == true).toList();
      final previous = await readSyncStatus(userId);
      final attemptedAt = DateTime.now().toUtc().toIso8601String();
      if (skipped.isNotEmpty) {
        await _writeSyncStatus(userId, {
          ...previous,
          'google_attempted_at': attemptedAt,
          'google_skipped_reason': skipped
              .map((result) => result['reason']?.toString() ?? 'Sync skipped.')
              .join('; '),
        });
        return;
      }
      await _writeSyncStatus(userId, {
        ...previous,
        'google_last_success_at': attemptedAt,
        'google_error': null,
        'google_skipped_reason': null,
        'google_attempted_at': attemptedAt,
      });
    } catch (error) {
      final previous = await readSyncStatus(userId);
      await _writeSyncStatus(userId, {
        ...previous,
        'google_error': error.toString(),
        'google_skipped_reason': null,
        'google_attempted_at': DateTime.now().toUtc().toIso8601String(),
      });
    }
  }

  void stopAutomaticSync() {
    _syncTimer?.cancel();
    _syncTimer = null;
    _googleSyncTimer?.cancel();
    _googleSyncTimer = null;
    _timerUserId = null;
    _timerFamilyId = null;
  }

  Future<void> clearFamily(String userId, String familyId) async {
    final all = await _storage.readAll();
    final prefix = '${_prefix(userId, familyId)}.';
    for (final key in all.keys.where((key) => key.startsWith(prefix))) {
      await _storage.delete(key: key);
    }
    await _storage.delete(key: _familyKey(userId));
  }
}
