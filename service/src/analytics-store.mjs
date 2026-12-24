import { DurableObject } from 'cloudflare:workers';
import { analyticsDays } from './analytics.mjs';

const platforms = ['all','ios','android','web'];
const utcDay = date => date.toISOString().slice(0,10);
const daysAgo = (date,days) => utcDay(new Date(date.getTime()-days*86400000));

export class Analytics extends DurableObject {
  constructor(ctx,env) {
    super(ctx,env);
    this.storage = ctx.storage;
    this.sql = this.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS activity (
        day TEXT NOT NULL, platform TEXT NOT NULL, account TEXT NOT NULL,
        PRIMARY KEY(day,platform,account)
      );
      CREATE TABLE IF NOT EXISTS login (
        day TEXT NOT NULL, platform TEXT NOT NULL, stage TEXT NOT NULL,
        reason TEXT NOT NULL, country TEXT NOT NULL, environment TEXT NOT NULL,
        detail TEXT NOT NULL, code TEXT NOT NULL, status INTEGER NOT NULL,
        identity TEXT NOT NULL, attempts INTEGER NOT NULL,
        PRIMARY KEY(day,platform,stage,reason,country,environment,detail,code,status,identity)
      );
      CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
    `);
  }

  record(event) {
    const now = new Date();
    const day = utcDay(now);
    const {platform,stage,reason,country='',environment='',detail='',changanCode='',httpStatus=0,identity,account} = event;
    this.storage.transactionSync(() => {
      this.sql.exec('INSERT OR IGNORE INTO metadata VALUES (?,?)','firstRecordedAt',now.toISOString());
      if (account) this.sql.exec('INSERT OR IGNORE INTO activity VALUES (?,?,?)',day,platform,account);
      if (stage) {
        this.sql.exec(`INSERT INTO login VALUES (?,?,?,?,?,?,?,?,?,?,1)
          ON CONFLICT DO UPDATE SET attempts=attempts+1`,
          day,platform,stage,reason,country ?? '',environment ?? '',
          detail ?? '',changanCode ?? '',httpStatus ?? 0,identity);
      }
    });
  }

  prune() {
    const cutoff = daysAgo(new Date(),89);
    this.storage.transactionSync(() => {
      this.sql.exec('DELETE FROM login WHERE day < ?',cutoff);
      this.sql.exec('DELETE FROM activity WHERE day < ?',cutoff);
    });
  }

  report(days) {
    if (!analyticsDays.has(days)) throw new Error('Invalid analytics range');
    const now = new Date();
    const from = daysAgo(now,days-1);
    const to = utcDay(now);
    const firstRecordedAt = this.sql.exec('SELECT value FROM metadata WHERE key=?','firstRecordedAt').toArray()[0]?.value ?? null;
    const scope = "day BETWEEN ? AND ? AND (?='all' OR platform=?)";
    const first = (query,...args) => this.sql.exec(query,...args).one();
    const result = {};
    for (const platform of platforms) {
      const args = [from,to,platform,platform];
      const totals = first(`SELECT
        count(DISTINCT nullif(identity,'')) AS uniqueLoginUsers,
        coalesce(sum(CASE WHEN stage='request' THEN attempts END),0) AS codeRequestAttempts,
        coalesce(sum(CASE WHEN stage='request' AND reason='success' THEN attempts END),0) AS codeRequestsSucceeded,
        count(DISTINCT CASE WHEN stage='request' THEN nullif(identity,'') END) AS uniqueRequestUsers,
        count(DISTINCT CASE WHEN stage='request' AND reason='success' THEN nullif(identity,'') END) AS uniqueCodeRecipients,
        coalesce(sum(CASE WHEN stage<>'request' THEN attempts END),0) AS verifyAttempts,
        count(DISTINCT CASE WHEN stage<>'request' THEN nullif(identity,'') END) AS uniqueVerifyUsers,
        coalesce(sum(CASE WHEN stage='verify' AND reason='success' THEN attempts END),0) AS successfulLogins,
        count(DISTINCT CASE WHEN stage='verify' AND reason='success' THEN nullif(identity,'') END) AS uniqueSuccessfulUsers,
        coalesce(sum(CASE WHEN reason<>'success' THEN attempts END),0) AS failedAttempts,
        count(DISTINCT CASE WHEN reason<>'success' THEN nullif(identity,'') END) AS uniqueFailedUsers,
        coalesce(sum(CASE WHEN stage='request' AND reason<>'success' THEN attempts END),0) AS failedRequestAttempts,
        coalesce(sum(CASE WHEN stage<>'request' AND reason<>'success' THEN attempts END),0) AS failedVerifyAttempts,
        count(DISTINCT CASE WHEN stage<>'request' AND reason<>'success' THEN nullif(identity,'') END) AS uniqueFailedVerifyUsers,
        coalesce(sum(CASE WHEN reason<>'success' AND identity='' THEN attempts END),0) AS unattributedFailedAttempts
        FROM login WHERE ${scope}`,...args);
      const failedOnly = first(`SELECT count(*) AS uniqueFailedWithoutSuccessfulLogin FROM (
        SELECT identity FROM login WHERE ${scope} AND identity<>'' GROUP BY identity
        HAVING max(reason<>'success')=1 AND max(stage='verify' AND reason='success')=0
      )`,...args);
      const active = first(`SELECT count(DISTINCT account) AS verifiedActiveAccounts FROM activity WHERE ${scope}`,...args);
      const failures = this.sql.exec(`SELECT stage,reason,country,environment,detail,
        code AS changanCode,status AS httpStatus,sum(attempts) AS attempts,
        count(DISTINCT nullif(identity,'')) AS uniqueUsers,
        coalesce(sum(CASE WHEN identity='' THEN attempts END),0) AS unattributedAttempts
        FROM login WHERE ${scope} AND reason<>'success'
        GROUP BY stage,reason,country,environment,detail,code,status
        ORDER BY attempts DESC,stage,reason,country,environment,detail,code,status`,...args).toArray();
      result[platform] = {...active,...totals,...failedOnly,failures};
    }
    return {from,to,firstRecordedAt,platforms:result};
  }
}
