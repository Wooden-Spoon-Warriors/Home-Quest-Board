import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class GuildNotifications {
  GuildNotifications._();
  static final GuildNotifications instance = GuildNotifications._();
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool? _permissionGranted;

  Future<void> initialise() async {
    if (_ready) return;
    tzdata.initializeTimeZones();
    final zone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(zone));
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await _plugin.initialize(settings);
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    _permissionGranted = await android?.areNotificationsEnabled();
    _ready = true;
  }

  Future<bool> get notificationsEnabled async {
    await initialise();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    _permissionGranted = await android?.areNotificationsEnabled();
    return _permissionGranted ?? true;
  }

  Future<bool> requestPermission() async {
    await initialise();
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    _permissionGranted = await android?.requestNotificationsPermission();
    return _permissionGranted ?? true;
  }

  int _id(String eventId) {
    var value = 0;
    for (final unit in eventId.codeUnits) {
      value = (value * 31 + unit) & 0x7fffffff;
    }
    return value == 0 ? 1 : value;
  }

  Future<void> scheduleEvent(Map<String, dynamic> event) async {
    await initialise();
    final eventId = event['id']?.toString();
    if (eventId != null) await _plugin.cancel(_id(eventId));
    final startRaw = event['starts_at']?.toString();
    final minutes = event['reminder_minutes'];
    if (eventId == null || startRaw == null || minutes == null) return;
    final start = DateTime.tryParse(startRaw)?.toLocal();
    if (start == null) return;
    final reminderAt = start.subtract(Duration(minutes: (minutes as num).toInt()));
    final now = DateTime.now();
    final id = _id(eventId);
    if (!reminderAt.isAfter(now)) {
      await _plugin.cancel(id);
      return;
    }
    final title = event['title']?.toString() ?? 'Family Guild event';
    final person = event['person']?.toString() ?? 'Everyone';
    final location = event['location']?.toString() ?? '';
    final body = [
      person,
      if (location.isNotEmpty) location,
      if (minutes == 0) 'Starting now' else 'Starts in $minutes minutes',
    ].join(' • ');
    await _plugin.zonedSchedule(
      id,
      title,
      body,
      tz.TZDateTime.from(reminderAt, tz.local),
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'family_guild_events',
          'Family Guild events',
          channelDescription: 'Reminders for family calendar events',
          importance: Importance.max,
          priority: Priority.high,
          playSound: true,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      payload: eventId,
    );
  }

  Future<void> cancelEvent(String eventId) async {
    await initialise();
    await _plugin.cancel(_id(eventId));
  }

  Future<void> syncEvents(List<Map<String, dynamic>> events) async {
    await initialise();
    final activeIds = events
        .map((event) => event['id']?.toString())
        .whereType<String>()
        .toSet();
    final pending = await _plugin.pendingNotificationRequests();
    for (final request in pending) {
      final eventId = request.payload;
      if (eventId != null && !activeIds.contains(eventId)) {
        await _plugin.cancel(request.id);
      }
    }
    for (final event in events) {
      await scheduleEvent(event);
    }
  }
}
