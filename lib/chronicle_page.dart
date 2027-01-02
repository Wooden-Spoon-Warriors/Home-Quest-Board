import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'guild_notifications.dart';
import 'offline_store.dart';
import 'offline_sync_banner.dart';
import 'main.dart' show GuildSection, GuildBackdrop, ParchmentPanel, TimberPlaque, timber, paper, ink, brass, forest, parchment, guildButtonStyle;

class ChroniclePage extends StatefulWidget {
  final GuildSection section;
  const ChroniclePage({super.key, required this.section});
  @override
  State<ChroniclePage> createState() => _ChroniclePageState();
}

class _ChroniclePageState extends State<ChroniclePage> {
  final client = Supabase.instance.client;
  String? familyId;
  String currentUser = '';
  bool isParent = false;
  List<Map<String, dynamic>> events = [];
  bool loading = true;
  String? error;
  DateTime selectedDay = _day(DateTime.now());
  DateTime displayedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  String personFilter = 'All';
  String categoryFilter = 'all';
  RealtimeChannel? channel;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
  DateTime get weekStart => _day(selectedDay.subtract(Duration(days: selectedDay.weekday - 1)));
  String get weekLabel => _date(weekStart) + ' – ' + _date(weekStart.add(const Duration(days: 6)));

  String _date(DateTime d) => d.day.toString() + ' ' + _months[d.month - 1] + ' ' + d.year.toString();
  static const _months = ['January','February','March','April','May','June','July','August','September','October','November','December'];
  static const _shortMonths = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
  static const _days = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
  String _time(DateTime d) => d.hour.toString().padLeft(2, '0') + ':' + d.minute.toString().padLeft(2, '0');
  DateTime? _start(Map<String, dynamic> e) => e['starts_at'] == null ? null : DateTime.tryParse(e['starts_at'].toString())?.toLocal();
  DateTime? _end(Map<String, dynamic> e) => e['ends_at'] == null ? null : DateTime.tryParse(e['ends_at'].toString())?.toLocal();

  @override
  void initState() { super.initState(); load(); }
  @override
  void dispose() { if (channel != null) client.removeChannel(channel!); super.dispose(); }

  Future<void> load() async {
    if (mounted) setState(() { loading = true; error = null; });
    try {
      final user = client.auth.currentUser;
      if (user == null) throw Exception('You are signed out.');
      final store = OfflineStore.instance;
      currentUser = user.id;
      String? id;
      String role = 'member';
      try {
        final member = await client.from('family_members').select('family_id,role').eq('user_id', user.id).single();
        id = member['family_id'].toString();
        role = member['role']?.toString() ?? 'member';
        await store.saveFamilyId(user.id, id);
      } catch (e) {
        if (!store.isNetworkFailure(e)) rethrow;
        id = await store.readFamilyId(user.id);
        if (id == null) rethrow;
        final cachedMembers = await store.readRows(user.id, id, 'family_members') ?? [];
        final mine = cachedMembers.where((m) => m['user_id']?.toString() == user.id);
        if (mine.isNotEmpty) role = mine.first['role']?.toString() ?? 'member';
      }
      store.startAutomaticSync(user.id, id);
      await store.syncPending(user.id, id);
      List<Map<String, dynamic>> loaded;
      try {
        final result = await client.from('family_events').select().eq('family_id', id).order('starts_at');
        loaded = await store.overlayPending(user.id, id, 'family_events',
            List<Map<String, dynamic>>.from(result));
        await store.saveRows(user.id, id, 'family_events', loaded);
      } catch (e) {
        if (!store.isNetworkFailure(e)) rethrow;
        loaded = await store.readRows(user.id, id, 'family_events') ?? [];
        if (loaded.isEmpty && await store.lastSavedAt(user.id, id, 'family_events') == null) rethrow;
      }
      if (!mounted) return;
      setState(() { familyId = id; isParent = role == 'parent'; events = loaded; loading = false; error = null; });
      await GuildNotifications.instance.syncEvents(events);
      if (channel == null) {
        channel = client.channel('chronicle-' + id).onPostgresChanges(
          event: PostgresChangeEvent.all, schema: 'public', table: 'family_events',
          callback: (_) { if (mounted) load(); },
        ).subscribe();
      }
    } catch (e) { if (mounted) setState(() { error = e.toString(); loading = false; }); }
  }

  Future<void> _refreshAll() async {
    try {
      final response = await client.functions.invoke(
        'google-calendar-sync', body: {'action': 'sync'});
      final data = Map<String, dynamic>.from(response.data as Map);
      final results = (data['results'] as List? ?? []).cast<Map>();
      if (results.isNotEmpty) {
        final result = Map<String, dynamic>.from(results.first);
        if (result['error'] != null) {
          final syncError = result['error'];
          _message('Google Calendar sync failed: $syncError');
        } else if (result['skipped'] == true) {
          _message(result['reason']?.toString() ?? 'Google Calendar sync skipped.');
        } else if ((result['conflicts'] ?? 0) > 0) {
          _message('Sync complete. ${result['conflicts']} event conflict(s) need review in Google Calendar settings.');
        }
      }
    } catch (e) {
      _message('Google Calendar sync could not complete: $e');
    }
    await load();
  }

  bool _onDay(Map<String, dynamic> e, DateTime d) {
    final s = _start(e);
    final end = _end(e) ?? s;
    if (s == null) return false;
    final from = _day(d);
    final until = from.add(const Duration(days: 1));
    return s.isBefore(until) && (end == null || !end.isBefore(from));
  }

  List<Map<String, dynamic>> get dayEvents {
    final list = events.where((e) {
      if (!_onDay(e, selectedDay)) return false;
      final person = e['person']?.toString() ?? 'Everyone';
      final category = e['category']?.toString() ?? 'other';
      final personMatches = personFilter == 'All' || person == 'Everyone' || person == personFilter || (personFilter == 'Mum' && person == 'Mum and Dad') || (personFilter == 'Dad' && person == 'Mum and Dad');
      final categoryMatches = categoryFilter == 'all' || category == categoryFilter;
      return personMatches && categoryMatches;
    }).toList();
    list.sort((a, b) {
      if (a['all_day'] == true && b['all_day'] != true) return -1;
      if (b['all_day'] == true && a['all_day'] != true) return 1;
      return (_start(a) ?? DateTime(1900)).compareTo(_start(b) ?? DateTime(1900));
    });
    return list;
  }

  Future<DateTime?> _pickDate(DateTime initial) => showDatePicker(
    context: context, initialDate: initial, firstDate: DateTime(2020), lastDate: DateTime(2040),
    builder: (c, child) => Theme(
      data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: forest, onPrimary: paper, surface: paper, onSurface: ink)),
      child: child!,
    ),
  );

  Future<TimeOfDay?> _pickTime(DateTime initial) => showTimePicker(
    context: context, initialTime: TimeOfDay.fromDateTime(initial),
    builder: (c, child) => Theme(
      data: Theme.of(c).copyWith(colorScheme: const ColorScheme.light(primary: forest, onPrimary: paper, surface: paper, onSurface: ink)),
      child: child!,
    ),
  );

  Future<Map<String, dynamic>?> _form([Map<String, dynamic>? old]) async {
    final title = TextEditingController(text: old?['title']?.toString() ?? '');
    final location = TextEditingController(text: old?['location']?.toString() ?? '');
    final notes = TextEditingController(text: old?['notes']?.toString() ?? '');
    DateTime start = _start(old ?? {}) ?? selectedDay.add(const Duration(hours: 9));
    DateTime end = _end(old ?? {}) ?? start.add(const Duration(hours: 1));
    bool allDay = old?['all_day'] == true;
    String person = old?['person']?.toString() ?? 'Everyone';
    String category = old?['category']?.toString() ?? 'other';
    String reminder = old?['reminder_minutes']?.toString() ?? 'none';
    const people = ['Everyone','Mum','Dad','Imogen','Thomas','Mum and Dad'];
    const categories = ['appointment','school/nursery','outing','work','birthday','holiday','other'];
    const reminders = {'none':null,'0':0,'5':5,'15':15,'30':30,'60':60,'1440':1440};

    final result = await showDialog<Map<String, dynamic>>(context: context, builder: (dialog) =>
      StatefulBuilder(builder: (context, refresh) {
        Widget dateButton(String label, DateTime value, bool isStart) => OutlinedButton(
          style: OutlinedButton.styleFrom(foregroundColor: forest, side: const BorderSide(color: brass), shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero)),
          onPressed: () async {
            final picked = await _pickDate(value);
            if (picked != null) refresh(() {
              final changed = DateTime(picked.year, picked.month, picked.day, value.hour, value.minute);
              if (isStart) { start = changed; if (!end.isAfter(start)) end = start.add(const Duration(hours: 1)); }
              else { end = changed; }
            });
          },
          child: Text(label + ': ' + value.day.toString() + ' ' + _shortMonths[value.month - 1]),
        );
        Widget timeButton(String label, DateTime value, bool isStart) => OutlinedButton(
          style: OutlinedButton.styleFrom(foregroundColor: forest, side: const BorderSide(color: brass), shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero)),
          onPressed: () async {
            final picked = await _pickTime(value);
            if (picked != null) refresh(() {
              final changed = DateTime(value.year, value.month, value.day, picked.hour, picked.minute);
              if (isStart) { start = changed; if (!end.isAfter(start)) end = start.add(const Duration(hours: 1)); }
              else { end = changed; }
            });
          },
          child: Text(label + ': ' + _time(value)),
        );
        return AlertDialog(
          backgroundColor: paper,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero, side: BorderSide(color: brass, width: 2)),
          title: Text(old == null ? 'Add family event' : 'Edit family event', style: const TextStyle(color: ink, fontWeight: FontWeight.bold)),
          content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Event title')),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(value: person, decoration: const InputDecoration(labelText: 'Who is this for?'),
              items: people.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) { if (v != null) refresh(() => person = v); }),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(value: category, decoration: const InputDecoration(labelText: 'Category'),
              items: categories.map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (v) { if (v != null) refresh(() => category = v); }),
            CheckboxListTile(contentPadding: EdgeInsets.zero, activeColor: forest, title: const Text('All-day event', style: TextStyle(color: ink)),
              value: allDay, onChanged: (v) => refresh(() => allDay = v ?? false)),
            dateButton('Starts', start, true),
            if (!allDay) timeButton('Start time', start, true),
            dateButton('Ends', end, false),
            if (!allDay) timeButton('End time', end, false),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(value: reminder, decoration: const InputDecoration(labelText: 'Reminder'),
              items: const [
                DropdownMenuItem(value: 'none', child: Text('No reminder')),
                DropdownMenuItem(value: '0', child: Text('At event time')),
                DropdownMenuItem(value: '5', child: Text('5 minutes before')),
                DropdownMenuItem(value: '15', child: Text('15 minutes before')),
                DropdownMenuItem(value: '30', child: Text('30 minutes before')),
                DropdownMenuItem(value: '60', child: Text('1 hour before')),
                DropdownMenuItem(value: '1440', child: Text('1 day before')),
              ], onChanged: (v) { if (v != null) refresh(() => reminder = v); }),
            const SizedBox(height: 8),
            TextField(controller: location, decoration: const InputDecoration(labelText: 'Location')),
            const SizedBox(height: 8),
            TextField(controller: notes, maxLines: 3, decoration: const InputDecoration(labelText: 'Notes')),
          ]))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('CANCEL')),
            ElevatedButton(style: guildButtonStyle, onPressed: () {
              if (title.text.trim().isEmpty) return;
              final s = DateTime(start.year, start.month, start.day, allDay ? 0 : start.hour, allDay ? 0 : start.minute);
              final e = DateTime(end.year, end.month, end.day, allDay ? 23 : end.hour, allDay ? 59 : end.minute, allDay ? 59 : 0);
              if (!allDay && !e.isAfter(s)) return;
              Navigator.pop(dialog, {
                'title': title.text.trim(), 'starts_at': s.toUtc().toIso8601String(),
                'ends_at': e.toUtc().toIso8601String(), 'all_day': allDay,
                'person': person, 'category': category, 'location': location.text.trim(),
                'notes': notes.text.trim(), 'reminder_minutes': reminders[reminder],
              });
            }, child: const Text('SAVE EVENT')),
          ],
        );
      }),
    );
    title.dispose(); location.dispose(); notes.dispose();
    return result;
  }

  Future<void> saveEvent([Map<String, dynamic>? old]) async {
    final data = await _form(old);
    if (data == null) return;
    try {
      final userId = client.auth.currentUser!.id;
      final id = data['id']?.toString() ?? old?['id']?.toString() ?? OfflineStore.instance.newId();
      data['id'] = id;
      if (old == null) {
        data['family_id'] = familyId;
        data['created_by'] = userId;
      }
      try {
        if (old == null) {
          await client.from('family_events').insert(data);
        } else {
          await client.from('family_events').update(data..remove('id')).eq('id', id);
        }
      } catch (e) {
        if (!OfflineStore.instance.isNetworkFailure(e)) rethrow;
        await OfflineStore.instance.queueMutation(
          userId: userId, familyId: familyId!, table: 'family_events',
          operation: old == null ? 'insert' : 'update', id: id,
          data: data, base: old,
        );
        _message('Saved on this device. It will sync when you are back online.');
      }
      await load();
    } catch (e) { _message('Could not save event: ' + e.toString()); }
  }

  Future<void> turnEventIntoQuest(Map<String, dynamic> event) async {
    if (!isParent || familyId == null) return;
    final eventId = event['id']?.toString();
    if (eventId == null || eventId.isEmpty) return;
    try {
      final existing = await client.from('quests').select('id')
          .eq('family_id', familyId!).eq('source_event_id', eventId).maybeSingle();
      if (existing != null) {
        _message('This Chronicle event has already been turned into a quest.');
        return;
      }
      final rows = await client.from('family_members').select('user_id,display_name')
          .eq('family_id', familyId!).eq('role', 'parent');
      final parents = List<Map<String, dynamic>>.from(rows)
          .where((m) => m['user_id']?.toString() != currentUser).toList();
      if (parents.isEmpty) {
        _message('There is no other parent in this family to assign the quest to.');
        return;
      }
      String assignee = parents.first['user_id'].toString();
      final gold = TextEditingController(text: '10');
      final xp = TextEditingController(text: '10');
      final result = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialog) => StatefulBuilder(builder: (context, refresh) => AlertDialog(
          backgroundColor: paper,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero, side: BorderSide(color: brass, width: 2)),
          title: const Text('Turn event into a quest', style: TextStyle(color: ink, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(event['title']?.toString() ?? 'Family event', style: const TextStyle(color: ink, fontWeight: FontWeight.bold, fontSize: 17)),
            const SizedBox(height: 5),
            Text(event['starts_at'] == null ? 'No due date' : 'Due: ' + _date(DateTime.parse(event['starts_at'].toString()).toLocal()), style: const TextStyle(color: timber)),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: assignee,
              decoration: const InputDecoration(labelText: 'Assign to the other parent'),
              items: parents.map((m) => DropdownMenuItem<String>(
                value: m['user_id'].toString(), child: Text(m['display_name']?.toString() ?? 'Parent'))).toList(),
              onChanged: (v) { if (v != null) refresh(() => assignee = v); },
            ),
            const SizedBox(height: 8),
            TextField(controller: gold, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Gold reward')),
            const SizedBox(height: 8),
            TextField(controller: xp, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'XP reward')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('CANCEL')),
            ElevatedButton(style: guildButtonStyle, onPressed: () {
              final goldValue = int.tryParse(gold.text.trim());
              final xpValue = int.tryParse(xp.text.trim());
              if (goldValue == null || xpValue == null || goldValue < 0 || xpValue < 0) {
                _message('Enter valid non-negative whole numbers for gold and XP.');
                return;
              }
              Navigator.pop(dialog, {'assigned_to': assignee, 'gold_reward': goldValue, 'xp_reward': xpValue});
            }, child: const Text('CREATE QUEST')),
          ],
        )),
      );
      gold.dispose();
      xp.dispose();
      if (result == null) return;
      final start = event['starts_at'] == null ? null : DateTime.tryParse(event['starts_at'].toString());
      final notes = (event['notes'] ?? '').toString().trim();
      final location = (event['location'] ?? '').toString().trim();
      final description = [if (notes.isNotEmpty) notes, if (location.isNotEmpty) 'Location: ' + location].join('\n');
      final quest = <String, dynamic>{
        'id': OfflineStore.instance.newId(),
        'family_id': familyId,
        'title': event['title']?.toString() ?? 'Family event',
        'description': description,
        'assigned_to': result['assigned_to'],
        'due_at': start?.toIso8601String(),
        'gold_reward': result['gold_reward'],
        'xp_reward': result['xp_reward'],
        'gold_destination': 'personal',
        'source_event_id': eventId,
        'created_by': currentUser,
      };
      try {
        await client.from('quests').insert(quest);
        _message('Quest created and assigned to the other parent.');
      } catch (e) {
        final check = await client.from('quests').select('id')
            .eq('family_id', familyId!).eq('source_event_id', eventId).maybeSingle();
        if (check != null) {
          _message('This Chronicle event has already been turned into a quest.');
        } else if (OfflineStore.instance.isNetworkFailure(e)) {
          _message('Could not create the quest while offline. Reconnect and try again.');
        } else {
          rethrow;
        }
      }
    } catch (e) {
      _message('Could not turn event into a quest: ' + e.toString());
    }
  }

  Future<void> deleteEvent(Map<String, dynamic> event) async {
    final yes = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
      backgroundColor: paper, title: const Text('Delete event?', style: TextStyle(color: ink)),
      content: Text('Delete "' + event['title'].toString() + '" from the calendar?', style: const TextStyle(color: ink)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('KEEP')),
        TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('DELETE')),
      ],
    )) ?? false;
    if (!yes) return;
    try {
      final userId = client.auth.currentUser!.id;
      try {
        await client.from('family_events').delete().eq('id', event['id']);
      } catch (e) {
        if (!OfflineStore.instance.isNetworkFailure(e)) rethrow;
        await OfflineStore.instance.queueMutation(
          userId: userId, familyId: familyId!, table: 'family_events',
          operation: 'delete', id: event['id'].toString(), base: event,
        );
        _message('Deletion saved on this device and will sync when online.');
      }
      await GuildNotifications.instance.cancelEvent(event['id'].toString());
      await load();
    } catch (e) { _message('Could not delete event: ' + e.toString()); }
  }

  void _message(String text) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text))); }

  Widget _monthCalendar() {
    final today = _day(DateTime.now());
    final first = DateTime(displayedMonth.year, displayedMonth.month, 1);
    final gridStart = first.subtract(Duration(days: first.weekday - 1));
    return ParchmentPanel(child: Column(children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        IconButton(onPressed: () => setState(() {
          displayedMonth = DateTime(displayedMonth.year, displayedMonth.month - 1);
          selectedDay = DateTime(displayedMonth.year, displayedMonth.month, 1);
        }), icon: const Icon(Icons.chevron_left, color: forest)),
        Text(_months[displayedMonth.month - 1].toUpperCase() + ' ' + displayedMonth.year.toString(),
          style: const TextStyle(color: ink, fontWeight: FontWeight.bold, letterSpacing: 1)),
        IconButton(onPressed: () => setState(() {
          displayedMonth = DateTime(displayedMonth.year, displayedMonth.month + 1);
          selectedDay = DateTime(displayedMonth.year, displayedMonth.month, 1);
        }), icon: const Icon(Icons.chevron_right, color: forest)),
      ]),
      Row(children: [
        for (final day in _days) Expanded(child: Center(child: Text(day,
          style: const TextStyle(color: timber, fontSize: 11, fontWeight: FontWeight.bold)))),
      ]),
      const SizedBox(height: 5),
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 42,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 7, mainAxisSpacing: 3, crossAxisSpacing: 3, childAspectRatio: 0.95),
        itemBuilder: (context, index) {
          final date = gridStart.add(Duration(days: index));
          final day = _day(date);
          final isSelected = day == selectedDay;
          final isToday = day == today;
          final inMonth = date.month == displayedMonth.month;
          final count = events.where((e) => _onDay(e, day)).length;
          return InkWell(
            onTap: () => setState(() => selectedDay = day),
            child: Container(
              decoration: BoxDecoration(
                color: isSelected ? forest : (inMonth ? paper : paper.withOpacity(0.45)),
                border: Border.all(color: isToday ? brass : timber, width: isToday ? 2 : 0.6)),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(date.day.toString(), style: TextStyle(
                  color: isSelected ? paper : (inMonth ? ink : timber.withOpacity(0.55)),
                  fontSize: 14, fontWeight: isSelected || isToday ? FontWeight.bold : FontWeight.normal)),
                const SizedBox(height: 2),
                if (count > 0) Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(color: isSelected ? brass : forest, borderRadius: BorderRadius.circular(8)),
                  child: Text(count > 9 ? '9+' : count.toString(),
                    style: TextStyle(color: isSelected ? ink : paper, fontSize: 9, fontWeight: FontWeight.bold)),
                ) else const SizedBox(height: 11),
              ]),
            ),
          );
        },
      ),
      const SizedBox(height: 7),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        TextButton(onPressed: () => setState(() {
          displayedMonth = DateTime(today.year, today.month);
          selectedDay = today;
        }), child: const Text('TODAY', style: TextStyle(color: forest, fontWeight: FontWeight.bold))),
      ]),
    ]));
  }

  Widget _eventCard(Map<String, dynamic> e) {
    final start = _start(e);
    final end = _end(e);
    final allDay = e['all_day'] == true;
    final time = allDay ? 'ALL DAY' : (start == null ? '' : _time(start) + (end == null ? '' : ' – ' + _time(end)));
    final details = [
      e['person']?.toString() ?? 'Everyone', e['category']?.toString() ?? 'other',
      if ((e['location'] ?? '').toString().isNotEmpty) e['location'].toString(),
    ].join(' • ');
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: ParchmentPanel(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(width: 5, height: 58, color: e['category'] == 'appointment' ? forest : brass),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(time, style: const TextStyle(color: forest, fontSize: 12, fontWeight: FontWeight.bold)),
        const SizedBox(height: 3),
        Text(e['title'].toString(), style: const TextStyle(color: ink, fontSize: 17, fontWeight: FontWeight.bold)),
        const SizedBox(height: 3),
        Text(details, style: const TextStyle(color: timber, fontSize: 12)),
        if ((e['notes'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: Text(e['notes'].toString(), style: const TextStyle(color: ink))),
        if (e['reminder_minutes'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(
          'Reminder saved: ' + (e['reminder_minutes'] == 0 ? 'at event time' : e['reminder_minutes'].toString() + ' minutes before'),
          style: const TextStyle(color: forest, fontSize: 11, fontWeight: FontWeight.bold))),
      ])),
      PopupMenuButton<String>(icon: const Icon(Icons.more_vert, color: timber), onSelected: (v) {
        if (v == 'edit') saveEvent(e);
        if (v == 'delete') deleteEvent(e);
        if (v == 'quest') turnEventIntoQuest(e);
      }, itemBuilder: (_) => [
        if (isParent) const PopupMenuItem(value: 'quest', child: Text('Turn into parent quest')),
        const PopupMenuItem(value: 'edit', child: Text('Edit event')),
        const PopupMenuItem(value: 'delete', child: Text('Delete event')),
      ]),
    ])));
  }

  @override
  Widget build(BuildContext context) {
    final visible = dayEvents;
    return Scaffold(
      appBar: AppBar(backgroundColor: timber, foregroundColor: paper, title: const Text('The Chronicle'), actions: [
        IconButton(onPressed: loading ? null : _refreshAll, icon: const Icon(Icons.refresh), tooltip: 'Refresh Chronicle and Google Calendar'),
        IconButton(onPressed: () async {
          final picked = await _pickDate(selectedDay);
          if (picked != null) setState(() => selectedDay = _day(picked));
        }, icon: const Icon(Icons.date_range), tooltip: 'Choose date'),
      ]),
      floatingActionButton: FloatingActionButton(backgroundColor: forest, foregroundColor: paper, onPressed: loading ? null : () => saveEvent(), child: const Icon(Icons.add)),
      body: GuildBackdrop(child: loading
        ? const Center(child: CircularProgressIndicator(color: brass))
        : error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(16), child: ParchmentPanel(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(error!, style: const TextStyle(color: ink)),
              const SizedBox(height: 10),
              ElevatedButton(style: guildButtonStyle, onPressed: load, child: const Text('TRY AGAIN')),
            ]))))
          : RefreshIndicator(color: forest, onRefresh: load, child: ListView(padding: const EdgeInsets.all(12), children: [
              TimberPlaque(child: Column(children: [
                const Text('THE CHRONICLE', style: TextStyle(color: paper, fontSize: 21, fontWeight: FontWeight.bold, letterSpacing: 1)),
                const SizedBox(height: 5),
                Text('SELECT A DATE TO VIEW OR ADD EVENTS', style: TextStyle(color: parchment, fontSize: 11)),

              ])),
              OfflineSyncBanner(userId: client.auth.currentUser!.id, familyId: familyId!, onResolved: load),
              const SizedBox(height: 10),
              _monthCalendar(),
              const SizedBox(height: 18),
              LayoutBuilder(builder: (context, constraints) {
                final dropdownWidth = constraints.maxWidth;
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SizedBox(width: dropdownWidth, child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    value: personFilter,
                    decoration: const InputDecoration(
                      labelText: 'Person',
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 15),
                    ),
                    selectedItemBuilder: (context) => const ['All','Mum','Dad','Imogen','Thomas']
                      .map((v) => Align(alignment: Alignment.centerLeft, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
                    items: const ['All','Mum','Dad','Imogen','Thomas'].map((v) =>
                      DropdownMenuItem(value: v, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (v) { if (v != null) setState(() => personFilter = v); },
                  )),
                  const SizedBox(height: 12),
                  SizedBox(width: dropdownWidth, child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    value: categoryFilter,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 15),
                    ),
                    selectedItemBuilder: (context) => const [
                      'All categories','Appointments','School / nursery','Outings','Work','Birthdays','Holidays','Other',
                    ].map((v) => Align(alignment: Alignment.centerLeft, child: Text(v, maxLines: 1, overflow: TextOverflow.ellipsis))).toList(),
                    items: const [
                      DropdownMenuItem(value: 'all', child: Text('All categories', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'appointment', child: Text('Appointments', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'school/nursery', child: Text('School / nursery', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'outing', child: Text('Outings', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'work', child: Text('Work', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'birthday', child: Text('Birthdays', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'holiday', child: Text('Holidays', maxLines: 1, overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(value: 'other', child: Text('Other', maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) { if (v != null) setState(() => categoryFilter = v); },
                  )),
                ]);
              }),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: Text(_date(selectedDay).toUpperCase(), style: const TextStyle(color: paper, fontWeight: FontWeight.bold, letterSpacing: 1))),
                Text(visible.length.toString() + (visible.length == 1 ? ' EVENT' : ' EVENTS'), style: TextStyle(color: parchment, fontSize: 11)),
              ]),
              const SizedBox(height: 8),
              if (visible.isEmpty) const ParchmentPanel(child: Text('Nothing planned for this day. Add an appointment, school event or family plan.', style: TextStyle(color: ink)))
              else for (final e in visible) _eventCard(e),
              const SizedBox(height: 90),
            ]))),
    );
  }
}
