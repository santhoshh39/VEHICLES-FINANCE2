# Deploy Vehicle Finance ERP to one Vercel project

This configuration serves the React + Vite frontend and the existing Express REST API from **one Vercel project and one public domain**. The Vite build is emitted to the repository-root `public/` directory. The Express app is exposed as a Vercel Function at `/api/*` through `api/[...path].ts`. Existing frontend requests already use relative `/api` URLs, so no frontend API URL change is required.

## What this deployment does

- `/` and frontend routes: React + Vite static SPA.
- `/api/*`: existing Express routers and middleware, running as a Vercel Function.
- PostgreSQL: Supabase, accessed only by the backend using `DATABASE_URL`.
- Existing ERP authentication, SQL schema, migrations, and `pg` query layer are retained. This does not migrate the app to Supabase Auth.

## 1. Push the project to GitHub

Upload the **contents** of this folder to a GitHub repository. Keep `vercel.json`, `api/`, `frontend-service/`, `backend-service/`, `packages/`, and `package-lock.json` at the repository root. Do not set Vercel's Root Directory to either service folder; the project root must be the monorepo root.

## 2. Import into Vercel

1. In Vercel, choose **Add New → Project** and import the repository.
2. Set Root Directory to `./` (repository root).
3. Use the repository's `vercel.json` settings: install command `npm ci`, build command `npm run build`, output directory `public`.
4. If Vercel asks for a framework preset, choose **Other**.
5. Deploy after adding the environment variables below.

## 3. Add Vercel Environment Variables

Add these in Project → Settings → Environment Variables. Use Production and Preview environments as appropriate. Do not put secrets in `VITE_*` variables; they are bundled into browser code.

| Variable | Value |
|---|---|
| `NODE_ENV` | `production` |
| `DATABASE_URL` | Supabase PostgreSQL connection URI (see note below) |
| `DATABASE_SSL` | `true` |
| `DATABASE_POOL_MAX` | `3` |
| `FIELD_ENCRYPTION_KEY` | A persistent Base64 key generated with `openssl rand -base64 32` |
| `SEED_ADMIN_USERNAME` | `admin` or your chosen initial username |
| `SEED_ADMIN_PASSWORD` | A strong password that meets the app's password policy |
| `WEB_ORIGIN` | Optional comma-separated HTTPS origin(s) for custom domains; Vercel deployment hostnames are added automatically |

`WEB_ORIGIN` may be left empty on Vercel if you use the Vercel-provided hostname. If you use a custom domain, set it to the exact origin, for example `https://erp.example.com` (no trailing slash).

### Supabase connection URI

The previously supplied direct connection details are retained in `backend-service/.env.supabase.example`. For serverless deployments, prefer the Supabase **Session pooler** connection URI from Dashboard → Connect when the direct database endpoint is not reachable over IPv4 or you need pooled connections. Copy the complete URI exactly as Supabase displays it; do not guess the pooler hostname or username. URL-encode special characters in the password. The database password must remain a Vercel server-side environment variable.

The direct URI template from the supplied project is:

```text
postgresql://postgres:YOUR_DATABASE_PASSWORD@db.ekxedchitaidumtkpvyq.supabase.co:5432/postgres
```

Replace the password placeholder in Vercel's `DATABASE_URL` value only. Never commit a real password to GitHub.

## 4. Apply database migrations and create the first admin

Do **not** run migrations automatically during every Vercel build. From a trusted local terminal, after creating the repository-root `.env` (copy `backend-service/.env.supabase.example` to `.env`) and setting the same Supabase `DATABASE_URL`, `DATABASE_SSL=true`, `FIELD_ENCRYPTION_KEY`, and `SEED_ADMIN_PASSWORD`, run from the repository root:

```bash
npm ci
npm run migrate
npm run seed
```

Run these once for a new/empty Supabase database. `migrate` creates the schema; `seed` creates the initial super-admin only if no users exist. Back up any existing database before migrating or restoring data.

## 5. Verify after deployment

- Open `https://YOUR-VERCEL-DOMAIN/` and confirm the login screen loads.
- Open `https://YOUR-VERCEL-DOMAIN/api/health`; it should return `{"status":"ok"}`.
- Sign in with the seeded administrator and test a small set of read/write flows.
- Confirm Vercel Function logs show no database, encryption-key, or missing-module errors.

## Important operational notes

- The Vercel Function is serverless. It does not run `server.ts` or call `listen()`; `api/[...path].ts` exports the Express app directly.
- The function uses a small PostgreSQL pool (`DATABASE_POOL_MAX=3`) to reduce connection pressure across warm instances.
- Keep `FIELD_ENCRYPTION_KEY` backed up securely and unchanged. Losing it makes encrypted customer identity values unreadable.
- The current ERP uses its own user/password/session/2FA system. Supabase is the PostgreSQL host, not the authentication provider in this configuration.
- The `scripts/backup.sh` and `scripts/restore.sh` scripts remain available for database backup/recovery.
- Vercel Functions have execution and bundle limits. Long-running exports or jobs should be tested against the plan's function-duration limits.
