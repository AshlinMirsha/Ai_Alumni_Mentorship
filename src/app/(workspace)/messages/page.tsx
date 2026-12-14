"use client";

import { useState, useCallback, useMemo, useSyncExternalStore, useRef, useEffect, Suspense } from "react";
import { useSearchParams } from "next/navigation";
import Link from "next/link";
import { Users, ShieldCheck } from "lucide-react";
import { AppSidebar } from "@/components/layout/AppSidebar";
import { AppHeader } from "@/components/layout/AppHeader";
import { ConversationList } from "@/components/messages/ConversationList";
import { ConversationView } from "@/components/messages/ConversationView";
import {
  subscribeToDashboardStorage, loadAuthSession, defaultStudentSession,
} from "@/lib/dashboard-storage";
import { getSupabaseClient } from "@/lib/supabase/client";
import { asConversation, workspaceApi, type ConversationRow, type MessageRow } from "@/services/workspace";

const desktopMessageLayout = "(min-width: 1024px)";

function subscribeToDesktopLayout(onChange: () => void) {
  const media = window.matchMedia(desktopMessageLayout);
  media.addEventListener("change", onChange);
  return () => media.removeEventListener("change", onChange);
}

function MessagesQueryHandler({
  onSelectConversation,
  conversations,
}: {
  onSelectConversation: (id: string) => void;
  conversations: { id: string; participantId: string }[];
}) {
  const searchParams = useSearchParams();
  const convId = searchParams.get("conversationId");
  const partId = searchParams.get("participantId");
  const handledRef = useRef<string | null>(null);

  useEffect(() => {
    const requested = convId ? "conversation:" + convId : partId ? "participant:" + partId : null;
    if (requested === handledRef.current) return;
    const match = conversations.find((conversation) =>
      convId ? conversation.id === convId : conversation.participantId === partId);
    if (match) onSelectConversation(match.id);
    if (match || !requested) handledRef.current = requested;
  }, [convId, partId, conversations, onSelectConversation]);

  return null;
}

export default function MessagesPage() {
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);

  const authSession = useSyncExternalStore(
    subscribeToDashboardStorage,
    loadAuthSession,
    () => defaultStudentSession
  );
  const currentUserId = authSession.id || "";
  const [inbox, setInbox] = useState<ConversationRow[]>([]);
  const [thread, setThread] = useState<{ id: string; messages: MessageRow[] } | null>(null);
  const [selectedConvId, setSelectedConvId] = useState<string | null>(null);
  const [searchQuery, setSearchQuery] = useState("");
  const [showMobileChat, setShowMobileChat] = useState(false);
  const desktopLayout = useSyncExternalStore(subscribeToDesktopLayout,
    () => window.matchMedia(desktopMessageLayout).matches, () => false);
  const [error, setError] = useState("");
  const activeRow = inbox.find(({ id }) => id === selectedConvId) ?? inbox[0];
  const activeId = activeRow?.id;

  const loadInbox = useCallback(async (signal?: AbortSignal) => {
    const { conversations } = await workspaceApi<{ conversations: ConversationRow[] }>("/api/messages", "GET", undefined, signal);
    if (!signal?.aborted) setInbox(conversations);
  }, []);

  const loadThread = useCallback(async (id: string, signal?: AbortSignal) => {
    const { messages } = await workspaceApi<{ messages: MessageRow[] }>(
      "/api/messages?" + new URLSearchParams({ conversationId: id }), "GET", undefined, signal,
    );
    if (!signal?.aborted) setThread({ id, messages });
  }, []);

  useEffect(() => {
    if (!currentUserId) return;
    const controller = new AbortController();
    const { signal } = controller;
    const refresh = () => {
      loadInbox(signal).catch((error: Error) => { if (!signal.aborted) setError(error.message); });
    };
    refresh();
    const supabase = getSupabaseClient();
    const channel = supabase.channel("peer-inbox:" + currentUserId)
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "messages" }, refresh)
      .on("postgres_changes", { event: "*", schema: "public", table: "conversation_participants" }, refresh)
      .subscribe((state) => { if (state === "SUBSCRIBED") refresh(); });
    return () => { controller.abort(); void supabase.removeChannel(channel); };
  }, [currentUserId, loadInbox]);

  useEffect(() => {
    if (!activeId) return;
    const controller = new AbortController();
    const refresh = () => {
      loadThread(activeId, controller.signal).catch((error: Error) => {
        if (!controller.signal.aborted) setError(error.message);
      });
    };
    refresh();
    const supabase = getSupabaseClient();
    const channel = supabase.channel("peer-thread:" + activeId)
      .on("postgres_changes", { event: "INSERT", schema: "public", table: "messages", filter: "conversation_id=eq." + activeId }, refresh)
      .subscribe((state) => { if (state === "SUBSCRIBED") refresh(); });
    return () => { controller.abort(); void supabase.removeChannel(channel); };
  }, [activeId, loadThread]);

  const latestIncoming = thread?.id === activeId ? [...(thread?.messages ?? [])].reverse().find((message) => message.sender_id !== currentUserId) : undefined;
  useEffect(() => {
    if ((!desktopLayout && !showMobileChat) || !activeId || !latestIncoming || !activeRow?.unread_count) return;
    const controller = new AbortController();
    workspaceApi("/api/messages", "PATCH", { conversationId: activeId, messageId: latestIncoming.id }, controller.signal)
      .then(() => loadInbox(controller.signal))
      .catch((error: Error) => { if (!controller.signal.aborted) setError(error.message); });
    return () => controller.abort();
  }, [activeId, activeRow?.unread_count, desktopLayout, latestIncoming, loadInbox, showMobileChat]);

  const activeConversation = useMemo(() => activeRow ? asConversation(activeRow,
    thread?.id === activeRow.id ? thread.messages.map((row) => ({
      id: row.id, conversationId: activeRow.id, content: row.content, timestamp: row.created_at,
      senderId: row.sender_id || "", senderName: row.sender_id === currentUserId ? authSession.name : activeRow.participant_name,
      read: Boolean(activeRow.participant_read_at && Date.parse(activeRow.participant_read_at) >= Date.parse(row.created_at)),
    })) : []) : null, [activeRow, authSession.name, currentUserId, thread]);
  const conversations = useMemo(() => inbox.map((row) => asConversation(row)), [inbox]);

  const handleSelect = useCallback((id: string) => {
    setSelectedConvId(id);
    setShowMobileChat(true);
  }, []);

  async function handleSendMessage(conversationId: string, content: string) {
    await workspaceApi("/api/messages", "POST", { conversationId, content });
    void loadThread(conversationId).catch((error: Error) => setError(error.message));
    void loadInbox().catch((error: Error) => setError(error.message));
  }

  return (
    <div className="min-h-screen bg-[#FAFAFA] flex antialiased text-[#090909]">
      {/* App Sidebar (Desktop) */}
      <AppSidebar className="hidden lg:flex" />

      {/* Mobile Sidebar Overlay */}
      {mobileMenuOpen && (
        <div className="fixed inset-0 z-50 bg-black/40 flex lg:hidden">
          <div className="relative w-64 h-full bg-white">
            <AppSidebar onCloseMobile={() => setMobileMenuOpen(false)} />
          </div>
          <div className="flex-1" onClick={() => setMobileMenuOpen(false)} />
        </div>
      )}

      {/* Main Content Area */}
      <div className="flex-1 flex flex-col min-w-0">
        <AppHeader
          onToggleMobileMenu={() => setMobileMenuOpen(true)}
          title="Direct Advisory Messages"
          subtitle="Real-time collegiate mentorship with active alumni and mentees"
        />

        <main className="flex-1 max-w-7xl w-full mx-auto px-4 sm:px-6 lg:px-8 py-6 flex flex-col">
          {/* Header Action Bar */}
          <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 pb-4 mb-4 border-b border-[#E7E7E7]">
            <div className="flex items-center gap-2.5">
              <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-[#F4F4F4] text-[#090909] border border-[#E7E7E7]">
                <ShieldCheck size={12} className="text-[#090909]" />
                Mentorship conversations
              </span>
              <span className="text-xs text-[#737373]">·</span>
              <span className="text-xs font-medium text-[#737373]">
                {conversations.length} Active Conversations
              </span>
            </div>

            <Link
              href="/alumni"
              className="px-3.5 py-1.5 rounded-full bg-white border border-[#E7E7E7] hover:bg-[#F4F4F4] text-xs font-semibold text-[#090909] inline-flex items-center gap-1.5 transition-colors self-start sm:self-auto shadow-xs"
            >
              <Users size={12} />
              <span>Discover Mentors</span>
            </Link>
          </div>

          {error && <p role="alert" className="text-sm p-3">{error}</p>}
          {/* Split Pane Container (Matching Reference 2 bottom half) */}
          <div className="bg-white rounded-2xl border border-[#E7E7E7] shadow-xs flex-1 flex overflow-hidden min-h-[580px] max-h-[780px]">
            {/* Left Column: Conversation List */}
            <div
              className={`w-full lg:w-80 shrink-0 ${
                showMobileChat ? "hidden lg:flex" : "flex"
              } flex-col`}
            >
              <ConversationList
                conversations={conversations}
                selectedId={activeConversation?.id || null}
                onSelect={handleSelect}
                searchQuery={searchQuery}
                onSearchChange={setSearchQuery}
              />
            </div>

            {/* Right Column: Active Conversation */}
            <div
              className={`flex-1 ${
                showMobileChat ? "flex" : "hidden lg:flex"
              } flex-col`}
            >
              <ConversationView
                conversation={activeConversation}
                currentUserId={currentUserId}
                onSendMessage={handleSendMessage}
                onBackMobile={() => setShowMobileChat(false)}
              />
            </div>
          </div>

          <Suspense fallback={null}>
            <MessagesQueryHandler
              onSelectConversation={handleSelect}
              conversations={conversations}
            />
          </Suspense>
        </main>
      </div>
    </div>
  );
}
