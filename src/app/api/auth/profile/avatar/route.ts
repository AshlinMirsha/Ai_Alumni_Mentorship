import { NextResponse } from "next/server";
import { networkError, networkRequest } from "@/lib/auth/network";

const imageTypes = {
  "image/jpeg": { extension: "jpg", matches: (header: Buffer) => header.subarray(0, 3).equals(Buffer.from([0xff, 0xd8, 0xff])) },
  "image/png": { extension: "png", matches: (header: Buffer) => header.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])) },
  "image/webp": { extension: "webp", matches: (header: Buffer) => header.toString("ascii", 0, 4) === "RIFF" && header.toString("ascii", 8, 12) === "WEBP" },
  "image/gif": { extension: "gif", matches: (header: Buffer) => ["GIF87a", "GIF89a"].includes(header.toString("ascii", 0, 6)) },
};

export async function POST(req: Request) {
  const auth = await networkRequest(req);
  if (auth.response) return auth.response;
  if (Number(req.headers.get("content-length")) > 4_300_000) {
    return NextResponse.json({ error: "Choose an image under 4 MB." }, { status: 413 });
  }
  const form = await req.formData().catch(() => null);
  const file = form?.get("avatar");
  if (!(file instanceof File) || file.size === 0 || file.size > 4_194_304) {
    return NextResponse.json({ error: "Choose a non-empty image under 4 MB." }, { status: 400 });
  }
  const type = imageTypes[file.type as keyof typeof imageTypes];
  const bytes = Buffer.from(await file.arrayBuffer());
  if (!type?.matches(bytes)) return NextResponse.json({ error: "Upload a valid JPG, PNG, WebP, or GIF." }, { status: 415 });
  const path = auth.user.id + "/" + crypto.randomUUID() + "." + type.extension;
  const avatars = auth.client.storage.from("avatars");
  const { error } = await avatars.upload(path, bytes, { contentType: file.type });
  return error ? networkError(error) : NextResponse.json({ success: true, avatarUrl: avatars.getPublicUrl(path).data.publicUrl });
}
