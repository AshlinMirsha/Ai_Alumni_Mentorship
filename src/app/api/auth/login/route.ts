import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { validateEmail } from "@/lib/auth/validation";
import { safeDestination } from "@/lib/auth/destination";
import { sameOrigin } from "@/lib/auth/origin";

export async function POST(req: Request) {
  if (!sameOrigin(req)) return NextResponse.json({ error: "Invalid origin." }, { status: 403 });
  if (!isSupabaseConfigured()) return NextResponse.json({ error: "Authentication is unavailable. Configure Supabase." }, { status: 503 });
  const body = await req.json().catch(() => null);
  if (validateEmail(body?.email) || typeof body?.password !== "string" || !body.password || body.password.length > 1024) {
    return NextResponse.json({ error: "Please provide a valid email address and password." }, { status: 400 });
  }
  const supabase = await createClient();
  const { data, error } = await supabase.auth.signInWithPassword({
    email: body.email.trim().toLowerCase(), password: body.password,
  });
  if (error || !data.session) {
    if (error?.status === 429) return NextResponse.json({ error: "Too many attempts. Please wait and try again." }, { status: 429 });
    if (error?.status && error.status >= 500) return NextResponse.json({ error: "Sign-in is temporarily unavailable." }, { status: 503 });
    const message = error?.code === "email_not_confirmed" ? "Confirm your email before signing in." : "Invalid email or password.";
    return NextResponse.json({ error: message }, { status: 401 });
  }
  const { data: profile, error: profileError } = await supabase.from("profiles").select("role").eq("id", data.user.id).maybeSingle();
  const role = profile?.role;
  if (profileError || (role !== "student" && role !== "alumni")) {
    await supabase.auth.signOut({ scope: "local" });
    const message = profileError ? "Your workspace profile is temporarily unavailable. Please try again later."
      : "Your account does not have a workspace profile. Contact support.";
    return NextResponse.json({ error: message }, {
      status: profileError ? 503 : 409, headers: { "Cache-Control": "private, no-store" },
    });
  }
  const next = safeDestination(body.next);
  return NextResponse.json({
    success: true,
    user: { role },
    redirectUrl: next && (role === "alumni" || !next.startsWith("/alumni-dashboard"))
      ? next : role === "alumni" ? "/alumni-dashboard" : "/dashboard",
  }, { headers: { "Cache-Control": "private, no-store" } });
}
