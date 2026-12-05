# Cron Log Rotation — Moocker

- **Date:** 2026-12-05
- **Scope:** bound `/var/www/moodledata/cron.log` so it can no longer fill the
  mounted `moodledata` volume, and remove the duplicate cron entry that was
  writing errors into it every minute.
- **Status:** Implemented and validated in this change set.

---

## 1. Context

The image schedules Moodle's CLI cron every minute from `/etc/cron.d/moodle`:

```cron
* * * * * www-data /usr/local/bin/php /var/www/html/admin/cli/cron.php >> /var/www/moodledata/cron.log 2>&1
```

Nothing trimmed that file, so it grew monotonically on the `moodledata` volume —
the same volume the README tells users to back up, which also inflated backups
and could eventually fill the disk (which breaks uploads, sessions and cron).

Two problems were identified:

1. **No rotation at all.** The Dockerfile installed no `logrotate`, no
   `cron.daily` purge, and no size guard.
2. **The job was installed twice, and one copy was broken.** After writing
   `/etc/cron.d/moodle`, the Dockerfile also ran
   `crontab -u www-data /etc/cron.d/moodle`. A *user* crontab has no user
   column, so the literal `www-data` token became part of the command:
   `/bin/sh: www-data: not found` was appended to `cron.log` on every single
   cron tick. `/etc/cron.d` is already parsed by the daemon, so the duplicate
   only ever produced noise.

## 2. Goal

- `cron.log` never grows beyond ~`MAX_MB` + one day of output.
- A predictable 24-hour purge, independent of how much output cron produces.
- History is retained (last N rotations) instead of being destroyed, and the
  archives are readable with plain `docker exec ... cat`.
- No new packages in the image (it is security-scanned and kept minimal).
- Cron keeps working after a rotation (ownership/permissions preserved).
- Existing deployments self-heal on restart (duplicate entry removed).

## 3. Steps

### 3.1 `moodle-cron-logrotate.sh` (new, `/usr/local/bin/` in the image)

POSIX `sh`, no dependencies beyond coreutils:

- Reads optional overrides from `/etc/moodle-cron.conf` (written by the
  entrypoint) because `/etc/cron.d` jobs do **not** inherit the container env.
- `LOG_FILE` = `MOODLE_CRON_LOG` (default `/var/www/moodledata/cron.log`),
  `MAX_MB` = `MOODLE_CRON_LOG_MAX_MB` (default `10`),
  `KEEP` = `MOODLE_CRON_LOG_KEEP` (default `3`).
- No argument → rotate only when `size >= MAX_MB`; `--force` → rotate always.
- No-op for a missing or empty log (no empty archive churn).
- Drops the oldest archive, shifts `cron.log.N-1 → N`, `cron.log → cron.log.1`,
  then **truncates in place** (`: >`) so ownership and mode stay with
  `www-data` and the `>>` (O_APPEND) writer keeps appending safely.
- Writes a one-line marker into the fresh log so the purge point is visible.

### 3.2 `Dockerfile`

```dockerfile
COPY moodle-cron-logrotate.sh /usr/local/bin/moodle-cron-logrotate.sh
RUN chmod +x /usr/local/bin/moodle-cron-logrotate.sh

RUN printf '%s\n' \
      '* * * * * www-data /usr/local/bin/php /var/www/html/admin/cli/cron.php >> /var/www/moodledata/cron.log 2>&1' \
      '7 * * * * www-data /usr/local/bin/moodle-cron-logrotate.sh' \
      '15 3 * * * www-data /usr/local/bin/moodle-cron-logrotate.sh --force' \
    > /etc/cron.d/moodle \
    && chmod 0644 /etc/cron.d/moodle
```

`crontab -u www-data /etc/cron.d/moodle` was removed (see §1.2).

Schedule rationale:

| Entry | Purpose |
|---|---|
| `* * * * *` | Moodle cron (unchanged) |
| `7 * * * *` | Hourly size check — caps a log that explodes within a day |
| `15 3 * * *` | Forced daily purge (03:15 container time, UTC by default) |

A rotation never overlaps the `:00` cron minute.

### 3.3 `moodle-entrypoint.sh`

- Writes `/etc/moodle-cron.conf` from `MOODLE_CRON_LOG*` when set, so the
  `cron.d` job sees the same values as the container.
- Prints the effective policy in the startup banner.
- Strips `admin/cli/cron.php` from `www-data`'s user crontab when an older
  image left the broken duplicate behind (`crontab -r` when nothing else is
  scheduled). Guarded with `|| true` so `set -e` cannot abort startup.

### 3.4 `docker/docker-compose.yml`

```yaml
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
```

Bounds the container stdout/stderr (Apache + entrypoint) on the host as well;
Docker's `json-file` driver is unlimited by default.

### 3.5 Docs and hygiene

- `docs/logging.md` — log locations, rotation policy, tunables, day-to-day
  commands, troubleshooting.
- README — overview bullet, env-var rows, logging section, project structure.
- `/docker` standards: `docker/.env.example` added, `docker/.env` untracked and
  added to a new `.gitignore` (which must not list `/docs`, `/plans`,
  `/docker`, `/.github`).

## 4. Validation

Local runs of the script against throwaway files:

| Scenario | Expected | Observed |
|---|---|---|
| 29 B log, no `--force`, default 10 MB | no rotation | no rotation |
| 9.4 MB log, default 10 MB | no rotation | no rotation |
| 11 MB log, default 10 MB | rotate, archive kept | `cron.log.1` = 10.9 MB, `cron.log` = marker |
| 5 × `--force` with `KEEP=3` | exactly `.1 .2 .3` | exactly `.1 .2 .3`, oldest dropped |
| missing log + `--force` | no-op, exit 0 | no-op, exit 0 |
| empty log + `--force` | no-op, exit 0 | no-op, exit 0 |
| `--bogus` | usage, exit 2 | usage, exit 2 |

Container checks (after `docker build` + `docker compose up -d`):

1. `docker exec moodle_app cat /etc/cron.d/moodle` → three lines, no user crontab copy.
2. `docker exec moodle_app crontab -u www-data -l` → empty / no `cron.php`.
3. `docker exec moodle_app sh -c 'dd if=/dev/zero bs=1M count=12 >> /var/www/moodledata/cron.log'`
   then `docker exec moodle_app /usr/local/bin/moodle-cron-logrotate.sh` →
   `cron.log.1` ≈ 12 MB, `cron.log` a few bytes, both `www-data:www-data`.
4. Wait one minute → cron appends to the new `cron.log` again.

## 5. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| Daily `--force` limits history to ~4 days | Low | `MOODLE_CRON_LOG_KEEP` / `MOODLE_CRON_LOG_MAX_MB` are env tunables |
| Truncating while `cron.php` writes | Theoretically interleaved output | O_APPEND makes writes land at EOF; same guarantee as logrotate `copytruncate`. Worst case is a partial line. |
| Archives live in `moodledata` and inflate backups | ~40 MB worst case | Documented; tunable; `docs/logging.md` explains relocating via `MOODLE_CRON_LOG` |
| Broken duplicate cron entry somehow returns | Log noise | Entrypoint strips it on every start; Dockerfile no longer installs it |
| Rotation silently stops if env values are non-numeric | Log grows again | Script sanitises `MAX_MB`/`KEEP` to defaults |
| Users rely on the tracked `docker/.env` | `docker compose` fails without `.env` | `docker/.env.example` + README `cp .env.example .env` step |
