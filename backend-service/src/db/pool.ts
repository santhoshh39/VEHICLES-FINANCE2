import pg from "pg";
import { config } from "../config.js";

let pool: pg.Pool | undefined;

export function db(): pg.Pool {
  if (!pool) {
    const cfg = config();
    pool = new pg.Pool({
      connectionString: cfg.DATABASE_URL,
      max: cfg.DATABASE_POOL_MAX,
      ...(cfg.DATABASE_SSL === "true" ? { ssl: { rejectUnauthorized: false } } : {}),
    });
  }
  return pool;
}

/** Run fn inside a transaction; commits on success, rolls back on any throw. */
export async function withTransaction<T>(fn: (client: pg.PoolClient) => Promise<T>): Promise<T> {
  const client = await db().connect();
  try {
    await client.query("BEGIN");
    const result = await fn(client);
    await client.query("COMMIT");
    return result;
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  } finally {
    client.release();
  }
}
