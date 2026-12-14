import { NextResponse } from "next/server";
import { getAdminClient, isServiceRoleConfigured } from "@/lib/supabase/admin";

export async function aiRateLimit(userId: string, bucket: string, limit: number) {
  if (!isServiceRoleConfigured()) return NextResponse.json({ error: "AI storage and rate limiting are unavailable." }, { status: 503 });
  const { data, error } = await getAdminClient().rpc("consume_ai_limit", {
    actor: userId, bucket_name: bucket, max_per_minute: limit,
  });
  if (error) return NextResponse.json({ error: "AI rate limiting is unavailable." }, { status: 503 });
  if (!data) return NextResponse.json({ error: "Too many AI requests. Try again in a minute." }, {
    status: 429, headers: { "Retry-After": "60" },
  });
  return null;
}
