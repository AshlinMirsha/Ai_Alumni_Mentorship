import { NextResponse } from "next/server";
import { networkError, networkRequest } from "@/lib/auth/network";

export async function GET(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const { data, error } = await auth.client.from("profiles").select("*").eq("id", auth.user.id).maybeSingle();
  return error ? networkError(error) : NextResponse.json({ profile: data });
}

export async function PATCH(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const body = await req.json().catch(() => null);
  const fields = {
    full_name: 160, department: 160, institution: 160, academic_year: 80,
    desired_role: 160, headline: 240, bio: 3000,
  };
  const updates: Record<string, string | string[]> = {};
  for (const [key, maximum] of Object.entries(fields)) {
    if (typeof body?.[key] === "string" && body[key].length <= maximum) updates[key] = body[key].trim();
  }
  for (const key of ["technical_skills", "interests", "career_goals"]) {
    if (Array.isArray(body?.[key]) && body[key].length <= 60 &&
      body[key].every((value: unknown) => typeof value === "string" && value.length <= 160)) {
      updates[key] = body[key].map((value: string) => value.trim()).filter(Boolean);
    }
  }
  if (!Object.keys(updates).length || updates.full_name === "") {
    return NextResponse.json({ error: "No valid profile changes were provided." }, { status: 400 });
  }
  const { data, error } = await auth.client.from("profiles").update(updates).eq("id", auth.user.id)
    .select("*").single();
  return error ? networkError(error) : NextResponse.json({ profile: data });
}
