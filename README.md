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

## Development status
The Flutter app shell and timber-and-parchment visual design are in place. The app now has Supabase email sign-in/sign-up and first-time family creation/joining screens. The shared-backend database migration is in `supabase/migrations/`.

The migration defines family membership, child profiles, shared events, quests, XP, separate personal and guild gold accounts, the gold ledger, market rewards and purchases, meal plans, shopping items, adventures and checklists. It also applies row-level security and adds transactional database functions for family setup, quest completion and reward redemption.

**The feature sections are still placeholders.** Supabase sign-in and family onboarding are implemented in the app, but the app has not yet been tested against a live Supabase project. Google Calendar sync, notifications and the working feature screens remain future work.

## Set up the shared database
Follow [Supabase setup instructions](supabase/SETUP.md). Do not put a service-role key in the app or repository.

## Planned infrastructure
- Supabase authentication and shared family database
- Google Calendar two-way sync, with personal calendars used for busy-only availability
- App notifications and Google Calendar reminders
- Offline-first changes with later synchronisation
- Android APK builds through GitHub Actions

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
