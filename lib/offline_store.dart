import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Small, family-scoped persistent cache used to render the last known data
/// when Supabase cannot be reached. This cache is local to this installation.
class OfflineStore {
  OfflineStore._();
  static final OfflineStore instance = OfflineStore._();

  SharedPreferences? _preferences;
  Future<SharedPreferences> get _prefs async =>
      _preferences ??= await SharedPreferences.getInstance();

  String _prefix(String userId, String familyId) =>
      'family_guild.$userId.$familyId';

  String _familyKey(String userId) => 'family_guild.$userId.family_id';

  Future<void> saveFamilyId(String userId, String familyId) async {
    final prefs = await _prefs;
    await prefs.setString(_familyKey(userId), familyId);
  }

  Future<String?> readFamilyId(String userId) async {
    final prefs = await _prefs;
    return prefs.getString(_familyKey(userId));
  }

  String _tableKey(String userId, String familyId, String table) =>
      '${_prefix(userId, familyId)}.$table';

  Future<void> saveRows(String userId, String familyId, String table,
      List<Map<String, dynamic>> rows) async {
    final prefs = await _prefs;
    await prefs.setString(_tableKey(userId, familyId, table), jsonEncode(rows));
    await prefs.setInt('${_tableKey(userId, familyId, table)}.saved_at',
        DateTime.now().millisecondsSinceEpoch);
  }

  Future<List<Map<String, dynamic>>?> readRows(
      String userId, String familyId, String table) async {
    final prefs = await _prefs;
    final raw = prefs.getString(_tableKey(userId, familyId, table));
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } catch (_) {
      // Ignore a damaged cache and let the app recover from the server.
      await prefs.remove(_tableKey(userId, familyId, table));
      return null;
    }
  }

  Future<DateTime?> lastSavedAt(
      String userId, String familyId, String table) async {
    final prefs = await _prefs;
    final value = prefs.getInt('${_tableKey(userId, familyId, table)}.saved_at');
    return value == null ? null : DateTime.fromMillisecondsSinceEpoch(value);
  }

  Future<void> clearFamily(String userId, String familyId) async {
    final prefs = await _prefs;
    final prefix = '${_prefix(userId, familyId)}.';
    for (final key in prefs.getKeys().where((key) => key.startsWith(prefix))) {
      await prefs.remove(key);
    }
    await prefs.remove(_familyKey(userId));
  }
}
