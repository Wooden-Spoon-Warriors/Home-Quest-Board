import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { hasTimestampChanged } from "./sync_change_detection.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const enc = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes));
const dec = (value: string) => Uint8Array.from(atob(value), c => c.charCodeAt(0));
const buffer = (bytes: Uint8Array): ArrayBuffer => {
  const copy = new ArrayBuffer(bytes.byteLength);
  new Uint8Array(copy).set(bytes);
  return copy;
};

async function decryptToken(ciphertext: string, iv: string) {
  const raw = dec(Deno.env.get("GOOGLE_TOKEN_ENCRYPTION_KEY") ?? "");
  if (raw.length !== 32) throw new Error("Google token encryption is not configured.");
  const key = await crypto.subtle.importKey("raw", buffer(raw), "AES-GCM", false, ["decrypt"]);
  const plain = await crypto.subtle.decrypt(
    { name: "AES-GCM", iv: buffer(dec(iv)) }, key, buffer(dec(ciphertext)));
  return new TextDecoder().decode(plain);
}

async function refreshAccessToken(refreshToken: string) {
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: Deno.env.get("GOOGLE_WEB_CLIENT_ID") ?? "",
      client_secret: Deno.env.get("GOOGLE_WEB_CLIENT_SECRET") ?? "",
      refresh_token: refreshToken,
      grant_type: "refresh_token",
    }),
  });
  const body = await response.json();
  if (!response.ok || !body.access_token) {
    console.error("Google refresh failed:", body.error);
    throw new Error("A connected Google account needs to be reconnected. Open Google Calendar settings and reconnect it.");
  }
  return String(body.access_token);
}

async function googleRequest(token: string, path: string, init: RequestInit = {}) {
  const response = await fetch("https://www.googleapis.com/calendar/v3" + path, {
    ...init,
    headers: {
      Authorization: "Bearer " + token,
      "Content-Type": "application/json",
      ...(init.headers ?? {}),
    },
  });
  const text = await response.text();
  let data: any = {};
  try { data = text ? JSON.parse(text) : {}; } catch { data = { message: text }; }
  if (!response.ok) {
    const error = new Error(String(data?.error?.message ?? "Google Calendar request failed."));
    (error as any).status = response.status;
    throw error;
  }
  return data;
}

function googleDate(value: any, allDay: boolean) {
  if (!value) return null;
  return allDay ? value.date : value.dateTime;
}
function londonDate(date: Date) {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Europe/London", year: "numeric", month: "2-digit", day: "2-digit",
  }).formatToParts(date);
  const value = (type: string) => parts.find(part => part.type === type)?.value ?? "";
  return value("year") + "-" + value("month") + "-" + value("day");
}
function nextCalendarDate(date: string) {
  const next = new Date(date + "T00:00:00.000Z");
  next.setUTCDate(next.getUTCDate() + 1);
  return next.toISOString().slice(0, 10);
}
function londonMidnightUtc(date: string) {
  const [year, month, day] = date.split("-").map(Number);
  const utcGuess = Date.UTC(year, month - 1, day);
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Europe/London", year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
  }).formatToParts(new Date(utcGuess));
  const value = (type: string) => Number(parts.find(part => part.type === type)?.value ?? 0);
  const localAsUtc = Date.UTC(value("year"), value("month") - 1, value("day"),
    value("hour"), value("minute"), value("second"));
  return new Date(utcGuess - (localAsUtc - utcGuess));
}

function eventPayload(row: Record<string, any>) {
  const allDay = row.all_day === true;
  const start = new Date(row.starts_at);
  const end = new Date(row.ends_at);
  const privateProps = {
    familyGuildEventId: String(row.id),
    familyGuildPerson: String(row.person ?? "Everyone"),
    familyGuildCategory: String(row.category ?? "other"),
  };
  const payload: Record<string, any> = {
    summary: String(row.title ?? "Family event"),
    location: String(row.location ?? ""),
    description: String(row.notes ?? ""),
    extendedProperties: { private: privateProps },
    reminders: row.reminder_minutes == null
      ? { useDefault: false, overrides: [] }
      : { useDefault: false, overrides: [{ method: "popup", minutes: Number(row.reminder_minutes) }] },
  };
  if (allDay) {
    const startDate = londonDate(start);
    const endDate = nextCalendarDate(londonDate(end));
    payload.start = { date: startDate };
    payload.end = { date: endDate };
  } else {
    payload.start = { dateTime: start.toISOString() };
    payload.end = { dateTime: end.toISOString() };
  }
  return payload;
}
function localEventFromGoogle(event: any, familyId: string, createdBy: string) {
  const allDay = !!event.start?.date;
  const start = googleDate(event.start, allDay);
  const end = googleDate(event.end, allDay);
  if (!start || !end) return null;
  const props = event.extendedProperties?.private ?? {};
  const startDate = allDay ? londonMidnightUtc(start) : new Date(start);
  const endDate = allDay ? new Date(londonMidnightUtc(end).getTime() - 1000) : new Date(end);
  return {
    id: props.familyGuildEventId || crypto.randomUUID(),
    family_id: familyId,
    created_by: createdBy,
    title: String(event.summary ?? "(No title)"),
    starts_at: startDate.toISOString(),
    ends_at: endDate.toISOString(),
    all_day: allDay,
    person: String(props.familyGuildPerson ?? "Everyone"),
    category: String(props.familyGuildCategory ?? "other"),
    location: String(event.location ?? ""),
    notes: String(event.description ?? ""),
    reminder_minutes: event.reminders?.overrides?.find((r: any) => r.method === "popup")?.minutes ?? null,
    google_event_id: String(event.id),
    google_etag: event.etag ?? null,
    google_updated_at: event.updated ?? null,
    google_synced_at: new Date().toISOString(),
  };
}

async function syncFamily(admin: any, familyId: string) {
  const { data: connections, error: connectionError } = await admin
    .from("google_calendar_connections")
    .select("user_id, google_email, refresh_token_ciphertext, refresh_token_iv, connected_at")
    .eq("family_id", familyId).order("connected_at", { ascending: true });
  if (connectionError) throw connectionError;
  if (!connections?.length) return { skipped: true, reason: "No Google accounts are connected." };

  const lockUntil = new Date(Date.now() + 4 * 60 * 1000).toISOString();
  const { data: acquired, error: lockError } = await admin.rpc("acquire_family_google_calendar_sync_lock", {
    p_family_id: familyId, p_lock_until: lockUntil,
  });
  if (lockError) throw lockError;
  if (acquired !== true) return { skipped: true, reason: "A calendar sync is already running." };

  const { data: existingState, error: stateError } = await admin
    .from("family_google_calendar_state").select("*").eq("family_id", familyId).single();
  if (stateError) throw stateError;

  try {
    const calendarIdFromState = existingState?.calendar_id ?? null;
    const calendarOwnerFromState = existingState?.calendar_owner_user_id ?? null;
    const ownerConnection = calendarOwnerFromState
      ? connections.find((connection: any) => connection.user_id === calendarOwnerFromState)
      : connections[0];
    if (!ownerConnection) {
      throw new Error("The parent who created the shared calendar must reconnect their Google account.");
    }
    let token: string;
    try {
      token = await refreshAccessToken(await decryptToken(
        ownerConnection.refresh_token_ciphertext, ownerConnection.refresh_token_iv));
    } catch (_) {
      throw new Error("The parent who created the shared calendar must reconnect their Google account.");
    }

    let calendarId = calendarIdFromState;
    let calendarOwner = calendarOwnerFromState ?? ownerConnection.user_id;
    if (calendarId && existingState?.calendar_owner_google_email &&
        String(ownerConnection.google_email).toLowerCase() !== String(existingState.calendar_owner_google_email).toLowerCase()) {
      throw new Error("The connected Google account is not the account that owns this shared calendar. Reconnect the original owner account.");
    }
    if (!calendarId) {
      const created = await googleRequest(token, "/calendars", {
        method: "POST",
        body: JSON.stringify({
          summary: "The Family Guild",
          description: "Shared family events managed by The Family Guild app.",
          timeZone: "Europe/London",
        }),
      });
      calendarId = String(created.id);
      calendarOwner = ownerConnection.user_id;
      const { error } = await admin.from("family_google_calendar_state").upsert({
        family_id: familyId, calendar_id: calendarId, calendar_name: "The Family Guild",
        calendar_owner_user_id: calendarOwner, calendar_owner_google_email: ownerConnection.google_email,
        sync_lock_until: lockUntil,
        updated_at: new Date().toISOString(),
      });
      if (error) throw error;
    }

    const encodedCalendar = encodeURIComponent(calendarId);
    let syncToken = existingState?.calendar_id === calendarId ? existingState?.sync_token ?? null : null;
    let fullSync = !syncToken;
    let resetAfter410 = false;
    let pages: any[] = [];
    let pageToken: string | null = null;
    let nextSyncToken: string | null = null;

    const readChanges = async (incremental: boolean) => {
      pages = [];
      pageToken = null;
      nextSyncToken = null;
      do {
        const params = new URLSearchParams({ maxResults: "2500", singleEvents: "true" });
        if (incremental && syncToken) params.set("syncToken", syncToken);
        if (pageToken) params.set("pageToken", pageToken);
        const response = await googleRequest(token, "/calendars/" + encodedCalendar + "/events?" + params.toString());
        pages.push(...(response.items ?? []));
        pageToken = response.nextPageToken ?? null;
        nextSyncToken = response.nextSyncToken ?? nextSyncToken;
      } while (pageToken);
    };
    try {
      await readChanges(!fullSync);
    } catch (error) {
      if ((error as any).status !== 410 || fullSync) throw error;
      syncToken = null;
      fullSync = true;
      resetAfter410 = true;
      await readChanges(false);
    }

    let imported = 0, updated = 0, deleted = 0, conflicts = 0;
    for (const remote of pages) {
      const remoteId = String(remote.id ?? "");
      if (!remoteId) continue;
      const { data: pendingDelete } = await admin.from("google_calendar_event_tombstones")
        .select("id, local_snapshot").eq("family_id", familyId).eq("google_event_id", remoteId).maybeSingle();
      if (pendingDelete && remote.status !== "cancelled") {
        const baseline = new Date(pendingDelete.local_snapshot?.google_synced_at ?? 0).getTime();
        const remoteTime = new Date(remote.updated ?? 0).getTime();
        if (hasTimestampChanged(remote.updated, pendingDelete.local_snapshot?.google_synced_at)) {
          const { data: prior } = await admin.from("google_calendar_sync_conflicts").select("id")
            .eq("family_id", familyId).eq("family_event_id", pendingDelete.local_snapshot.id).is("resolved_at", null).maybeSingle();
          if (!prior) {
            await admin.from("google_calendar_sync_conflicts").insert({
              family_id: familyId, family_event_id: pendingDelete.local_snapshot.id,
              local_snapshot: { ...pendingDelete.local_snapshot, _deleted: true },
              google_snapshot: remote,
            });
          }
          conflicts++;
        }
        continue;
      }
      const { data: existing } = await admin.from("family_events").select("*")
        .eq("family_id", familyId).eq("google_event_id", remoteId).maybeSingle();
      if (remote.status === "cancelled") {
        if (existing) {
          const localTime = new Date(existing.updated_at ?? existing.created_at ?? 0).getTime();
          const lastSync = new Date(existing.google_synced_at ?? 0).getTime();
          if (hasTimestampChanged(existing.updated_at ?? existing.created_at, existing.google_synced_at)) {
            const { data: prior } = await admin.from("google_calendar_sync_conflicts").select("id")
              .eq("family_id", familyId).eq("family_event_id", existing.id).is("resolved_at", null).maybeSingle();
            if (!prior) {
              await admin.from("google_calendar_sync_conflicts").insert({
                family_id: familyId, family_event_id: existing.id,
                local_snapshot: existing, google_snapshot: remote,
              });
            }
            conflicts++;
          } else {
            await admin.from("family_events").delete().eq("id", existing.id);
            deleted++;
          }
        }
        continue;
      }
      const mapped = localEventFromGoogle(remote, familyId, calendarOwner);
      if (!mapped) continue;
      if (!existing) {
        const { error } = await admin.from("family_events").upsert(mapped, { onConflict: "id" });
        if (error) throw error;
        imported++;
        continue;
      }
      const localTime = new Date(existing.updated_at ?? existing.created_at ?? 0).getTime();
      const lastSync = new Date(existing.google_synced_at ?? 0).getTime();
      const remoteTime = new Date(remote.updated ?? 0).getTime();
      const localChanged = hasTimestampChanged(existing.updated_at ?? existing.created_at, existing.google_synced_at);
      const remoteChanged = hasTimestampChanged(remote.updated, existing.google_synced_at);
      if (localChanged && remoteChanged) {
        const { data: prior } = await admin.from("google_calendar_sync_conflicts").select("id")
          .eq("family_id", familyId).eq("family_event_id", existing.id).is("resolved_at", null).maybeSingle();
        if (!prior) {
          await admin.from("google_calendar_sync_conflicts").insert({
            family_id: familyId, family_event_id: existing.id,
            local_snapshot: existing, google_snapshot: remote,
          });
        }
        conflicts++;
        continue;
      }
      if (remoteChanged) {
        const { error } = await admin.from("family_events").update({
          title: mapped.title, starts_at: mapped.starts_at, ends_at: mapped.ends_at,
          all_day: mapped.all_day, person: mapped.person, category: mapped.category,
          location: mapped.location, notes: mapped.notes, reminder_minutes: mapped.reminder_minutes,
          google_etag: mapped.google_etag, google_updated_at: mapped.google_updated_at,
          google_synced_at: new Date().toISOString(), google_sync_error: null,
        }).eq("id", existing.id);
        if (error) throw error;
        updated++;
      }
    }

    if (resetAfter410) {
      const returnedIds = new Set(pages.filter(event => event.status !== "cancelled").map(event => String(event.id)));
      const { data: mappedRows, error: mappedError } = await admin.from("family_events")
        .select("*").eq("family_id", familyId).not("google_event_id", "is", null);
      if (mappedError) throw mappedError;
      for (const row of mappedRows ?? []) {
        if (returnedIds.has(String(row.google_event_id))) continue;
        const { data: prior } = await admin.from("google_calendar_sync_conflicts").select("id")
          .eq("family_id", familyId).eq("family_event_id", row.id).is("resolved_at", null).maybeSingle();
        if (!prior) {
          await admin.from("google_calendar_sync_conflicts").insert({
            family_id: familyId, family_event_id: row.id,
            local_snapshot: row,
            google_snapshot: { id: row.google_event_id, status: "missing" },
          });
        }
        conflicts++;
      }
    }

    // Push local creations and edits that have not been reflected in Google.
    const { data: localRows, error: localError } = await admin.from("family_events")
      .select("*").eq("family_id", familyId);
    if (localError) throw localError;
    for (const row of (localRows ?? [])) {
      const localTime = new Date(row.updated_at ?? row.created_at ?? 0).getTime();
      const lastSync = new Date(row.google_synced_at ?? 0).getTime();
      if (row.google_event_id && !hasTimestampChanged(row.updated_at ?? row.created_at, row.google_synced_at)) continue;
      const { data: unresolved } = await admin.from("google_calendar_sync_conflicts").select("id")
        .eq("family_id", familyId).eq("family_event_id", row.id).is("resolved_at", null).maybeSingle();
      if (unresolved) continue;
      const payload = eventPayload(row);
      try {
        let remote: any;
        if (row.google_event_id) {
          remote = await googleRequest(token, "/calendars/" + encodedCalendar + "/events/" +
            encodeURIComponent(row.google_event_id), {
              method: "PATCH",
              headers: row.google_etag ? { "If-Match": row.google_etag } : {},
              body: JSON.stringify(payload),
            });
        } else {
          remote = await googleRequest(token, "/calendars/" + encodedCalendar + "/events", {
            method: "POST", body: JSON.stringify(payload),
          });
        }
        await admin.from("family_events").update({
          google_event_id: remote.id, google_etag: remote.etag ?? null,
          google_updated_at: remote.updated ?? null,
          google_synced_at: new Date().toISOString(), google_sync_error: null,
        }).eq("id", row.id);
        updated++;
      } catch (error) {
        if ((error as any).status === 412 || (error as any).status === 409) {
          const remote = row.google_event_id
            ? await googleRequest(token, "/calendars/" + encodedCalendar + "/events/" + encodeURIComponent(row.google_event_id))
            : null;
          await admin.from("google_calendar_sync_conflicts").insert({
            family_id: familyId, family_event_id: row.id,
            local_snapshot: row, google_snapshot: remote ?? {},
          });
          conflicts++;
        } else {
          await admin.from("family_events").update({ google_sync_error: String(error) }).eq("id", row.id);
          throw error;
        }
      }
    }

    // Local deletions are captured by the database trigger and replayed to Google.
    const { data: tombstones, error: tombstoneError } = await admin.from("google_calendar_event_tombstones")
      .select("*").eq("family_id", familyId);
    if (tombstoneError) throw tombstoneError;
    for (const tombstone of (tombstones ?? [])) {
      const { data: unresolvedDeleteConflict } = await admin.from("google_calendar_sync_conflicts")
        .select("id").eq("family_id", familyId).eq("family_event_id", tombstone.family_event_id)
        .is("resolved_at", null).maybeSingle();
      if (unresolvedDeleteConflict) continue;
      if (tombstone.google_event_id) {
        try {
          await googleRequest(token, "/calendars/" + encodedCalendar + "/events/" +
            encodeURIComponent(tombstone.google_event_id), { method: "DELETE" });
        } catch (error) {
          if ((error as any).status !== 404 && (error as any).status !== 410) throw error;
        }
      }
      await admin.from("google_calendar_event_tombstones").delete().eq("id", tombstone.id);
    }

    const { error: saveStateError } = await admin.from("family_google_calendar_state").update({
      sync_token: nextSyncToken ?? syncToken,
      last_synced_at: new Date().toISOString(),
      sync_lock_until: null,
      updated_at: new Date().toISOString(),
    }).eq("family_id", familyId);
    if (saveStateError) throw saveStateError;
    return {
      calendarId, calendarName: "The Family Guild", fullSync,
      imported, updated, deleted, conflicts, syncedAt: new Date().toISOString(),
    };
  } finally {
    await admin.from("family_google_calendar_state")
      .update({ sync_lock_until: null, updated_at: new Date().toISOString() })
      .eq("family_id", familyId);
  }
}


async function resolveConflict(admin: any, familyId: string, conflictId: string, choice: string) {
  if (choice !== "keep_local" && choice !== "use_google") throw new Error("Choose a valid conflict resolution.");
  const { data: conflict, error } = await admin.from("google_calendar_sync_conflicts")
    .select("*").eq("id", conflictId).eq("family_id", familyId).is("resolved_at", null).maybeSingle();
  if (error) throw error;
  if (!conflict) throw new Error("This conflict has already been resolved or no longer exists.");
  const { data: event, error: eventError } = await admin.from("family_events")
    .select("*").eq("id", conflict.family_event_id).eq("family_id", familyId).maybeSingle();
  if (eventError) throw eventError;
  const { data: state, error: stateError } = await admin.from("family_google_calendar_state")
    .select("calendar_id, calendar_owner_user_id, calendar_owner_google_email").eq("family_id", familyId).maybeSingle();
  if (stateError) throw stateError;
  if (!state?.calendar_id) throw new Error("The shared Google Calendar has not been created yet.");
  const { data: connections, error: connectionError } = await admin.from("google_calendar_connections")
    .select("user_id, google_email, refresh_token_ciphertext, refresh_token_iv")
    .eq("family_id", familyId);
  if (connectionError) throw connectionError;
  const ownerConnection = (connections ?? []).find((connection: any) =>
    connection.user_id === state.calendar_owner_user_id);
  if (!ownerConnection) throw new Error("The parent who created the shared calendar must reconnect their Google account.");
  if (state.calendar_owner_google_email &&
      String(ownerConnection.google_email).toLowerCase() !== String(state.calendar_owner_google_email).toLowerCase()) {
    throw new Error("Reconnect the original Google account that owns this shared calendar.");
  }
  let token: string;
  try {
    token = await refreshAccessToken(await decryptToken(
      ownerConnection.refresh_token_ciphertext, ownerConnection.refresh_token_iv));
  } catch (_) {
    throw new Error("The parent who created the shared calendar must reconnect their Google account.");
  }
  const createdBy = state.calendar_owner_user_id as string;
  const calendar = encodeURIComponent(state.calendar_id);
  const latestRemote = conflict.google_snapshot;
  if (choice === "keep_local") {
    if (!event) {
      if (latestRemote?.id && latestRemote.status !== "cancelled" && latestRemote.status !== "missing") {
        try {
          await googleRequest(token, "/calendars/" + calendar + "/events/" + encodeURIComponent(latestRemote.id), {
            method: "DELETE",
          });
        } catch (error) {
          if ((error as any).status !== 404 && (error as any).status !== 410) throw error;
        }
      }
    } else {
      const remoteId = event.google_event_id;
      const payload = eventPayload(event);
      let remote: any;
      if (remoteId && latestRemote?.status !== "cancelled" && latestRemote?.status !== "missing") {
        remote = await googleRequest(token, "/calendars/" + calendar + "/events/" + encodeURIComponent(remoteId), {
          method: "PATCH",
          headers: latestRemote?.etag ? { "If-Match": latestRemote.etag } : {},
          body: JSON.stringify(payload),
        });
      } else {
        remote = await googleRequest(token, "/calendars/" + calendar + "/events", {
          method: "POST", body: JSON.stringify(payload),
        });
      }
      await admin.from("family_events").update({
        google_event_id: remote.id, google_etag: remote.etag ?? null,
        google_updated_at: remote.updated ?? null, google_synced_at: new Date().toISOString(),
        google_sync_error: null,
      }).eq("id", event.id);
    }
  } else {
    if (!latestRemote || !latestRemote.id || latestRemote.status === "cancelled" || latestRemote.status === "missing") {
      if (event) await admin.from("family_events").delete().eq("id", event.id);
    } else {
      const mapped = localEventFromGoogle(latestRemote, familyId, createdBy);
      if (!mapped) throw new Error("The Google version of this event cannot be imported.");
      if (event) {
        const { id, family_id, ...fields } = mapped;
        await admin.from("family_events").update({
          ...fields, google_synced_at: new Date().toISOString(), google_sync_error: null,
        }).eq("id", event.id);
      } else {
        await admin.from("family_events").insert(mapped);
      }
    }
  }
  await admin.from("google_calendar_event_tombstones")
    .delete().eq("family_id", familyId).eq("family_event_id", conflict.family_event_id);
  await admin.from("google_calendar_sync_conflicts").update({
    resolved_at: new Date().toISOString(), resolution: choice,
  }).eq("id", conflictId);
  return { resolved: true, resolution: choice };
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST required." }, 405);
  try {
    const url = Deno.env.get("SUPABASE_URL") ?? "";
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
    const body = await req.json().catch(() => ({}));
    const cronSecret = Deno.env.get("GOOGLE_CALENDAR_CRON_SECRET") ?? "";
    const suppliedCronSecret = req.headers.get("x-cron-secret") ?? "";
    const isCron = !!cronSecret && suppliedCronSecret === cronSecret;
    let familyIds: string[] = [];
    if (isCron) {
      const { data, error } = await admin.from("family_google_calendar_state").select("family_id");
      if (error) throw error;
      familyIds = (data ?? []).map((x: any) => String(x.family_id));
      const { data: connected, error: connectedError } = await admin.from("google_calendar_connections").select("family_id");
      if (connectedError) throw connectedError;
      familyIds = [...new Set([...familyIds, ...(connected ?? []).map((x: any) => String(x.family_id))])];
    } else {
      const authHeader = req.headers.get("Authorization") ?? "";
      const accessToken = authHeader.replace(/^Bearer\s+/i, "");
      if (!accessToken) return json({ error: "Authentication required." }, 401);
      const userClient = createClient(url, anonKey, { global: { headers: { Authorization: "Bearer " + accessToken } }, auth: { persistSession: false } });
      const { data: userData, error: userError } = await userClient.auth.getUser();
      if (userError || !userData.user) return json({ error: "Invalid session." }, 401);
      const { data: member, error: memberError } = await admin.from("family_members")
        .select("family_id").eq("user_id", userData.user.id).maybeSingle();
      if (memberError) throw memberError;
      if (!member) return json({ error: "Your account is not linked to a family." }, 403);
      const familyId = String(member.family_id);
      if (body.action === "resolve") {
        return json(await resolveConflict(admin, familyId, String(body.conflict_id ?? ""), String(body.resolution ?? "")));
      }
      familyIds = [familyId];
    }

    const results = [];
    for (const familyId of familyIds) {
      try {
        results.push({ familyId, ...(await syncFamily(admin, familyId)) });
      } catch (error) {
        console.error("Google Calendar sync failed for family", familyId, error);
        results.push({ familyId, error: String(error) });
      }
    }
    const failures = results.filter(x => "error" in x);
    return json({ success: failures.length === 0, results }, failures.length ? 207 : 200);
  } catch (error) {
    console.error("google-calendar-sync error:", error);
    return json({ error: String(error) }, 500);
  }
});
