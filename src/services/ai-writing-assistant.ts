import { workspaceApi } from "@/services/workspace";

export interface WritingEnhancementResult {
  originalText: string;
  enhancedText: string;
  improvements: string[];
  suggestions: string[];
}

async function enhance(originalText: string, context: string): Promise<WritingEnhancementResult> {
  const { draft } = await workspaceApi<{ draft: string }>("/api/ai/draft", "POST", { originalText, context });
  return {
    originalText, enhancedText: draft,
    improvements: ["Edited for clarity and readability."],
    suggestions: ["Verify all details in this draft before applying it."],
  };
}

export function enhanceOpportunityDescription(draft: string, roleTitle?: string, company?: string) {
  return enhance(draft, ["Opportunity listing", roleTitle, company].filter(Boolean).join(" · "));
}

export function enhanceCommunityPost(draft: string, category?: string) {
  return enhance(draft, ["Community discussion", category].filter(Boolean).join(" · "));
}
