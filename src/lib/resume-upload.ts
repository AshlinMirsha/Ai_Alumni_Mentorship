export const MAX_RESUME_SIZE = 4 * 1024 * 1024;

const resumeTypes: Record<string, readonly string[]> = {
  ".pdf": ["application/pdf"],
  ".docx": ["application/vnd.openxmlformats-officedocument.wordprocessingml.document"],
  ".doc": ["application/msword"],
  ".txt": ["text/plain"],
  ".rtf": ["application/rtf", "text/rtf"],
};

export function resumeExtension(file: Pick<File, "name" | "type">): string | null {
  const extension = file.name.match(/\.[a-z]+$/i)?.[0].toLowerCase();
  if (!extension || !Object.hasOwn(resumeTypes, extension)) return null;
  const mime = file.type.toLowerCase();
  return !mime || mime === "application/octet-stream" || resumeTypes[extension].includes(mime) ? extension : null;
}
