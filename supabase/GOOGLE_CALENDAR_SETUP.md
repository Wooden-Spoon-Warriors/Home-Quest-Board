# Google Calendar synchronisation setup

The integration uses one dedicated secondary Google Calendar for the family. It does not sync either parent's personal primary calendar.

## Google Cloud OAuth

The Android OAuth client is registered against package `com.example.family_guild` and the permanent release signing SHA-1. The Web OAuth client ID is used by `google_sign_in` as the Android server client ID. Its client secret must never be placed in Flutter, GitHub, or the APK.

In Google Auth Platform → Data Access, ensure these scopes are listed (remove the broader `calendar.events` scope if it is no longer used elsewhere):

- `https://www.googleapis.com/auth/calendar.app.created`
- `https://www.googleapis.com/auth/calendar.freebusy`
- `https://www.googleapis.com/auth/userinfo.email`

The app requests the dedicated-calendar scope when a parent connects or uses **Reconnect / Update Permissions**. Existing connections must be re-authorised to grant it. To remove the older, broader `calendar.events` grant, remove The Family Guild from Google Account third-party access before reconnecting; the app then verifies that the stored long-lived refresh token has the narrower scope.

## Supabase Edge Function secrets

Keep these in Supabase Dashboard → Edge Functions → Secrets:

- `GOOGLE_WEB_CLIENT_ID`: the Web application Client ID.
- `GOOGLE_WEB_CLIENT_SECRET`: the Web application Client Secret.
- `GOOGLE_TOKEN_ENCRYPTION_KEY`: a base64-encoded random 32-byte key.
- `GOOGLE_CALENDAR_CRON_SECRET`: a separate long random secret used only by the scheduled sync caller.

Generate random values locally with Python:

```python
import base64, secrets
print("Encryption key:", base64.b64encode(secrets.token_bytes(32)).decode())
print("Cron secret:", secrets.token_urlsafe(48))
```

Keep both values in a password manager. Do not send them in chat or commit them to GitHub. Refresh tokens are encrypted with AES-256-GCM before storage.

Supabase supplies `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` to Edge Functions automatically.

## Deploy the sync function

Deploy `google-calendar-sync` with **JWT verification disabled**. The function validates either the user's Supabase access token itself or the separate `x-cron-secret` header for scheduled calls. Do not disable JWT verification on `google-calendar-connect`.

## Create and share the family calendar

1. Connect the Google account that should own the shared calendar.
2. Press **Sync Calendar Now**. The server creates a dedicated secondary calendar named **The Family Guild**.
3. In Google Calendar on the web, open Settings for that calendar and share it with the other parent's Google email address. Grant permission to make changes to events.
4. The other parent connects their own Google account in their Family Guild login.

The calendar ID is displayed in Family Guild settings. Do not share it publicly. The app uses the owner's authorised connection for event synchronisation; keep that Google account connected. If it is disconnected, event sync pauses until that parent reconnects. The second parent's connection is retained for the separate availability feature.

## Automatic synchronisation while the app is open

The app checks Google Calendar every five minutes while the authenticated app session is running. The timer is stopped on sign-out. Android may suspend the app in the background, so this timer is not a guaranteed background schedule. The **Sync Calendar Now** button provides a manual trigger. The app now records the last successful Google sync and displays the most recent error in Google Calendar settings.

## Automatic synchronisation while the app is closed

This is not enabled merely by merging the app code. It requires the Supabase Cron, pg_net, and Vault extensions and the one-time Vault/cron setup below. Until those steps are completed, Google Calendar sync while the app is closed is not guaranteed. Supabase Cron and Vault can invoke the Edge Function every five minutes. Ensure the `pg_cron`, `pg_net`, and Vault extensions are enabled under Database → Extensions. In Supabase Dashboard → SQL Editor, run the following after replacing the two placeholders with your project's service-role key and the exact cron secret saved in Edge Function Secrets:

```sql
select vault.create_secret(
  'https://huvhtyrwfnamzxorsbzw.supabase.co',
  'family_guild_project_url'
);

select vault.create_secret(
  'PASTE_SUPABASE_SERVICE_ROLE_KEY_HERE',
  'family_guild_service_role_key'
);

select vault.create_secret(
  'PASTE_THE_GOOGLE_CALENDAR_CRON_SECRET_HERE',
  'family_guild_calendar_cron_secret'
);

select cron.schedule(
  'family-guild-google-calendar-sync',
  '*/5 * * * *',
  $$
  select net.http_post(
    url := (
      select decrypted_secret
      from vault.decrypted_secrets
      where name = 'family_guild_project_url'
    ) || '/functions/v1/google-calendar-sync',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'apikey', (
        select decrypted_secret
        from vault.decrypted_secrets
        where name = 'family_guild_service_role_key'
      ),
      'x-cron-secret', (
        select decrypted_secret
        from vault.decrypted_secrets
        where name = 'family_guild_calendar_cron_secret'
      )
    ),
    body := '{"action":"sync"}'::jsonb
  );
  $$
);
```

Run the schedule only once. To check it, use `select * from cron.job where jobname = 'family-guild-google-calendar-sync';`. To remove it, use `select cron.unschedule('family-guild-google-calendar-sync');`.

The cron caller's service-role key and cron secret are stored in Vault, not in the repository or APK. The Edge Function independently checks the cron secret before allowing a scheduled family-wide sync.

## Sync behaviour and safeguards

- Google incremental sync tokens are stored server-side. Pagination is handled, and an expired token (HTTP 410) triggers a fresh full sync.
- The sync uses Google event IDs and etags to track edits.
- Simultaneous edits are held as conflicts. Choose **Keep Family Guild** or **Keep Google** in Google Calendar settings; neither version is silently overwritten.
- Deletions from Family Guild are queued server-side and replayed to Google.
- The app's existing offline event queue remains in place and replays while the app is running and connected. Android app-closed offline outbox replay is not currently implemented: it requires a secure background authentication design, not just a periodic timer. Google sync resumes when the app is online or the scheduled server job runs.
- Local Android reminders remain managed by Family Guild. Google Calendar reminders are also written for synced events.
- Google recurring events are imported as individual occurrences because the Family Guild event model does not currently support recurrence rules. You can edit or delete a single occurrence from Family Guild; manage the full repeating series in Google Calendar.\n- Personal busy/free checks are not part of this stage; they remain a separate later feature.

## Security model

- OAuth refresh tokens are encrypted server-side and never exposed to app clients.
- The connection, calendar state, conflict, and deletion-queue tables have no client read/write grants.
- User-triggered sync verifies the Supabase session and family membership.
- Scheduled sync requires the separate cron secret.
- The function never reads or writes a parent's personal primary calendar.
