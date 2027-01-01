# Supabase setup

This migration creates the first shared-data foundation for The Family Guild.

## Create the project

1. Create a project at [Supabase](https://supabase.com/).
2. Choose a strong database password and keep it somewhere safe.
3. In the project dashboard, open **SQL Editor**.
4. Open `migrations/202701010001_family_guild_foundation.sql` from this repository, copy its full contents and run it in the SQL Editor.
5. In **Project Settings → API**, copy the Project URL and the publishable/anon key. These are client-side values; never put a service-role key in the app or repository.

## What this migration creates

- Parent accounts can create a family or join one using an invite code.
- Family-scoped records for child profiles, calendar events, quests, meals, shopping, adventures and checklists.
- Separate personal and shared Guild gold accounts.
- A transaction ledger for quest rewards and market purchases.
- XP totals on each family member.
- Row-level security so family data is only available to members.
- Realtime publication for the main shared lists.
- Database functions for family creation/joining, quest completion and atomic market redemption.

## Important

The migration creates the database, not the finished app integration. The current APK does not yet connect to Supabase, create accounts, or sync records. Those app features are the next development stage.

Do not share the database service-role key. The app will use the project URL and publishable/anon key with authenticated user sessions and database row-level security.


## Connect the Android app

In the GitHub repository:

1. Open **Settings → Secrets and variables → Actions**.
2. Add a repository secret named `SUPABASE_URL` containing the Project URL.
3. Add a repository secret named `SUPABASE_ANON_KEY` containing the publishable/anon key.
4. Run the **Build Android APK** workflow, or wait for the PR build. The workflow passes these values into the app at build time.

For a local build, run:

```sh
flutter run --dart-define=SUPABASE_URL=YOUR_PROJECT_URL --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLISHABLE_KEY
```

The first parent creates an account and creates the family. The second parent creates their own account and joins using the family invite code. To retrieve the code in Supabase SQL Editor, run:

```sql
select name, invite_code from public.families;
```

Treat the invite code like a family join link and only share it with the other parent.
