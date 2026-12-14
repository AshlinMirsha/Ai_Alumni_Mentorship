"use client";

import { useCallback, useEffect, useState, type ReactNode } from "react";
import { saveAlumniDirectory, saveAuthSession, saveNotifications } from "@/lib/dashboard-storage";
import { hydrateWorkspaceProfile, refreshMentorshipCache } from "@/lib/workspace-client";
import { type ProfileRow } from "@/lib/workspace-models";
import { getSupabaseClient } from "@/lib/supabase/client";
import { workspaceApi } from "@/services/workspace";
import type { Alumni, UserSettings } from "@/types";

export interface WorkspaceEvent {
  id: string;
  title: string;
  description: string;
  starts_at: string;
  location: string;
  registered: boolean;
}

export interface WorkspaceData {
  profile: ProfileRow;
  preferences: Partial<UserSettings> | null;
  notifications: { id: string; kind: string; title: string; body: string; read_at: string | null; created_at: string }[];
  events: WorkspaceEvent[];
}

export function WorkspaceSession({ userId, children }: { userId: string; children: ReactNode }) {
  const [status, setStatus] = useState<"loading" | "ready" | "error">("loading");
  const refresh = useCallback(async (signal?: AbortSignal) => {
    const result = await workspaceApi<WorkspaceData>("/api/workspace", "GET", undefined, signal);
    if (signal?.aborted || result.profile.id !== userId) return;
    const { profile } = result;
    saveAuthSession({
      id: profile.id, userId: profile.id, isAuthenticated: true, email: profile.email,
      name: profile.full_name, role: profile.role === "alumni" ? "alumni" : "student",
      avatar: profile.avatar_url || undefined, company: profile.current_company || undefined,
      department: profile.department || undefined, headline: profile.headline || undefined,
    });
    hydrateWorkspaceProfile(profile, result.preferences);
    saveNotifications(result.notifications.map((row) => ({
      id: row.id, type: row.kind === "message" ? "message" : row.kind === "event" ? "session_reminder" : "mentorship_request",
      title: row.title, description: row.body, timestamp: row.created_at, read: Boolean(row.read_at), actionUrl: row.kind === "message" ? "/messages" : row.kind === "event" ? "/dashboard" : "/mentorship",
    })));
    setStatus("ready");
  }, [userId]);

  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    const load = () => refresh(signal).catch(() => { if (!signal.aborted) setStatus("error"); });
    const updateNotifications = () => {
      void refreshMentorshipCache(signal).catch(() => {});
      void workspaceApi<WorkspaceData>("/api/workspace", "GET", undefined, signal).then(({ notifications }) => {
        if (signal.aborted) return;
        saveNotifications(notifications.map((row) => ({
          id: row.id, type: row.kind === "message" ? "message" : "mentorship_request",
          title: row.title, description: row.body, timestamp: row.created_at, read: Boolean(row.read_at), actionUrl: row.kind === "message" ? "/messages" : row.kind === "event" ? "/dashboard" : "/mentorship",
        })));
      }).catch(() => {});
    };
    void load();
    void Promise.allSettled([
      workspaceApi<{ alumni: Alumni[] }>("/api/alumni", "GET", undefined, signal).then(({ alumni }) => {
        if (!signal.aborted) saveAlumniDirectory(alumni);
      }),
      refreshMentorshipCache(signal),
    ]);
    const supabase = getSupabaseClient();
    const channel = supabase.channel("workspace-notifications:" + userId)
      .on("postgres_changes", { schema: "public", table: "notifications", event: "*", filter: "user_id=eq." + userId }, updateNotifications)
      .subscribe();
    return () => {
      controller.abort();
      void supabase.removeChannel(channel);
    };
  }, [userId, refresh]);

  if (status === "error") return <div className="p-8 text-sm" role="alert">
    <p>Your workspace could not be loaded.</p>
    <button className="mt-3 underline" onClick={() => window.location.reload()}>Retry</button>
  </div>;
  return <>
    {status === "loading" && <p role="status" className="p-8 text-sm">Loading your workspace…</p>}
    <div hidden={status === "loading"} inert={status === "loading"}>{children}</div>
  </>;
}
