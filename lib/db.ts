import { Pool } from 'pg';

/**
 * Single-pool architecture.
 *
 * Atlas talks to ONE Postgres: atlas-db (in the docker container, env var
 * APP_DATABASE_URL). atlas-db contains three schemas:
 *
 *   atlas      — our writable state (users, sessions, audit_log, prefs,
 *                pincode_directory). Read/write here.
 *   analytics  — materialized views (mv_pincode_summary, mv_pincode_city,
 *                mv_unified_demand, etc.). Read-only at the app layer;
 *                refreshed by a scheduled job.
 *   src        — postgres_fdw foreign tables mirroring the operational
 *                LabStack DB ("Lab", "Provider", "Order", "Profile", ...).
 *                Atlas reads from these transparently; the actual rows live
 *                in the source DB, which is never written to.
 *
 * The DB has search_path = analytics, atlas, src, public set, so unqualified
 * names like `mv_pincode_summary` or `"Lab"` resolve correctly without the
 * app having to schema-qualify every query.
 *
 * Legacy helpers `appQuery` / `appQueryOne` and the named pools `sourceDb` /
 * `appDb` are kept as aliases so no call site needs to change.
 */

const URL =
  process.env.APP_DATABASE_URL ??
  process.env.DATABASE_URL ??
  process.env.SOURCE_DATABASE_URL; // legacy single-DB dev fallback

if (!URL) {
  throw new Error(
    'APP_DATABASE_URL must be set (it points at atlas-db). ' +
      'SOURCE_DATABASE_URL is used only by atlas-db init for FDW.',
  );
}

const globalForPg = global as unknown as { pgPool?: Pool };

/**
 * Pool sizing.
 *
 * max was 10, which sounds generous until you count what one page asks for.
 * The Overview fans out into nine parallel queries in a single Promise.all,
 * and twenty-one pages are force-dynamic, so every navigation is real work
 * against the analytics views. Two people loading the dashboard at once want
 * more than ten connections between them, and pg queues the rest.
 *
 * Queuing is not the problem. Queuing with no deadline is: pool.query() waits
 * for a free client forever by default, so a saturated pool does not fail, it
 * hangs — the request sits there until something frees up, which is why a
 * sign-in could appear dead and then suddenly succeed. connectionTimeoutMillis
 * turns that into an error somebody can see and report.
 *
 * statement_timeout is the matching backstop on the other side: a query that
 * has gone wrong releases its connection instead of holding one of the pool's
 * slots until the process restarts. Thirty seconds is well past the slowest
 * page and nowhere near forever. It does not touch the nightly refresh, which
 * runs as psql in the atlas-refresh container and never borrows this pool.
 */
export const pool =
  globalForPg.pgPool ??
  new Pool({
    connectionString: URL,
    max: 20,
    idleTimeoutMillis: 30_000,
    connectionTimeoutMillis: 10_000,
    statement_timeout: 30_000,
  });

// A pool error with no listener is an unhandled 'error' event, which takes the
// whole Node process down — losing every in-flight request, not just the one
// whose connection dropped.
pool.on('error', (err) => {
  console.error('[db] idle client error:', err.message);
});

if (process.env.NODE_ENV !== 'production') {
  globalForPg.pgPool = pool;
}

// Aliases kept for the legacy two-pool API. They all point at the same pool.
export const sourceDb = pool;
export const appDb = pool;

export async function query<T = any>(text: string, params?: any[]): Promise<T[]> {
  const res = await pool.query(text, params);
  return res.rows as T[];
}

export async function queryOne<T = any>(text: string, params?: any[]): Promise<T | null> {
  const rows = await query<T>(text, params);
  return rows[0] ?? null;
}

export async function appQuery<T = any>(text: string, params?: any[]): Promise<T[]> {
  const res = await pool.query(text, params);
  return res.rows as T[];
}

export async function appQueryOne<T = any>(text: string, params?: any[]): Promise<T | null> {
  const rows = await appQuery<T>(text, params);
  return rows[0] ?? null;
}
