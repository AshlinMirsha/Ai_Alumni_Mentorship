import { NextResponse } from "next/server";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { createClient } from "@/lib/supabase/server";
import { sameOrigin } from "./origin";

export const isUuid = (value: unknown): value is string =>
  typeof value === "string" && /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(value);

export async function networkRequest(req: Request) {
  if (!["GET", "HEAD"].includes(req.method) && !sameOrigin(req)) {
    return { response: NextResponse.json({ error: "Invalid origin." }, { status: 403 }) };
  }
  if (!isSupabaseConfigured()) {
    return { response: NextResponse.json({ error: "Supabase is unavailable." }, { status: 503 }) };
  }
  const client = await createClient();
  const { data: { user }, error } = await client.auth.getUser();
  if (!user || error) return { response: NextResponse.json({ error: "Sign in first." }, { status: 401 }) };
  return { client, user };
}

export function networkError(error: { code?: string; message?: string }) {
  if (error.code === "42501") return NextResponse.json({ error: "This record or action is unavailable." }, { status: 403 });
  if (error.code === "23505") return NextResponse.json({ error: "This request already exists or has been resolved." }, { status: 409 });
  if (error.code === "22023" || error.code === "22P02") return NextResponse.json({ error: "Invalid request." }, { status: 400 });
  return NextResponse.json({ error: "The database operation failed. Please try again." }, { status: 503 });
}
