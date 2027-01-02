import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'feature_pages.dart';
import 'offline_store.dart';
import 'google_calendar_settings_page.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'update_service.dart';
import 'guild_hall_dashboard.dart';

const wood = Color(0xFF382318), timber = Color(0xFF654329), parchment = Color(0xFFE8D4AA);
const paper = Color(0xFFF2E4C3), ink = Color(0xFF392719), brass = Color(0xFFB18A4E);
const forest = Color(0xFF34452F);
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
const googleWebClientId = '9008978608-ioggp9uthsh8ik93f8i9cjm7el5p8ruc.apps.googleusercontent.com';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty) {
    await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
  }
  await GoogleSignIn.instance.initialize(serverClientId: googleWebClientId);
  runApp(const FamilyGuildApp());
}

class GuildSection {
  final String title, subtitle, description;
  final IconData icon;
  const GuildSection(this.title, this.subtitle, this.icon, this.description);
}
const sections = [
  GuildSection('The Chronicle', 'Calendar & events', Icons.calendar_month, 'Shared family calendar, appointments, school events and reminders.'),
  GuildSection('The Kitchen', 'Meals & shopping', Icons.soup_kitchen, 'Weekly meal planning, recipes, ingredients and a shared shopping list.'),
  GuildSection('The Heirlooms', 'Imogen & Thomas', Icons.family_restroom, 'Child profiles, appointments, sizes, notes and milestones.'),
  GuildSection('The Quest Board', 'Tasks & quests', Icons.assignment, 'Assign household quests, set deadlines and earn gold and XP.'),
  GuildSection('Bank & Market', 'Gold & rewards', Icons.account_balance, 'Personal and guild gold, reward listings, purchases and transaction ledgers.'),
  GuildSection('The Adventures', 'Trips & celebrations', Icons.explore, 'Holidays, days out, birthdays, bookings and preparation checklists.'),
];

class FamilyGuildApp extends StatelessWidget {
  const FamilyGuildApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'The Family Guild', debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true, scaffoldBackgroundColor: wood,
      colorScheme: ColorScheme.fromSeed(seedColor: forest), fontFamily: 'Georgia',
      inputDecorationTheme: const InputDecorationTheme(
        filled: true, fillColor: paper,
        border: OutlineInputBorder(borderRadius: BorderRadius.zero),
        enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: brass), borderRadius: BorderRadius.zero),
        focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: forest, width: 2), borderRadius: BorderRadius.zero),
        labelStyle: TextStyle(color: ink),
      ),
    ),
    home: AppUpdateChecker(child: supabaseUrl.isEmpty || supabaseAnonKey.isEmpty ? const ConfigurationPage() : const AuthGate()),
  );
}

class AuthGate extends StatelessWidget {
  const AuthGate({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<AuthState>(
    stream: Supabase.instance.client.auth.onAuthStateChange,
    builder: (context, snapshot) => Supabase.instance.client.auth.currentSession == null
      ? const SignInPage() : const FamilyGate(),
  );
}

class FamilyGate extends StatefulWidget {
  const FamilyGate({super.key});
  @override
  State<FamilyGate> createState() => _FamilyGateState();
}
class _FamilyGateState extends State<FamilyGate> {
  late Future<List<Map<String, dynamic>>> _membership;
  @override
  void initState() { super.initState(); _load(); }
  void _load() {
    _membership = _loadMembership();
  }

  Future<List<Map<String, dynamic>>> _loadMembership() async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) return [];
    try {
      final rows = await client.from('family_members')
          .select('family_id, display_name, role')
          .eq('user_id', user.id).limit(1);
      if (rows.isNotEmpty) {
        final familyId = rows.first['family_id'].toString();
        await OfflineStore.instance.saveFamilyId(user.id, familyId);
        await OfflineStore.instance.saveRows(user.id, familyId, 'family_members',
            List<Map<String, dynamic>>.from(rows));
        OfflineStore.instance.startAutomaticSync(user.id, familyId);
      }
      return List<Map<String, dynamic>>.from(rows);
    } catch (e) {
      if (!OfflineStore.instance.isNetworkFailure(e)) rethrow;
      final id = await OfflineStore.instance.readFamilyId(user.id);
      if (id == null) rethrow;
      final cached = await OfflineStore.instance.readRows(user.id, id, 'family_members');
      if (cached != null && cached.isNotEmpty) {
        OfflineStore.instance.startAutomaticSync(user.id, id);
        return cached;
      }
      return [{'family_id': id, 'display_name': 'Family member', 'role': 'offline'}];
    }
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _membership,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) return const LoadingPage();
      if (snapshot.hasError) return MessagePage(
        title: 'THE GUILD GATE IS CLOSED',
        message: 'Family database error: ' + snapshot.error.toString(),
        actionText: 'Sign out', onAction: () async { OfflineStore.instance.stopAutomaticSync(); await Supabase.instance.client.auth.signOut(); });
      if (snapshot.data == null || snapshot.data!.isEmpty) {
        return FamilySetupPage(onFamilyReady: () => setState(_load));
      }
      return const GuildHallPage();
    },
  );
}

class SignInPage extends StatefulWidget {
  const SignInPage({super.key});
  @override
  State<SignInPage> createState() => _SignInPageState();
}
class _SignInPageState extends State<SignInPage> {
  final _email = TextEditingController(), _password = TextEditingController();
  bool _creating = false, _busy = false, _showPassword = false;
  String? _error, _notice;
  Future<void> _submit() async {
    if (_email.text.trim().isEmpty || _password.text.length < 6) {
      setState(() => _error = 'Enter your email and a password of at least 6 characters.'); return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      if (_creating) {
        final result = await Supabase.instance.client.auth.signUp(email: _email.text.trim(), password: _password.text);
        if (result.session == null && mounted) setState(() => _notice = 'Account created. Check your email to confirm it, then sign in.');
      } else {
        await Supabase.instance.client.auth.signInWithPassword(email: _email.text.trim(), password: _password.text);
      }
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Connection failed (${e.runtimeType}): $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  void dispose() { _email.dispose(); _password.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(body: GuildBackdrop(child: Center(child: SingleChildScrollView(
    padding: const EdgeInsets.all(18),
    child: ParchmentPanel(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.shield, size: 42, color: timber), const SizedBox(height: 8),
      const Text('THE FAMILY GUILD', style: TextStyle(color: ink, fontSize: 24, fontWeight: FontWeight.bold)),
      const Divider(color: brass, height: 24),
      Text(_creating ? 'CREATE YOUR ACCOUNT' : 'WELCOME BACK, ADVENTURER',
        style: const TextStyle(color: ink, fontWeight: FontWeight.bold)),
      const SizedBox(height: 14),
      TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email address')),
      const SizedBox(height: 10),
      TextField(
        controller: _password,
        obscureText: !_showPassword,
        decoration: InputDecoration(
          labelText: 'Password',
          suffixIcon: IconButton(
            tooltip: _showPassword ? 'Hide password' : 'Show password',
            icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility, color: timber),
            onPressed: () => setState(() => _showPassword = !_showPassword),
          ),
        ),
      ),
      if (!_creating)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _busy ? null : () => Navigator.push(context,
              MaterialPageRoute(builder: (_) => const ForgotPasswordPage())),
            child: const Text('Forgot password?', style: TextStyle(color: forest)),
          ),
        ),
      if (_error != null) ErrorNote(_error!),
      if (_notice != null) NoticeText(_notice!),
      const SizedBox(height: 14),
      SizedBox(width: double.infinity, child: ElevatedButton(
        style: guildButtonStyle, onPressed: _busy ? null : _submit,
        child: Text(_busy ? 'PLEASE WAIT…' : (_creating ? 'CREATE ACCOUNT' : 'SIGN IN')))),
      TextButton(
        onPressed: _busy ? null : () => setState(() { _creating = !_creating; _error = null; _notice = null; }),
        child: Text(_creating ? 'Already have an account? Sign in' : 'New to the guild? Create an account',
          style: const TextStyle(color: forest))),
    ])),
  ))));
}

class ForgotPasswordPage extends StatefulWidget {
  const ForgotPasswordPage({super.key});
  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _newPassword = TextEditingController();
  bool _codeSent = false, _busy = false, _showPassword = false;
  String? _error, _notice;

  Future<void> _sendCode() async {
    if (_email.text.trim().isEmpty) {
      setState(() => _error = 'Enter your account email address.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(_email.text.trim());
      if (mounted) setState(() {
        _codeSent = true;
        _notice = 'A password reset email has been sent. Check your inbox and spam folder.';
      });
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not send reset email: $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<void> _updatePassword() async {
    if (_code.text.trim().length < 6 || _newPassword.text.length < 6) {
      setState(() => _error = 'Enter the email recovery code and a new password of at least 6 characters.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      await Supabase.instance.client.auth.verifyOTP(
        type: OtpType.recovery,
        email: _email.text.trim(),
        token: _code.text.trim(),
      );
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: _newPassword.text),
      );
      if (mounted) {
        setState(() => _notice = 'Your password has been changed. You can now sign in with your new password.');
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) Navigator.pop(context);
        });
      }
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not update password: $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  void dispose() {
    _email.dispose(); _code.dispose(); _newPassword.dispose(); super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(backgroundColor: timber, foregroundColor: paper,
      title: const Text('RECOVER YOUR ACCOUNT')),
    body: GuildBackdrop(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: ParchmentPanel(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.key, size: 42, color: timber),
        const SizedBox(height: 10),
        const Text('FORGOTTEN YOUR PASSWORD?',
          textAlign: TextAlign.center,
          style: TextStyle(color: ink, fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        const Text('Enter your account email and we will send you a recovery email.',
          textAlign: TextAlign.center, style: TextStyle(color: ink)),
        const SizedBox(height: 14),
        TextField(controller: _email, enabled: !_codeSent,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'Email address')),
        if (_codeSent) ...[
          const SizedBox(height: 10),
          TextField(controller: _code, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Email recovery code')),
          const SizedBox(height: 10),
          TextField(controller: _newPassword, obscureText: !_showPassword,
            decoration: InputDecoration(
              labelText: 'New password',
              suffixIcon: IconButton(
                tooltip: _showPassword ? 'Hide password' : 'Show password',
                icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility, color: timber),
                onPressed: () => setState(() => _showPassword = !_showPassword),
              ),
            )),
        ],
        if (_error != null) ErrorNote(_error!),
        if (_notice != null) NoticeText(_notice!),
        const SizedBox(height: 14),
        SizedBox(width: double.infinity, child: ElevatedButton(
          style: guildButtonStyle,
          onPressed: _busy ? null : (_codeSent ? _updatePassword : _sendCode),
          child: Text(_busy ? 'PLEASE WAIT…' : (_codeSent ? 'CHANGE PASSWORD' : 'SEND RESET EMAIL')),
        )),
        if (_codeSent)
          TextButton(onPressed: _busy ? null : () => setState(() {
            _codeSent = false; _code.clear(); _newPassword.clear(); _error = null; _notice = null;
          }), child: const Text('Use a different email address', style: TextStyle(color: forest))),
      ])),
    ))),
  );
}

class FamilySetupPage extends StatefulWidget {
  final VoidCallback onFamilyReady;
  const FamilySetupPage({super.key, required this.onFamilyReady});
  @override
  State<FamilySetupPage> createState() => _FamilySetupPageState();
}
class _FamilySetupPageState extends State<FamilySetupPage> {
  final _name = TextEditingController(), _family = TextEditingController(text: 'The Family Guild'), _invite = TextEditingController();
  bool _joining = false, _busy = false;
  String? _error;
  Future<void> _submit() async {
    if (_name.text.trim().isEmpty || (_joining && _invite.text.trim().isEmpty)) {
      setState(() => _error = 'Fill in your name and the required family details.'); return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      if (_joining) {
        await Supabase.instance.client.rpc('join_family', params: {
          'invite_code_input': _invite.text.trim(), 'member_name': _name.text.trim()});
      } else {
        await Supabase.instance.client.rpc('create_family', params: {
          'family_name': _family.text.trim(), 'member_name': _name.text.trim()});
      }
      widget.onFamilyReady();
    } catch (e) {
      if (mounted) setState(() => _error = 'Setup failed (${e.runtimeType}): $e');
    } finally { if (mounted) setState(() => _busy = false); }
  }
  @override
  void dispose() { _name.dispose(); _family.dispose(); _invite.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(body: GuildBackdrop(child: Center(child: SingleChildScrollView(
    padding: const EdgeInsets.all(18),
    child: ParchmentPanel(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.castle, size: 42, color: timber), const SizedBox(height: 8),
      const Text('ESTABLISH YOUR GUILD', style: TextStyle(color: ink, fontSize: 21, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text('Create the family space on one account. The other parent can join using its invite code.',
        textAlign: TextAlign.center, style: TextStyle(color: ink)),
      const SizedBox(height: 16),
      TextField(controller: _name, decoration: const InputDecoration(labelText: 'Your name (Mum or Dad)')),
      const SizedBox(height: 10),
      if (!_joining)
        TextField(controller: _family, decoration: const InputDecoration(labelText: 'Family name'))
      else
        TextField(controller: _invite, textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Family invite code')),
      if (_error != null) ErrorNote(_error!),
      const SizedBox(height: 14),
      SizedBox(width: double.infinity, child: ElevatedButton(style: guildButtonStyle,
        onPressed: _busy ? null : _submit,
        child: Text(_busy ? 'PLEASE WAIT…' : (_joining ? 'JOIN FAMILY' : 'CREATE FAMILY')))),
      TextButton(onPressed: _busy ? null : () => setState(() { _joining = !_joining; _error = null; }),
        child: Text(_joining ? 'Create a new family instead' : 'I already have an invite code',
          style: const TextStyle(color: forest))),
      Align(alignment: Alignment.centerRight, child: TextButton(
        onPressed: () async { OfflineStore.instance.stopAutomaticSync(); await Supabase.instance.client.auth.signOut(); },
        child: const Text('Sign out', style: TextStyle(color: timber)))),
    ])),
  ))));
}

class GuildHallPage extends StatefulWidget {
  const GuildHallPage({super.key});
  @override
  State<GuildHallPage> createState() => _GuildHallPageState();
}

class _GuildHallPageState extends State<GuildHallPage> {
  late Future<Map<String, dynamic>> _guildDetails;
  final _dashboardKey = GlobalKey<GuildHallDashboardState>();

  @override
  void initState() {
    super.initState();
    _guildDetails = _loadGuildDetails();
  }

  Future<Map<String, dynamic>> _loadGuildDetails() async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser!.id;
    final store = OfflineStore.instance;
    String? familyId;
    try {
      final membership = await client.from('family_members')
          .select('family_id').eq('user_id', userId).single();
      familyId = membership['family_id'].toString();
      await store.saveFamilyId(userId, familyId);
    } catch (e) {
      if (!store.isNetworkFailure(e)) rethrow;
      familyId = await store.readFamilyId(userId);
      if (familyId == null) rethrow;
    }
    store.startAutomaticSync(userId, familyId);
    try {
      final family = await client.from('families')
          .select('name, invite_code').eq('id', familyId).single();
      await store.saveRows(userId, familyId, 'families', [Map<String, dynamic>.from(family)]);
      return Map<String, dynamic>.from(family);
    } catch (e) {
      if (!store.isNetworkFailure(e)) rethrow;
      final cached = await store.readRows(userId, familyId, 'families');
      if (cached == null || cached.isEmpty) rethrow;
      return cached.first;
    }
  }

  Future<void> _openSection(GuildSection section) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SectionPage(section: section),
    ));
    if (mounted) _dashboardKey.currentState?.refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(body: GuildBackdrop(child: ListView(
    padding: const EdgeInsets.all(12),
    children: [
      TimberPlaque(child: Column(children: const [
        Icon(Icons.shield, color: brass, size: 38), SizedBox(height: 5),
        Text('THE FAMILY GUILD', textAlign: TextAlign.center,
          style: TextStyle(color: paper, fontSize: 25, fontWeight: FontWeight.bold, letterSpacing: 1)),
        Text('TOGETHER, THROUGH EVERY ADVENTURE', style: TextStyle(color: parchment, fontSize: 10, letterSpacing: 1.1)),
      ])),
      const SizedBox(height: 12),
      FutureBuilder<Map<String, dynamic>>(
        future: _guildDetails,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return ParchmentPanel(child: Text(
              'Guild details could not be loaded: ${snapshot.error}',
              style: const TextStyle(color: ink)));
          }
          if (!snapshot.hasData) {
            return const ParchmentPanel(child: Center(
              child: CircularProgressIndicator(color: forest)));
          }
          final guild = snapshot.data!;
          final code = guild['invite_code']?.toString() ?? '';
          return ParchmentPanel(child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(guild['name']?.toString() ?? 'YOUR GUILD',
                textAlign: TextAlign.center,
                style: const TextStyle(color: ink, fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text('YOUR FAMILY INVITE CODE',
                textAlign: TextAlign.center,
                style: TextStyle(color: timber, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              SelectableText(code,
                textAlign: TextAlign.center,
                style: const TextStyle(color: ink, fontSize: 25, fontWeight: FontWeight.bold, letterSpacing: 3)),
              const SizedBox(height: 8),
              ElevatedButton.icon(
                style: guildButtonStyle,
                onPressed: code.isEmpty ? null : () {
                  Clipboard.setData(ClipboardData(text: code));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Invite code copied')));
                },
                icon: const Icon(Icons.copy),
                label: const Text('COPY INVITE CODE')),
              const Text('Give this code to your wife. She should create her own account, then choose “I already have an invite code” to join your family.',
                textAlign: TextAlign.center,
                style: TextStyle(color: ink, fontSize: 12, height: 1.4)),
            ],
          ));
        },
      ),
      const SizedBox(height: 12),
      const SizedBox(height: 12),
      ParchmentPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
        Center(child: Text('GUILD HALL', style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold, color: ink, letterSpacing: 1))),
        Center(child: Text('The family noticeboard', style: TextStyle(color: timber, fontStyle: FontStyle.italic))),
        Divider(color: brass, thickness: 1.3),
      ])),
      GuildHallDashboard(
        key: _dashboardKey,
        onOpenChronicle: () => _openSection(sections[0]),
        onOpenQuests: () => _openSection(sections[3]),
        onOpenKitchen: () => _openSection(sections[1]),
        onOpenAdventures: () => _openSection(sections[5]),
      ),
      const SizedBox(height: 12),
      TimberPlaque(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('CHOOSE YOUR DESTINATION', style: TextStyle(color: paper, fontWeight: FontWeight.bold, letterSpacing: 1)),
        const SizedBox(height: 8),
        ...sections.map((section) => Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: Material(
            color: const Color(0xFF654329),
            child: InkWell(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SectionPage(section: section),
                ),
              ),
              child: Ink(
                decoration: BoxDecoration(
                  border: Border.all(color: brass, width: 1.3),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
                child: Row(children: [
                  Icon(section.icon, color: parchment, size: 25),
                  const SizedBox(width: 12),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(section.title, style: const TextStyle(
                        color: paper, fontWeight: FontWeight.bold, fontSize: 16)),
                      Text(section.subtitle, style: const TextStyle(
                        color: parchment, fontSize: 11)),
                    ],
                  )),
                  const Icon(Icons.open_in_new, color: brass, size: 19),
                ]),
              ),
            ),
          ),
        )),
      ])),
      const SizedBox(height: 12),
      ParchmentPanel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('GOOGLE CALENDAR', style: TextStyle(color: ink, fontWeight: FontWeight.bold, fontSize: 17)),
        const SizedBox(height: 5),
        const Text('Connect Mum and Dad\'s Google Calendars to The Chronicle.', style: TextStyle(color: ink, fontSize: 12)),
        const SizedBox(height: 9),
        ElevatedButton.icon(
          style: guildButtonStyle,
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const GoogleCalendarSettingsPage())),
          icon: const Icon(Icons.calendar_month), label: const Text('MANAGE GOOGLE CALENDAR CONNECTIONS')),
      ])),
      const SizedBox(height: 8),
      Center(child: TextButton.icon(
        onPressed: () => AppUpdateService.check(context, manual: true),
        icon: const Icon(Icons.system_update, color: parchment),
        label: const Text('CHECK FOR APP UPDATES', style: TextStyle(color: parchment)))),
      const SizedBox(height: 12),
      Center(child: TextButton.icon(
        onPressed: () async { OfflineStore.instance.stopAutomaticSync(); await Supabase.instance.client.auth.signOut(); },
        icon: const Icon(Icons.logout, color: parchment),
        label: const Text('SIGN OUT', style: TextStyle(color: parchment)))),
      const Center(child: Text('A HOME FOR YOUR NEXT ADVENTURE', style: TextStyle(color: parchment, fontSize: 10, letterSpacing: 1.5))),
    ],
  )));
}

class ConfigurationPage extends StatelessWidget {
  const ConfigurationPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(body: GuildBackdrop(child: Center(child: Padding(
    padding: const EdgeInsets.all(18),
    child: ParchmentPanel(child: Column(mainAxisSize: MainAxisSize.min, children: const [
      Icon(Icons.settings, size: 42, color: timber), SizedBox(height: 10),
      Text('THE GUILD NEEDS ITS HOME', textAlign: TextAlign.center,
        style: TextStyle(color: ink, fontSize: 22, fontWeight: FontWeight.bold)),
      SizedBox(height: 10),
      Text('The app is ready for its shared database, but it has not been connected yet. Create a Supabase project, run the migration in supabase/migrations, then build with SUPABASE_URL and SUPABASE_ANON_KEY.',
        textAlign: TextAlign.center, style: TextStyle(color: ink, height: 1.45)),
    ])),
  ))));
}
class LoadingPage extends StatelessWidget {
  const LoadingPage({super.key});
  @override
  Widget build(BuildContext context) => const Scaffold(
    body: GuildBackdrop(child: Center(child: CircularProgressIndicator(color: brass))));
}
class MessagePage extends StatelessWidget {
  final String title, message, actionText;
  final VoidCallback onAction;
  const MessagePage({super.key, required this.title, required this.message, required this.actionText, required this.onAction});
  @override
  Widget build(BuildContext context) => Scaffold(body: GuildBackdrop(child: Center(child: Padding(
    padding: const EdgeInsets.all(18),
    child: ParchmentPanel(child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(title, textAlign: TextAlign.center, style: const TextStyle(color: ink, fontSize: 22, fontWeight: FontWeight.bold)),
      const SizedBox(height: 12), Text(message, textAlign: TextAlign.center, style: const TextStyle(color: ink)),
      const SizedBox(height: 12),
      ElevatedButton(style: guildButtonStyle, onPressed: onAction, child: Text(actionText)),
    ])),
  ))));
}
class GuildBackdrop extends StatelessWidget {
  final Widget child;
  const GuildBackdrop({super.key, required this.child});
  @override
  Widget build(BuildContext context) => SafeArea(child: Container(
    decoration: const BoxDecoration(gradient: LinearGradient(
      begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: [Color(0xFF513522), wood, Color(0xFF21140D)])),
    child: child));
}
const guildButtonStyle = ButtonStyle(
  backgroundColor: WidgetStatePropertyAll(forest), foregroundColor: WidgetStatePropertyAll(paper),
  shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.zero, side: BorderSide(color: brass))),
);
class ErrorNote extends StatelessWidget {
  final String message;
  const ErrorNote(this.message, {super.key});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 10),
    child: Text(message, style: const TextStyle(color: Color(0xFF8B1E16), fontSize: 12)));
}
class NoticeText extends StatelessWidget {
  final String message;
  const NoticeText(this.message, {super.key});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 10),
    child: Text(message, style: const TextStyle(color: forest, fontSize: 12)));
}
class TimberPlaque extends StatelessWidget {
  final Widget child;
  const TimberPlaque({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      gradient: const LinearGradient(colors: [Color(0xFF795234), timber, Color(0xFF402719)]),
      border: Border.all(color: brass, width: 2),
      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 7, offset: Offset(2, 4))]),
    padding: const EdgeInsets.all(14),
    child: Stack(children: [
      const Positioned(top: 0, left: 0, child: Nail()),
      const Positioned(top: 0, right: 0, child: Nail()),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3), child: child),
    ]));
}
class Nail extends StatelessWidget {
  const Nail({super.key});
  @override
  Widget build(BuildContext context) => Container(width: 8, height: 8,
    decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFFC0AA82),
      boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 2, offset: Offset(1, 1))]));
}
class ParchmentPanel extends StatelessWidget {
  final Widget child;
  const ParchmentPanel({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: parchment, border: Border.all(color: const Color(0xFF9B7544), width: 2),
      boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 6, offset: Offset(2, 4))]),
    padding: const EdgeInsets.all(16), child: child);
}
class Notice extends StatelessWidget {
  final IconData icon;
  final String title, detail;
  const Notice({super.key, required this.icon, required this.title, required this.detail});
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(bottom: 9),
    child: Container(
      decoration: BoxDecoration(color: paper, border: Border.all(color: brass)),
      padding: const EdgeInsets.all(11),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: timber, size: 25), const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(color: ink, fontWeight: FontWeight.bold, letterSpacing: .5)),
          const SizedBox(height: 3), Text(detail, style: const TextStyle(color: ink, fontSize: 12, height: 1.35)),
        ])),
      ])));
}
