import { NextResponse } from "next/server";
import { isUuid, networkError, networkRequest } from "@/lib/auth/network";

export async function GET(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const { data, error } = await auth.client.rpc("mentorship_inbox");
  return error ? networkError(error) : NextResponse.json({ requests: data });
}

export async function POST(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const body = await req.json().catch(() => null);
  if (!isUuid(body?.alumniId) || typeof body?.topic !== "string" || typeof body?.message !== "string") {
    return NextResponse.json({ error: "Choose an alumni mentor and provide a topic and message." }, { status: 400 });
  }
  const { data, error } = await auth.client.rpc("request_mentorship", {
    mentor: body.alumniId, request_topic: body.topic, request_message: body.message,
  });
  return error ? networkError(error) : NextResponse.json({ id: data }, { status: 201 });
}

export async function PATCH(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const body = await req.json().catch(() => null);
  if (!isUuid(body?.requestId) || !["accepted", "declined", "cancelled"].includes(body?.status) ||
      (body.reason !== undefined && typeof body.reason !== "string")) {
    return NextResponse.json({ error: "Choose a valid mentorship action." }, { status: 400 });
  }
  const { data, error } = await auth.client.rpc("decide_mentorship", {
    target: body.requestId, decision: body.status, reason: body.reason?.trim() || null,
  });
  return error ? networkError(error) : NextResponse.json({ conversationId: data });
}
