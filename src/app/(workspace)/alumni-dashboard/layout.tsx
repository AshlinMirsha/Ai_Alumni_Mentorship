import type { ReactNode } from "react";
import { redirect } from "next/navigation";
import { AlumniLayout } from "@/components/alumni-dashboard/AlumniLayout";
import { createClient } from "@/lib/supabase/server";

export default async function Layout({ children }: { children: ReactNode }) {
  const client = await createClient();
  const { data: { user } } = await client.auth.getUser();
  if (!user) redirect("/login");
  const { data: profile } = await client.from("profiles").select("role").eq("id", user.id).maybeSingle();
  if (profile?.role !== "alumni") redirect("/dashboard");
  return <AlumniLayout>{children}</AlumniLayout>;
}
