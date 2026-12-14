"use client";

import { useEffect, useState, useSyncExternalStore } from "react";
import Link from "next/link";
import { ArrowRight, CheckCircle2 } from "lucide-react";
import { AppSidebar } from "@/components/layout/AppSidebar";
import { AppHeader } from "@/components/layout/AppHeader";
import { CareerStatsStrip } from "@/components/dashboard/CareerStatsStrip";
import { RecommendedMentorCard } from "@/components/dashboard/RecommendedMentorCard";
import { CareerRoadmapPreview } from "@/components/dashboard/CareerRoadmapPreview";
import { StudentProfileCard } from "@/components/dashboard/StudentProfileCard";
import { CareerOverview } from "@/components/dashboard/CareerOverview";
import { QuickActions } from "@/components/dashboard/QuickActions";
import { EditProfileModal } from "@/components/dashboard/EditProfileModal";
import { AlumniDetailModal } from "@/components/dashboard/AlumniDetailModal";
import {
  alumniData,
  currentStudent,
  initialRoadmapStages,
  initialMentorshipActivity,
  calculateProfileCompletion,
} from "@/lib/workspace-defaults";
import {
  subscribeToDashboardStorage,
  loadStudentProfile,
  loadAllAlumni,
  saveStudentProfile,
  loadRoadmapStages,
  saveRoadmapStages,
  loadMentorshipActivity,
} from "@/lib/dashboard-storage";
import { asStudent, recommendations, type ProfileRow } from "@/lib/workspace-models";
import { workspaceApi } from "@/services/workspace";
import type { WorkspaceData, WorkspaceEvent } from "@/components/auth/WorkspaceSession";
import type { RoadmapStage,
  Student,
  RoadmapStageStatus,
  RecommendedAlumni,
} from "@/types";

export default function DashboardPage() {
  const [mobileMenuOpen, setMobileMenuOpen] = useState(false);

  const student = useSyncExternalStore(
    subscribeToDashboardStorage,
    loadStudentProfile,
    () => currentStudent
  );
  const roadmapStages = useSyncExternalStore(
    subscribeToDashboardStorage,
    loadRoadmapStages,
    () => initialRoadmapStages
  );
  const mentorshipActivity = useSyncExternalStore(
    subscribeToDashboardStorage,
    loadMentorshipActivity,
    () => initialMentorshipActivity
  );

  // Modals & Toast
  const [isEditProfileOpen, setIsEditProfileOpen] = useState(false);
  const [selectedAlumniForDetail, setSelectedAlumniForDetail] = useState<RecommendedAlumni | null>(null);
  const [toastMessage, setToastMessage] = useState<string | null>(null);

  const showToast = (msg: string) => {
    setToastMessage(msg);
    setTimeout(() => {
      setToastMessage(null);
    }, 4000);
  };

  const alumni = useSyncExternalStore(subscribeToDashboardStorage, loadAllAlumni, () => alumniData);
  const recommended = recommendations(student, alumni).slice(0, 2);
  const [events, setEvents] = useState<WorkspaceEvent[]>([]);
  const [eventBusy, setEventBusy] = useState<string | null>(null);

  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    void workspaceApi<WorkspaceData>("/api/workspace", "GET", undefined, signal)
      .then((result) => { if (!signal.aborted) setEvents(result.events); })
      .catch(() => { if (!signal.aborted) setToastMessage("Upcoming events could not be loaded."); });
    void workspaceApi<{ stages: RoadmapStage[] }>("/api/career/roadmap?saved=1", "GET", undefined, signal)
      .then(({ stages }) => { if (!signal.aborted) saveRoadmapStages(stages); })
      .catch(() => { if (!signal.aborted) setToastMessage("Roadmap progress could not be loaded."); });
    return () => controller.abort();
  }, []);

  async function register(event: WorkspaceEvent) {
    setEventBusy(event.id);
    try {
      await workspaceApi("/api/workspace", "PATCH", { action: "event", id: event.id, register: !event.registered });
      setEvents((items) => items.map((item) => item.id === event.id ? { ...item, registered: !item.registered } : item));
    } catch (error) {
      showToast(error instanceof Error ? error.message : "Unable to update RSVP.");
    } finally {
      setEventBusy(null);
    }
  }

  const handleSaveProfile = async (updatedStudent: Student) => {
    try {
      const { profile } = await workspaceApi<{ profile: ProfileRow }>("/api/profile", "PATCH", {
        full_name: updatedStudent.name, department: updatedStudent.department,
        institution: updatedStudent.university, desired_role: updatedStudent.careerGoal || "",
        technical_skills: updatedStudent.skills.map((skill) => skill.name),
        interests: updatedStudent.interests.map((interest) => interest.name),
        academic_year: updatedStudent.academicYear ?? "", bio: updatedStudent.bio, headline: updatedStudent.headline,
      });
      saveStudentProfile(asStudent(profile));
      showToast("Profile updated.");
    } catch (error) {
      showToast(error instanceof Error ? error.message : "Unable to save profile.");
    }
  };

  const handleRoadmapStatusChange = async (stageId: string, newStatus: RoadmapStageStatus) => {
    try {
      const { stages } = await workspaceApi<{ stages: RoadmapStage[] }>("/api/career/roadmap", "PATCH", {
        stageId, status: newStatus, targetRole: student.careerGoal,
      });
      saveRoadmapStages(stages);
      showToast("Milestone updated.");
    } catch (error) {
      showToast(error instanceof Error ? error.message : "Unable to update milestone.");
    }
  };

  const profileCompletion = calculateProfileCompletion(student);
  const connectionsCount =
    mentorshipActivity.acceptedMentorships.length;
  const completedStages = roadmapStages.filter((s) => s.status === "completed").length;
  const unreadMessagesCount =
    mentorshipActivity.recentConversations?.reduce((acc, conv) => acc + (conv.unreadCount || 0), 0) || 0;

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
          title={`Welcome, ${student.name || "Student"}`}
          subtitle={[student.department, student.academicYear].filter(Boolean).join(" · ")}
        />

        {/* Toast Notification */}
        {toastMessage && (
          <div
            role="status"
            aria-live="polite"
            className="fixed bottom-5 right-5 z-50 flex items-center gap-2 px-4 py-2.5 rounded-full bg-[#090909] text-white text-xs shadow-lg border border-[#242424] animate-in fade-in duration-150"
          >
            <CheckCircle2 size={14} className="text-white shrink-0" />
            <span>{toastMessage}</span>
          </div>
        )}

        <main className="flex-1 max-w-7xl w-full mx-auto px-4 sm:px-6 lg:px-8 py-8 space-y-8 pb-16">
          {/* 4 Stat Cards Row (Matching Reference 2) */}
          <CareerStatsStrip
            profilePercent={profileCompletion.percent}
            connectionsCount={connectionsCount}
            roadmapCompletedCount={completedStages}
            roadmapTotalCount={roadmapStages.length}
            unreadMessagesCount={unreadMessagesCount}
            onOpenEditProfile={() => setIsEditProfileOpen(true)}
          />

          {/* Two-Column Grid: Left (Wider) / Right (Sidebar) */}
          <div className="grid grid-cols-1 lg:grid-cols-[minmax(0,1.9fr)_minmax(320px,0.9fr)] gap-8 items-start">
            {/* Left Column */}
            <div className="space-y-8 min-w-0">
              {/* Recommended Alumni For You */}
              <section aria-labelledby="recommended-alumni-title" className="space-y-4">
                <div className="flex items-end justify-between gap-3">
                  <div>
                    <h2
                      id="recommended-alumni-title"
                      className="text-lg sm:text-xl font-bold text-[#090909] tracking-tight"
                    >
                      Recommended Alumni for You
                    </h2>
                    <p className="text-xs text-[#737373] mt-0.5">
                      {student.careerGoal ? `Based on your goal: ${student.careerGoal}` : "Add your skills and career interests to find relevant mentors."}
                    </p>
                  </div>

                  <Link
                    href="/alumni"
                    className="inline-flex items-center gap-1 text-xs font-semibold text-[#090909] hover:underline shrink-0"
                  >
                    <span>View all</span>
                    <ArrowRight size={13} />
                  </Link>
                </div>

                <div className="grid grid-cols-1 md:grid-cols-2 gap-4 sm:gap-5">
                  {!recommended.length && <p className="text-sm text-[#737373]">No matching mentors yet.</p>}
                  {recommended.map((alumni) => (
                    <RecommendedMentorCard
                      key={alumni.id}
                      alumni={alumni}
                      onViewProfile={(selected) => setSelectedAlumniForDetail(selected)}
                    />
                  ))}
                </div>
              </section>

              {/* Career Roadmap Preview */}
              <section aria-label="Career Roadmap Overview">
                <CareerRoadmapPreview
                  stages={roadmapStages}
                  targetCareer={student.careerGoal || ""}
                  onStatusChange={handleRoadmapStatusChange}
                  
                />
              </section>
            </div>

            {/* Right Column */}
            <aside className="space-y-6 min-w-0">
              {/* Your Profile Card */}
              <StudentProfileCard
                student={student}
                onOpenEditProfile={() => setIsEditProfileOpen(true)}
              />

              {/* Your Next Step Card */}
              <CareerOverview
                targetRole={student.careerGoal || ""}
                currentSkills={student.skills.map((s) => (typeof s === "string" ? s : s.name))}
              />

              {/* Quick Access Grid */}
              <QuickActions />
              <div className="bg-white border border-[#E7E7E7] rounded-2xl p-5 space-y-3">
                <h2 className="text-sm font-bold">Upcoming events</h2>
                {events.length === 0 && <p className="text-xs text-[#737373]">No upcoming events.</p>}
                {events.map((event) => <div key={event.id} className="text-xs space-y-1 border-t pt-2">
                  <p className="font-semibold">{event.title}</p>
                  <p>{new Date(event.starts_at).toLocaleString()} {event.location && "· " + event.location}</p>
                  <button className="underline" disabled={eventBusy !== null} onClick={() => void register(event)}>
                    {event.registered ? "Cancel RSVP" : "RSVP"}
                  </button>
                </div>)}
                <Link href="/mentorship" className="block text-xs underline">
                  {mentorshipActivity.pendingRequests.length} pending mentorship requests
                </Link>
              </div>
            </aside>
          </div>
        </main>
      </div>

      {/* Edit Profile Modal Dialog */}
      <EditProfileModal
        isOpen={isEditProfileOpen}
        onClose={() => setIsEditProfileOpen(false)}
        student={student}
        onSave={handleSaveProfile}
        onReset={() => setIsEditProfileOpen(false)}
      />

      {/* Alumni Detail Preview Modal */}
      <AlumniDetailModal
        isOpen={Boolean(selectedAlumniForDetail)}
        onClose={() => setSelectedAlumniForDetail(null)}
        alumni={selectedAlumniForDetail}
      />
    </div>
  );
}
