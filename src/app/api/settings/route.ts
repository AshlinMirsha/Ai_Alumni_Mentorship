import { NextResponse } from "next/server";
import { networkError, networkRequest } from "@/lib/auth/network";

export async function PUT(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const body = await req.json().catch(() => null);
  const profile = body?.profile;
  const career = body?.careerPreferences;
  const privacy = body?.privacy;
  const appearance = body?.appearance;
  const notifications = body?.notificationPreferences;
  const bounded = (value: unknown, max: number) => typeof value === "string" && value.length <= max;
  const validList = (value: unknown) => Array.isArray(value) && value.length <= 30 && value.every((item) => bounded(item, 120));
  const graduation = Number(profile?.graduationYear || 0);
  if (!bounded(profile?.name, 160) || !profile.name.trim() || !bounded(profile.department, 160) ||
      !bounded(profile.academicYear, 80) || !bounded(profile.bio, 3000) || !bounded(profile.headline, 240) ||
      !Number.isInteger(graduation) || (graduation !== 0 && (graduation < 1900 || graduation > 2200)) ||
      !bounded(career?.targetRole, 160) || !validList(career.preferredIndustries) || !validList(career.preferredSkills) ||
      !validList(career.mentorshipInterests) || !["private", "university_only", "public"].includes(privacy?.profileVisibility) ||
      !["open", "busy", "closed"].includes(privacy?.mentorshipAvailability) ||
      !["system", "light", "dark"].includes(appearance?.theme)) {
    return NextResponse.json({ error: "Some settings contain invalid values." }, { status: 400 });
  }
  const { error } = await auth.client.rpc("save_workspace_settings", {
    new_name: profile.name.trim(), new_department: profile.department.trim(), new_year: profile.academicYear.trim(),
    new_graduation: graduation || null, new_bio: profile.bio.trim(), new_headline: profile.headline.trim(),
    new_target: career.targetRole.trim(), visibility: privacy.profileVisibility,
    availability: privacy.mentorshipAvailability === "open", linkedin: privacy.showLinkedIn === true,
    preferences: {
      appearance: { theme: appearance.theme, compactMode: appearance.compactMode === true },
      careerPreferences: {
        preferredIndustries: career.preferredIndustries, preferredSkills: career.preferredSkills,
        mentorshipInterests: career.mentorshipInterests,
      },
      notificationPreferences: {
        mentorshipRequests: notifications?.mentorshipRequests === true,
        messages: notifications?.messages === true,
        careerReminders: false, weeklyDigest: false,
      },
      privacy: { mentorshipAvailability: privacy.mentorshipAvailability },
    },
  });
  return error ? networkError(error) : new Response(null, { status: 204 });
}
