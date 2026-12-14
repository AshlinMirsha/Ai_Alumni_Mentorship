import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { safeDestination } from "@/lib/auth/destination";
import { appOrigin } from "@/lib/auth/origin";

export async function GET(req: Request) {
  const { searchParams } = new URL(req.url);
  const origin = appOrigin(req);
  const code = searchParams.get("code");
  const tokenHash = searchParams.get("token_hash");
  const type = searchParams.get("type");
  const recovery = type === "recovery" || searchParams.get("flow") === "recovery";
  const next = safeDestination(searchParams.get("next"));
  if (isSupabaseConfigured()) {
    const supabase = await createClient();
    const result = code ? await supabase.auth.exchangeCodeForSession(code)
      : tokenHash && (type === "email" || type === "signup" || type === "recovery")
        ? await supabase.auth.verifyOtp({ token_hash: tokenHash, type }) : null;
    if (result && !result.error && result.data.user) {
      const { data: profile } = await supabase.from("profiles").select("role")
        .eq("id", result.data.user.id).maybeSingle();
      const alumni = profile?.role === "alumni";
      const destination = recovery ? "/reset-password" :
        next && (alumni || !next.startsWith("/alumni-dashboard")) ? next :
        alumni ? "/alumni-dashboard" : "/dashboard";
      return NextResponse.redirect(new URL(destination, origin), { headers: { "Cache-Control": "private, no-store" } });
    }
  }
  return NextResponse.redirect(new URL("/login?error=auth_callback_failed", origin));
}
