import type {
  Alumni, DiscoverStudent, MentorshipActivityData, MentorshipSession, Notification,
  Opportunity, CommunityPost, RoadmapStage, Student, UniversityEvent, UserSettings, DemoActivity,
} from "@/types";

export const currentStudent: Student = {
  id: "", userId: "", name: "", university: "", department: "", graduationYear: 0,
  headline: "", bio: "", skills: [], interests: [], careerGoals: [], projects: [],
  profileCompletionPercent: 0,
};
export const defaultAlumniUser: Alumni = {
  id: "", userId: "", name: "", headline: "", company: "", role: "", department: "",
  location: "", graduationYear: 0, skills: [], interests: [], bio: "", workExperience: [],
  education: [], mentorshipAvailability: "unavailable", mentorshipAreas: [],
  responseRate: 0, averageResponseTime: "", totalMentees: 0,
};
export const alumniData: Alumni[] = [];
export const initialRoadmapStages: RoadmapStage[] = [];
export const initialMentorshipActivity: MentorshipActivityData = {
  pendingRequests: [], acceptedMentorships: [], declinedRequests: [],
  completedMentorships: [], recentConversations: [],
};
export const notificationsData: Notification[] = [];
export const studentsData: DiscoverStudent[] = [];
export const initialOpportunities: Opportunity[] = [];
export const initialCommunityPosts: CommunityPost[] = [];
export const initialUpcomingSessions: MentorshipSession[] = [];
export const universityEventsData: UniversityEvent[] = [];
export const demoRecentActivities: DemoActivity[] = [];

export const initialUserSettings: UserSettings = {
  account: { email: "", role: "student", accountCreatedAt: "" },
  profile: { name: "", department: "", academicYear: "", graduationYear: 0, bio: "", headline: "" },
  careerPreferences: { targetRole: "", preferredIndustries: [], preferredSkills: [], mentorshipInterests: [] },
  notificationPreferences: { mentorshipRequests: true, messages: true, careerReminders: false, weeklyDigest: false },
  privacy: { profileVisibility: "private", mentorshipAvailability: "closed", showEmail: false, showLinkedIn: false },
  appearance: { theme: "system", compactMode: false },
};

export interface ProfileCompletionItem {
  id: string;
  label: string;
  points: number;
  completed: boolean;
  hint: string;
}

export interface ProfileCompletionResult {
  percent: number;
  completedCount: number;
  totalCount: number;
  items: ProfileCompletionItem[];
  missingCount: number;
}

export function calculateProfileCompletion(student: Student): ProfileCompletionResult {
  const items: ProfileCompletionItem[] = [
    {
      id: "name",
      label: "Full Name",
      points: 10,
      completed: Boolean(student.name && student.name.trim().length > 0),
      hint: "Your official student name",
    },
    {
      id: "department",
      label: "Academic Department",
      points: 10,
      completed: Boolean(student.department && student.department.trim().length > 0),
      hint: "E.g. Computer Science",
    },
    {
      id: "academicYear",
      label: "Academic Year",
      points: 10,
      completed: Boolean(student.academicYear && student.academicYear.trim().length > 0),
      hint: "E.g. Second Year",
    },
    {
      id: "careerGoal",
      label: "Primary Career Goal",
      points: 15,
      completed: Boolean(
        (student.careerGoal && student.careerGoal.trim().length > 0) ||
          (student.careerGoals && student.careerGoals.length > 0)
      ),
      hint: "Target professional position",
    },
    {
      id: "skills",
      label: "Technical Skills (At least 3)",
      points: 20,
      completed: Boolean(student.skills && student.skills.length >= 3),
      hint: "Add minimum 3 technical proficiencies",
    },
    {
      id: "interests",
      label: "Career Interests",
      points: 10,
      completed: Boolean(student.interests && student.interests.length >= 1),
      hint: "Domains or topics you enjoy",
    },
    {
      id: "projects",
      label: "Portfolio Projects",
      points: 15,
      completed: Boolean(student.projects && student.projects.length >= 1),
      hint: "Add at least 1 highlighted project",
    },
    {
      id: "bio",
      label: "Personal Bio / Summary",
      points: 10,
      completed: Boolean(student.bio && student.bio.trim().length > 10),
      hint: "Short summary of your background & interests",
    },
  ];

  const earnedPoints = items.reduce((sum, item) => (item.completed ? sum + item.points : sum), 0);
  const totalPossible = items.reduce((sum, item) => sum + item.points, 0);
  const percent = Math.min(100, Math.round((earnedPoints / totalPossible) * 100));
  const completedCount = items.filter((i) => i.completed).length;

  return {
    percent,
    completedCount,
    totalCount: items.length,
    missingCount: items.length - completedCount,
    items,
  };
}


export const mentorshipTipsData: import("@/types").MentorshipTip[] = [];
