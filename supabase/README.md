# Supabase database setup for Vehicle Finance ERP

This project already uses PostgreSQL through the Node `pg` driver and SQL migrations. Supabase is also PostgreSQL, so the ERP's existing SQL schema and query layer can be retained. This setup changes the database host to Supabase; it does **not** replace the ERP's current username/password/session authentication with Supabase Auth.

## 1. Create a Supabase project

1. Create a project in the Supabase dashboard.
2. Save the database password securely.
3. Open **Connect** in the project dashboard and select the **Session pooler** connection string for a long-running Node/Express server. Copy the URI. If your deployment supports IPv6, the direct connection URI is also an option.
4. Do not use the browser/anon key as `DATABASE_URL`. The database URI is a server secret.

## 2. Configure the API

1. From the repository root, copy `backend-service/.env.supabase.example` to the root `.env` file (`cp backend-service/.env.supabase.example .env`). The backend loads dotenv from the process working directory, which is the repository root for the workspace scripts.
2. Replace `DATABASE_URL` with the exact Supabase Session Pooler URI from the dashboard. Keep the username, host, port and database name exactly as provided. URL-encode special characters in the password.
3. Set `DATABASE_SSL=true`.
4. Set a strong `SEED_ADMIN_PASSWORD` that meets the app's password policy, and generate a persistent encryption key with `openssl rand -base64 32` for `FIELD_ENCRYPTION_KEY`.
5. Never commit `.env` or expose the database URI, database password, encryption key, or any Supabase service-role key to the frontend.

## 3. Apply the existing schema

From the monorepo root:

```bash
npm install
npm run migrate
npm run seed
```

The migration runner applies the numbered SQL files in `database/migrations` in order and records them in `schema_migrations`. `npm run seed` creates the first super-admin and head-office branch only if the `users` table is empty. Run it only after setting a strong `SEED_ADMIN_PASSWORD`.

For a new/empty Supabase project, `npm run migrate` is the intended setup. Do not also paste and execute the same migration files manually, or the migration history may become inconsistent.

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

The Supabase project connection details are prefilled in `backend-service/.env.supabase.example`:

- Host: `db.ekxedchitaidumtkpvyq.supabase.co`
- Port: `5432`
- Database: `postgres`
- User: `postgres`

Copy that example to the repository-root `.env` and replace `YOUR_SUPABASE_DATABASE_PASSWORD` with the database password from your Supabase project. The backend reads `DATABASE_URL`; the individual `DATABASE_HOST`, `DATABASE_PORT`, `DATABASE_NAME`, `DATABASE_USER`, and `DATABASE_PASSWORD` entries are provided for reference. Keep the real `.env` file private and never commit it.

If your network cannot reach the direct database host (for example, due to IPv4-only connectivity), use the Supabase Session Pooler connection string from Dashboard → Connect instead.

