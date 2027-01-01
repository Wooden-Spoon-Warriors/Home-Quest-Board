# The Family Guild

A shared family organiser with a rustic medieval guild-hall aesthetic.

## App sections
- Guild Hall
- The Chronicle
- The Kitchen
- The Heirlooms
- The Quest Board
- Bank & Market
- The Adventures

## Current stage
The initial Flutter app shell includes the timber-and-parchment theme, Guild Hall dashboard and navigation placeholders for all six feature areas.

## Planned infrastructure
- Supabase authentication and shared family database
- Google Calendar two-way sync, with personal calendars used for busy-only availability
- App notifications and Google Calendar reminders
- Offline-first changes with later synchronisation
- Android APK builds through GitHub Actions

No backend, account system, calendar connection or persistent data is connected yet.

## Build locally
Install Flutter stable, then run:
```sh
flutter pub get
flutter run
```

Build an Android APK:
```sh
flutter build apk --release
```

The APK is generated at `build/app/outputs/flutter-apk/app-release.apk`.
