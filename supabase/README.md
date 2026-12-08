# Supabase database setup for Vehicle Finance ERP

This project already uses PostgreSQL through the Node `pg` driver and SQL migrations. Supabase is also PostgreSQL, so the ERP's existing SQL schema and query layer can be retained. This setup changes the database host to Supabase; it does **not** replace the ERP's current username/password/session authentication with Supabase Auth.

## ERP users versus Supabase Auth users

The ERP login page reads accounts from the application's `public.users` table and accepts a **username** plus password. Supabase Dashboard → Authentication manages a different table, `auth.users`; creating an Auth user does not create an ERP account and will not let that user sign in to the ERP. Likewise, ERP users do not appear in the Supabase Authentication list.

Create and manage ERP accounts through **Administration → Users** in the application. The ERP stores Argon2id password hashes in `public.users`, not readable passwords. `SEED_ADMIN_PASSWORD` is only used by `npm run seed` when `public.users` is empty; it does not add or reset users in an already populated database. After a password is changed in the app, use the new password for the ERP login—the seed value is not kept in sync.

## 1. Create a Supabase project

1. Create a project in the Supabase dashboard.
2. Save the database password securely.
3. Open **Connect** in the project dashboard and select the **Session pooler** connection string for a long-running Node/Express server. Copy the URI. If your deployment supports IPv6, the direct connection URI is also an option.
4. Do not use the browser/anon key as `DATABASE_URL`. The database URI is a server secret.

## 2. Configure the API

1. Copy `backend-service/.env.example` to `backend-service/.env` (`Copy-Item backend-service\\.env.example backend-service\\.env` in PowerShell).
2. Replace `DATABASE_URL` with the exact Supabase Session Pooler URI from the dashboard. Keep the username, host, port and database name exactly as provided. URL-encode special characters in the password.
3. Set `DATABASE_SSL=true`.
4. Set a strong `SEED_ADMIN_PASSWORD` that meets the app's password policy, and generate a persistent encryption key with `openssl rand -base64 32` for `FIELD_ENCRYPTION_KEY`.
5. Never commit `.env` or expose the database URI, database password, encryption key, or any Supabase service-role key to the frontend.

## 3. Apply the schema

For a **new Supabase project with no public application tables**, you can run the consolidated SQL script in Supabase Dashboard → SQL Editor:

[`database/supabase-bootstrap.sql`](../database/supabase-bootstrap.sql)

The script contains all 15 application migrations in order, records them in `schema_migrations`, and refuses to run if public tables or migration history already exist. It does not delete data. Do not run it on an existing ERP database.

For an existing database, or if you prefer the migration runner, run from the monorepo root:

```bash
npm install
npm run migrate
```

The runner applies only the pending numbered SQL files in `database/migrations` and records them in `schema_migrations`. Keep these source migrations in the repository; the application needs them for reproducible schema upgrades.

Then create the first admin only if `users` is empty:

```bash
npm run seed
```

Set `SEED_ADMIN_USERNAME=admin` and a strong `SEED_ADMIN_PASSWORD` in `backend-service/.env` first. The initial login requires changing that password. If users already exist, the seed command skips them; it does not reset or replace an existing user's password. Use the existing admin-user password reset workflow instead.

Use exactly one schema setup method for a new project: the guarded SQL script or `npm run migrate`. Do not run both. Either method preserves data; the SQL script refuses to run when public tables or migration history already exist.

## 4. Run the application

```bash
npm run dev:api
```

In another terminal:

```bash
npm run dev:web
```

For local development, keep `WEB_ORIGIN=http://localhost:5173`. For Vercel, the deployment hostname is added automatically; set `WEB_ORIGIN` only if you also use a custom domain. Add production secrets in Vercel Project → Settings → Environment Variables rather than committing credentials. See [`VERCEL_DEPLOYMENT.md`](../VERCEL_DEPLOYMENT.md).

## Important notes

- Supabase Database is managed PostgreSQL. Existing `pg` queries, transactions, constraints and SQL migrations remain in use.
- The current ERP has its own `users`, password hashes, sessions and two-factor authentication tables/routes. This database-host conversion intentionally preserves that auth design. Supabase Auth migration is a separate change that requires carefully mapping existing users, sessions, password reset and 2FA behavior.
- Supabase Row Level Security (RLS) is not automatically enabled by this change. The API currently connects as a privileged database role and applies its own authorization logic. Do not expose tables directly to browser clients. If you later use Supabase Data API from the frontend, design and test RLS policies first.
- Take a backup before migrating any existing production data. The migration command creates the schema; it does not copy records from an existing PostgreSQL server. Data transfer is a separate `pg_dump`/restore operation.
- The backend SSL option is enabled explicitly with `DATABASE_SSL=true` for Supabase. Keep it false for a local non-SSL PostgreSQL instance.

## Project connection details

Use the connection string shown by your own Supabase Dashboard → Connect page. Prefer the Session Pooler when the direct database host is unreachable from your network. The repository's `.env.example` contains local PostgreSQL placeholders only; never commit your actual Supabase URI, database password, encryption key, or service-role key.

