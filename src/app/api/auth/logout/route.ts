import { NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { sameOrigin } from "@/lib/auth/origin";

export async function POST(req: Request) {
  if (!sameOrigin(req)) return NextResponse.json({ error: "Invalid origin." }, { status: 403 });
  if (!isSupabaseConfigured()) return NextResponse.json({ error: "Authentication is unavailable." }, { status: 503 });
  const { error } = await (await createClient()).auth.signOut();
  return error
    ? NextResponse.json({ error: "Sign-out failed. Please try again." }, { status: 503 })
    : NextResponse.json({ success: true }, { headers: { "Cache-Control": "private, no-store" } });
}
