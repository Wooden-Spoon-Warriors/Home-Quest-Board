import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...cors, "Content-Type": "application/json" },
});

function base64(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}
function fromBase64(value: string): Uint8Array {
  return Uint8Array.from(atob(value), (c) => c.charCodeAt(0));
}
function toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  return copy.buffer;
}
async function encryptToken(token: string) {
  const rawKey = fromBase64(Deno.env.get("GOOGLE_TOKEN_ENCRYPTION_KEY") ?? "");
  if (rawKey.length !== 32) throw new Error("GOOGLE_TOKEN_ENCRYPTION_KEY must be a base64-encoded 32-byte key.");
  const key = await crypto.subtle.importKey("raw", toArrayBuffer(rawKey), "AES-GCM", false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, new TextEncoder().encode(token));
  return { ciphertext: base64(new Uint8Array(encrypted)), iv: base64(iv) };
}


async function decryptToken(ciphertext: string, iv: string): Promise<string> {
  const rawKey = fromBase64(Deno.env.get("GOOGLE_TOKEN_ENCRYPTION_KEY") ?? "");
  if (rawKey.length !== 32) throw new Error("Google token encryption is not configured correctly.");
  const key = await crypto.subtle.importKey("raw", toArrayBuffer(rawKey), "AES-GCM", false, ["decrypt"]);
  const plain = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: toArrayBuffer(fromBase64(iv)) },
    key,
    toArrayBuffer(fromBase64(ciphertext)),
  );
  return new TextDecoder().decode(plain);
}

async function getVerifiedGoogleEmail(accessToken: string): Promise<string> {
  const response = await fetch("https://www.googleapis.com/oauth2/v2/userinfo", {
    headers: { Authorization: `Bearer ${accessToken}` },
  });
  if (!response.ok) throw new Error("Google account identity could not be verified.");
  const profile = await response.json();
  const email = String(profile.email ?? "").trim().toLowerCase();
  if (!email || profile.verified_email !== true) {
    throw new Error("Google did not return a verified account email.");
  }
  return email;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);

  try {
    const authHeader = req.headers.get("Authorization") ?? "";
    const jwt = authHeader.replace(/^Bearer\s+/i, "");
    if (!jwt) return json({ error: "Sign in to The Family Guild first." }, 401);

    const url = Deno.env.get("SUPABASE_URL")!;
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const authClient = createClient(url, anonKey, { auth: { persistSession: false } });
    const { data: authData, error: authError } = await authClient.auth.getUser(jwt);
    if (authError || !authData.user) return json({ error: "Your Family Guild session is invalid. Sign in again." }, 401);
    const user = authData.user;

    const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
    const { data: membership, error: memberError } = await admin
      .from("family_members").select("family_id").eq("user_id", user.id).single();
    if (memberError || !membership) return json({ error: "Your account is not linked to a family." }, 403);

    const body = await req.json();
    const action = body.action;
    const familyId = membership.family_id;

    if (action === "status") {
      const { data, error } = await admin.from("google_calendar_connections")
        .select("google_email, connected_at, calendar_id")
        .eq("family_id", familyId).eq("user_id", user.id).maybeSingle();
      if (error) throw error;
      const { data: calendar, error: calendarError } = await admin.from("family_google_calendar_state")
        .select("calendar_id, calendar_name, last_synced_at")
        .eq("family_id", familyId).maybeSingle();
      if (calendarError) throw calendarError;
      const { data: conflicts, error: conflictError } = await admin.from("google_calendar_sync_conflicts")
        .select("id, family_event_id, local_snapshot, google_snapshot, detected_at")
        .eq("family_id", familyId).is("resolved_at", null).order("detected_at");
      if (conflictError) throw conflictError;
      return json({ connected: !!data, connection: data ?? null, calendar: calendar ?? null, conflicts: conflicts ?? [] });
    }

    const { data: existing, error: existingError } = await admin.from("google_calendar_connections")
      .select("google_email, refresh_token_ciphertext, refresh_token_iv")
      .eq("family_id", familyId).eq("user_id", user.id).maybeSingle();
    if (existingError) throw existingError;

    if (action === "disconnect") {
      if (existing?.refresh_token_ciphertext) {
        const keyRaw = fromBase64(Deno.env.get("GOOGLE_TOKEN_ENCRYPTION_KEY") ?? "");
        if (keyRaw.length !== 32) throw new Error("Google token encryption is not configured correctly.");
        const key = await crypto.subtle.importKey("raw", toArrayBuffer(keyRaw), "AES-GCM", false, ["decrypt"]);
        const plain = await crypto.subtle.decrypt(
          { name: "AES-GCM", iv: toArrayBuffer(fromBase64(existing.refresh_token_iv)) },
          key, toArrayBuffer(fromBase64(existing.refresh_token_ciphertext)),
        );
        const token = new TextDecoder().decode(plain);
        const revokeResponse = await fetch("https://oauth2.googleapis.com/revoke", {
          method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({ token }),
        });
        if (!revokeResponse.ok) {
          return json({ error: "Google could not revoke access. The connection has been kept; please try again." }, 502);
        }
      }
      const { error } = await admin.from("google_calendar_connections")
        .delete().eq("family_id", familyId).eq("user_id", user.id);
      if (error) throw error;
      return json({ connected: false });
    }

    if (action !== "connect") return json({ error: "Unknown action." }, 400);
    const code = String(body.server_auth_code ?? "");
    if (!code) return json({ error: "Google did not return an authorisation code." }, 400);

    const clientId = Deno.env.get("GOOGLE_WEB_CLIENT_ID") ?? "";
    const clientSecret = Deno.env.get("GOOGLE_WEB_CLIENT_SECRET") ?? "";
    if (!clientId || !clientSecret) return json({ error: "Google server credentials have not been configured in Supabase." }, 503);

    const tokenResponse = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        code, client_id: clientId, client_secret: clientSecret,
        grant_type: "authorization_code", redirect_uri: "",
      }),
    });
    const tokens = await tokenResponse.json();
    if (!tokenResponse.ok) {
      console.error("Google token exchange failed:", tokens.error);
      return json({ error: "Google could not complete authorisation. Disconnect the account in Google permissions and try again." }, 400);
    }

    const accessToken = String(tokens.access_token ?? "");
    if (!accessToken) return json({ error: "Google did not return an access token." }, 400);
    const scopeResponse = await fetch("https://oauth2.googleapis.com/tokeninfo?access_token=" + encodeURIComponent(accessToken));
    const scopeInfo = await scopeResponse.json();
    const grantedScopes = String(scopeInfo.scope ?? tokens.scope ?? "").split(/\s+/);
    if (!scopeResponse.ok || !grantedScopes.includes("https://www.googleapis.com/auth/calendar.app.created")) {
      return json({
        error: "Google has not granted permission to create the dedicated Family Guild calendar. Remove The Family Guild from your Google Account third-party access, then reconnect and approve the expanded Calendar permission.",
      }, 403);
    }
    const googleEmail = await getVerifiedGoogleEmail(accessToken);

    const refreshToken = tokens.refresh_token as string | undefined;
    if (!refreshToken && (!existing?.refresh_token_ciphertext || existing.google_email !== googleEmail)) {
      return json({ error: "Google did not issue a refresh token for this account. Remove The Family Guild from Google Account permissions, then reconnect and try again." }, 400);
    }
    const refreshTokenToStore = refreshToken ?? await decryptToken(
      existing!.refresh_token_ciphertext, existing!.refresh_token_iv);
    const refreshProbe = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        client_id: clientId, client_secret: clientSecret,
        refresh_token: refreshTokenToStore, grant_type: "refresh_token",
      }),
    });
    const refreshTokens = await refreshProbe.json();
    if (!refreshProbe.ok || !refreshTokens.access_token) {
      return json({ error: "Google could not verify the long-lived calendar permission. Remove The Family Guild from Google Account permissions, then reconnect." }, 403);
    }
    const refreshedScopeResponse = await fetch(
      "https://oauth2.googleapis.com/tokeninfo?access_token=" + encodeURIComponent(String(refreshTokens.access_token)));
    const refreshedScopeInfo = await refreshedScopeResponse.json();
    const refreshedScopes = String(refreshedScopeInfo.scope ?? "").split(/\s+/);
    if (!refreshedScopeResponse.ok || !refreshedScopes.includes("https://www.googleapis.com/auth/calendar.app.created")) {
      return json({ error: "Google granted the new permission only to a short-lived session. Remove The Family Guild from Google Account permissions, then reconnect to renew its long-lived access." }, 403);
    }
    const encrypted = await encryptToken(refreshTokenToStore);
    const { error: saveError } = await admin.from("google_calendar_connections").upsert({
      family_id: familyId, user_id: user.id, google_email: googleEmail,
      calendar_id: null,
      refresh_token_ciphertext: encrypted.ciphertext,
      refresh_token_iv: encrypted.iv, updated_at: new Date().toISOString(),
    });
    if (saveError) throw saveError;
    return json({ connected: true, google_email: googleEmail });
  } catch (error) {
    console.error("google-calendar-connect error:", error);
    return json({ error: "Google Calendar connection failed. Please try again." }, 500);
  }
});
