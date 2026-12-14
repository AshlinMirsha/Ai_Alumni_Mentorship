import { NextResponse } from "next/server";
import { networkError, networkRequest } from "@/lib/auth/network";
import { asAlumni, type DirectoryRow } from "@/lib/workspace-models";

export async function GET(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const params = new URL(req.url).searchParams;
  const page = Number(params.get("page") || 1);
  const experience = Number(params.get("experience") || 0);
  if (!Number.isSafeInteger(page) || page < 1 || page > 1000 ||
      !Number.isSafeInteger(experience) || experience < 0 || experience > 100) {
    return NextResponse.json({ error: "Invalid directory filter or page." }, { status: 400 });
  }
  const { data, error } = await auth.client.rpc("search_alumni", {
    query: params.get("q")?.trim().slice(0, 120) || "",
    industry_filter: params.get("industry")?.trim().slice(0, 120) || "",
    skill_filter: params.get("skill")?.trim().slice(0, 120) || "",
    minimum_experience: experience, available_only: params.get("available") === "true", result_page: page,
  });
  return error ? networkError(error) : NextResponse.json({
    alumni: (data.records as DirectoryRow[]).map(asAlumni), hasMore: Boolean(data.hasMore),
  });
}
