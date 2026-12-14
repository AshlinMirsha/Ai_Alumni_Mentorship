import { NextResponse } from "next/server";
import { isUuid, networkError, networkRequest } from "@/lib/auth/network";

export async function GET(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const { client, user } = auth;
  const results = await Promise.all([
    client.from("profiles").select("*").eq("id", user.id).maybeSingle(),
    client.from("user_preferences").select("settings").eq("user_id", user.id).maybeSingle(),
    client.from("notifications").select("*").eq("user_id", user.id).order("created_at", { ascending: false }).limit(50),
    client.from("events").select("id,title,description,starts_at,location").gte("starts_at", new Date().toISOString()).order("starts_at").limit(10),
    client.from("event_registrations").select("event_id").eq("user_id", user.id),
  ]);
  const [profile, preferences, notifications, events, registrations] = results;
  const error = results.find((result) => result.error)?.error;
  if (error) return networkError(error);
  if (!profile.data) return NextResponse.json({ error: "Your profile is not available. Contact support to complete onboarding." }, { status: 409 });
  const registered = new Set(registrations.data?.map(({ event_id }) => event_id));
  return NextResponse.json({
    profile: profile.data, preferences: preferences.data?.settings ?? null, notifications: notifications.data,
    events: events.data?.map((event) => ({ ...event, registered: registered.has(event.id) })),
  }, { headers: { "Cache-Control": "private, no-store" } });
}

export async function PATCH(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const body = await req.json().catch(() => null);
  const { client, user } = auth;
  if (body?.action === "notification" && (isUuid(body.id) || body.id === "all")) {
    let query = client.from("notifications").update({ read_at: new Date().toISOString() }).eq("user_id", user.id);
    if (body.id !== "all") query = query.eq("id", body.id);
    const { error } = await query.is("read_at", null);
    return error ? networkError(error) : new Response(null, { status: 204 });
  }
  if (body?.action === "event" && isUuid(body.id) && typeof body.register === "boolean") {
    const { error } = body.register
      ? await client.from("event_registrations").upsert({ event_id: body.id, user_id: user.id }, { ignoreDuplicates: true })
      : await client.from("event_registrations").delete().eq("event_id", body.id).eq("user_id", user.id);
    return error ? networkError(error) : new Response(null, { status: 204 });
  }
  return NextResponse.json({ error: "Invalid workspace action." }, { status: 400 });
}
