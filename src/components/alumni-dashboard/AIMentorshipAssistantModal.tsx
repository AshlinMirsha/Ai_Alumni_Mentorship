"use client";

import Link from "next/link";
import { Sparkles, X } from "lucide-react";
import { Button } from "@/components/ui/Button";
import type { Mentorship } from "@/types";

type AssistantTab = "session_prep" | "career_guidance" | "roadmap" | "student_matching" | "summary";

interface AIMentorshipAssistantModalProps {
  isOpen: boolean;
  onClose: () => void;
  activeMentees?: Mentorship[];
  preselectedMentee?: Mentorship | null;
  initialTab?: AssistantTab;
  onInsertAgenda?: (agenda: string) => void;
}

export function AIMentorshipAssistantModal({ isOpen, onClose }: AIMentorshipAssistantModalProps) {
  if (!isOpen) return null;

  return (
    <div className="fixed inset-0 z-50 grid place-items-center bg-black/40 p-4"
      role="dialog" aria-modal="true" aria-labelledby="mentor-assistant-title">
      <div className="w-full max-w-md rounded-2xl border border-[#E7E7E7] bg-white shadow-sm">
        <div className="flex items-center justify-between border-b border-[#E7E7E7] p-5">
          <h2 id="mentor-assistant-title" className="flex items-center gap-2 text-sm font-semibold">
            <Sparkles size={16} /> Mentorship Assistant
          </h2>
          <button type="button" aria-label="Close" onClick={onClose} className="rounded-full p-1">
            <X size={18} />
          </button>
        </div>
        <div className="space-y-4 p-5">
          <p className="text-sm text-[#555555]">
            Use the Career Assistant to draft session agendas, mentoring exercises, or career guidance. Leave out private student information.
          </p>
          <Button variant="primary" size="sm" asChild className="rounded-full">
            <Link href="/career-assistant" onClick={onClose}>Open Career Assistant</Link>
          </Button>
        </div>
      </div>
    </div>
  );
}
