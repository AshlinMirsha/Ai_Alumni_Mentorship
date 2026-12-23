# AlumniPath backend setup and recovery

## What to restore

AlumniPath uses Supabase Auth for email and password sign-in, and `@supabase/ssr` for host-scoped browser session cookies. A PostgreSQL trigger on `auth.users` creates the corresponding `public.profiles` row. The profile supplies the Student or Alumni role. Next.js Proxy and the protected layouts verify users through Supabase before rendering a workspace. Application data lives in PostgreSQL and avatar files live in Supabase Storage.

The repository contains 12 SQL migrations under [supabase/migrations](supabase/migrations). Together they install profiles, company verification, career tools, mentorship, messages, notifications, events, preferences, institutions, normalized skills, and roadmap milestones. The migrations also install foreign keys, indexes, RLS policies, functions, triggers, explicit Data API grants, avatar and private résumé buckets, and Realtime publication membership. There is no separate seed file. Add events and other application content through the project's authorized workflows.

The current recovery target is `qioibkgjjmtulmgxmqsa`. A new Supabase project has its own Auth users, sessions, database, storage, and signing keys. If the old project or a backup is available, plan data and Auth-user migration together so profile IDs still reference the correct Auth IDs. A schema bootstrap creates the structure and backfills profiles for email accounts already present in the target Auth database. Existing roles come only from server-managed Auth app metadata when it is `student` or `alumni`; all other cases default to `student`, and `admin` is never assigned by the backfill. New signup metadata can request only `student` or `alumni`; new alumni remain unverified. The bootstrap does not recover records or uploads from the old project.

## Install the schema on a fresh target

1. Confirm the target reference in the Supabase dashboard. Inspect **Database → Tables**, **Authentication → Users**, and **Storage**. If any AlumniPath schema or buckets already exist, compare the database to the migration history before applying individual missing changes. Take a backup before changing a database with existing application data. The one-time bootstrap stops before schema changes if any AlumniPath table, known function, Auth profile trigger, or required Storage bucket/policy already exists.
2. From the repository root, generate an atomic bundle. The generator reads the original migrations in filename order and runs catalog checks before commit. This also handles the two historical prefixes shared by multiple migration files. Do not rerun this bootstrap against a partially installed schema; reconcile existing deployments using the migration history instead.

   ```sh
   sh scripts/build-backend-recovery.sh > supabase/alumnipath-backend-recovery.sql
   ```

3. Apply the generated SQL through the **SQL Editor** of the confirmed target, or use the project's direct PostgreSQL connection. For IPv4-only networks, use the **Session pooler** connection string from the Supabase **Connect** panel. Use the connection only in a local secret store or gitignored `.env.local`. Database schema changes require a database login with DDL privileges or management access to the target. The application service-role key serves the Data API and is insufficient for this step. [Supabase PostgreSQL connection methods](https://supabase.com/docs/guides/database/connecting-to-postgres)

   ```sh
   node --env-file=.env.local --input-type=module <<'JS'
   import { spawnSync } from "node:child_process";

   if (!process.env.DATABASE_URL) throw new Error("Set DATABASE_URL in .env.local");
   const connection = new URL(process.env.DATABASE_URL);
   if (!["postgres:", "postgresql:"].includes(connection.protocol)) {
     throw new Error("DATABASE_URL must be a PostgreSQL connection URL");
   }
   const result = spawnSync("psql", ["-X", "-v", "ON_ERROR_STOP=1", "-f",
     "/tmp/alumnipath-backend-recovery.sql"], {
     env: {
       PATH: process.env.PATH,
       PGHOST: connection.hostname,
       PGPORT: connection.port || "5432",
       PGDATABASE: decodeURIComponent(connection.pathname.slice(1)) || "postgres",
       PGUSER: decodeURIComponent(connection.username),
       PGPASSWORD: decodeURIComponent(connection.password),
       PGSSLMODE: connection.searchParams.get("sslmode") || "require",
     },
     stdio: "inherit",
   });
   if (result.error) throw result.error;
   process.exitCode = result.status ?? 1;
   JS
   ```

4. Check for `AlumniPath backend verification passed`. You can independently rerun [supabase/verify-backend.sql](supabase/verify-backend.sql) in SQL Editor. It checks the schema, RLS, profile trigger and backfill, grants, buckets, and publication membership. Use [tests/workspace-policies.sql](tests/workspace-policies.sql) only on a disposable or staging database. It creates transactional test data and rolls back.

## Set environment variables and allowed URLs

| Setting | Local | Vercel Production |
| --- | --- | --- |
| `APP_BASE_URL` | `http://localhost:3000` | `https://ai-alumni-mentorship-orpin.vercel.app` |
| `NEXT_PUBLIC_SUPABASE_URL` | Development or confirmed recovery project's API origin | Confirmed production project's API origin |
| `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | Publishable key for that project | Publishable key for that project |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Optional legacy alternative to the publishable key | Optional legacy alternative to the publishable key |
| `SUPABASE_SERVICE_ROLE_KEY` | Server-side features such as AI rate limits and administration | Same project, stored as a sensitive server-side variable |
| `DATABASE_URL` | Used by PostgreSQL setup and verification | Stored separately for database operations |

Copy [.env.example](.env.example) to `.env.local` when starting a clean checkout. The example also lists optional AI, admin, audit, and browser test variables. Avoid mixing keys from different Supabase projects. On Vercel, scope values to the intended environment before building because the `NEXT_PUBLIC_` settings are included in the browser bundle at build time. A preview that needs authentication requires its exact origin and matching Supabase settings. [Vercel environment variables](https://vercel.com/docs/environment-variables)

In **Authentication → URL Configuration**, set the Site URL to the actual public application origin. Allow the exact callback paths for the hosts you use:

- `http://localhost:3000/api/auth/callback`
- `http://127.0.0.1:3000/api/auth/callback` if you use that address locally
- `https://ai-alumni-mentorship-orpin.vercel.app/api/auth/callback`

The app sends a `next` query for registration and `flow=recovery` for password recovery. Verify that verification emails retain the requested callback query. Enable the email provider and email confirmation, and configure SMTP for real recipients. With the default PKCE templates, open the link in the same browser and hostname that started signup or recovery. Sessions are scoped to the browser host and to the Supabase project. [Supabase redirect URL configuration](https://supabase.com/docs/guides/auth/redirect-urls)

## Verify real sign-in

1. Register one Student and one Alumni Mentor. Confirm both emails. Verify that each email account has a profile with the same UUID and that the profile roles are `student` and `alumni`. New alumni start private and unverified. Alumni verification is a separate operator action.
2. Sign out and sign back in for each role. Click **Continue to Workspace**, refresh, and open the dashboard directly in the same browser. The Student dashboard is `/dashboard` and the Alumni dashboard is `/alumni-dashboard`. Opening the Alumni dashboard as a Student returns to the Student dashboard.
3. Sign out and verify that direct dashboard navigation returns to login. Try an invalid password and verify the app rejects it without creating an authenticated browser session.
4. On a disposable Supabase stack with email confirmations and Mailpit, run the complete browser test:

   ```sh
   TEST_APP_ORIGIN=http://localhost:3000 \
   AUTH_TEST_MAILPIT_URL=http://127.0.0.1:54324 \
   node --test tests/auth.browser.mjs
   ```

5. Verify the same sign-in flow on a Vercel preview before promoting the configuration and build. The production domain must have its own exact origin. A 503 during sign-in means the deployment or database still needs configuration. A successful build alone does not verify sign-in.

## Why the redirect failed

The local server originally used the Vercel production origin in `APP_BASE_URL`, so the mutation route rejected requests from localhost before it contacted Supabase. After correcting the origin, a real login issued session-cookie chunks, but Proxy's local JWT expiry check rejected them while Supabase's live user check accepted the same session. Proxy now uses the same authoritative user check as the workspace. The new project also lacked the AlumniPath schema. Login now requires a valid database role before it displays the workspace link, so a missing profile or database error does not appear as a successful login.
