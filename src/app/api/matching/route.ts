import { NextResponse } from "next/server";
import { networkError, networkRequest } from "@/lib/auth/network";
import { asAlumni, asStudent, recommendations, type DirectoryRow, type ProfileRow } from "@/lib/workspace-models";

export async function POST(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const [profile, directory] = await Promise.all([
    auth.client.from("profiles").select("*").eq("id", auth.user.id).single(),
    auth.client.rpc("alumni_directory"),
  ]);
  if (profile.error || directory.error) return networkError(profile.error ?? directory.error ?? {});
  const matches = recommendations(asStudent(profile.data as ProfileRow), (directory.data as DirectoryRow[]).map(asAlumni))
    .map((mentor) => ({ mentorId: mentor.id, reasons: [mentor.matchExplanation] }));
  return NextResponse.json({ matches });
}
