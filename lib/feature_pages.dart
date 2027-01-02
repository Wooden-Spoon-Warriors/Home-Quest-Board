import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'offline_store.dart';
import 'offline_sync_banner.dart';
import 'main.dart' show GuildSection, GuildBackdrop, ParchmentPanel, TimberPlaque, timber, paper, ink, brass, forest, guildButtonStyle;
import 'quest_bank_pages.dart';
import 'chronicle_page.dart';

class SectionPage extends StatefulWidget {
  final GuildSection section;
  const SectionPage({super.key, required this.section});
  @override
  State<SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<SectionPage> {
  final client = Supabase.instance.client;
  String? familyId;
  bool loading = true;
  String? error;
  List<Map<String, dynamic>> rows = [];
  List<Map<String, dynamic>> chronicleEvents = [];
  RealtimeChannel? channel;
  final Map<String, Future<List<Map<String, dynamic>>>> _adventureChecklistFutures = {};

  String get name => widget.section.title;
  bool get chronicle => name == 'The Chronicle';
  bool get kitchen => name == 'The Kitchen';
  bool get heirlooms => name == 'The Heirlooms';
  bool get adventures => name == 'The Adventures';
  bool get supported => chronicle || kitchen || heirlooms || adventures;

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
      String? id;
      try {
        final membership = await client.from('family_members')
            .select('family_id').eq('user_id', user.id).single();
        id = membership['family_id'].toString();
        await store.saveFamilyId(user.id, id);
      } catch (e) {
        if (!store.isNetworkFailure(e)) rethrow;
        id = await store.readFamilyId(user.id);
        if (id == null) rethrow;
      }
      final table = chronicle ? 'family_events' : kitchen ? 'meal_plans' : heirlooms ? 'child_profiles' : adventures ? 'adventures' : '';
      store.startAutomaticSync(user.id, id);
      await store.syncPending(user.id, id);
      List<Map<String, dynamic>> data = [];
      List<Map<String, dynamic>> calendarEvents = [];
      if (table.isNotEmpty) {
        try {
          final query = client.from(table).select().eq('family_id', id);
          if (chronicle) data = await query.order('starts_at');
          else if (kitchen) data = await query.order('meal_date');
          else data = await query.order('created_at');
          data = await store.overlayPending(user.id, id, table, data);
          await store.saveRows(user.id, id, table, data);
        } catch (e) {
          if (!store.isNetworkFailure(e)) rethrow;
          data = await store.readRows(user.id, id, table) ?? [];
          if (data.isEmpty && await store.lastSavedAt(user.id, id, table) == null) rethrow;
        }
      }
      if (kitchen) {
        try {
          final result = await client.from('family_events').select().eq('family_id', id).order('starts_at');
          calendarEvents = await store.overlayPending(user.id, id, 'family_events',
              List<Map<String, dynamic>>.from(result));
          await store.saveRows(user.id, id, 'family_events', calendarEvents);
        } catch (e) {
          if (!store.isNetworkFailure(e)) rethrow;
          calendarEvents = await store.readRows(user.id, id, 'family_events') ?? [];
        }
      }
      if (!mounted) return;
      setState(() { familyId = id; rows = data; chronicleEvents = calendarEvents; loading = false; error = null; });
      subscribe(id);
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }

  void subscribe(String id) {
    if (!chronicle && !kitchen && !adventures && !heirlooms) return;
    if (channel != null) client.removeChannel(channel!);
    var next = client.channel('family-section-$name-$id');
    if (chronicle) {
      next = next.onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'family_events', callback: (_) { if (mounted) load(); });
    } else if (kitchen) {
      next = next
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'meal_plans', callback: (_) { if (mounted) load(); })
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'shopping_items', callback: (_) { if (mounted) setState(() {}); })
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'family_events', callback: (_) { if (mounted) load(); });
    } else if (adventures) {
      next = next
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'adventures', callback: (_) { if (mounted) load(); })
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'adventure_checklist_items', callback: (_) { _adventureChecklistFutures.clear(); if (mounted) setState(() {}); });
    } else if (heirlooms) {
      next = next
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'child_profiles', callback: (_) { if (mounted) load(); })
        .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'child_profile_entries', callback: (_) { if (mounted) setState(() {}); });
    }
    channel = next.subscribe();
  }

  bool _isDateField(String field) => field.toLowerCase().contains('date');

  String _displayDate(DateTime? date) {
    if (date == null) return 'Choose date';
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return date.day.toString().padLeft(2, '0') + ' ' + months[date.month - 1] + ' ' + date.year.toString();
  }

  Future<DateTime?> _chooseFormDate(DateTime initial) => showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(1900),
    lastDate: DateTime(2100),
    builder: (context, child) => Theme(
      data: Theme.of(context).copyWith(
        colorScheme: const ColorScheme.light(primary: forest, onPrimary: paper, surface: paper, onSurface: ink),
      ),
      child: child!,
    ),
  );

  Future<Map<String, String>?> form(String title, List<String> fields, [Map<String, String> initial = const {}]) async {
    final controllers = {for (final f in fields) f: TextEditingController(text: initial[f] ?? '')};
    const adventureTypes = <String, String>{'idea': 'Idea', 'day_out': 'Day Out', 'holiday': 'Holiday', 'birthday': 'Birthday', 'celebration': 'Celebration', 'other': 'Other'};
    final selections = <String, String>{for (final f in fields) if (f == 'Adventure type') f: adventureTypes.containsKey(initial[f]?.toLowerCase().replaceAll(' ', '_')) ? initial[f]!.toLowerCase().replaceAll(' ', '_') : 'idea'};
    final dates = <String, DateTime?>{
      for (final f in fields)
        if (_isDateField(f)) f: DateTime.tryParse(initial[f] ?? '') ?? (f == 'Date' ? DateTime.now() : null),
    };
    final result = await showDialog<Map<String, String>>(context: context, builder: (d) => StatefulBuilder(
      builder: (d, refresh) => AlertDialog(
        backgroundColor: paper,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero, side: BorderSide(color: brass, width: 2)),
        title: Text(title, style: const TextStyle(color: ink, fontWeight: FontWeight.bold)),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final f in fields) Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: f == 'Adventure type'
              ? DropdownButtonFormField<String>(value: selections[f], decoration: const InputDecoration(labelText: 'Adventure type'), items: [for (final entry in adventureTypes.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value))], onChanged: (value) { if (value != null) refresh(() => selections[f] = value); })
              : _isDateField(f)
              ? InkWell(
                  onTap: () async {
                    final picked = await _chooseFormDate(dates[f] ?? DateTime.now());
                    if (picked != null) refresh(() => dates[f] = DateTime(picked.year, picked.month, picked.day));
                  },
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: f.replaceAll(RegExp(r'\s*\([^)]*\)'), ''),
                      suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (dates[f] != null) IconButton(
                          tooltip: 'Clear date',
                          icon: const Icon(Icons.clear, color: timber),
                          onPressed: () => refresh(() => dates[f] = null),
                        ),
                        const Icon(Icons.calendar_month, color: forest),
                        const SizedBox(width: 12),
                      ]),
                    ),
                    child: Text(_displayDate(dates[f]), style: const TextStyle(color: ink)),
                  ),
                )
              : TextField(
                  controller: controllers[f],
                  maxLines: (f == 'Notes' || f == 'Instructions' || f.startsWith('Ingredients')) ? 5 : 1,
                  decoration: InputDecoration(labelText: f),
                ),
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('CANCEL')),
          ElevatedButton(style: guildButtonStyle, onPressed: () {
            final values = <String, String>{};
            for (final f in fields) {
              if (f == 'Adventure type') {
                values[f] = selections[f] ?? 'idea';
              } else if (_isDateField(f)) {
                final date = dates[f];
                values[f] = date == null ? '' : date.toIso8601String().substring(0, 10);
              } else {
                values[f] = controllers[f]!.text.trim();
              }
            }
            if (values[fields.first]!.isNotEmpty) Navigator.pop(d, values);
          }, child: const Text('SAVE')),
        ],
      ),
    ));
    for (final c in controllers.values) { c.dispose(); }
    return result;
  }

  Future<bool> confirmDelete(String title) async => await showDialog<bool>(context: context, builder: (d) => AlertDialog(
    backgroundColor: paper, title: const Text('Delete entry?', style: TextStyle(color: ink)),
    content: Text('Delete "$title"?', style: const TextStyle(color: ink)),
    actions: [
      TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('KEEP')),
      TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('DELETE')),
    ],
  )) ?? false;

  void message(String text) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text))); }

  Future<List<Map<String, dynamic>>> loadCachedChildTable(
      String table, String filterField, String filterValue, String orderField) async {
    final user = client.auth.currentUser!;
    final family = familyId!;
    final store = OfflineStore.instance;
    final cached = await store.readRows(user.id, family, table) ?? [];
    try {
      final result = await client.from(table).select()
          .eq(filterField, filterValue).order(orderField);
      final fresh = List<Map<String, dynamic>>.from(result);
      final combined = [
        ...cached.where((row) => row[filterField]?.toString() != filterValue),
        ...fresh,
      ];
      final rows = await store.overlayPending(user.id, family, table, combined);
      await store.saveRows(user.id, family, table, rows);
      return rows.where((row) => row[filterField]?.toString() == filterValue).toList();
    } catch (e) {
      if (!store.isNetworkFailure(e)) rethrow;
      final rows = await store.overlayPending(user.id, family, table, cached);
      return rows.where((row) => row[filterField]?.toString() == filterValue).toList();
    }
  }

  Future<void> mutateOfflineAware(String table, String operation,
      {Map<String, dynamic>? data, Map<String, dynamic>? base}) async {
    final userId = client.auth.currentUser!.id;
    final family = familyId!;
    final id = base?['id']?.toString() ?? data?['id']?.toString() ?? OfflineStore.instance.newId();
    if (data != null) data['id'] = id;
    try {
      if (operation == 'insert') {
        await client.from(table).insert(data!);
      } else if (operation == 'update') {
        final update = Map<String, dynamic>.from(data!)..remove('id');
        await client.from(table).update(update).eq('id', id);
      } else {
        await client.from(table).delete().eq('id', id);
      }
    } catch (e) {
      if (!OfflineStore.instance.isNetworkFailure(e)) rethrow;
      await OfflineStore.instance.queueMutation(
        userId: userId, familyId: family, table: table, operation: operation,
        id: id, data: data, base: base,
      );
      message('Saved on this device. It will sync when you are back online.');
    }
  }

  Future<void> remove(String table, Map<String, dynamic> row, String title) async {
    if (!await confirmDelete(title)) return;
    try { await mutateOfflineAware(table, 'delete', base: row); await load(); }
    catch (e) { message('Could not delete: $e'); }
  }

  Future<void> saveEvent([Map<String, dynamic>? row]) async {
    final fields = ['Title', 'Date', 'Person', 'Category', 'Location', 'Notes'];
    final initial = {
      'Title': row?['title']?.toString() ?? '',
      'Date': row?['starts_at']?.toString().substring(0, 10) ?? '',
      'Person': row?['person']?.toString() ?? 'Everyone',
      'Category': row?['category']?.toString() ?? 'other',
      'Location': row?['location']?.toString() ?? '',
      'Notes': row?['notes']?.toString() ?? '',
    };
    final v = await form(row == null ? 'Add family event' : 'Edit family event', fields, initial);
    if (v == null) return;
    try {
      final date = DateTime.parse(v['Date']!);
      final data = {
        'family_id': familyId, 'title': v['Title'],
        'starts_at': DateTime(date.year, date.month, date.day).toIso8601String(),
        'ends_at': DateTime(date.year, date.month, date.day, 23, 59).toIso8601String(),
        'all_day': true, 'person': v['Person'], 'category': v['Category'],
        'location': v['Location'], 'notes': v['Notes'], 'created_by': client.auth.currentUser!.id,
      };
      if (row == null) { data['created_by'] = client.auth.currentUser!.id; await mutateOfflineAware('family_events', 'insert', data: data); }
      else { data.remove('created_by'); await mutateOfflineAware('family_events', 'update', data: data, base: row); }
      await load();
    } catch (e) { message('Could not save event: $e'); }
  }

  Future<void> saveMeal([Map<String, dynamic>? row]) async {
    const fields = ['Meal', 'Date', 'Notes'];
    final initial = {'Meal': row?['meal_name']?.toString() ?? '', 'Date': row?['meal_date']?.toString() ?? '', 'Notes': row?['notes']?.toString() ?? ''};
    final v = await form(row == null ? 'Plan a meal' : 'Edit meal', fields, initial);
    if (v == null) return;
    try {
      final date = DateTime.parse(v['Date']!);
      final data = {'family_id': familyId, 'meal_name': v['Meal'], 'meal_date': date.toIso8601String().substring(0, 10), 'notes': v['Notes'], 'created_by': client.auth.currentUser!.id};
      if (row == null) { data['created_by'] = client.auth.currentUser!.id; await mutateOfflineAware('meal_plans', 'insert', data: data); }
      else { data.remove('created_by'); await mutateOfflineAware('meal_plans', 'update', data: data, base: row); }
      await load();
    } catch (e) { message('Could not save meal: $e'); }
  }


  DateTime weekStart = DateTime.now().subtract(Duration(days: DateTime.now().weekday - 1));

  String _dateKey(DateTime date) => DateTime(date.year, date.month, date.day).toIso8601String().substring(0, 10);

  List<Map<String, dynamic>> _busyEveningEvents(DateTime day) {
    final dinnerStart = DateTime(day.year, day.month, day.day, 17);
    final dinnerEnd = DateTime(day.year, day.month, day.day, 21);
    return chronicleEvents.where((event) {
      final rawStart = event['starts_at']?.toString();
      if (rawStart == null) return false;
      final start = DateTime.tryParse(rawStart)?.toLocal();
      if (start == null) return false;
      if (event['all_day'] == true) {
        final rawEnd = event['ends_at']?.toString();
        final end = rawEnd == null ? start : DateTime.tryParse(rawEnd)?.toLocal() ?? start;
        final dayStart = DateTime(day.year, day.month, day.day);
        final dayEnd = dayStart.add(const Duration(days: 1));
        return start.isBefore(dayEnd) && !end.isBefore(dayStart);
      }
      final rawEnd = event['ends_at']?.toString();
      final end = rawEnd == null ? start : DateTime.tryParse(rawEnd)?.toLocal() ?? start;
      return start.isBefore(dinnerEnd) && end.isAfter(dinnerStart);
    }).toList()..sort((a, b) =>
      (DateTime.tryParse(a['starts_at'].toString()) ?? DateTime(1900)).compareTo(
        DateTime.tryParse(b['starts_at'].toString()) ?? DateTime(1900)));
  }

  Future<void> planDinner(DateTime initialDate, [Map<String, dynamic>? row]) async {
    final recipes = await loadCachedChildTable('recipes', 'family_id', familyId!, 'name');
    if (recipes.isEmpty) {
      message('Add a saved recipe first, or use the quick meal option.');
      return;
    }
    String? selectedRecipeId = row?['recipe_id']?.toString();
    if (selectedRecipeId != null && !recipes.any((r) => r['id'].toString() == selectedRecipeId)) {
      selectedRecipeId = null;
    }
    DateTime selectedDate = DateTime.tryParse(row?['meal_date']?.toString() ?? '') ?? initialDate;
    final notes = TextEditingController(text: row?['notes']?.toString() ?? '');
    final result = await showDialog<bool>(context: context, builder: (d) => StatefulBuilder(
      builder: (d, refresh) => AlertDialog(
        backgroundColor: paper,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.zero, side: BorderSide(color: brass, width: 2)),
        title: Text(row == null ? 'Plan dinner' : 'Edit dinner', style: const TextStyle(color: ink, fontWeight: FontWeight.bold)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextButton.icon(
            onPressed: () async {
              final picked = await _chooseFormDate(selectedDate);
              if (picked != null) refresh(() => selectedDate = DateTime(picked.year, picked.month, picked.day));
            },
            icon: const Icon(Icons.calendar_month, color: forest),
            label: Text(_displayDate(selectedDate), style: const TextStyle(color: ink)),
          ),
          DropdownButtonFormField<String>(
            value: selectedRecipeId,
            decoration: const InputDecoration(labelText: 'Recipe'),
            items: [
              for (final recipe in recipes)
                DropdownMenuItem(value: recipe['id'].toString(), child: Text(recipe['name'].toString(), overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (value) => refresh(() => selectedRecipeId = value),
          ),
          const SizedBox(height: 8),
          TextField(controller: notes, maxLines: 3, decoration: const InputDecoration(labelText: 'Notes')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('CANCEL')),
          ElevatedButton(style: guildButtonStyle, onPressed: selectedRecipeId == null ? null : () => Navigator.pop(d, true), child: const Text('SAVE DINNER')),
        ],
      ),
    ));
    final notesText = notes.text.trim();
    notes.dispose();
    if (result != true || selectedRecipeId == null) return;
    try {
      final recipe = recipes.firstWhere((r) => r['id'].toString() == selectedRecipeId);
      final mealId = row?['id']?.toString() ?? OfflineStore.instance.newId();
      if (rows.any((r) => r['id']?.toString() != mealId && r['meal_date']?.toString() == _dateKey(selectedDate))) {
        throw Exception('There is already a dinner planned for that day. Move or remove it first.');
      }
      final mealData = <String, dynamic>{
        'id': mealId, 'family_id': familyId, 'meal_date': _dateKey(selectedDate),
        'meal_name': recipe['name'], 'recipe_id': selectedRecipeId,
        'notes': notesText, 'created_by': client.auth.currentUser!.id,
      };
      if (row == null) {
        await mutateOfflineAware('meal_plans', 'insert', data: mealData);
      } else {
        mealData.remove('created_by');
        await mutateOfflineAware('meal_plans', 'update', data: mealData, base: row);
      }
      await refreshGeneratedShopping(mealId, selectedRecipeId!);
      await load();
    } catch (e) {
      message('Could not save dinner: $e');
    }
  }

  Future<void> refreshGeneratedShopping(String mealId, String recipeId) async {
    final user = client.auth.currentUser!;
    final existing = await loadCachedChildTable('shopping_items', 'family_id', familyId!, 'created_at');
    for (final item in existing.where((i) => i['meal_plan_id']?.toString() == mealId &&
        i['is_auto_generated'] == true && i['checked'] != true)) {
      await mutateOfflineAware('shopping_items', 'delete', base: item);
    }
    final ingredients = await loadCachedChildTable('recipe_ingredients', 'recipe_id', recipeId, 'sort_order');
    final checkedNames = existing.where((i) => i['meal_plan_id']?.toString() == mealId &&
        i['is_auto_generated'] == true && i['checked'] == true)
      .map((i) => i['name'].toString().trim().toLowerCase()).toSet();
    final grouped = <String, Map<String, dynamic>>{};
    for (final ingredient in ingredients) {
      final name = ingredient['ingredient_name'].toString().trim();
      final unit = (ingredient['unit'] ?? '').toString().trim();
      final key = '${name.toLowerCase()}|${unit.toLowerCase()}';
      final quantity = (ingredient['quantity'] ?? '').toString().trim();
      if (!grouped.containsKey(key)) {
        grouped[key] = {
          'name': name, 'unit': unit, 'quantity': quantity,
          'category': ingredient['category'] ?? 'Other',
          'source_recipe_ingredient_id': ingredient['id'],
        };
      } else if (quantity.isNotEmpty) {
        final previous = (grouped[key]!['quantity'] ?? '').toString();
        grouped[key]!['quantity'] = previous.isEmpty ? quantity : '$previous + $quantity';
      }
    }
    for (final item in grouped.values) {
      if (checkedNames.contains(item['name'].toString().trim().toLowerCase())) continue;
      final unit = item['unit'].toString();
      final quantity = item['quantity'].toString();
      await mutateOfflineAware('shopping_items', 'insert', data: {
        'family_id': familyId, 'meal_plan_id': mealId, 'name': item['name'],
        'quantity': [quantity, unit].where((v) => v.isNotEmpty).join(' '),
        'category': item['category'], 'checked': false, 'is_auto_generated': true,
        'source_recipe_ingredient_id': item['source_recipe_ingredient_id'],
        'created_by': user.id,
      });
    }
  }

  Future<void> removeMeal(Map<String, dynamic> meal) async {
    if (!await confirmDelete(meal['meal_name'].toString())) return;
    try {
      final items = await loadCachedChildTable('shopping_items', 'family_id', familyId!, 'created_at');
      for (final item in items.where((i) => i['meal_plan_id']?.toString() == meal['id'].toString() &&
          i['is_auto_generated'] == true && i['checked'] != true)) {
        await mutateOfflineAware('shopping_items', 'delete', base: item);
      }
      await mutateOfflineAware('meal_plans', 'delete', base: meal);
      await load();
    } catch (e) {
      message('Could not remove dinner: $e');
    }
  }

  Widget weeklyPlannerView() {
    final days = List.generate(7, (i) => weekStart.add(Duration(days: i)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        IconButton(onPressed: () => setState(() => weekStart = weekStart.subtract(const Duration(days: 7))), icon: const Icon(Icons.chevron_left, color: paper)),
        Expanded(child: Text('${_displayDate(days.first)} – ${_displayDate(days.last)}', textAlign: TextAlign.center, style: const TextStyle(color: paper, fontWeight: FontWeight.bold))),
        IconButton(onPressed: () => setState(() => weekStart = weekStart.add(const Duration(days: 7))), icon: const Icon(Icons.chevron_right, color: paper)),
        IconButton(onPressed: () => setState(() => weekStart = DateTime.now().subtract(Duration(days: DateTime.now().weekday - 1))), icon: const Icon(Icons.today, color: paper)),
      ]),
      for (final day in days) ...[
        Padding(padding: const EdgeInsets.only(top: 7, bottom: 4), child: Text(
          ['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'][day.weekday - 1].toUpperCase() + ' • ${_displayDate(day)}',
          style: const TextStyle(color: paper, fontWeight: FontWeight.bold),
        )),
        ...rows.where((r) => r['meal_date']?.toString() == _dateKey(day)).expand((meal) {
          final clashes = _busyEveningEvents(day);
          return <Widget>[
            card(meal['meal_name'].toString(), meal['recipe_id'] == null ? 'Quick meal' : 'Saved recipe',
              meal['notes']?.toString() ?? '', () => planDinner(day, meal), () => removeMeal(meal)),
            if (clashes.isNotEmpty)
              ParchmentPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('BUSY EVENING', style: TextStyle(color: timber, fontWeight: FontWeight.bold)),
                for (final event in clashes)
                  Padding(padding: const EdgeInsets.only(top: 3), child: Text(
                    '• ${event['title'] ?? 'Family event'}${event['all_day'] == true ? ' (all day)' : ''}',
                    style: const TextStyle(color: ink))),
                Align(alignment: Alignment.centerRight, child: TextButton.icon(
                  onPressed: () => planDinner(day, meal),
                  icon: const Icon(Icons.swap_horiz, color: forest),
                  label: const Text('REVIEW / MOVE DINNER', style: TextStyle(color: forest)))),
              ])),
          ];
        }),
        if (!rows.any((r) => r['meal_date']?.toString() == _dateKey(day)))
          ParchmentPanel(child: Row(children: [
            const Expanded(child: Text('Dinner not planned', style: TextStyle(color: ink))),
            TextButton.icon(onPressed: () => planDinner(day), icon: const Icon(Icons.add, color: forest), label: const Text('PLAN', style: TextStyle(color: forest))),
          ])),
      ],
    ]);
  }

  Future<void> saveRecipe([Map<String, dynamic>? row]) async {
    final existingIngredients = row == null ? <Map<String, dynamic>>[] :
      await loadCachedChildTable('recipe_ingredients', 'recipe_id', row['id'].toString(), 'sort_order');
    final ingredientText = existingIngredients.map((i) =>
      [i['ingredient_name'], i['quantity'], i['unit'], i['category']]
        .map((v) => (v ?? '').toString()).join(' | ')).join('\n');
    const fields = ['Recipe name', 'Instructions', 'Prep minutes', 'Cook minutes', 'Servings', 'Ingredients (one per line: name | quantity | unit | category)'];
    final v = await form(row == null ? 'Add saved recipe' : 'Edit saved recipe', fields, {
      fields[0]: row?['name']?.toString() ?? '',
      fields[1]: row?['instructions']?.toString() ?? '',
      fields[2]: row?['prep_minutes']?.toString() ?? '',
      fields[3]: row?['cook_minutes']?.toString() ?? '',
      fields[4]: row?['servings']?.toString() ?? '',
      fields[5]: ingredientText,
    });
    if (v == null) return;
    try {
      int? optionalInt(String value) => value.trim().isEmpty ? null : int.parse(value.trim());
      final recipeData = <String, dynamic>{
        'family_id': familyId, 'name': v[fields[0]], 'instructions': v[fields[1]],
        'prep_minutes': optionalInt(v[fields[2]]!), 'cook_minutes': optionalInt(v[fields[3]]!),
        'servings': optionalInt(v[fields[4]]!), 'created_by': client.auth.currentUser!.id,
      };
      String recipeId;
      if (row == null) {
        recipeId = OfflineStore.instance.newId();
        recipeData['id'] = recipeId;
        await mutateOfflineAware('recipes', 'insert', data: recipeData);
      } else {
        recipeId = row['id'].toString();
        recipeData.remove('created_by');
        await mutateOfflineAware('recipes', 'update', data: recipeData, base: row);
      }
      // Ingredient replacement is queued row-by-row when offline. Existing ingredients
      // are deleted only after the recipe save succeeds, and their IDs remain stable in the queue.
      for (final ingredient in existingIngredients) {
        await mutateOfflineAware('recipe_ingredients', 'delete', base: ingredient);
      }
      var order = 0;
      for (final line in v[fields[5]]!.split('\n').where((line) => line.trim().isNotEmpty)) {
        final parts = line.split('|').map((part) => part.trim()).toList();
        await mutateOfflineAware('recipe_ingredients', 'insert', data: {
          'family_id': familyId, 'recipe_id': recipeId,
          'ingredient_name': parts[0], 'quantity': parts.length > 1 ? parts[1] : '',
          'unit': parts.length > 2 ? parts[2] : '',
          'category': parts.length > 3 && parts[3].isNotEmpty ? parts[3] : 'Other',
          'sort_order': order++,
        });
      }
      for (final meal in rows.where((meal) => meal['recipe_id']?.toString() == recipeId)) {
        if (meal['meal_name']?.toString() != v[fields[0]]) {
          await mutateOfflineAware('meal_plans', 'update',
            data: {'meal_name': v[fields[0]]}, base: meal);
        }
        await refreshGeneratedShopping(meal['id'].toString(), recipeId);
      }
      await load();
    } catch (e) { message('Could not save recipe: $e'); }
  }

  Future<void> removeRecipe(Map<String, dynamic> recipe) async {
    if (!await confirmDelete(recipe['name'].toString())) return;
    try {
      final linkedMeals = rows.where((meal) => meal['recipe_id']?.toString() == recipe['id'].toString()).toList();
      final items = await loadCachedChildTable('shopping_items', 'family_id', familyId!, 'created_at');
      final mealIds = linkedMeals.map((m) => m['id'].toString()).toSet();
      for (final item in items.where((i) => mealIds.contains(i['meal_plan_id']?.toString()) &&
          i['is_auto_generated'] == true && i['checked'] != true)) {
        await mutateOfflineAware('shopping_items', 'delete', base: item);
      }
      await mutateOfflineAware('recipes', 'delete', base: recipe);
      await load();
    } catch (e) { message('Could not delete recipe: $e'); }
  }

  Widget recipesView() => FutureBuilder<List<Map<String, dynamic>>>(
    future: loadCachedChildTable('recipes', 'family_id', familyId ?? '', 'name'),
    builder: (context, snap) {
      final recipes = snap.data ?? [];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('SAVED RECIPES', style: TextStyle(color: paper, fontWeight: FontWeight.bold)),
        for (final recipe in recipes)
          FutureBuilder<List<Map<String, dynamic>>>(
            future: loadCachedChildTable('recipe_ingredients', 'recipe_id', recipe['id'].toString(), 'sort_order'),
            builder: (context, ingredientsSnap) {
              final ingredients = ingredientsSnap.data ?? [];
              final timing = [
                if (recipe['prep_minutes'] != null) 'Prep ${recipe['prep_minutes']}m',
                if (recipe['cook_minutes'] != null) 'Cook ${recipe['cook_minutes']}m',
                if (recipe['servings'] != null) 'Serves ${recipe['servings']}',
              ].join(' • ');
              return card(recipe['name'].toString(), timing,
                [
                  if (recipe['instructions']?.toString().isNotEmpty == true) recipe['instructions'].toString(),
                  if (ingredients.isNotEmpty) 'Ingredients: ' + ingredients.map((i) =>
                    [i['ingredient_name'], i['quantity'], i['unit']].where((v) => v != null && v.toString().isNotEmpty).join(' ')).join(', '),
                ].join('\n'),
                () => saveRecipe(recipe),
                () => removeRecipe(recipe));
            }),
        if (snap.hasError) ParchmentPanel(child: Text('Could not load recipes: ${snap.error}', style: const TextStyle(color: ink))),
        if (recipes.isEmpty && !snap.hasError) const ParchmentPanel(child: Text('No saved recipes yet. Add family favourites here.', style: TextStyle(color: ink))),
        TextButton.icon(onPressed: saveRecipe, icon: const Icon(Icons.add, color: forest), label: const Text('ADD RECIPE', style: TextStyle(color: forest))),
      ]);
    });

  Future<void> saveChild([Map<String, dynamic>? row]) async {
    const fields = ['Name', 'Date of birth', 'Clothing size', 'Shoe size', 'Notes'];
    final initial = {
      'Name': row?['name']?.toString() ?? '',
      'Date of birth': row?['date_of_birth']?.toString() ?? '',
      'Clothing size': row?['clothing_size']?.toString() ?? '',
      'Shoe size': row?['shoe_size']?.toString() ?? '',
      'Notes': row?['notes']?.toString() ?? '',
    };
    final v = await form(row == null ? 'Add child profile' : 'Edit child profile', fields, initial);
    if (v == null) return;
    try {
      final dob = v['Date of birth']!;
      final data = {
        'family_id': familyId,
        'name': v['Name'],
        'date_of_birth': dob.isEmpty ? null : DateTime.parse(dob).toIso8601String().substring(0, 10),
        'clothing_size': v['Clothing size'],
        'shoe_size': v['Shoe size'],
        'notes': v['Notes'],
      };
      if (row == null) await mutateOfflineAware('child_profiles', 'insert', data: data);
      else await mutateOfflineAware('child_profiles', 'update', data: data, base: row);
      await load();
    } catch (e) { message('Could not save profile: $e'); }
  }

  Future<void> saveAdventure([Map<String, dynamic>? row]) async {
    const fields = ['Title', 'Adventure type', 'Start date', 'End date', 'Location', 'Estimated cost (£)', 'Booking link', 'Notes'];
    final initial = {
      'Title': row?['title']?.toString() ?? '',
      'Adventure type': row?['adventure_type']?.toString() ?? 'idea',
      'Start date': row?['starts_on']?.toString() ?? '',
      'End date': row?['ends_on']?.toString() ?? '',
      'Location': row?['location']?.toString() ?? '',
      'Estimated cost (£)': row?['estimated_cost']?.toString() ?? '',
      'Booking link': row?['booking_url']?.toString() ?? '',
      'Notes': row?['notes']?.toString() ?? '',
    };
    final v = await form(row == null ? 'Plan an adventure' : 'Edit adventure', fields, initial);
    if (v == null) return;
    try {
      final startText = v['Start date']!, endText = v['End date']!;
      final start = startText.isEmpty ? null : DateTime.tryParse(startText);
      final end = endText.isEmpty ? null : DateTime.tryParse(endText);
      if ((startText.isNotEmpty && start == null) || (endText.isNotEmpty && end == null)) {
        message('Enter valid start and end dates.'); return;
      }
      if (start != null && end != null && end.isBefore(start)) {
        message('The end date cannot be before the start date.'); return;
      }
      final costText = v['Estimated cost (£)']!.trim();
      final cost = costText.isEmpty ? null : double.tryParse(costText);
      if (costText.isNotEmpty && (cost == null || !cost.isFinite || cost < 0)) {
        message('Estimated cost must be a valid amount of £0 or more.'); return;
      }
      final booking = v['Booking link']!.trim();
      if (booking.isNotEmpty) {
        final uri = Uri.tryParse(booking);
        if (uri == null || !uri.hasAuthority || !['http', 'https'].contains(uri.scheme.toLowerCase())) {
          message('Booking links must start with https:// or http://.'); return;
        }
      }
      final data = {
        'family_id': familyId, 'title': v['Title'], 'adventure_type': v['Adventure type'],
        'starts_on': start?.toIso8601String().substring(0, 10),
        'ends_on': end?.toIso8601String().substring(0, 10),
        'location': v['Location'], 'estimated_cost': cost, 'booking_url': booking,
        'notes': v['Notes'], 'created_by': client.auth.currentUser!.id,
      };
      if (row == null) { await mutateOfflineAware('adventures', 'insert', data: data); }
      else { data.remove('created_by'); await mutateOfflineAware('adventures', 'update', data: data, base: row); }
      await load();
    } catch (e) { message('Could not save adventure: $e'); }
  }

  Future<void> openBookingLink(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      message('Could not open booking link.');
    }
  }

  Future<List<Map<String, dynamic>>> adventureChecklist(String id) =>
      _adventureChecklistFutures.putIfAbsent(
        id, () => loadCachedChildTable('adventure_checklist_items', 'adventure_id', id, 'sort_order'));

  void refreshAdventureChecklist(String id) {
    _adventureChecklistFutures.remove(id);
    if (mounted) setState(() {});
  }

  Future<void> addShopping() async {
    final v = await form('Add shopping item', const ['Item', 'Quantity']);
    if (v == null) return;
    try {
      await mutateOfflineAware('shopping_items', 'insert', data: {'family_id': familyId, 'name': v['Item'], 'quantity': v['Quantity'], 'created_by': client.auth.currentUser!.id});
      if (mounted) setState(() {});
    } catch (e) { message('Could not add item: $e'); }
  }

  Future<void> addChecklist(String adventureId, {required String itemType}) async {
    final packing = itemType == 'packing';
    final v = await form(packing ? 'Add packing item' : 'Add preparation task', const ['Task']);
    if (v == null) return;
    try {
      await mutateOfflineAware('adventure_checklist_items', 'insert', data: {
        'adventure_id': adventureId, 'title': v['Task'], 'item_type': itemType,
      });
      refreshAdventureChecklist(adventureId);
    } catch (e) { message('Could not add task: $e'); }
  }

  Future<void> removeAdventureChecklistItem(String adventureId, Map<String, dynamic> item) async {
    if (!await confirmDelete(item['title'].toString())) return;
    try {
      await mutateOfflineAware('adventure_checklist_items', 'delete', base: item);
      refreshAdventureChecklist(adventureId);
    } catch (e) { message('Could not delete item: $e'); }
  }

  Widget card(String title, String subtitle, String detail, VoidCallback edit, VoidCallback delete) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: ParchmentPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(title, style: const TextStyle(color: ink, fontSize: 17, fontWeight: FontWeight.bold))),
        IconButton(onPressed: edit, icon: const Icon(Icons.edit, color: timber)),
        IconButton(onPressed: delete, icon: const Icon(Icons.delete_outline, color: timber)),
      ]),
      if (subtitle.isNotEmpty) Text(subtitle, style: const TextStyle(color: timber, fontWeight: FontWeight.bold)),
      if (detail.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: Text(detail, style: const TextStyle(color: ink))),
    ])),
  );

  Widget chronicleView() => Column(children: [
    for (final r in rows) card(r['title'].toString(), (r['starts_at']?.toString().substring(0, 10) ?? '') + ' • ' + r['person'].toString() + ' • ' + r['category'].toString(), [r['location'], r['notes']].where((x) => x != null && x.toString().isNotEmpty).join('\n'), () => saveEvent(r), () => remove('family_events', r, r['title'].toString())),
    if (rows.isEmpty) const ParchmentPanel(child: Text('No family events yet. Add appointments, school dates and plans.', style: TextStyle(color: ink))),
  ]);

  Widget kitchenView() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    recipesView(),
    const SizedBox(height: 12),
    const Text('WEEKLY DINNER PLAN', style: TextStyle(color: paper, fontWeight: FontWeight.bold)),
    weeklyPlannerView(),
    const SizedBox(height: 12),
    const Text('SHOPPING LIST', style: TextStyle(color: paper, fontWeight: FontWeight.bold)),
    FutureBuilder<List<Map<String, dynamic>>>(future: loadCachedChildTable('shopping_items', 'family_id', familyId ?? '', 'created_at'), builder: (context, snap) {
      if (snap.hasError) return ParchmentPanel(child: Text(snap.error.toString(), style: const TextStyle(color: ink)));
      final items = snap.data ?? [];
      return Column(children: [
        for (final item in items) ParchmentPanel(child: Row(children: [
          Checkbox(value: item['checked'] == true, activeColor: forest, onChanged: (v) async { try { await mutateOfflineAware('shopping_items', 'update', data: {'checked': v}, base: item); if (mounted) setState(() {}); } catch (e) { message('Could not update item: $e'); } }),
          Expanded(child: Text(item['name'].toString() + ' ' + (item['quantity'] ?? '').toString(), style: TextStyle(color: ink, decoration: item['checked'] == true ? TextDecoration.lineThrough : null))),
          IconButton(onPressed: () => remove('shopping_items', item, item['name'].toString()), icon: const Icon(Icons.delete_outline, color: timber)),
        ])),
        if (items.isEmpty) const ParchmentPanel(child: Text('Shopping list is empty.', style: TextStyle(color: ink))),
        TextButton.icon(onPressed: addShopping, icon: const Icon(Icons.add, color: forest), label: const Text('ADD ITEM', style: TextStyle(color: forest))),
      ]);
    }),
  ]);

  Future<List<Map<String, dynamic>>> loadChildEvents(String childName) async {
    final user = client.auth.currentUser!;
    final family = familyId!;
    final store = OfflineStore.instance;
    final cached = await store.readRows(user.id, family, 'family_events') ?? [];
    List<Map<String, dynamic>> all;
    try {
      final result = await client.from('family_events')
          .select().eq('family_id', family).order('starts_at');
      all = await store.overlayPending(
        user.id, family, 'family_events', List<Map<String, dynamic>>.from(result));
      await store.saveRows(user.id, family, 'family_events', all);
    } catch (e) {
      if (!store.isNetworkFailure(e)) rethrow;
      all = await store.overlayPending(user.id, family, 'family_events', cached);
    }
    return all.where((event) {
      final person = (event['person']?.toString() ?? '').toLowerCase();
      return person == 'everyone' || person.contains(childName.toLowerCase());
    }).toList();
  }

  Future<void> saveChildEntry(Map<String, dynamic> child, [Map<String, dynamic>? row]) async {
    const fields = ['Type (memory, milestone, shopping, note)', 'Title', 'Date', 'Details'];
    final initial = {
      'Type (memory, milestone, shopping, note)': row?['entry_type']?.toString() ?? 'memory',
      'Title': row?['title']?.toString() ?? '',
      'Date': row?['entry_date']?.toString() ?? '',
      'Details': row?['details']?.toString() ?? '',
    };
    final v = await form(row == null ? 'Add profile entry' : 'Edit profile entry', fields, initial);
    if (v == null) return;
    try {
      final type = v[fields.first]!.toLowerCase().trim();
      const allowed = ['memory', 'milestone', 'shopping', 'note'];
      final entryType = allowed.contains(type) ? type : 'note';
      final date = v['Date']!;
      final data = {
        'family_id': familyId,
        'child_profile_id': child['id'],
        'entry_type': entryType,
        'title': v['Title'],
        'entry_date': date.isEmpty ? null : date,
        'details': v['Details'],
      };
      if (row == null) {
        await mutateOfflineAware('child_profile_entries', 'insert', data: data);
      } else {
        await mutateOfflineAware('child_profile_entries', 'update', data: data, base: row);
      }
      await load();
    } catch (e) { message('Could not save profile entry: $e'); }
  }

  Widget heirloomsView() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    for (final r in rows) Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      card(
        r['name'].toString(),
        [
          r['date_of_birth'] == null ? 'Date of birth not added' : 'Born ' + r['date_of_birth'].toString(),
          if ((r['clothing_size']?.toString() ?? '').isNotEmpty) 'Clothing: ' + r['clothing_size'].toString(),
          if ((r['shoe_size']?.toString() ?? '').isNotEmpty) 'Shoes: ' + r['shoe_size'].toString(),
        ].join(' • '),
        r['notes']?.toString() ?? '',
        () => saveChild(r),
        () => remove('child_profiles', r, r['name'].toString()),
      ),
      const Padding(
        padding: EdgeInsets.only(top: 8, bottom: 4),
        child: Text('APPOINTMENTS & EVENTS', style: TextStyle(color: timber, fontWeight: FontWeight.bold)),
      ),
      FutureBuilder<List<Map<String, dynamic>>>(
        future: loadChildEvents(r['name'].toString()),
        builder: (context, snap) {
          final events = snap.data ?? [];
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final event in events) card(
              event['title'].toString(),
              [
                event['starts_at']?.toString().substring(0, 10) ?? '',
                event['category']?.toString() ?? '',
              ].where((part) => part.isNotEmpty).join(' • '),
              [event['location'], event['notes']].where((part) => part != null && part.toString().isNotEmpty).join('\n'),
              () => saveEvent(event),
              () => remove('family_events', event, event['title'].toString()),
            ),
            if (snap.hasError) Text('Could not load appointments: ${snap.error}', style: const TextStyle(color: ink)),
            if (events.isEmpty && !snap.hasError)
              const Text('No appointments or events recorded for this profile.', style: TextStyle(color: ink)),
          ]);
        },
      ),
      const Padding(
        padding: EdgeInsets.only(top: 8, bottom: 4),
        child: Text('MEMORIES, MILESTONES & PERSONAL LIST', style: TextStyle(color: timber, fontWeight: FontWeight.bold)),
      ),
      FutureBuilder<List<Map<String, dynamic>>>(
        future: loadCachedChildTable('child_profile_entries', 'child_profile_id', r['id'].toString(), 'created_at'),
        builder: (context, snap) {
          final entries = snap.data ?? [];
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final entry in entries) card(
              entry['title'].toString(),
              [
                entry['entry_type'].toString().toUpperCase(),
                if (entry['entry_date'] != null) entry['entry_date'].toString(),
              ].join(' • '),
              entry['details']?.toString() ?? '',
              () => saveChildEntry(r, entry),
              () => remove('child_profile_entries', entry, entry['title'].toString()),
            ),
            if (snap.hasError) Text('Could not load profile entries: ${snap.error}', style: const TextStyle(color: ink)),
            if (entries.isEmpty && !snap.hasError)
              const Text('No memories, milestones or personal lists yet.', style: TextStyle(color: ink)),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              onPressed: () => saveChildEntry(r),
              icon: const Icon(Icons.add, color: forest),
              label: const Text('ADD MEMORY, MILESTONE, SHOPPING ITEM OR NOTE', style: TextStyle(color: forest)),
            )),
          ]);
        },
      ),
    ]),
    if (rows.isEmpty) const ParchmentPanel(child: Text('Add a profile to begin.', style: TextStyle(color: ink))),
  ]);

  Widget adventuresView() {
    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    DateTime? startOf(Map<String, dynamic> r) => DateTime.tryParse(r['starts_on']?.toString() ?? '');
    DateTime? endOf(Map<String, dynamic> r) => DateTime.tryParse(r['ends_on']?.toString() ?? '') ?? startOf(r);
    final upcoming = rows.where((r) => endOf(r) == null || !endOf(r)!.isBefore(day)).toList()
      ..sort((a, b) {
        final ad = startOf(a) ?? endOf(a), bd = startOf(b) ?? endOf(b);
        if (ad == null && bd == null) return (a['created_at'] ?? '').toString().compareTo((b['created_at'] ?? '').toString());
        if (ad == null) return 1;
        if (bd == null) return -1;
        return ad.compareTo(bd);
      });
    final past = rows.where((r) => endOf(r) != null && endOf(r)!.isBefore(day)).toList()
      ..sort((a, b) => endOf(b)!.compareTo(endOf(a)!));

    Widget adventureCard(Map<String, dynamic> r) {
      final id = r['id'].toString();
      final booking = r['booking_url']?.toString() ?? '';
      final details = <String>[
        if ((r['location']?.toString() ?? '').isNotEmpty) r['location'].toString(),
        if (r['estimated_cost'] != null) 'Estimated cost: £${r['estimated_cost']}',
        if ((r['notes']?.toString() ?? '').isNotEmpty) r['notes'].toString(),
      ].join('\n');
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          card(r['title'].toString(),
            '${(r['adventure_type'] ?? 'idea').toString().replaceAll('_', ' ').toUpperCase()} • ${r['starts_on']?.toString() ?? 'Date to decide'}${r['ends_on'] == null ? '' : ' – ${r['ends_on']}'}',
            details, () => saveAdventure(r), () => remove('adventures', r, r['title'].toString())),
          if (booking.isNotEmpty)
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              onPressed: () => openBookingLink(booking),
              icon: const Icon(Icons.open_in_new, color: forest),
              label: const Text('OPEN BOOKING LINK', style: TextStyle(color: forest)),
            )),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: adventureChecklist(id),
            builder: (context, snap) {
              final items = snap.data ?? [];
              final preparation = items.where((t) => (t['item_type'] ?? 'preparation') != 'packing').toList();
              final packing = items.where((t) => t['item_type'] == 'packing').toList();
              Widget list(String heading, List<Map<String, dynamic>> values, String type) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(padding: const EdgeInsets.only(left: 8, top: 5),
                    child: Text(heading.toUpperCase(), style: const TextStyle(color: timber, fontWeight: FontWeight.bold))),
                  for (final t in values) Row(children: [
                    Checkbox(value: t['checked'] == true, activeColor: forest, onChanged: (v) async {
                      try {
                        await mutateOfflineAware('adventure_checklist_items', 'update', data: {'checked': v}, base: t);
                        refreshAdventureChecklist(id);
                      } catch (e) { message('Could not update item: $e'); }
                    }),
                    Expanded(child: Text(t['title'].toString(), style: TextStyle(color: ink,
                      decoration: t['checked'] == true ? TextDecoration.lineThrough : null))),
                    IconButton(onPressed: () => removeAdventureChecklistItem(id, t),
                      icon: const Icon(Icons.delete_outline, color: timber)),
                  ]),
                  Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                    onPressed: () => addChecklist(id, itemType: type),
                    icon: const Icon(Icons.add, color: forest),
                    label: Text(type == 'packing' ? 'ADD PACKING ITEM' : 'ADD PREPARATION TASK',
                      style: const TextStyle(color: forest)),
                  )),
                ]);
              if (snap.hasError) return Text('Could not load lists: ${snap.error}', style: const TextStyle(color: ink));
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                list('Preparation', preparation, 'preparation'),
                list('Packing list', packing, 'packing'),
              ]);
            },
          ),
        ]),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('UPCOMING & UNDATED', style: TextStyle(color: paper, fontWeight: FontWeight.bold)),
      for (final r in upcoming) adventureCard(r),
      if (upcoming.isEmpty) const ParchmentPanel(child: Text('No upcoming adventures planned yet.', style: TextStyle(color: ink))),
      if (past.isNotEmpty) ...[
        const SizedBox(height: 8),
        const Text('PAST ADVENTURES', style: TextStyle(color: paper, fontWeight: FontWeight.bold)),
        for (final r in past) adventureCard(r),
      ],
    ]);
  }

  Widget comingSoon() => ParchmentPanel(child: Column(children: [
    Icon(widget.section.icon, color: timber, size: 44),
    const SizedBox(height: 10),
    Text(name.toUpperCase(), style: const TextStyle(color: ink, fontSize: 22, fontWeight: FontWeight.bold)),
    const SizedBox(height: 8),
    Text(widget.section.description, textAlign: TextAlign.center, style: const TextStyle(color: ink)),
    const SizedBox(height: 12),
    const Text('This section is in the next build stage.', style: TextStyle(color: timber, fontStyle: FontStyle.italic)),
  ]));

  @override
  Widget build(BuildContext context) {
    if (name == 'The Chronicle') return ChroniclePage(section: widget.section);
    if (name == 'The Quest Board' || name == 'Bank & Market') return QuestBankPage(section: widget.section);
    return Scaffold(
    appBar: AppBar(backgroundColor: timber, foregroundColor: paper, title: Text(name), actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh), tooltip: 'Refresh')]),
    floatingActionButton: supported ? FloatingActionButton(backgroundColor: forest, foregroundColor: paper, onPressed: loading ? null : () {
      if (chronicle) saveEvent();
      if (kitchen) saveMeal();
      if (heirlooms) saveChild();
      if (adventures) saveAdventure();
    }, child: const Icon(Icons.add)) : null,
    body: GuildBackdrop(child: loading ? const Center(child: CircularProgressIndicator(color: brass)) : error != null
      ? Center(child: Padding(padding: const EdgeInsets.all(16), child: ParchmentPanel(child: Text(error!, style: const TextStyle(color: ink)))))
      : RefreshIndicator(color: forest, onRefresh: load, child: ListView(padding: const EdgeInsets.all(12), children: [
          TimberPlaque(child: Row(children: [Icon(widget.section.icon, color: brass, size: 28), const SizedBox(width: 10), Expanded(child: Text(widget.section.description, style: const TextStyle(color: paper)))])),
          OfflineSyncBanner(userId: client.auth.currentUser!.id, familyId: familyId!, onResolved: load),
          const SizedBox(height: 12),
          if (chronicle) chronicleView() else if (kitchen) kitchenView() else if (heirlooms) heirloomsView() else if (adventures) adventuresView() else comingSoon(),
          const SizedBox(height: 80),
        ]))),
    );
  }
}