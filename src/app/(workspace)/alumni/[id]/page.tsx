import { Suspense } from "react";
import { notFound, redirect } from "next/navigation";
import { AlumniProfileClient } from "@/components/alumni/AlumniProfileClient";
import { createClient } from "@/lib/supabase/server";
import { isUuid } from "@/lib/auth/network";
import { asAlumni, type DirectoryRow } from "@/lib/workspace-models";

export const metadata = { title: "Alumni profile" };

async function Profile({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const client = await createClient();
  const { data: { user } } = await client.auth.getUser();
  if (!user) redirect("/login");
  const { data, error } = await client.rpc("alumni_directory", { profile_id: id }).maybeSingle();
  if (error) throw new Error("The alumni profile could not be loaded.");
  if (!data) notFound();
  return <AlumniProfileClient alumni={asAlumni(data as DirectoryRow)} />;
}

export default function Page(props: { params: Promise<{ id: string }> }) {
  return <Suspense fallback={<p className="p-8 text-sm">Loading alumni profile…</p>}><Profile {...props} /></Suspense>;
}
