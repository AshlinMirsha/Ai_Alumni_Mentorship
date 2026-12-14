import type { Conversation, Message, Mentorship } from "@/types";

export interface RequestRow {
  id: string;
  student_id: string;
  alumni_id: string;
  status: Exclude<Mentorship["status"], "active"> | "cancelled" | "accepted";
  topic: string;
  message: string;
  created_at: string;
  reason: string | null;
  student_name: string;
  alumni_name: string;
  alumni_title: string | null;
  alumni_company: string | null;
  conversation_id: string | null;
  history: { status: string; at: string }[];
}

export interface ConversationRow {
  id: string;
  participant_id: string;
  participant_name: string;
  participant_avatar: string | null;
  participant_role: string;
  participant_company: string;
  participant_read_at: string | null;
  last_message: string | null;
  last_message_at: string;
  unread_count: number;
}

export interface MessageRow {
  id: string;
  sender_id: string | null;
  content: string;
  created_at: string;
}

export function asConversation(row: ConversationRow, messages: Message[] = []): Conversation {
  return {
    id: row.id, participantId: row.participant_id, participantName: row.participant_name,
    participantAvatar: row.participant_avatar || undefined, participantRole: row.participant_role,
    participantCompany: row.participant_company, lastMessage: row.last_message || "",
    lastMessageAt: row.last_message_at, unreadCount: Number(row.unread_count), messages,
  };
}

export function asMentorship(row: RequestRow): Mentorship {
  return {
    id: row.id, studentId: row.student_id, alumniId: row.alumni_id,
    alumni: { id: row.alumni_id, name: row.alumni_name, role: row.alumni_title || "", company: row.alumni_company || "" },
    student: { id: row.student_id, name: row.student_name },
    status: row.status === "cancelled" ? "declined" : row.status === "accepted" ? "active" : row.status,
    requestDate: row.created_at, requestMessage: row.message, focus: row.topic,
    declinedReason: row.reason || undefined, sessionCount: 0,
  };
}

export async function workspaceApi<T>(path: string, method = "GET", body?: object, signal?: AbortSignal): Promise<T> {
  const response = await fetch(path, {
    method, signal, cache: "no-store",
    headers: body ? { "Content-Type": "application/json" } : undefined,
    body: body ? JSON.stringify(body) : undefined,
  });
  if (response.ok && response.status === 204) return undefined as T;
  const result = await response.json().catch(() => null);
  if (!response.ok) throw new Error(result?.error || "The request could not be completed.");
  return result as T;
}
