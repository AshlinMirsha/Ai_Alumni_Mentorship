import { NextResponse } from "next/server";
import { mutationOrigin } from "@/lib/auth/origin";
import { validateEmail, validatePassword } from "@/lib/auth/validation";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { createClient } from "@/lib/supabase/server";

export async function POST(req: Request) {
  const origin = mutationOrigin(req);
  if (!origin) return NextResponse.json({ error: "Invalid origin." }, { status: 403 });
  if (!isSupabaseConfigured()) return NextResponse.json({ error: "Password recovery is unavailable." }, { status: 503 });
  const body = await req.json().catch(() => null);
  if (body?.action === "request") {
    const invalid = validateEmail(body.email);
    if (invalid) return NextResponse.json({ error: invalid }, { status: 400 });
    const supabase = await createClient();
    const { error } = await supabase.auth.resetPasswordForEmail(body.email.trim().toLowerCase(), {
      redirectTo: new URL("/api/auth/callback?flow=recovery", origin).toString(),
    });
    if (error && error.status !== 400 && error.status !== 404) {
      return NextResponse.json({ error: "Recovery email could not be sent. Please try again later." },
        { status: error.status === 429 ? 429 : 503 });
    }
    return NextResponse.json({ message: "If an account exists, a recovery link will be sent to that email." });
  }
  if (body?.action !== "reset") return NextResponse.json({ error: "Invalid request." }, { status: 400 });
  const invalid = validatePassword(body.password);
  if (invalid) return NextResponse.json({ error: invalid }, { status: 400 });
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user) return NextResponse.json({ error: "Open a valid recovery link first." }, { status: 401 });
  const { error } = await supabase.auth.updateUser({ password: body.password });
  if (error) return NextResponse.json({ error: "Password could not be updated. Try a different password or request a new recovery link." }, { status: 400 });
  await supabase.auth.signOut();
  return NextResponse.json({ message: "Your password was updated. Sign in with your new password." });
}
