import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'guild_notifications.dart';
import 'offline_store.dart';
import 'main.dart' show GuildBackdrop, ParchmentPanel, TimberPlaque, timber, paper, ink, brass, forest, guildButtonStyle;

const _calendarScopes = <String>[
  'https://www.googleapis.com/auth/calendar.app.created',
  'https://www.googleapis.com/auth/calendar.freebusy',
  'https://www.googleapis.com/auth/userinfo.email',
];

String _formatErrorValue(Object? value) {
  if (value == null) return 'An unspecified error occurred.';
  if (value is Map) {
    for (final key in ['message', 'error_description', 'error', 'details', 'hint']) {
      final nested = value[key];
      if (nested != null && nested != value) {
        final message = _formatErrorValue(nested);
        if (message.isNotEmpty && message != 'An unspecified error occurred.') {
          return message;
        }
      }
    }
    return value.entries
        .map((entry) => '${entry.key}: ${_formatErrorValue(entry.value)}')
        .join('; ');
  }
  if (value is List) {
    return value.map(_formatErrorValue).join('; ');
  }
  final message = value.toString();
  return message == '[object Object]'
      ? 'The server returned an error without a readable message.'
      : message;
}

String _describeError(Object error) {
  try {
    final dynamic details = (error as dynamic).details;
    if (details != null) return _formatErrorValue(details);
  } catch (_) {
    // The error does not expose structured details.
  }
  return _formatErrorValue(error);
}

class GoogleCalendarSettingsPage extends StatefulWidget {
  const GoogleCalendarSettingsPage({super.key});
  @override
  State<GoogleCalendarSettingsPage> createState() => _GoogleCalendarSettingsPageState();
}

class _GoogleCalendarSettingsPageState extends State<GoogleCalendarSettingsPage> {
  bool _loading = true, _busy = false, _syncing = false, _connected = false;
  String? _email, _error, _syncMessage, _calendarId;
  bool _notificationsEnabled = true;
  Map<String, dynamic> _syncStatus = {};
  List<Map<String, dynamic>> _conflicts = [];

  @override
  void initState() {
    super.initState();
    _loadStatus();
    _loadReliabilityStatus();
  }

  Future<void> _loadReliabilityStatus() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    final enabled = await GuildNotifications.instance.notificationsEnabled;
    final status = await OfflineStore.instance.readSyncStatus(user.id);
    if (mounted) setState(() { _notificationsEnabled = enabled; _syncStatus = status; });
  }

  Future<void> _enableNotifications() async {
    final enabled = await GuildNotifications.instance.requestPermission();
    if (mounted) setState(() => _notificationsEnabled = enabled);
  }

  Future<void> _loadStatus() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final result = await Supabase.instance.client.functions.invoke(
        'google-calendar-connect', body: {'action': 'status'});
      final data = Map<String, dynamic>.from(result.data as Map);
      if (!mounted) return;
      final connection = data['connection'] is Map
          ? Map<String, dynamic>.from(data['connection'] as Map) : <String, dynamic>{};
      final calendar = data['calendar'] is Map
          ? Map<String, dynamic>.from(data['calendar'] as Map) : <String, dynamic>{};
      setState(() {
        _connected = data['connected'] == true;
        _email = connection['google_email']?.toString();
        _calendarId = calendar['calendar_id']?.toString();
        _conflicts = (data['conflicts'] as List? ?? [])
            .map((item) => Map<String, dynamic>.from(item as Map)).toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Could not check Google Calendar connection: ${_describeError(e)}'; });
    }
  }

  Future<void> _connect() async {
    setState(() { _busy = true; _error = null; _syncMessage = null; });
    try {
      final account = await GoogleSignIn.instance.authenticate();
      await account.authorizationClient.authorizeScopes(_calendarScopes);
      final serverAuth = await account.authorizationClient.authorizeServer(_calendarScopes);
      if (serverAuth == null || serverAuth.serverAuthCode.isEmpty) {
        throw Exception('Google did not provide a server authorisation code. Disconnect The Family Guild in Google Account permissions, then reconnect.');
      }
      final result = await Supabase.instance.client.functions.invoke(
        'google-calendar-connect',
        body: {
          'action': 'connect',
          'server_auth_code': serverAuth.serverAuthCode,
        },
      );
      final data = Map<String, dynamic>.from(result.data as Map);
      if (data['connected'] != true) throw Exception(_formatErrorValue(data['error'] ?? 'Google Calendar connection was not saved.'));
      if (mounted) setState(() { _connected = true; _email = data['google_email']?.toString(); });
    } catch (e) {
      if (mounted) setState(() => _error = 'Connection failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncNow() async {
    setState(() { _syncing = true; _error = null; _syncMessage = null; });
    try {
      final response = await Supabase.instance.client.functions.invoke(
        'google-calendar-sync', body: {'action': 'sync'});
      final data = Map<String, dynamic>.from(response.data as Map);
      final results = (data['results'] as List? ?? []).cast<Map>();
      if (results.isEmpty) throw Exception(_formatErrorValue(data['error'] ?? 'No calendar sync result was returned.'));
      final result = Map<String, dynamic>.from(results.first);
      if (result['error'] != null) throw Exception(_formatErrorValue(result['error']));
      if (result['skipped'] == true) {
        setState(() => _syncMessage = result['reason']?.toString() ?? 'Sync skipped.');
      } else {
        final imported = result['imported'] ?? 0;
        final updated = result['updated'] ?? 0;
        final deleted = result['deleted'] ?? 0;
        final conflicts = result['conflicts'] ?? 0;
        setState(() {
          _calendarId = result['calendarId']?.toString();
          _syncMessage = 'Sync complete. Imported: $imported · Updated: $updated · Deleted: $deleted · Conflicts: $conflicts';
        });
        await _loadStatus();
        if (mounted) setState(() => _syncMessage =
            'Sync complete. Imported: $imported · Updated: $updated · Deleted: $deleted · Conflicts: $conflicts');
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Calendar sync failed: $e');
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _resolveConflict(String id, String resolution) async {
    setState(() { _busy = true; _error = null; });
    try {
      await Supabase.instance.client.functions.invoke('google-calendar-sync', body: {
        'action': 'resolve', 'conflict_id': id, 'resolution': resolution,
      });
      await _loadStatus();
      if (mounted) setState(() => _syncMessage = resolution == 'keep_local'
          ? 'Kept the Family Guild version.' : 'Kept the Google Calendar version.');
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not resolve conflict: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFFF2E4C3),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero, side: BorderSide(color: brass, width: 2)),
        title: const Text('Disconnect Google Calendar?', style: TextStyle(color: ink)),
        content: const Text('The Family Guild will revoke this Google account connection. Events already in Google Calendar will not be deleted.', style: TextStyle(color: ink)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCEL')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('DISCONNECT')),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() { _busy = true; _error = null; });
    try {
      await Supabase.instance.client.functions.invoke(
        'google-calendar-connect', body: {'action': 'disconnect'});
      try { await GoogleSignIn.instance.disconnect(); } catch (_) {}
      if (mounted) setState(() { _connected = false; _email = null; _calendarId = null; _syncMessage = null; });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not disconnect Google Calendar: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(backgroundColor: timber, foregroundColor: paper, title: const Text('GOOGLE CALENDAR')),
    body: GuildBackdrop(child: ListView(padding: const EdgeInsets.all(12), children: [
      TimberPlaque(child: const Column(children: [
        Icon(Icons.calendar_month, color: brass, size: 34),
        SizedBox(height: 6),
        Text('THE CHRONICLE', style: TextStyle(color: paper, fontSize: 22, fontWeight: FontWeight.bold)),
        Text('Shared family calendar synchronisation', style: TextStyle(color: paper)),
      ])),
      const SizedBox(height: 12),
      ParchmentPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('YOUR GOOGLE ACCOUNT', style: TextStyle(color: ink, fontWeight: FontWeight.bold, fontSize: 17)),
        const SizedBox(height: 8),
        if (_loading) const Center(child: CircularProgressIndicator(color: forest))
        else if (_connected) ...[
          const Text('CONNECTED', style: TextStyle(color: forest, fontWeight: FontWeight.bold)),
          Text(_email ?? 'Google account connected', style: const TextStyle(color: ink)),
          const SizedBox(height: 10),
          ElevatedButton.icon(style: guildButtonStyle, onPressed: _syncing || _busy ? null : _syncNow,
            icon: const Icon(Icons.sync), label: Text(_syncing ? 'SYNCHRONISING…' : 'SYNC CALENDAR NOW')),
          OutlinedButton(onPressed: _busy || _syncing ? null : _connect,
            child: const Text('RECONNECT / UPDATE PERMISSIONS')),
          TextButton(onPressed: _busy || _syncing ? null : _disconnect,
            child: const Text('DISCONNECT GOOGLE ACCOUNT', style: TextStyle(color: Color(0xFF8B1E16)))),
        ] else ...[
          const Text('No Google account is connected for this parent.', style: TextStyle(color: ink)),
          const SizedBox(height: 10),
          ElevatedButton.icon(style: guildButtonStyle, onPressed: _busy ? null : _connect,
            icon: const Icon(Icons.link), label: Text(_busy ? 'CONNECTING…' : 'CONNECT GOOGLE ACCOUNT')),
        ],
        if (_syncMessage != null) Padding(padding: const EdgeInsets.only(top: 10),
          child: Text(_syncMessage!, style: const TextStyle(color: forest, fontSize: 12))),
        if (_calendarId != null) ...[
          const SizedBox(height: 8),
          const Text('SHARED CALENDAR ID', style: TextStyle(color: ink, fontWeight: FontWeight.bold, fontSize: 12)),
          SelectableText(_calendarId!, style: const TextStyle(color: ink, fontSize: 11)),
        ],

        if (_conflicts.isNotEmpty) ...[
          const Divider(color: brass, height: 22),
          Text('EVENT CONFLICTS (${_conflicts.length})', style: const TextStyle(color: Color(0xFF8B1E16), fontWeight: FontWeight.bold)),
          const Text('Both calendars changed these events. Choose which version to keep.', style: TextStyle(color: ink, fontSize: 12)),
          for (final conflict in _conflicts) ...[
            const SizedBox(height: 8),
            Builder(builder: (context) {
              final local = Map<String, dynamic>.from(conflict['local_snapshot'] as Map? ?? {});
              final remote = Map<String, dynamic>.from(conflict['google_snapshot'] as Map? ?? {});
              final title = local['title']?.toString() ?? remote['summary']?.toString() ?? 'Calendar event';
              final remoteStart = remote['start'] is Map
                  ? (remote['start']['dateTime'] ?? remote['start']['date'] ?? 'Deleted') : 'Deleted';
              return Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(color: paper, border: Border.all(color: brass)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(title, style: const TextStyle(color: ink, fontWeight: FontWeight.bold)),
                  Text('Family Guild: ${local['starts_at'] ?? 'Deleted'}', style: const TextStyle(color: ink, fontSize: 11)),
                  Text('Google: $remoteStart', style: const TextStyle(color: ink, fontSize: 11)),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, children: [
                    TextButton(onPressed: _busy ? null : () => _resolveConflict(conflict['id'].toString(), 'keep_local'),
                      child: const Text('KEEP FAMILY GUILD')),
                    TextButton(onPressed: _busy ? null : () => _resolveConflict(conflict['id'].toString(), 'use_google'),
                      child: const Text('KEEP GOOGLE')),
                  ]),
                ]),
              );
            }),
          ],
        ],
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 10),
          child: Text(_error!, style: const TextStyle(color: Color(0xFF8B1E16), fontSize: 12))),
      ])),
      const SizedBox(height: 12),
      ParchmentPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('REMINDERS & SYNC HEALTH', style: TextStyle(color: ink, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Text(_notificationsEnabled ? 'Android notifications are enabled.' : 'Android notifications are disabled. Event reminders cannot appear until permission is enabled.', style: const TextStyle(color: ink)),
        if (!_notificationsEnabled) Align(alignment: Alignment.centerLeft, child: ElevatedButton(style: guildButtonStyle, onPressed: _enableNotifications, child: const Text('ENABLE NOTIFICATIONS'))),
        const SizedBox(height: 8),
        Text('Last successful Google sync: ${_syncStatus['google_last_success_at'] ?? 'Not recorded'}', style: const TextStyle(color: ink, fontSize: 12)),
        if (_syncStatus['google_error'] != null) Text('Last sync error: ${_syncStatus['google_error']}', style: const TextStyle(color: Color(0xFF8B1E16), fontSize: 12)),
        if (_syncStatus['google_skipped_reason'] != null) Text('Last sync skipped: ${_syncStatus['google_skipped_reason']}', style: const TextStyle(color: ink, fontSize: 12)),
        const SizedBox(height: 6),
        const Text('Automatic app sync runs while the app is open. Google Calendar server scheduling must be enabled separately in Supabase for sync while the app is closed.', style: TextStyle(color: ink, fontSize: 12)),
      ])),
      const SizedBox(height: 12),
      ParchmentPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
        Text('FIRST-TIME SHARED CALENDAR SETUP', style: TextStyle(color: ink, fontWeight: FontWeight.bold)),
        SizedBox(height: 6),
        Text('1. Connect the Google account that should own the shared calendar.\n2. Press SYNC CALENDAR NOW. The Family Guild creates its dedicated calendar.\n3. In Google Calendar on the web, open Settings for that calendar and share it with the other parent\'s Google email address. Give them permission to make changes to events.\n4. The other parent connects their own Google account in their Family Guild login.', style: TextStyle(color: ink, height: 1.45)),
        SizedBox(height: 8),
        Text('The Family Guild uses a dedicated calendar, not either parent\'s personal primary calendar. Event changes sync through the server. Personal calendar availability is a separate later feature.', style: TextStyle(color: ink, fontSize: 12)),
      ])),
      const SizedBox(height: 12),
      ParchmentPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
        Text('PERMISSIONS REQUESTED', style: TextStyle(color: ink, fontWeight: FontWeight.bold)),
        SizedBox(height: 6),
        Text('• Read and edit events on the dedicated Family Guild calendar.\n• Create the dedicated secondary calendar.\n• Check calendar availability (reserved for the later availability feature).', style: TextStyle(color: ink)),
        SizedBox(height: 8),
        Text('Google may ask you to approve the expanded calendar permission again. This is expected after reconnecting.', style: TextStyle(color: ink, fontSize: 12)),
      ])),
    ])),
  );
}
