"use client";

import { useEffect, useState, type ReactNode } from "react";
import { clearUserSessionData, loadAuthSession, saveAlumniDirectory, saveAuthSession, saveNotifications } from "@/lib/dashboard-storage";
import { hydrateWorkspaceProfile, refreshMentorshipCache, WorkspaceEventsContext, type WorkspaceEvent } from "@/lib/workspace-client";
import { type ProfileRow } from "@/lib/workspace-models";
import { getSupabaseClient, isSupabaseConfigured } from "@/lib/supabase/client";
import { workspaceApi } from "@/services/workspace";
import type { Alumni, UserSettings } from "@/types";

interface WorkspaceData {
  profile: ProfileRow;
  preferences: Partial<UserSettings> | null;
  notifications: { id: string; kind: string; title: string; body: string; read_at: string | null; created_at: string }[];
  events: WorkspaceEvent[];
}

function updateStoredNotifications(notifications: WorkspaceData["notifications"]) {
  saveNotifications(notifications.map((row) => ({
    id: row.id,
    type: row.kind === "message" ? "message" : row.kind === "event" ? "session_reminder" : "mentorship_request",
    title: row.title,
    description: row.body,
    timestamp: row.created_at,
    read: Boolean(row.read_at),
    actionUrl: row.kind === "message" ? "/messages" : row.kind === "event" ? "/dashboard" : "/mentorship",
  })));
}

export function WorkspaceSession({ userId, children }: { userId: string; children: ReactNode }) {
  const [ready, setReady] = useState(false);
  const [error, setError] = useState("");
  const [events, setEvents] = useState<WorkspaceEvent[]>([]);
  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    if (loadAuthSession().id !== userId) clearUserSessionData();
    const refreshInbox = () => { void refreshMentorshipCache(signal).catch(() => {}); };
    const updateNotifications = () => {
      refreshInbox();
      void workspaceApi<WorkspaceData>("/api/workspace", "GET", undefined, signal).then(({ profile, notifications }) => {
        if (!signal.aborted && profile.id === userId) updateStoredNotifications(notifications);
      }).catch(() => {});
    };
    void workspaceApi<WorkspaceData>("/api/workspace", "GET", undefined, signal)
      .then(({ profile, preferences, notifications, events }) => {
        if (signal.aborted) return;
        if (profile?.id !== userId) throw new Error("Your session has changed. Sign in again to open your workspace.");
        saveAuthSession({
          id: profile.id, userId: profile.id, isAuthenticated: true, email: profile.email,
          name: profile.full_name, role: profile.role === "alumni" ? "alumni" : "student",
          avatar: profile.avatar_url || undefined, company: profile.current_company || undefined,
          department: profile.department || undefined, headline: profile.headline || undefined,
        });
        hydrateWorkspaceProfile(profile, preferences);
        updateStoredNotifications(notifications);
        setEvents(events);
        setReady(true);
      }).catch((failure: unknown) => {
        if (!signal.aborted) setError(failure instanceof Error ? failure.message : "Your workspace could not be loaded.");
      });
    void Promise.allSettled([
      workspaceApi<{ alumni: Alumni[] }>("/api/alumni", "GET", undefined, signal).then(({ alumni }) => {
        if (!signal.aborted) saveAlumniDirectory(alumni);
      }),
      refreshMentorshipCache(signal),
    ]);
    if (!isSupabaseConfigured()) return () => controller.abort();
    const supabase = getSupabaseClient();
    const channel = supabase.channel("workspace-notifications:" + userId)
      .on("postgres_changes", { schema: "public", table: "notifications", event: "*", filter: "user_id=eq." + userId }, updateNotifications)
      .on("postgres_changes", { schema: "public", table: "messages", event: "INSERT" }, refreshInbox)
      .on("postgres_changes", { schema: "public", table: "conversation_participants", event: "UPDATE", filter: "profile_id=eq." + userId }, refreshInbox)
      .subscribe((status) => { if (status === "SUBSCRIBED") updateNotifications(); });
    return () => {
      controller.abort();
      void supabase.removeChannel(channel);
    };
  }, [userId]);

  return <WorkspaceEventsContext.Provider value={[events, setEvents]}>
    {error ? <div className="p-8 text-sm" role="alert">
      <p>{error}</p>
      <button className="mt-3 underline" onClick={() => window.location.reload()}>Retry</button>
    </div> : !ready && <p role="status" className="p-8 text-sm">Loading your workspace…</p>}
    <div hidden={!ready} inert={!ready}>{children}</div>
  </WorkspaceEventsContext.Provider>;
}
