import 'package:flutter/material.dart';

void main() => runApp(const FamilyGuildApp());

const wood = Color(0xFF382318);
const timber = Color(0xFF654329);
const parchment = Color(0xFFE8D4AA);
const paper = Color(0xFFF2E4C3);
const ink = Color(0xFF392719);
const brass = Color(0xFFB18A4E);
const forest = Color(0xFF34452F);

class GuildSection {
  final String title;
  final String subtitle;
  final IconData icon;
  final String description;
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
    title: 'The Family Guild',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: wood,
      colorScheme: ColorScheme.fromSeed(seedColor: forest),
      fontFamily: 'Georgia',
    ),
    home: const GuildHallPage(),
  );
}

class GuildHallPage extends StatelessWidget {
  const GuildHallPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF513522), wood, Color(0xFF21140D)],
          ),
        ),
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            TimberPlaque(
              child: Column(children: const [
                Icon(Icons.shield, color: brass, size: 38),
                SizedBox(height: 5),
                Text('THE FAMILY GUILD',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: paper, fontSize: 25, fontWeight: FontWeight.bold, letterSpacing: 1)),
                Text('TOGETHER, THROUGH EVERY ADVENTURE',
                  style: TextStyle(color: parchment, fontSize: 10, letterSpacing: 1.1)),
              ]),
            ),
            const SizedBox(height: 12),
            ParchmentPanel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Center(child: Text('GUILD HALL',
                  style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold, color: ink, letterSpacing: 1))),
                const Center(child: Text('The family noticeboard',
                  style: TextStyle(color: timber, fontStyle: FontStyle.italic))),
                const Divider(color: brass, thickness: 1.3),
                const Notice(icon: Icons.push_pin, title: "TODAY'S NOTICES", detail: 'Quests, events and reminders will appear here.'),
                const Notice(icon: Icons.calendar_month, title: 'THE CHRONICLE', detail: 'Family events and appointments at a glance.'),
                const Notice(icon: Icons.soup_kitchen, title: 'THE KITCHEN', detail: "Tonight's meal and the shopping list."),
                const Notice(icon: Icons.explore, title: 'UPCOMING ADVENTURES', detail: 'Holidays, days out and celebrations.'),
              ]),
            ),
            const SizedBox(height: 12),
            TimberPlaque(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('CHOOSE YOUR DESTINATION',
                  style: TextStyle(color: paper, fontWeight: FontWeight.bold, letterSpacing: 1)),
                const SizedBox(height: 8),
                ...sections.map((section) => Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: InkWell(
                    onTap: () => Navigator.push(context, MaterialPageRoute(
                      builder: (_) => SectionPage(section: section))),
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF654329),
                        border: Border.all(color: brass, width: 1.3),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                      child: Row(children: [
                        Icon(section.icon, color: parchment, size: 25),
                        const SizedBox(width: 12),
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(section.title, style: const TextStyle(color: paper, fontWeight: FontWeight.bold, fontSize: 16)),
                          Text(section.subtitle, style: const TextStyle(color: parchment, fontSize: 11)),
                        ])),
                        const Icon(Icons.chevron_right, color: brass),
                      ]),
                    ),
                  ),
                )),
              ]),
            ),
            const SizedBox(height: 12),
            const Center(child: Text('A HOME FOR YOUR NEXT ADVENTURE',
              style: TextStyle(color: parchment, fontSize: 10, letterSpacing: 1.5))),
          ],
        ),
      ),
    ),
  );
}

class SectionPage extends StatelessWidget {
  final GuildSection section;
  const SectionPage({super.key, required this.section});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: timber,
      foregroundColor: paper,
      title: Text(section.title, style: const TextStyle(fontWeight: FontWeight.bold)),
    ),
    body: Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(colors: [Color(0xFF513522), wood, Color(0xFF21140D)]),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ParchmentPanel(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(section.icon, size: 48, color: timber),
              const SizedBox(height: 12),
              Text(section.title.toUpperCase(), textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 24, color: ink, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(section.description, textAlign: TextAlign.center,
                style: const TextStyle(color: ink, height: 1.5)),
              const SizedBox(height: 16),
              const Text('This section is being built.',
                style: TextStyle(color: timber, fontStyle: FontStyle.italic)),
            ]),
          ),
        ),
      ),
    ),
  );
}

class TimberPlaque extends StatelessWidget {
  final Widget child;
  const TimberPlaque({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      gradient: const LinearGradient(colors: [Color(0xFF795234), timber, Color(0xFF402719)]),
      border: Border.all(color: brass, width: 2),
      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 7, offset: Offset(2, 4))],
    ),
    padding: const EdgeInsets.all(14),
    child: Stack(children: [
      const Positioned(top: 0, left: 0, child: Nail()),
      const Positioned(top: 0, right: 0, child: Nail()),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3), child: child),
    ]),
  );
}

class Nail extends StatelessWidget {
  const Nail({super.key});
  @override
  Widget build(BuildContext context) => Container(
    width: 8, height: 8,
    decoration: const BoxDecoration(
      shape: BoxShape.circle, color: Color(0xFFC0AA82),
      boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 2, offset: Offset(1, 1))],
    ),
  );
}

class ParchmentPanel extends StatelessWidget {
  final Widget child;
  const ParchmentPanel({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: parchment,
      border: Border.all(color: const Color(0xFF9B7544), width: 2),
      boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 6, offset: Offset(2, 4))],
    ),
    padding: const EdgeInsets.all(16),
    child: child,
  );
}

class Notice extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;
  const Notice({super.key, required this.icon, required this.title, required this.detail});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Container(
      decoration: BoxDecoration(color: paper, border: Border.all(color: brass)),
      padding: const EdgeInsets.all(11),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: timber, size: 25),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(color: ink, fontWeight: FontWeight.bold, letterSpacing: .5)),
          const SizedBox(height: 3),
          Text(detail, style: const TextStyle(color: ink, fontSize: 12, height: 1.35)),
        ])),
      ]),
    ),
  );
}
