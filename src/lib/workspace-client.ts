"use client";

import { createContext, type Dispatch, type SetStateAction } from "react";
import { saveAlumniProfile, saveMentorshipActivity, saveStudentProfile, saveUserSettings } from "./dashboard-storage";
import { asStudent, mergeSettings, ownAlumni, type ProfileRow } from "./workspace-models";
import { asConversation, asMentorship, workspaceApi, type ConversationRow, type RequestRow } from "@/services/workspace";
import type { UserSettings } from "@/types";

export interface WorkspaceEvent {
  id: string;
  title: string;
  description: string;
  starts_at: string;
  location: string;
  registered: boolean;
}

export const WorkspaceEventsContext = createContext<readonly [WorkspaceEvent[], Dispatch<SetStateAction<WorkspaceEvent[]>>]>([[], () => {}]);

export function hydrateWorkspaceProfile(profile: ProfileRow, preferences: Partial<UserSettings> | null) {
  if (profile.role === "alumni") saveAlumniProfile(ownAlumni(profile));
  else saveStudentProfile(asStudent(profile));
  saveUserSettings(mergeSettings(profile, preferences));
}


export async function refreshMentorshipCache(signal?: AbortSignal) {
  const [{ requests }, { conversations }] = await Promise.all([
    workspaceApi<{ requests: RequestRow[] }>("/api/mentorship", "GET", undefined, signal),
    workspaceApi<{ conversations: ConversationRow[] }>("/api/messages", "GET", undefined, signal),
  ]);
  if (signal?.aborted) return;
  const records = requests.map(asMentorship);
  saveMentorshipActivity({
    pendingRequests: records.filter((item) => item.status === "pending"),
    acceptedMentorships: records.filter((item) => item.status === "active"),
    declinedRequests: records.filter((item) => item.status === "declined"),
    completedMentorships: records.filter((item) => item.status === "completed"),
    recentConversations: conversations.map((row) => asConversation(row)),
  });
}
