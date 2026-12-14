import { Suspense } from "react";
import type { Metadata } from "next";
import { StudentProfileClient } from "@/components/alumni-dashboard/StudentProfileClient";

interface PageProps {
  params: Promise<{ id: string }>;
}

export const metadata: Metadata = { title: "Student Profile | AlumniPath" };

export default async function StudentProfilePage({ params }: PageProps) {
  const { id } = await params;

  return (
    <Suspense
      fallback={
        <div className="bg-white border border-gray-200 rounded-lg p-10 text-center text-xs text-gray-500 animate-pulse">
          Loading student profile...
        </div>
      }
    >
      <StudentProfileClient studentId={id} />
    </Suspense>
  );
}
