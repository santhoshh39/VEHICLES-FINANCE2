# Database — PostgreSQL

This project uses PostgreSQL 16. The SQL schema migrations are stored in `migrations/` and are applied by the backend migration runner:

```bash
npm run migrate
```

The local PostgreSQL service is defined in the root `docker-compose.yml`.

**ORM note:** The uploaded project currently uses the `pg` PostgreSQL driver and SQL migrations. It does not currently include Prisma ORM or a Prisma schema. Prisma has not been added automatically because converting an existing database layer requires a deliberate schema and query migration.
