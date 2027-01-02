import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Encrypted, family-scoped cache for the last successfully loaded server data.
/// Each installation keeps its own cache; it is never shared between devices.
class OfflineStore {
  OfflineStore._();
  static final OfflineStore instance = OfflineStore._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  String _prefix(String userId, String familyId) =>
      'family_guild.$userId.$familyId';

  String _familyKey(String userId) => 'family_guild.$userId.family_id';

  Future<void> saveFamilyId(String userId, String familyId) =>
      _storage.write(key: _familyKey(userId), value: familyId);

  Future<String?> readFamilyId(String userId) =>
      _storage.read(key: _familyKey(userId));

  String _tableKey(String userId, String familyId, String table) =>
      '${_prefix(userId, familyId)}.$table';

  Future<void> saveRows(String userId, String familyId, String table,
      List<Map<String, dynamic>> rows) async {
    final key = _tableKey(userId, familyId, table);
    await _storage.write(key: key, value: jsonEncode(rows));
    await _storage.write(
      key: '$key.saved_at',
      value: DateTime.now().millisecondsSinceEpoch.toString(),
    );
  }

  Future<List<Map<String, dynamic>>?> readRows(
      String userId, String familyId, String table) async {
    final key = _tableKey(userId, familyId, table);
    final raw = await _storage.read(key: key);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } catch (_) {
      await _storage.delete(key: key);
      return null;
    }
  }

  Future<DateTime?> lastSavedAt(
      String userId, String familyId, String table) async {
    final value = await _storage.read(
      key: '${_tableKey(userId, familyId, table)}.saved_at',
    );
    final milliseconds = int.tryParse(value ?? '');
    return milliseconds == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(milliseconds);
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
