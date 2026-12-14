import { register } from "@/lib/auth/register";

export function POST(req: Request) {
  return register(req, "student");
}
