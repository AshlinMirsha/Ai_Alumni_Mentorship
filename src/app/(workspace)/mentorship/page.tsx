"use client";

import { useCallback, useEffect, useState, useSyncExternalStore } from "react";
import Link from "next/link";
import { AppSidebar } from "@/components/layout/AppSidebar";
import { AppHeader } from "@/components/layout/AppHeader";
import { defaultStudentSession, loadAuthSession, subscribeToDashboardStorage } from "@/lib/dashboard-storage";
import { refreshMentorshipCache } from "@/lib/workspace-client";
import { workspaceApi, type RequestRow } from "@/services/workspace";

export default function MentorshipPage() {
  const session = useSyncExternalStore(subscribeToDashboardStorage, loadAuthSession, () => defaultStudentSession);
  const [rows, setRows] = useState<RequestRow[] | null>(null);
  const [filter, setFilter] = useState("all");
  const [error, setError] = useState("");
  const [busy, setBusy] = useState<string | null>(null);
  const [reasons, setReasons] = useState<Record<string, string>>({});
  const [menu, setMenu] = useState(false);
  const refresh = useCallback(async () => {
    const { requests } = await workspaceApi<{ requests: RequestRow[] }>("/api/mentorship");
    setRows(requests);
  }, []);

  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    workspaceApi<{ requests: RequestRow[] }>("/api/mentorship", "GET", undefined, signal)
      .then(({ requests }) => { if (!signal.aborted) setRows(requests); })
      .catch((error: Error) => { if (!signal.aborted) setError(error.message); });
    return () => controller.abort();
  }, []);

  async function decide(row: RequestRow, status: string) {
    setBusy(row.id);
    setError("");
    try {
      await workspaceApi("/api/mentorship", "PATCH", { requestId: row.id, status, reason: reasons[row.id] });
      await Promise.all([refresh(), refreshMentorshipCache()]);
    } catch (error) {
      setError(error instanceof Error ? error.message : "Unable to update request.");
    } finally {
      setBusy(null);
    }
  }

  return <div className="min-h-screen bg-[#FAFAFA] flex">
    <AppSidebar className="hidden lg:flex" />
    {menu && <div className="fixed inset-0 z-50 bg-black/40 lg:hidden"><AppSidebar onCloseMobile={() => setMenu(false)} /></div>}
    <div className="flex-1 min-w-0">
      <AppHeader title="Mentorship" subtitle="Requests and active connections" onToggleMobileMenu={() => setMenu(!menu)} />
      <main className="max-w-6xl mx-auto p-6 space-y-4">
        <nav aria-label="Request status" className="flex gap-2 flex-wrap">
          {["all", "pending", "accepted", "declined", "cancelled"].map((status) =>
            <button key={status} onClick={() => setFilter(status)} aria-pressed={status === filter}
              className={"rounded-full px-4 py-2 text-xs capitalize border " + (status === filter ? "bg-black text-white" : "bg-white")}>
              {status}
            </button>)}
        </nav>
        {error && <p role="alert" className="rounded-xl border p-3 text-sm">{error}</p>}
        {!rows && !error && <p role="status" className="text-sm">Loading requests…</p>}
        {rows && !rows.some((row) => filter === "all" || row.status === filter) && <div className="bg-white rounded-2xl border p-6 space-y-2">
          <p className="text-sm">No mentorship requests here yet.</p>
          <Link href="/alumni" className="text-sm underline">Explore alumni</Link>
        </div>}
        {rows?.filter((row) => filter === "all" || row.status === filter).map((row) => {
          const outgoing = row.student_id === session.id;
          return <article key={row.id} className="bg-white rounded-2xl border border-[#E7E7E7] p-5 space-y-3">
            <div className="flex justify-between gap-2">
              <h2 className="text-sm font-bold">{outgoing ? row.alumni_name : row.student_name}</h2>
              <span className="text-xs capitalize">{outgoing ? "Outgoing" : "Incoming"} · {row.status}</span>
            </div>
            <p className="text-xs font-semibold">{row.topic}</p>
            <p className="text-sm whitespace-pre-wrap">{row.message}</p>
            {row.reason && <p className="text-xs">{row.reason}</p>}
            {row.history.length > 0 && <details className="text-xs">
              <summary className="cursor-pointer">Request history</summary>
              <ul className="space-y-1 pt-2">{row.history.map((item, index) => <li key={index}>
                {item.status} · {new Date(item.at).toLocaleString()}
              </li>)}</ul>
            </details>}
            {row.status === "pending" && <div className="flex gap-2 flex-wrap">
              {!outgoing && <input aria-label="Optional decline reason" maxLength={500}
                className="border rounded-lg px-3 py-2 text-xs"
                placeholder="Optional decline reason" value={reasons[row.id] ?? ""}
                onChange={(event) => setReasons({ ...reasons, [row.id]: event.target.value })} />}
              {(outgoing ? ["cancelled"] : ["accepted", "declined"]).map((status) =>
                <button key={status} disabled={busy !== null} onClick={() => void decide(row, status)}
                  className="rounded-full px-4 py-2 text-xs border bg-[#090909] text-white">
                  {status === "cancelled" ? "Cancel request" : status === "accepted" ? "Accept" : "Decline"}
                </button>)}
            </div>}
            {row.conversation_id && <Link className="text-xs underline" href={"/messages?conversationId=" + row.conversation_id}>Open conversation</Link>}
          </article>;
        })}
      </main>
    </div>
  </div>;
}
