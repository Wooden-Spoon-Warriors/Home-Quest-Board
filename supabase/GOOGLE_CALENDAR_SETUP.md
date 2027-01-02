# Google Calendar connection setup

The first Google Calendar integration stage adds a secure per-parent account connection. Calendar event synchronisation is a later stage.

## Google Cloud values

The Android OAuth client is registered against package `com.example.family_guild` and the permanent release signing SHA-1. Its client ID is not embedded in the app.

The Web OAuth client ID is used by `google_sign_in` as the Android server client ID. Its client secret must never be placed in Flutter, GitHub, or the APK. Add the `userinfo.email` scope to the Google Auth Platform Data Access configuration as well as the two Calendar scopes.

## Supabase Edge Function secrets

After the connection PR is merged, open Supabase Dashboard → Edge Functions → Secrets and add:

- `GOOGLE_WEB_CLIENT_ID`: the Web application Client ID.
- `GOOGLE_WEB_CLIENT_SECRET`: the Web application Client Secret.
- `GOOGLE_TOKEN_ENCRYPTION_KEY`: a base64-encoded random 32-byte key.

Generate the encryption key locally with Python:

```python
import base64, secrets
print(base64.b64encode(secrets.token_bytes(32)).decode())
```

Keep the generated key in a password manager. Do not send it in chat or commit it to GitHub. The Edge Function uses AES-256-GCM to encrypt refresh tokens before storing them.

Supabase supplies `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` to Edge Functions automatically.

## Security model

- The app sends a one-time server authorisation code to the authenticated Edge Function.
- The Edge Function exchanges it using the Web client secret, then asks Google for the verified account email using the returned access token.
- The email supplied by the app is not trusted or used.
- Only the encrypted refresh token is stored in the database.
- The connection table has no client read/write grants; only the service role can access it.
- Status responses expose only the connected Google email and calendar metadata.
- Disconnect revokes the Google refresh token and removes the stored connection.

The current stage does not yet synchronise calendar events.
