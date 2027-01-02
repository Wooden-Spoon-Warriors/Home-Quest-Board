# Supabase setup

These instructions cover the current Family Guild app and its shared Supabase backend.

## Create or prepare the project

1. Create a Supabase project at [Supabase](https://supabase.com/) and keep its database password secure.
2. In **Project Settings → API**, copy the Project URL and publishable/anon key.
3. For a new project, apply **every** SQL file in `migrations/` in filename order. The initial foundation migration alone does not create the complete current schema.
4. For the existing Family Guild project, do not rerun migrations that are already recorded as applied. Check the migration history before applying anything manually.

The migrations create the family membership model, child profiles and entries, Chronicle events, quests, XP, personal and Guild gold accounts, the ledger, market rewards and purchases, Kitchen recipes and meal plans, shopping items, Adventures and checklists, Google Calendar sync state, and the related row-level security policies and database functions.

## Connect the Android app

In the GitHub repository, open **Settings → Secrets and variables → Actions** and add:

- `SUPABASE_URL` — the Supabase Project URL.
- `SUPABASE_ANON_KEY` — the publishable/anon key.

Never add the service-role key to GitHub build secrets for the Flutter app, source code or APK. The service-role key is used only by trusted server-side Edge Functions and secure Supabase infrastructure.

To build the Android app, open **Actions → Build Android APK → Run workflow** and run it from `main`. Pull requests run validation but do not create APKs. The workflow embeds the two client-side Supabase values at build time.

For a local development run:

```sh
flutter pub get
flutter run --dart-define=SUPABASE_URL=YOUR_PROJECT_URL --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLISHABLE_KEY
```

## Create the family and invite the other parent

1. The first parent creates an account in the app and chooses **Create family**.
2. The second parent creates their own account and chooses **I already have an invite code**.
3. The first parent can copy the invite code from the Guild Hall and share it privately with the second parent.

Treat the invite code like a family join link. Only share it with the intended family member.

## Authentication and data access

- Family records are scoped by family membership and protected by row-level security.
- Parent-only operations, including managing quests and market rewards, are enforced by database policies/functions as well as the app interface.
- Privileged reward operations use database functions so balance changes and ledger entries are handled transactionally.
- Initial sign-in and family setup require an internet connection. The app's offline cache does not bypass Supabase authentication.
- Do not disable row-level security or expose service-role credentials to make a client-side operation work.

## Google Calendar

Google Calendar requires additional Google Cloud OAuth configuration and Supabase Edge Function secrets. Follow [Google Calendar synchronisation setup](GOOGLE_CALENDAR_SETUP.md). App-closed scheduled sync is optional and requires the separate Cron, pg_net and Vault setup described there; it is not enabled by the Flutter build alone.
