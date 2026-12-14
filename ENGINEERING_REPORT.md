# AlumniPath engineering report

## Reproduced failures

- The landing CTA in the checked-out revision already opened `/alumni`. Signed-out HTTP requests to both `/alumni` and `/dashboard` returned 200. The application lacked a server route guard and the prototype trusted browser identity state.
- Playwright reproduced the dashboard exception in the original application with a legacy student session and a custom career goal. The console reported an uncached `getServerSnapshot`, followed by `Error: Maximum update depth exceeded`. The stack included `forceStoreRerender` and `updateStoreInstance`. The sidebar server snapshot allocated a fresh object. The roadmap snapshot returned a new empty array on callback paths that represented the same state.
- Several Supabase integrations coexisted with a separate browser auth flag and a file-backed credential registry. Login could issue fabricated tokens, signup could continue after a rejected request, and older callers sent browser identity headers. The original migration chain also contained an unquoted PostgreSQL keyword, duplicate profile policy definitions, and schema assumptions that failed on a clean database.

## Changes by area

| Area | Files and behavior |
| --- | --- |
| Authentication and routing | `src/proxy.ts`, `src/lib/auth/`, `src/lib/supabase/`, `src/app/api/auth/`, and `src/app/(workspace)/layout.tsx`. Supabase cookie sessions, verified server access, allowlisted destination handling, student and alumni signup, email callback and recovery, sign-out, and profile onboarding. |
| Workspace and networking | `src/app/(workspace)/`, `src/components/auth/WorkspaceSession.tsx`, `src/services/workspace.ts`, and `src/lib/workspace-models.ts`. The dashboard and directory use stored profile data, real mentorship and message counts, events, and empty states. The public-profile projection omits private identity fields. |
| Mentorship and messages | `src/app/api/mentorship/route.ts`, `src/app/api/messages/route.ts`, and the workspace mentorship and messages pages. Transactional decisions, duplicate-request prevention, decision history, participant-only conversation access, authorization on sends, read receipts, and in-app notifications. |
| AI and roadmap | `src/lib/ai/` and `src/app/api/{ai,assistant,career}/`. The provider chain accepts NVIDIA NIM, Groq, Gemini, and OpenAI. Chat turns are persisted atomically. Resume review requires consent and sends extracted text to the configured provider. Roadmap progress updates are database-backed. |
| Setup and dependencies | `.env.example`, `README.md`, `package.json`, and the lockfile. Updated Next.js to 16.5.1 and applied compatible audit fixes. Self-hosted the existing typefaces so builds can run without fetching font assets. |

## Migrations and access controls

- `20261214000001_authenticated_workspace.sql` reconciles historical profile columns, replaces broad profile policies, adds bounded public-profile queries, persists preferences, events, RSVPs and notifications, and adds AI rate limiting and atomic roadmap progress.
- `20261214000002_mentorship_and_messages.sql` introduces request history and mentorship connections. Database functions enforce roles, valid transitions, membership and sender identity. The migration adds message, membership and notification tables to the Realtime publication.
- Historical migration fixes make the sequence executable on an empty database. The new migrations preserve existing records and revoke three intentionally seeded verification codes. No hosted database was changed during implementation.
- The application retains JSON milestone lists in existing roadmap records and profile skill arrays. A separate normalized skill catalog and roadmap milestone table were not introduced. Existing conversation membership records use `conversation_participants`.

## Verification

| Check | Result |
| --- | --- |
| Clean install and dependency audit | `npm ci` passed. npm reported zero advisories for the locked dependency tree at install time. |
| TypeScript, production build, unit tests | Passed. Provider integration tests use stubbed responses and include actual PDF extraction paths. |
| Playwright | Signed-out navigation and direct route protection passed against local Next.js. A separate localhost Auth test double exercised successful login, empty dashboard and refresh, and logout. The test double verifies the application flow only. |
| PostgreSQL | Clean migration sequence and policy assertions passed on PostgreSQL 18 using local Supabase schema shims. Covered profile isolation, permission escalation, duplicate and unauthorized mentorship operations, participant access, read receipts, and third-party isolation. |
| ESLint | The configured lint command failed with 117 errors and 95 warnings, including explicit `any` and React effect rules. |
| Hosted end-to-end | Pending on a dedicated staging project and accounts. Email signup and recovery delivery, production RLS/Realtime delivery between browsers, cross-browser persistence, genuine provider responses, and deployed resume review were not exercised. |

## Staging handoff

1. Follow the database and Auth setup in the [README](README.md). Apply the SQL migration sequence to an empty staging project or reconcile migration history on a staging clone of an existing deployment.
2. Configure the application origin, Supabase keys, SMTP, and callback allowlist. Create a disposable student account and a separately verified alumni account. Publish the alumni profile and set their mentorship availability.
3. Run the staged Playwright smoke test with the student credentials, then exercise signup, recovery, mentorship decisions, messaging and read receipts across two browsers. Configure one LLM provider and verify a chat response and one PDF and DOCX review.
4. Publish any events through an authorized Supabase connection. In-app delivery is implemented. Email digests, push, persistent alumni community/opportunities/scheduling, and student discovery remain outside the implemented workflows.
