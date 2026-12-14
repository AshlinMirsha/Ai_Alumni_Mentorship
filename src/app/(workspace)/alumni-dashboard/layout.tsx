import { Suspense, type ReactNode } from "react";
import { redirect } from "next/navigation";
import { AlumniLayout } from "@/components/alumni-dashboard/AlumniLayout";
import { createClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/supabase/config";
import { io } from "next/cache";

async function VerifiedAlumni({ children }: { children: ReactNode }) {
  await io();
  if (!isSupabaseConfigured()) redirect("/login");
  const client = await createClient();
  const { data: { user } } = await client.auth.getUser();
  if (!user) redirect("/login");
  const { data: profile } = await client.from("profiles").select("role").eq("id", user.id).maybeSingle();
  if (profile?.role !== "alumni") redirect("/dashboard");
  return <AlumniLayout>{children}</AlumniLayout>;
}

export default function Layout({ children }: { children: ReactNode }) {
  return (
    <Suspense fallback={<p className="p-8 text-sm">Loading alumni workspace…</p>}>
      <VerifiedAlumni>{children}</VerifiedAlumni>
    </Suspense>
  );
}
