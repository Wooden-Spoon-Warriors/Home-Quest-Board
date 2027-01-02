import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'main.dart' show GuildBackdrop, ParchmentPanel, TimberPlaque, timber, paper, ink, brass, forest, guildButtonStyle;

const _calendarScopes = <String>[
  'https://www.googleapis.com/auth/calendar.events',
  'https://www.googleapis.com/auth/calendar.freebusy',
  'https://www.googleapis.com/auth/userinfo.email',
];

class GoogleCalendarSettingsPage extends StatefulWidget {
  const GoogleCalendarSettingsPage({super.key});
  @override
  State<GoogleCalendarSettingsPage> createState() => _GoogleCalendarSettingsPageState();
}

class _GoogleCalendarSettingsPageState extends State<GoogleCalendarSettingsPage> {
  bool _loading = true, _busy = false, _connected = false;
  String? _email, _error;

  @override
  void initState() {
    super.initState();
    _loadStatus();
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
      setState(() {
        _connected = data['connected'] == true;
        _email = connection['google_email']?.toString();
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = 'Could not check Google Calendar connection: $e'; });
    }
  }

  Future<void> _connect() async {
    setState(() { _busy = true; _error = null; });
    try {
      final account = await GoogleSignIn.instance.authenticate();
      await account.authorizationClient.authorizeScopes(_calendarScopes);
      final serverAuth = await account.authorizationClient.authorizeServer(_calendarScopes);
      if (serverAuth == null || serverAuth.serverAuthCode.isEmpty) {
        throw Exception('Google did not provide a server authorisation code. Try disconnecting The Family Guild from your Google Account permissions, then reconnect.');
      }
      final result = await Supabase.instance.client.functions.invoke(
        'google-calendar-connect',
        body: {
          'action': 'connect',
          'server_auth_code': serverAuth.serverAuthCode,
        },
      );
      final data = Map<String, dynamic>.from(result.data as Map);
      if (data['connected'] != true) throw Exception(data['error'] ?? 'Google Calendar connection was not saved.');
      if (mounted) setState(() { _connected = true; _email = data['google_email']?.toString(); });
    } catch (e) {
      if (mounted) setState(() => _error = 'Connection failed: $e');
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
        content: const Text('The Family Guild will revoke its Google access and remove the saved connection. Existing events in Google Calendar will not be deleted.', style: TextStyle(color: ink)),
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
      if (mounted) setState(() { _connected = false; _email = null; });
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
        Text('Link each parent\'s Google Calendar', style: TextStyle(color: paper)),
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
          ElevatedButton(style: guildButtonStyle, onPressed: _busy ? null : _disconnect,
            child: Text(_busy ? 'PLEASE WAIT…' : 'DISCONNECT GOOGLE ACCOUNT')),
        ] else ...[
          const Text('No Google account is connected for this parent.', style: TextStyle(color: ink)),
          const SizedBox(height: 10),
          ElevatedButton.icon(style: guildButtonStyle, onPressed: _busy ? null : _connect,
            icon: const Icon(Icons.link), label: Text(_busy ? 'CONNECTING…' : 'CONNECT GOOGLE ACCOUNT')),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 10),
          child: Text(_error!, style: const TextStyle(color: Color(0xFF8B1E16), fontSize: 12))),
      ])),
      const SizedBox(height: 12),
      ParchmentPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
        Text('PERMISSIONS REQUESTED', style: TextStyle(color: ink, fontWeight: FontWeight.bold)),
        SizedBox(height: 6),
        Text('• Read, create, edit and delete calendar events.\n• Check calendar availability for shared planning.', style: TextStyle(color: ink)),
        SizedBox(height: 8),
        Text('Each parent connects their own Google account on their own Family Guild login. The server verifies the Google account email directly with Google. Your family sees availability only for personal calendars; private event details are not part of the availability view.', style: TextStyle(color: ink, fontSize: 12)),
      ])),
    ])),
  );
}
