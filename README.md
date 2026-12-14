# AlumniPath

AlumniPath connects students with alumni for career mentorship. The landing page and workspace use Next.js 16 App Router, React, TypeScript, Tailwind CSS, and Lucide. Supabase Auth manages email/password sessions. PostgreSQL stores profiles, mentorship requests and history, connections, messages and read receipts, events and RSVPs, in-app notifications, career roadmaps, AI chat history, resume analyses, and preferences.

## Run locally

Use Node.js 22 LTS or newer and npm. Next.js requires Node.js 20.9 or newer, and this repository uses the Node 22 toolchain for verification.

```sh
npm ci
cp .env.example .env.local
npm run dev
```

Set `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, and `APP_BASE_URL` in `.env.local`. Projects with a legacy anon key can set `NEXT_PUBLIC_SUPABASE_ANON_KEY` instead. The service-role key belongs exclusively in server environment settings. It is required for AI history and the shared rate limiter, and for the extended-profile and administrative endpoints that use it. Use a development Supabase project for local testing.

## Database and Auth setup

The historical migration filenames reuse two version prefixes. On a **new development or staging project**, apply the SQL files in filename order through a direct PostgreSQL connection. Export `DATABASE_URL` in your shell using the project's database connection credentials before running these commands. The unchanged and corrected historical migrations establish the base schema. The two `20261214` migrations reconcile the profile schema, restrict access, and add workspace and networking features.

```sh
for migration in supabase/migrations/*.sql; do
  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 --single-transaction -f "$migration" || exit 1
done
```

For an existing deployment, compare its actual schema and migration history with the repository on a staging clone. Apply the unapplied migration files in order, with the base and historical feature tables in place before the two new migrations. The two workspace migrations retain existing rows and disable three historical fixture verification codes. Review already-verified accounts that used fixture codes before allowing them to mentor.

In Supabase Authentication, enable the Email provider and email confirmation. Set the **Site URL** to the application origin. Allow `http://localhost:3000/api/auth/callback` for local development and the corresponding callback for each deployed origin, including the signup `next` and password recovery `flow` query strings where required by your provider configuration. Configure SMTP for your environment. The default PKCE email links use the browser that initiated signup or recovery. For cross-browser confirmation, configure the email template to point to your callback with `token_hash={{ .TokenHash }}` and `type=email` or `type=recovery`. When deriving the link from `{{ .RedirectTo }}`, append these parameters to its existing query string so that the intended destination is preserved. [Supabase password authentication](https://supabase.com/docs/guides/auth/passwords), [redirect URLs](https://supabase.com/docs/guides/auth/redirect-urls).

The Auth trigger creates the corresponding profile idempotently. Alumni begin with an unverified status and a private profile. In Settings, alumni can choose their directory visibility and mentorship availability. After independently verifying an alumnus, a trusted operator can update `profiles.verification_status` and `verified_at` through an administrative Supabase connection. Institution-only visibility requires a trusted shared organization association. Publish events by inserting real event records with `published = true` through an authorized database connection.

## Architecture and operations

- `src/proxy.ts` refreshes Supabase cookies and redirects signed-out users to login with an allowlisted destination. The workspace server layout checks the user again. Route handlers verify identity, with PostgreSQL policies and transaction functions enforcing record access.
- `src/app/(workspace)/` contains the protected screens. `src/services/` contains browser-facing adapters, and `src/lib/workspace-models.ts` maps database rows to UI models. Browser storage keeps the theme preference. Workspace data in browser memory is refreshed from the server.
- The alumni directory exposes a scoped set of public-profile fields. Mentorship status transitions and participant creation are transactional. Messaging is limited to the participants of a conversation created on mentorship acceptance. The inbox and thread subscribe to Supabase Realtime.
- `POST /api/ai/chat` and `POST /api/ai/resume-review` use server-side provider configuration and PostgreSQL-backed per-user limits. Configure NVIDIA NIM, Groq (key and model), Gemini, or OpenAI. The chain uses the next configured provider on eligible failures. Chat history and structured resume results are stored. Resume files and extracted text are processed with explicit consent and are kept out of application storage. Resume feedback is an estimate based on extracted text.
- Career roadmaps are generated from the student's target role and profile context. Milestone changes are saved by an owner-scoped database operation. Existing roadmap rows retain their JSON milestone format.

Set the same environment variables in the Vercel project's settings before deploying. Set `APP_BASE_URL` and the Supabase redirect allowlist for each environment. Apply migrations before serving authenticated traffic. Check the deployment's request-body and execution limits if using large resume files or slow AI providers.

## Verification

```sh
npm ci
npx next typegen
npx tsc --noEmit
npm test
npm run lint
npm run build
npx playwright install chromium
```

With the app running, run `npm run test:browser`. Use `TEST_APP_ORIGIN` to select a port. Set `TEST_STUDENT_EMAIL` and `TEST_STUDENT_PASSWORD` for a dedicated staging student to enable the signed-in dashboard, refresh, and logout test. To exercise database policy tests on a disposable project or compatible local PostgreSQL setup after applying migrations, run `psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f tests/workspace-policies.sql`. The SQL test creates test accounts inside a transaction and rolls them back.

## Current limits

- Hosted email delivery, two-account browser messaging, and live AI responses require a configured staging project and provider accounts. See the [engineering report](ENGINEERING_REPORT.md) for what was exercised locally.
- Mentor discovery filters for name, role, company, industry, skills, and experience run before database pagination. Display sorting and some existing category facets apply to the visible results.
- Notifications are in-app. Digest email and push delivery are unavailable. The legacy alumni community, opportunity, scheduling, and student-discovery panels do not have persistent workflows in this migration. The mentor assistant opens the provider-backed Career Assistant. The draft helpers call the provider on request.
- Chat responses are returned after generation and persistence. The thread UI shows the latest 100 messages. Resume OCR depends on browser runtime support for scanned PDFs.
