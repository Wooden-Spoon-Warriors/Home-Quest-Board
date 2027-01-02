import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'offline_store.dart';
import 'main.dart' show ParchmentPanel, ink, timber, brass, forest, paper, parchment;

class GuildHallDashboard extends StatefulWidget {
  final VoidCallback onOpenChronicle;
  final VoidCallback onOpenQuests;
  final VoidCallback onOpenKitchen;
  final VoidCallback onOpenAdventures;

  const GuildHallDashboard({
    super.key,
    required this.onOpenChronicle,
    required this.onOpenQuests,
    required this.onOpenKitchen,
    required this.onOpenAdventures,
  });

  @override
  State<GuildHallDashboard> createState() => GuildHallDashboardState();
}

class GuildHallDashboardState extends State<GuildHallDashboard> {
  final _client = Supabase.instance.client;
  bool _loading = true;
  String? _error;
  DateTime? _lastUpdated;
  List<Map<String, dynamic>> _events = [];
  List<Map<String, dynamic>> _quests = [];
  List<Map<String, dynamic>> _meals = [];
  List<Map<String, dynamic>> _adventures = [];
  List<Map<String, dynamic>> _members = [];
  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    if (_channel != null) _client.removeChannel(_channel!);
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadTable(
    String userId,
    String familyId,
    String table,
    String orderField,
  ) async {
    final store = OfflineStore.instance;
    final cached = await store.readRows(userId, familyId, table) ?? [];
    try {
      final result = await _client.from(table).select()
          .eq('family_id', familyId).order(orderField);
      final fresh = await store.overlayPending(
        userId, familyId, table, List<Map<String, dynamic>>.from(result));
      await store.saveRows(userId, familyId, table, fresh);
      return fresh;
    } catch (e) {
      if (!store.isNetworkFailure(e)) rethrow;
      return store.overlayPending(userId, familyId, table, cached);
    }
  }

  Future<void> load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final user = _client.auth.currentUser;
      if (user == null) throw Exception('You are signed out.');
      final store = OfflineStore.instance;
      String? familyId;
      try {
        final membership = await _client.from('family_members')
            .select('family_id').eq('user_id', user.id).single();
        familyId = membership['family_id'].toString();
        await store.saveFamilyId(user.id, familyId);
      } catch (e) {
        if (!store.isNetworkFailure(e)) rethrow;
        familyId = await store.readFamilyId(user.id);
        if (familyId == null) rethrow;
      }

      store.startAutomaticSync(user.id, familyId);
      await store.syncPending(user.id, familyId);

      final results = await Future.wait([
        _loadTable(user.id, familyId, 'family_events', 'starts_at'),
        _loadTable(user.id, familyId, 'quests', 'created_at'),
        _loadTable(user.id, familyId, 'meal_plans', 'meal_date'),
        _loadTable(user.id, familyId, 'adventures', 'created_at'),
        _loadTable(user.id, familyId, 'family_members', 'created_at'),
      ]);

      if (!mounted) return;
      setState(() {
        _events = results[0];
        _quests = results[1];
        _meals = results[2];
        _adventures = results[3];
        _members = results[4];
        _loading = false;
        _error = null;
        _lastUpdated = DateTime.now();
      });
      _subscribe(familyId);
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> refresh() => load();

  void _subscribe(String familyId) {
    if (_channel != null) _client.removeChannel(_channel!);
    var channel = _client.channel('guild-hall-dashboard-$familyId');
    for (final table in ['family_events', 'quests', 'meal_plans', 'adventures']) {
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) { if (mounted) load(); },
      );
    }
    _channel = channel.subscribe();
  }

  DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime? _date(dynamic value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString())?.toLocal();
  }

  String _dateLabel(DateTime? date) {
    if (date == null) return 'Date to be decided';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${date.day} ${months[date.month - 1]}';
  }

  String _eventLabel(Map<String, dynamic> event) {
    final date = _date(event['starts_at']);
    if (date == null) return event['title']?.toString() ?? 'Untitled event';
    final allDay = event['all_day'] == true;
    final time = allDay ? '' : ' • ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final person = event['person']?.toString() ?? 'Everyone';
    return '${_dateLabel(date)}$time • $person';
  }

  String _memberName(dynamic userId) {
    for (final member in _members) {
      if (member['user_id']?.toString() == userId?.toString()) {
        return member['display_name']?.toString() ?? 'Family member';
      }
    }
    return 'Family member';
  }

  Widget _sectionPanel({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    required List<Widget> children,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: ParchmentPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: onTap,
          child: Row(children: [
            Icon(icon, color: timber, size: 22),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: const TextStyle(
              color: ink, fontSize: 17, fontWeight: FontWeight.bold))),
            const Icon(Icons.chevron_right, color: brass),
          ]),
        ),
        const SizedBox(height: 3),
        Text(subtitle, style: const TextStyle(color: timber, fontSize: 11)),
        const Divider(color: brass),
        ...children,
      ]),
    ),
  );

  Widget _entry(String title, String detail, {VoidCallback? onTap, IconData icon = Icons.circle}) =>
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: InkWell(
        onTap: onTap,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: forest, size: 15),
          const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(color: ink, fontWeight: FontWeight.bold)),
            if (detail.isNotEmpty) Text(detail, style: const TextStyle(color: timber, fontSize: 12)),
          ])),
        ]),
      ),
    );

  Widget _empty(String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Text(message, style: const TextStyle(color: timber, fontStyle: FontStyle.italic)),
  );

  @override
  Widget build(BuildContext context) {
    if (_loading && _lastUpdated == null) {
      return const ParchmentPanel(child: Center(
        child: Padding(padding: EdgeInsets.all(16),
          child: CircularProgressIndicator(color: forest))));
    }
    if (_error != null && _lastUpdated == null) {
      return ParchmentPanel(child: Column(children: [
        Text('The noticeboard could not be loaded: $_error', style: const TextStyle(color: ink)),
        TextButton.icon(onPressed: load, icon: const Icon(Icons.refresh), label: const Text('TRY AGAIN')),
      ]));
    }

    final today = _today();
    final todayEvents = _events.where((event) {
      final date = _date(event['starts_at']);
      return date != null && date.year == today.year && date.month == today.month && date.day == today.day;
    }).toList();
    final todayQuests = _quests.where((quest) {
      if (quest['status']?.toString() != 'open') return false;
      final due = _date(quest['due_at']);
      return due != null && due.isBefore(today.add(const Duration(days: 1)));
    }).toList()
      ..sort((a, b) => (_date(a['due_at']) ?? DateTime(9999)).compareTo(_date(b['due_at']) ?? DateTime(9999)));

    final upcomingEvents = _events.where((event) {
      final date = _date(event['starts_at']);
      return date != null && !date.isBefore(today);
    }).toList()
      ..sort((a, b) => (_date(a['starts_at']) ?? today).compareTo(_date(b['starts_at']) ?? today));

    final todaysMeals = _meals.where((meal) => meal['meal_date']?.toString().startsWith(
      '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}') == true).toList();

    final upcomingAdventures = _adventures.where((adventure) {
      final date = _date(adventure['starts_on']);
      return date == null || !date.isBefore(today);
    }).toList()
      ..sort((a, b) {
        final da = _date(a['starts_on']) ?? DateTime(9999);
        final db = _date(b['starts_on']) ?? DateTime(9999);
        return da.compareTo(db);
      });

    final notices = <Widget>[
      for (final quest in todayQuests.take(3))
        _entry(quest['title']?.toString() ?? 'Untitled quest',
          'Due ${_dateLabel(_date(quest['due_at']))} • ${_memberName(quest['assigned_to'])}',
          onTap: widget.onOpenQuests, icon: Icons.assignment_late),
      for (final event in todayEvents.take(3))
        _entry(event['title']?.toString() ?? 'Untitled event',
          _eventLabel(event), onTap: widget.onOpenChronicle, icon: Icons.event),
    ];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const Expanded(child: Text('THE GUILD NOTICEBOARD',
          style: TextStyle(color: paper, fontSize: 18, fontWeight: FontWeight.bold, letterSpacing: 1))),
        IconButton(
          tooltip: 'Refresh noticeboard',
          onPressed: _loading ? null : load,
          icon: const Icon(Icons.refresh, color: paper),
        ),
      ]),
      if (_error != null)
        Padding(padding: const EdgeInsets.only(bottom: 8),
          child: Text('Showing saved information. Refresh failed: $_error',
            style: const TextStyle(color: parchment, fontSize: 11))),
      _sectionPanel(
        icon: Icons.push_pin,
        title: "TODAY'S NOTICES",
        subtitle: 'Quests due and family events happening today',
        onTap: widget.onOpenChronicle,
        children: notices.isEmpty ? [_empty('Nothing urgent today. The guild is clear.')] : notices,
      ),
      _sectionPanel(
        icon: Icons.calendar_month,
        title: 'THE CHRONICLE',
        subtitle: 'The next family events and appointments',
        onTap: widget.onOpenChronicle,
        children: upcomingEvents.take(3).isEmpty
          ? [_empty('No upcoming events in the Chronicle.')]
          : [for (final event in upcomingEvents.take(3))
              _entry(event['title']?.toString() ?? 'Untitled event',
                _eventLabel(event), onTap: widget.onOpenChronicle, icon: Icons.event)],
      ),
      _sectionPanel(
        icon: Icons.soup_kitchen,
        title: 'THE KITCHEN',
        subtitle: "What's planned for dinner today",
        onTap: widget.onOpenKitchen,
        children: todaysMeals.isEmpty
          ? [_empty('No meal planned for today.')]
          : [for (final meal in todaysMeals)
              _entry(meal['meal_name']?.toString() ?? 'Meal planned',
                meal['notes']?.toString() ?? '', onTap: widget.onOpenKitchen, icon: Icons.restaurant)],
      ),
      _sectionPanel(
        icon: Icons.explore,
        title: 'UPCOMING ADVENTURES',
        subtitle: 'Trips, days out and celebrations',
        onTap: widget.onOpenAdventures,
        children: upcomingAdventures.take(3).isEmpty
          ? [_empty('No adventures planned yet.')]
          : [for (final adventure in upcomingAdventures.take(3))
              _entry(adventure['title']?.toString() ?? 'Untitled adventure',
                '${_dateLabel(_date(adventure['starts_on']))} • ${adventure['adventure_type'] ?? 'Adventure'}',
                onTap: widget.onOpenAdventures, icon: Icons.explore)],
      ),
      Align(alignment: Alignment.centerRight, child: Text(
        _lastUpdated == null ? '' : 'Updated ${_lastUpdated!.hour.toString().padLeft(2, '0')}:${_lastUpdated!.minute.toString().padLeft(2, '0')}',
        style: const TextStyle(color: parchment, fontSize: 10))),
    ]);
  }
}
