import { NextResponse } from "next/server";
import { isUuid, networkError, networkRequest } from "@/lib/auth/network";

export async function GET(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const target = new URL(req.url).searchParams.get("conversationId");
  if (!target) {
    const { data, error } = await auth.client.rpc("peer_inbox");
    return error ? networkError(error) : NextResponse.json({ conversations: data });
  }
  if (!isUuid(target)) return NextResponse.json({ error: "Invalid conversation." }, { status: 400 });
  const { data: member, error: membershipError } = await auth.client.rpc("is_conversation_member", { target });
  if (membershipError) return networkError(membershipError);
  if (!member) return NextResponse.json({ error: "Conversation unavailable." }, { status: 404 });
  const { data, error } = await auth.client.from("messages").select("id, sender_id, content, created_at")
    .eq("conversation_id", target).order("created_at", { ascending: false }).order("id", { ascending: false }).limit(100);
  return error ? networkError(error) : NextResponse.json({ messages: data.reverse() });
}

export async function POST(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const body = await req.json().catch(() => null);
  if (!isUuid(body?.conversationId) || typeof body?.content !== "string" || body.content.length > 10000) {
    return NextResponse.json({ error: "Enter a valid message and conversation." }, { status: 400 });
  }
  const { data, error } = await auth.client.rpc("send_peer_message", {
    target: body.conversationId, text_content: body.content,
  });
  return error ? networkError(error) : NextResponse.json({ id: data }, { status: 201 });
}

export async function PATCH(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  const body = await req.json().catch(() => null);
  if (!isUuid(body?.conversationId) || !isUuid(body?.messageId)) {
    return NextResponse.json({ error: "Invalid message." }, { status: 400 });
  }
  const { error } = await auth.client.rpc("mark_peer_conversation_read", {
    target: body.conversationId, through_message: body.messageId,
  });
  return error ? networkError(error) : new Response(null, { status: 204 });
}
