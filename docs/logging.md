# Logging

How Moocker writes and rotates logs, and what to do when something looks wrong.

## Log locations

| Log | Path | Written by |
|---|---|---|
| Moodle cron | `/var/www/moodledata/cron.log` (persisted in the `moodledata` volume) | `/etc/cron.d/moodle`, every minute |
| Cron archives | `/var/www/moodledata/cron.log.1` … `cron.log.N` | `moodle-cron-logrotate.sh` |
| Apache access/error | container stdout/stderr (`docker logs moodle_app`) | `apache2-foreground` |
| Entrypoint banner | container stdout (`docker logs moodle_app`) | `moodle-entrypoint.sh` |
| Moodle application events | database (`mdl_logstore_standard_log`) | Moodle logstore |

`cron.log` only captures the CLI output of `admin/cli/cron.php`. Moodle's own
event logging lives in the database, so a trimmed `cron.log` loses no Moodle
history.

## Rotation policy

Applied by `moodle-cron-logrotate.sh`, scheduled from `/etc/cron.d/moodle`:

| Schedule | Command | Effect |
|---|---|---|
| `7 * * * *` (hourly) | `moodle-cron-logrotate.sh` | Rotates as soon as `cron.log` reaches `MOODLE_CRON_LOG_MAX_MB` (default **10 MB**) |
| `15 3 * * *` (daily) | `moodle-cron-logrotate.sh --force` | Rotation every 24 hours regardless of size |

On rotation the oldest archive is dropped and the rest are shifted:

```
cron.log → cron.log.1 → cron.log.2 → cron.log.3 (dropped)
```

`cron.log` is then truncated **in place**, so it stays owned by `www-data` and
the running cron job keeps appending. The new file starts with a marker line:

```
=== cron.log rotated at 2026-12-05T03:15:02Z (previous size: 10485760 bytes) ===
```

Worst case on disk: `MAX_MB × (KEEP + 1)` — **40 MB** with the defaults.

## Configuration

| Variable | Default | Description |
|---|---|---|
| `MOODLE_CRON_LOG_MAX_MB` | `10` | Size (MiB) that triggers an hourly rotation |
| `MOODLE_CRON_LOG_KEEP` | `3` | Number of archives kept (`cron.log.1` … `cron.log.N`) |
| `MOODLE_CRON_LOG` | `/var/www/moodledata/cron.log` | Log path; point it anywhere `www-data` can write |

Set them in `docker/.env` and restart the container. `cron` jobs do not inherit
the container environment, so the entrypoint copies these values into
`/etc/moodle-cron.conf`, which the rotation script sources on every run.

Examples:

```env
# Allow a bigger log, keep a week of history: 10 MB × 8 ≈ 80 MB worst case
MOODLE_CRON_LOG_MAX_MB=10
MOODLE_CRON_LOG_KEEP=7
```

```env
# Keep the log out of moodledata so backups stay small (container-local,
# lost when the container is recreated)
MOODLE_CRON_LOG=/var/log/moodle-cron.log
```

## Day-to-day commands

```bash
# Tail the live cron output
docker exec moodle_app tail -f /var/www/moodledata/cron.log

# See what happened before the last purge
docker exec moodle_app tail -n 100 /var/www/moodledata/cron.log.1

# Disk usage of the log + archives
docker exec moodle_app du -sh /var/www/moodledata/cron.log*

# Rotate now instead of waiting for the daily purge
docker exec moodle_app /usr/local/bin/moodle-cron-logrotate.sh --force

# Confirm the effective schedule
docker exec moodle_app cat /etc/cron.d/moodle
docker exec moodle_app cat /etc/moodle-cron.conf   # only if overrides are set
```

## Troubleshooting

### `cron.log` grows much faster than ~40 KB/day

A healthy instance logs roughly one line per minute. Fast growth means a
repeating error, and rotation will only hide it — look for the pattern first:

```bash
docker exec moodle_app sort /var/www/moodledata/cron.log | uniq -c | sort -rn | head -20
```

Common causes:

| Symptom | Cause / fix |
|---|---|
| `/bin/sh: www-data: not found` | Old image installed the job twice (a system crontab plus a user crontab, which has no user column). Fixed in the image; the entrypoint removes the stale entry on start. |
| `Another cron run is already running` | Previous `cron.php` exceeded a minute (slow DB, huge backup task). Investigate MariaDB performance or raise the interval. |
| Repeating DB connection errors | Check `MOODLE_DATABASE_*` values and that MariaDB is reachable. |
| Repeating PHP deprecation notices | Harmless on PHP 8.5; see `plans/2026-10-23-php-85-upgrade.md`. |

### `cron.log` is empty after a restart

Delete-then-recreate of the container without the `moodledata` volume loses the
log (and everything else in `moodledata`). Keep the volume mounted.

### Rotation is not happening

```bash
docker exec moodle_app sh -c 'ls -l /etc/cron.d/moodle /usr/local/bin/moodle-cron-logrotate.sh'
docker exec moodle_app pgrep -a cron
docker exec moodle_app /usr/local/bin/moodle-cron-logrotate.sh --force
```

If the manual run rotates but the daily job does not, the `cron` daemon is not
running — check `docker logs moodle_app` for the `>>> Starting cron daemon...`
banner.

## Disabling rotation

Set `MOODLE_CRON_LOG_KEEP=1` for a single archive per rotation, or override
`MOODLE_CRON_LOG` to a container-local path so `moodledata` stays clean. Fully
disabling rotation is not supported: an unbounded log on the `moodledata`
volume is what motivated this mechanism.
