# AlumniPath engineering report

## Why the public dashboard failed

Vercel identified `b5da0eb` as the revision behind the production alias. In an isolated checkout of that revision, signed-out requests to both `/alumni` and `/dashboard` returned HTTP 200. The landing CTA already linked to `/alumni`. Its destination was exposed because the deployed revision lacked server-side route protection.

Chromium reproduced the dashboard crash with legacy student state and a custom career goal. React identified `AppSidebar` in the console and reported `The result of getServerSnapshot should be cached to avoid an infinite loop`. The exception was `Maximum update depth exceeded`, with `forceStoreRerender` and `updateStoreInstance` in the stack. The sidebar server snapshot allocated a fresh object during each read. The legacy roadmap store also returned a new empty array for the same custom career goal. The workspace migration in `80932ea` switched these paths to stable snapshots.

The newer revision, `80932ea`, reached Vercel but failed in `/alumni-dashboard` prerendering. The alumni layout called the Supabase server factory before a request-time boundary. The factory threw `Supabase URL and publishable key are required` when Vercel lacked usable configuration. The production alias remained on the older revision. [Failed Vercel build](https://vercel.com/ashlinmirshas-projects/ai-alumni-mentorship/GnCRxQj65NH6YtC2gQnBShwfo2Qt).

## Application changes

| Area | Files and behavior |
| --- | --- |
| Build, dashboard, and auth | `src/lib/supabase/`, `src/proxy.ts`, the workspace layouts, `WorkspaceSession.tsx`, `dashboard-storage.ts`, and the dashboard page. Supabase work runs behind request-time Suspense boundaries. The app uses verified cookie sessions, allowlisted destinations, per-user workspace state, and an explicit retry state for workspace failures. The dashboard uses one workspace response for upcoming events and RSVPs. |
| Directory and profile | `src/app/page.tsx`, the directory and alumni profile screens, `workspace-models.ts`, `alumni-profile-service.ts`, and `/api/auth/profile`. The landing topic links open real directory searches through sign-in. Industry, years of experience, and mentorship availability persist from the profile editor. Recommendation cards are drawn from real, verified, available alumni. The landing page keeps its layout and animations and uses the existing graduation photo in place of artwork containing invented profiles and statistics. |
| Mentorship and messages | The existing API routes and transactional database functions handle incoming and outgoing requests, status changes, notifications, membership, and read receipts. The new compatibility migration preserves legacy requests and links accepted mentorships to scoped conversations. The workspace refreshes unread counts from authorized message and membership events. |
| Career and resume | `/api/assistant/chat`, `/api/career/roadmap`, `/api/career/resume-review`, and their UI and service adapters. The roadmap incorporates completed milestones and saves progress transactionally. Resume processing validates size, format, and DOCX archive limits before analysis. The uploader shows file selection and actual analysis state. AI errors and history failures are displayed to the user. Four unused in-memory mock service adapters were removed. |
| Tests and setup | `tests/workspace.browser.mjs`, `tests/workspace-policies.sql`, `tests/resume-review-ai-gating.test.mjs`, `README.md`, and the package lockfile. The DOCX check uses the ZIP reader already in the dependency tree. |

## Database migrations and security

- `20261214000001_authenticated_workspace.sql` and `20261214000002_mentorship_and_messages.sql` are the existing workspace migrations. They add Auth-linked profiles, preferences, events, RSVPs, notifications, mentorship history, and participant-scoped messaging.
- `20261214000003_data_api_privileges.sql` declares the table privileges needed by Supabase's Data API. Row-level policies still control ownership and membership. Profile role and verification columns are reserved for trusted operations. [Supabase Data API grant change](https://supabase.com/changelog/45329-breaking-change-tables-not-exposed-to-data-and-graphql-api-automatically).
- `20261214000004_skills_and_milestones.sql` adds normalized skills, profile skills, institutions, and roadmap milestones. Historical JSON fields are preserved and synchronized transactionally with the relational rows. Institution-only visibility depends on a trusted institution ID assigned by an operator.
- `20261214000005_legacy_mentorship_history.sql` backfills request history and creates a connection for one accepted request per historical student–alumni pair. Existing peer conversations are reused only when their participants match the pair exactly. Ambiguous or historical conversations retain their existing messages and memberships.
- AI credentials stay server-side. Resume source files and extracted text are excluded from application storage. The application stores structured analyses and their filenames. Provider prompts treat profile fields and extracted resume text as user-supplied data. Redirect validation, origin checks, authenticated route handlers, database policies, and AI request limits apply independently.
- The first live resume review received an empty completion from Nemotron Lightning and a 503 from Gemini. Structured requests now use NVIDIA's documented setting to reserve the output budget for JSON. [NVIDIA Nemotron Lightning configuration](https://docs.nvidia.com/nim/large-language-models/2.0.10/get-started/advanced/get-started-nemotron-3.5-lightning).

## Verification

| Check | Result |
| --- | --- |
| Node.js and clean install | Node.js 22.22.1. The locked dependency install passed from the local npm cache, which reported zero advisories. |
| TypeScript and production build | Passed. The production build also passed with all public Supabase variables blank. |
| Node tests | 80 passed. Includes PDF and DOCX extraction, resume limits, provider fallback and failure handling, redirect validation, and stable empty roadmap snapshots. Tests that stub providers or data stores verify application behavior at those boundaries. |
| Playwright | Signed-out CTA, direct route blocking, and preservation of a directory query passed. A localhost Auth/Data API double was used for incorrect and correct password handling, dashboard load, refresh, workspace retry, and logout. |
| PostgreSQL | The entire migration chain and transactional policy assertions passed on disposable PostgreSQL 18 with Supabase Auth and Storage schema shims and no default table grants. Coverage included role and verification restrictions, institution visibility, duplicate and unauthorized mentorship actions, old request backfill, private conversation membership, read receipts, RSVP and settings persistence, and roadmap progress. |
| Live AI | The local chat and resume endpoints returned genuine NVIDIA NIM results for a synthetic career prompt and fictional PDF and DOCX uploads. The endpoints used a localhost Auth/Data API double for identity and persistence. |
| ESLint | The configured lint command failed with 115 errors and 91 warnings, down from 117 errors and 95 warnings on the baseline. Legacy React effects and explicit `any` account for many of the remaining failures. |
| Hosted staging | Email registration and confirmation for both roles, password recovery, persistence across browsers, and actual Supabase Realtime delivery require a designated staging project and accounts. No production records were modified and the production alias has not been updated. |

## Release and known limits

Follow the database and Vercel setup in the [README](README.md). Apply pending migrations on a staging clone first. Supply the Supabase URL and browser-safe key at Vercel build time, set the deployment’s exact `APP_BASE_URL`, configure confirmation and recovery callbacks and SMTP, and set the server-only service-role and AI provider keys. Rebuild, verify a preview with two staging accounts, then deploy the verified revision.

The mentor recommendations draw from the directory's initial results. Chat responses are sent after generation and persistence. The peer message UI shows the latest 100 messages. In-app notifications are implemented. Email digests, push notifications, and persistent legacy alumni community, opportunity, scheduling, and student-discovery screens remain outside the migrated workflows.
