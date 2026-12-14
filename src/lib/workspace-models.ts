import type { Alumni, RecommendedAlumni, Skill, Student, UserSettings } from "@/types";
import { currentStudent, defaultAlumniUser, initialUserSettings } from "@/lib/workspace-defaults";

type Text = string | null | undefined;

export interface ProfileRow {
  id: string;
  email: string;
  full_name: string;
  role: string;
  institution?: Text;
  university?: Text;
  department?: Text;
  academic_year?: Text;
  graduation_year?: number | null;
  headline?: Text;
  avatar_url?: Text;
  current_role?: Text;
  current_company?: Text;
  industry?: Text;
  years_experience?: number | null;
  desired_role?: Text;
  career_goals?: unknown;
  technical_skills?: unknown;
  interests?: unknown;
  projects?: unknown;
  bio?: Text;
  verification_status?: Text;
  profile_visibility?: UserSettings["privacy"]["profileVisibility"];
  available_for_mentorship?: boolean;
  show_linkedin?: boolean;
  created_at?: Text;
}

export interface DirectoryRow {
  id: string;
  full_name: string;
  headline: Text;
  avatar_url: Text;
  current_role: Text;
  current_company: Text;
  institution: Text;
  department: Text;
  graduation_year: number | null;
  industry: Text;
  location: Text;
  years_experience: number | null;
  verified: boolean;
  available: boolean;
  bio: Text;
  linkedin_url: Text;
  skills: unknown;
  experience: Alumni["detailedWorkExperience"];
  education: Alumni["detailedEducation"];
}

function names(input: unknown): string[] {
  if (typeof input === "string") return input.trim() ? [input.trim()] : [];
  if (!Array.isArray(input)) return [];
  return input.map((item) => typeof item === "string" ? item : item?.name || item?.title)
    .filter((name): name is string => typeof name === "string" && Boolean(name.trim()));
}

function skills(input: unknown): Skill[] {
  return names(input).map((name, index) => ({ id: String(index), name }));
}

export function asStudent(row: ProfileRow): Student {
  const careerGoals = names(row.career_goals);
  return {
    ...currentStudent,
    id: row.id, userId: row.id, name: row.full_name, email: row.email,
    avatar: row.avatar_url || undefined, headline: row.headline || "",
    university: row.institution || row.university || "", department: row.department || "",
    graduationYear: row.graduation_year ?? 0, academicYear: row.academic_year || "",
    careerGoal: row.desired_role || careerGoals[0] || "", careerGoals,
    skills: skills(row.technical_skills), bio: row.bio || "", projects: names(row.projects),
    interests: names(row.interests).map((name, index) => ({ id: String(index), name })),
  };
}

export function asAlumni(row: DirectoryRow): Alumni {
  return {
    ...defaultAlumniUser, id: row.id, userId: row.id, name: row.full_name,
    headline: row.headline || "", company: row.current_company || "", role: row.current_role || "",
    avatar: row.avatar_url || undefined, department: row.department || "",
    graduationYear: row.graduation_year ?? 0, industry: row.industry || undefined,
    university: row.institution || undefined, location: row.location || "",
    yearsOfExperience: row.years_experience ?? undefined, isVerified: row.verified,
    mentorshipAvailability: row.available ? "available" : "unavailable",
    skills: skills(row.skills), bio: row.bio || "", linkedinUrl: row.linkedin_url || undefined,
    detailedWorkExperience: Array.isArray(row.experience) ? row.experience : [],
    detailedEducation: Array.isArray(row.education) ? row.education : [],
  };
}

export function ownAlumni(row: ProfileRow): Alumni {
  return {
    ...defaultAlumniUser,
    id: row.id, userId: row.id, name: row.full_name, email: row.email,
    avatar: row.avatar_url || undefined, company: row.current_company || "", role: row.current_role || "",
    department: row.department || "", graduationYear: row.graduation_year ?? 0,
    university: row.institution || undefined, headline: row.headline || "", bio: row.bio || "",
    industry: row.industry || undefined, yearsOfExperience: row.years_experience ?? undefined,
    skills: skills(row.technical_skills), isVerified: row.verification_status === "verified",
    mentorshipAvailability: row.available_for_mentorship ? "available" : "unavailable",
  };
}

export function recommendations(student: Student, alumni: Alumni[]): RecommendedAlumni[] {
  const target = student.careerGoal?.trim().toLowerCase();
  const relevant = new Set([...student.skills, ...student.interests].map(({ name }) => name.toLowerCase()));
  return alumni.filter((mentor) => mentor.isVerified && mentor.mentorshipAvailability === "available" && mentor.id !== student.id)
    .flatMap((mentor) => {
      const shared = mentor.skills.filter(({ name }) => relevant.has(name.toLowerCase()));
      const title = Boolean(target && mentor.role.toLowerCase().includes(target));
      if (!shared.length && !title) return [];
      return [{
        ...mentor,
        experienceYears: mentor.yearsOfExperience ? String(mentor.yearsOfExperience) + " years" : "",
        matchExplanation: [title ? "Works in your target role" : "", shared.length ? "Shared skills or interests: " + shared.map(({ name }) => name).join(", ") : ""]
          .filter(Boolean).join(". "),
        relevantSkills: shared.length,
        exactRole: Number(title),
      }];
    }).sort((a, b) => b.exactRole - a.exactRole || b.relevantSkills - a.relevantSkills);
}

export function mergeSettings(row: ProfileRow, saved: Partial<UserSettings> | null): UserSettings {
  const student = asStudent(row);
  return {
    account: { email: row.email, role: row.role === "alumni" ? "alumni" : "student", accountCreatedAt: row.created_at ?? "" },
    profile: { name: row.full_name, department: student.department, academicYear: student.academicYear || "",
      graduationYear: student.graduationYear, bio: student.bio, headline: student.headline },
    careerPreferences: { ...initialUserSettings.careerPreferences, ...saved?.careerPreferences, targetRole: student.careerGoal || "" },
    notificationPreferences: { ...initialUserSettings.notificationPreferences, ...saved?.notificationPreferences },
    privacy: { ...initialUserSettings.privacy, ...saved?.privacy, showEmail: false,
      profileVisibility: row.profile_visibility || "private", showLinkedIn: Boolean(row.show_linkedin),
      mentorshipAvailability: row.available_for_mentorship ? "open"
        : saved?.privacy?.mentorshipAvailability === "busy" ? "busy" : "closed" },
    appearance: { ...initialUserSettings.appearance, ...saved?.appearance },
  };
}
