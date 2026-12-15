# AlumniPath

AlumniPath connects students with alumni for career mentorship. The landing page and workspace use Next.js 16 App Router, React, TypeScript, Tailwind CSS, and Lucide. Supabase Auth manages email/password sessions. PostgreSQL stores profiles, mentorship requests and history, connections, messages and read receipts, events and RSVPs, in-app notifications, career roadmaps, AI chat history, resume analyses, and preferences.

## Run locally

Use Node.js 22 or newer and npm. Next.js 16.5.1 requires Node.js 20.9, and the installed Supabase client raises the project minimum to Node.js 22.

```sh
npm ci
cp -n .env.example .env.local
```

Set `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` in `.env.local`. Projects with a legacy anon key can set `NEXT_PUBLIC_SUPABASE_ANON_KEY`. Keep `APP_BASE_URL=http://localhost:3000` for local development, or use the exact origin and port you open in the browser. The development server supports `127.0.0.1` on the configured loopback port as well. Use the same hostname throughout a sign-in or email confirmation flow so the session cookies are available. The service-role key belongs exclusively in server environment settings. AI history, the shared rate limiter, extended-profile writes, and administrative endpoints use it. Apply the migrations and configure Auth on a development project, then run `npm run dev`.

## Database and Auth setup

The historical migration filenames reuse two version prefixes. On a **new development or staging project**, apply the SQL files in filename order through a direct PostgreSQL connection. Export `DATABASE_URL` in your shell using the project's database connection credentials before running these commands. The historical migrations establish the base schema. The `20261214` migrations reconcile profiles, add workspace and networking features, grant explicit Data API permissions, normalize skills and milestones, and connect historical accepted requests to private conversations.

```sh
for migration in supabase/migrations/*.sql; do
  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 --single-transaction -f "$migration" || exit 1
done
```

For an existing deployment, compare its schema and migration history with the repository on a staging clone. Apply only unapplied migrations in filename order. The migrations preserve historical rows and deactivate three fixture verification codes. Review verified accounts linked to those codes. Legacy prototype credentials have no Supabase session. Those users can register using Supabase Auth, or recover a password if they already have a Supabase account.

In Supabase Authentication, enable the Email provider and email confirmation. Set the **Site URL** to the application origin. Allow `http://localhost:3000/api/auth/callback` for local development and the corresponding callback for each deployed origin, including the signup `next` and password recovery `flow` query strings where required by your provider configuration. Configure SMTP for your environment. The default PKCE email links use the browser that initiated signup or recovery. For cross-browser confirmation, configure the email template to point to your callback with `token_hash={{ .TokenHash }}` and `type=email` or `type=recovery`. When deriving the link from `{{ .RedirectTo }}`, append these parameters to its existing query string so that the intended destination is preserved. [Supabase password authentication](https://supabase.com/docs/guides/auth/passwords), [redirect URLs](https://supabase.com/docs/guides/auth/redirect-urls).

The Auth trigger creates the corresponding profile idempotently. Alumni begin with an unverified status and a private profile. After independently verifying an alumnus, a trusted operator can update `profiles.verification_status` and `verified_at` through an administrative Supabase connection. For institution-only visibility, create the institution in `institutions` and assign its ID to each independently verified member's `profiles.verified_institution_id`. Self-reported school names do not establish access. Publish events by inserting real event records with `published = true` through an authorized database connection.

## Architecture and operations

- `src/proxy.ts` refreshes Supabase cookies and redirects signed-out users to login with an allowlisted destination. Workspace layouts verify the user at request time. Route handlers verify identity, with PostgreSQL policies and transaction functions enforcing record access.
- `src/app/(workspace)/` contains the protected screens. `src/services/` contains browser-facing adapters, and `src/lib/workspace-models.ts` maps database rows to UI models. Browser storage keeps the theme preference. Workspace data in browser memory is refreshed from the server.
- The alumni directory exposes a scoped set of public-profile fields. Mentorship status transitions and participant creation are transactional. Messaging is limited to the participants of a conversation created on mentorship acceptance. The inbox and thread subscribe to Supabase Realtime.
- `POST /api/ai/chat` and `POST /api/ai/resume-review` use server-side provider configuration and PostgreSQL-backed per-user limits. Configure NVIDIA NIM, Groq (key and model), Gemini, or OpenAI. The chain uses the next configured provider on eligible failures. Chat history and structured resume results are stored. Resume files up to 4 MB are processed with explicit consent. The uploaded file and extracted text stay out of application storage. Scores are AI estimates based on extracted text. The overall rubric weighs relevant skills (30%), achievement and impact (35%), structure and readability (25%), and completeness (10%).
- Career roadmaps use the student's target role, profile and completed milestones. An owner-scoped transaction saves milestone updates. Normalized `roadmap_milestones` and `profile_skills` rows stay synchronized with their historical JSON fields in the same transaction.

## Vercel deployment

1. Apply the pending migrations to a staging Supabase project. Configure confirmation and recovery email, and verify one student account and one alumni account.
2. In Vercel **Project Settings → Environment Variables**, set the Supabase URL and publishable key for the target environment before building. For Production, set `APP_BASE_URL=https://ai-alumni-mentorship-orpin.vercel.app`. For Preview sign-in, use an explicitly configured preview origin and matching staging Supabase settings. Sign-in, registration, password changes, and sign-out require an exact `Origin` header. Set the variables before building a fresh deployment. Add `SUPABASE_SERVICE_ROLE_KEY` and the chosen AI provider key only to server environment settings.
3. Set the matching Supabase Site URL and allowlist that deployment's `/api/auth/callback` URLs for confirmation and recovery. Keep staging and production projects separate.
4. Build the corrected revision as a preview and run the browser smoke tests against it. After verifying the production database migration and environment configuration, deploy the corrected revision. Confirm that the public deployment shows that Git SHA and that the landing CTA reaches sign-in.

The landing page builds without Supabase configuration. Authentication returns a configuration error until the URL and public key are present. The resume limit leaves room for multipart overhead under Vercel's default request limit. [Vercel function limits](https://vercel.com/docs/functions/limitations).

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

With the app running and Supabase configured, run `npm run test:browser`. Use `TEST_APP_ORIGIN` to select the application origin. Set `TEST_STUDENT_EMAIL` and `TEST_STUDENT_PASSWORD` for a dedicated staging student, and `TEST_ALUMNI_EMAIL` and `TEST_ALUMNI_PASSWORD` for a dedicated staging alumni mentor, to enable signed-in dashboard, refresh, and logout tests for both roles. To exercise database policy tests on a disposable project or compatible local PostgreSQL setup after applying migrations, run `psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f tests/workspace-policies.sql`. The SQL test creates test accounts inside a transaction and rolls them back.

On a disposable Supabase stack with email confirmations enabled, set `TEST_APP_ORIGIN` and `AUTH_TEST_MAILPIT_URL` to the application and test mailbox origins, then run `node --test tests/auth.browser.mjs`. The test registers both roles, opens real confirmation emails from Mailpit, and exercises sign-in, **Continue to Workspace**, refresh, direct dashboard access, invalid passwords, and sign-out. It creates accounts in the test database.

## Current limits

- Hosted email delivery and two-account Realtime messaging still need verification on a dedicated staging project. The local AI routes were exercised with the configured NVIDIA provider. See the [engineering report](ENGINEERING_REPORT.md) for the test boundaries.
- Mentor discovery filters for name, role, company, industry, skills, and experience run before database pagination. Display sorting and some existing category facets apply to the visible results.
- Notifications are in-app. Digest email and push delivery are unavailable. The legacy alumni community, opportunity, scheduling, and student-discovery panels do not have persistent workflows in this migration. The mentor assistant opens the provider-backed Career Assistant. The draft helpers call the provider on request.
- Chat responses are returned after generation and persistence. The peer thread UI shows the latest 100 messages. Resume OCR depends on browser runtime support for scanned PDFs.
