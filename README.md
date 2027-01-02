# The Family Guild

A shared family organiser built with Flutter, Supabase and a rustic medieval guild-hall aesthetic.

## App sections

- **Guild Hall** — shared dashboard for today's quests, events and meals, upcoming events and adventures, with manual refresh and realtime updates.
- **The Chronicle** — shared family calendar, appointments, reminders and Google Calendar two-way synchronisation through a dedicated **The Family Guild** calendar.
- **The Kitchen** — weekly meal planning, saved recipes and ingredients, automatically generated shopping items, and warnings when Chronicle events may affect dinner.
- **The Heirlooms** — child profiles, dates of birth, clothing and shoe sizes, linked Chronicle events, memories, milestones and personal notes/lists.
- **The Quest Board** — parent-managed quests, assignments, deadlines, gold and XP rewards, completion and cancellation. Parents can turn Chronicle events into reward quests for each other.
- **Bank & Market** — personal and shared Guild gold, reward listings, purchases, refunds and transaction history. This is an in-app reward economy, not household budgeting or finance tracking.
- **The Adventures** — trips and celebrations, dates, locations, estimated costs, booking links, preparation and packing checklists.

## Shared data and offline behaviour

- Supabase email/password authentication and family creation or invite-code joining.
- Family-scoped database access protected by row-level security.
- Encrypted on-device cache and an offline mutation queue for supported ordinary record changes.
- Queued changes replay automatically while the app is open and connected; the app also offers manual sync and conflict review.
- First sign-in and family setup require an internet connection.
- Transactional actions such as completing quests and redeeming/refunding rewards require an internet connection.
- Google Calendar sync runs approximately every five minutes while the authenticated app is running, with a manual **Sync Calendar Now** action. Android may suspend app timers, so this is not guaranteed background sync.
- Google Calendar sync while the app is completely closed requires separate Supabase Cron, pg_net and Vault configuration. It is not enabled just by building the app.
- Android event reminders use local notifications. Notification permission can be enabled from Google Calendar settings.
- Android checks for new releases automatically and has a manual **Check for app updates** action.

See [Google Calendar setup and limitations](supabase/GOOGLE_CALENDAR_SETUP.md) for OAuth, secrets, calendar sharing and optional app-closed sync.

## Supabase setup

See [Supabase setup instructions](supabase/SETUP.md). Apply all migrations in `supabase/migrations/` in filename order to a new project. Do not put a service-role key in the app or repository.

The Android build uses these GitHub Actions repository secrets:

- `SUPABASE_URL`
- `SUPABASE_ANON_KEY`

The publishable/anon key is intended for client use with authenticated sessions and RLS. Never expose the service-role key.

## Password recovery email template

The Android app uses an in-app recovery-code flow. In Supabase, open **Authentication → Email Templates → Reset Password** and include the one-time token:

```html
<h2>Reset your Family Guild password</h2>
<p>Enter this recovery code in the Family Guild app:</p>
<h1>{{ .Token }}</h1>
<p>If you did not request this, you can ignore this email.</p>
```

Keep the email subject as **Reset your password** or similar.

## Validation and Android builds

The GitHub Actions workflow validates the Google Calendar Edge Functions and runs Flutter analysis on pull requests. It does not build an APK for pull requests.

To build a release APK, run **Build Android APK** manually from the repository's Actions tab on the `main` branch. The workflow uses the configured signing and Supabase secrets, then publishes the APK as a GitHub release asset.

For a local development run:

```sh
flutter pub get
flutter run --dart-define=SUPABASE_URL=YOUR_PROJECT_URL --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLISHABLE_KEY
```

A local release APK can be built with:

```sh
flutter build apk --release --dart-define=SUPABASE_URL=YOUR_PROJECT_URL --dart-define=SUPABASE_ANON_KEY=YOUR_PUBLISHABLE_KEY
```

Automated checks currently cover Flutter static analysis and the Google Calendar Edge Function checks/tests. They do not replace a full manual test on supported Android devices.
