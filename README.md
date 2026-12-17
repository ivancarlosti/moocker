# Moocker

A Docker-based Moodle training system `v5.3.2` on PHP `8.5.13` with Apache.

<!-- buttons -->
[![Stars](https://img.shields.io/github/stars/ivancarlosti/moocker?label=⭐%20Stars&color=gold&style=flat)](https://github.com/ivancarlosti/moocker/stargazers)
[![Watchers](https://img.shields.io/github/watchers/ivancarlosti/moocker?label=Watchers&style=flat&color=red)](https://github.com/sponsors/ivancarlosti)
[![Forks](https://img.shields.io/github/forks/ivancarlosti/moocker?label=Forks&style=flat&color=ff69b4)](https://github.com/sponsors/ivancarlosti)
[![Downloads](https://img.shields.io/github/downloads/ivancarlosti/moocker/total?label=Downloads&color=success)](https://github.com/ivancarlosti/moocker/releases)
[![GitHub commit activity](https://img.shields.io/github/commit-activity/m/ivancarlosti/moocker?label=Activity)](https://github.com/ivancarlosti/moocker/pulse)
[![GitHub Issues](https://img.shields.io/github/issues/ivancarlosti/moocker?label=Issues&color=orange)](https://github.com/ivancarlosti/moocker/issues)  
[![License](https://img.shields.io/github/license/ivancarlosti/moocker?label=License)](LICENSE)
[![GitHub last commit](https://img.shields.io/github/last-commit/ivancarlosti/moocker?label=Last%20Commit)](https://github.com/ivancarlosti/moocker/commits)
[![Security](https://img.shields.io/badge/Security-View%20Here-purple)](https://github.com/ivancarlosti/moocker/security)
[![Code of Conduct](https://img.shields.io/badge/Code%20of%20Conduct-2.1-4baaaa)](https://github.com/ivancarlosti/moocker?tab=coc-ov-file)
<!-- endbuttons -->

<p align="center">
  <img src="docs/screenshots/dashboard.png" alt="Moocker dashboard running Moodle 5.3.2 on PHP 8.5.13" width="880">
</p>

## Overview

This project provides a production-ready Docker image for Moodle with the following features:

- **PHP 8.5.13** with Apache and Moodle-optimized extensions (`mysqli`, `zip`, `gd`, `intl`, `soap`, `opcache`, `exif`)
- **OPcache** pre-configured with Moodle-recommended values (compiled into the PHP 8.5.13 binary, enabled via INI)
- **PHP limits** tuned: `memory_limit=512M`, `max_execution_time=300`, `post_max_size=50M`, `upload_max_filesize=50M`, `max_input_vars=5000`
- **Automatic entrypoint** that generates `config.php` from environment variables, purges stale caches, runs pending upgrades via CLI, starts the cron daemon, and launches Apache
- **Automatic SSL Proxy detection**: if `MOODLE_URL` uses `https://`, `sslproxy` is enabled automatically, preventing redirect loops behind reverse proxies
- **External database support**: the application expects an accessible MariaDB instance (local or remote), with no bundled database service in compose
- **Moodle cron** runs every minute via the system cron daemon (`cron`) to process background tasks: email delivery, automated backups, notifications, RSS feeds, statistics, and other scheduled jobs
- **Bounded cron log**: `cron.log` is size-checked hourly and force-rotated every 24 hours (10 MB, 3 archives by default) so it can never fill the `moodledata` volume — see [`docs/logging.md`](docs/logging.md)

> The image is automatically published via GitHub Actions to `ghcr.io/ivancarlosti/moocker:latest` whenever a new stable Moodle release is available.

> [!NOTE]
> **Before updating the Docker image (`docker compose pull`), consider backing up your database and filesystem (`moodledata/`) before updating.**
> Running docker compose pull triggers automated entrypoint updates that can modify your database schema and file structures. Taking a quick snapshot of your MariaDB database and filesystem before updating ensures you can easily roll back if any compatibility issues arise.

> [!IMPORTANT]
> **PHP 8.5 upstream support:** Moodle 5.3 is the first branch targeting PHP 8.5
> ([MDL-84684](https://moodle.atlassian.net/browse/MDL-84684)), and that support
> is still being finalised upstream, so some third-party plugins or admin
> screens may emit deprecation notices. For a fully supported runtime, build
> with `--build-arg PHP_VERSION=8.4`; the rationale and validation notes are in
> [`plans/2026-10-23-php-85-upgrade.md`](plans/2026-10-23-php-85-upgrade.md).

## Screenshots

Captured from a real instance by
[`docs/screenshots/generate.sh`](docs/screenshots/generate.sh) using the Boost
theme at 1440×900.

| Login | Dashboard |
|---|---|
| ![Moodle login page](docs/screenshots/login.png) | ![Moodle dashboard](docs/screenshots/dashboard.png) |

| My courses | Demo course |
|---|---|
| ![My courses page](docs/screenshots/courses.png) | ![Course page with seeded activities](docs/screenshots/course.png) |

| Course management | Site administration |
|---|---|
| ![Course management page](docs/screenshots/course-management.png) | ![Site administration page](docs/screenshots/site-admin.png) |

| Plugins overview | Browse list of users |
|---|---|
| ![Plugins overview page](docs/screenshots/plugins.png) | ![Browse list of users page](docs/screenshots/users.png) |

To regenerate them, see
[`docs/screenshots/README.md`](docs/screenshots/README.md). The capture
pipeline is documented in
[`plans/2026-10-23-readme-screenshots.md`](plans/2026-10-23-readme-screenshots.md).

## Prerequisites

- **Docker** and **Docker Compose** v2 installed
- An accessible **MariaDB 11.4+** database (can be local, remote, or in a separate container)

## Building the Image Locally

```bash
docker build -t moocker:local .
```

Both the PHP runtime and the Moodle tag are build arguments:

```bash
docker build \
  --build-arg PHP_VERSION=8.4 \
  --build-arg MOODLE_VERSION=v5.3.2 \
  -t moocker:php84 .
```

| Argument | Default | Description |
|---|---|---|
| `PHP_VERSION` | `8.5.13` | PHP base image tag (`<version>-apache`, Debian-based) |
| `MOODLE_VERSION` | `v5.3.2` | Moodle Git tag, branch or commit to clone |

> PHP's current base images (8.4 and 8.5) compile OPcache into the binary; the
> Dockerfile detects that and only builds the shared OPcache extension when the
> base image does not already provide it, so runtime changes keep working.

## How to Run Locally

All required files are in the `docker` directory.

### 1. Prepare the Database

On your MariaDB server, create the database with the proper encoding:

```sql
CREATE DATABASE moodledb DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
```

### 2. Configure Environment Variables

Go to the `docker` directory, copy the example environment file and adjust it to match your environment:

```bash
cd docker
cp .env.example .env
```

| Variable | Default | Description |
|---|---|---|
| `MOODLE_PORT` | `8080` | Local port to expose Moodle |
| `MOODLE_URL` | `http://localhost:8080` | Public URL of the instance |
| `MOODLE_SSLPROXY` | `true` | Forces SSL proxy mode (auto-detected if `MOODLE_URL` uses `https://`) |
| `DB_HOST` | `host.docker.internal` | MariaDB host |
| `DB_NAME` | `moodledb` | Database name |
| `DB_USER` | `moodleuser` | Database user |
| `DB_PASSWORD` | `moodlepass` | Database password |

> **`host.docker.internal`** automatically resolves to the host machine. If MariaDB is running directly on your machine (outside Docker), keep this value. For a database on another server, use the corresponding IP or domain.

### 3. Start the Container

```bash
docker compose up -d
```

### 4. Access Moodle

Open `http://localhost:8080` in your browser. Installation is fully automatic — the entrypoint generates `config.php` with the `.env` credentials and runs any pending upgrades. No web-based setup is required.

## Using with a Reverse Proxy (Nginx, Traefik, etc.)

To expose Moodle publicly behind a reverse proxy with HTTPS:

1. **Configure `.env`**:
   ```env
   MOODLE_URL=https://mymoodle.example.com
   ```
   The entrypoint automatically detects the `https://` scheme and enables `sslproxy=true`. To disable it, explicitly set `MOODLE_SSLPROXY=false`.

2. **Secure Port Binding**:
   The `docker-compose.yml` already binds the service only to `127.0.0.1:${MOODLE_PORT}:80`. Public access is only possible through the reverse proxy.

3. **Example Nginx configuration**:
   ```nginx
   server {
       listen 80;
       server_name mymoodle.example.com;

       location / {
           proxy_pass http://127.0.0.1:8080;
           proxy_set_header Host $host;
           proxy_set_header X-Real-IP $remote_addr;
           proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
           proxy_set_header X-Forwarded-Proto $scheme;
       }
   }
   ```

4. **SSL Certificates**:
   With HTTPS on the proxy, `sslproxy` is enabled automatically. There is no longer any need to manually edit `config.php` — the entrypoint injects `$_SERVER['HTTPS'] = 'on'` when `sslproxy` is enabled.

## Complete Environment Variables

All variables supported by the container:

| Variable | Required | Default | Description |
|---|---|---|---|
| `MOODLE_DATABASE_TYPE` | No | `mariadb` | Database type |
| `MOODLE_DATABASE_HOST` | Yes | `db` | Database host |
| `MOODLE_DATABASE_NAME` | Yes | `moodle` | Database name |
| `MOODLE_DATABASE_USER` | Yes | `moodleuser` | Database user |
| `MOODLE_DATABASE_PASSWORD` | Yes | `moodlepass` | Database password |
| `MOODLE_URL` | No | `http://localhost:8080` | Public Moodle URL |
| `MOODLE_SSLPROXY` | No | auto | Forces `sslproxy` (`true`/`false`). If unset, auto-detected from the URL scheme |
| `MOODLE_CRON_LOG_MAX_MB` | No | `10` | Size (MiB) at which `cron.log` is rotated by the hourly check |
| `MOODLE_CRON_LOG_KEEP` | No | `3` | Number of rotated `cron.log` archives kept |
| `MOODLE_CRON_LOG` | No | `/var/www/moodledata/cron.log` | Path of the cron log |

## Logging

`cron.log` is written to the `moodledata` volume and is kept bounded
automatically:

- **every hour at `:07`** the log is rotated once it reaches
  `MOODLE_CRON_LOG_MAX_MB` (default 10 MB);
- **every day at 03:15** (container time, UTC by default) it is rotated
  regardless of size, keeping the last `MOODLE_CRON_LOG_KEEP` archives
  (`cron.log.1` … `cron.log.N`, ~40 MB worst case with the defaults).

```bash
docker exec moodle_app tail -f /var/www/moodledata/cron.log      # live output
docker exec moodle_app tail -n 100 /var/www/moodledata/cron.log.1 # before the purge
docker exec moodle_app /usr/local/bin/moodle-cron-logrotate.sh --force  # rotate now
```

A log that grows much faster than ~40 KB/day points at a repeating error rather
than missing rotation. Locations, tunables and troubleshooting are documented in
[`docs/logging.md`](docs/logging.md); the design is in
[`plans/2026-12-05-cron-log-rotation.md`](plans/2026-12-05-cron-log-rotation.md).

## Project Structure

```
moocker/
├── Dockerfile                # Image build (PHP 8.5.13 + Moodle v5.3.2 + Apache)
├── .dockerignore             # Build context exclusions
├── moodle-entrypoint.sh      # Auto-configuration entrypoint script
├── moodle-cron-logrotate.sh  # Keeps /var/www/moodledata/cron.log bounded
├── manifest.json             # Project metadata and versioning
├── LICENSE                   # MIT License
├── README.md                 # This file
├── docker/
│   ├── .env.example          # Environment variables template for Docker Compose
│   ├── docker-compose.yml    # Moodle container orchestration
│   └── moodledata/           # Mounted volume for Moodle data (incl. cron.log)
├── docs/
│   ├── logging.md            # Log locations, rotation policy and troubleshooting
│   └── screenshots/          # README screenshots and capture tooling
├── plans/                    # Dated design and implementation notes
└── .github/                  # CI/CD workflows
```

<!-- footer -->
---

## 🧑‍💻 Consulting and technical support
* For personal support and queries, please submit a new issue to have it addressed.
* For commercial related questions, please [**contact me**][ivancarlos] for consulting costs.

[cc]: https://docs.github.com/en/communities/setting-up-your-project-for-healthy-contributions/adding-a-code-of-conduct-to-your-project
[contributing]: https://docs.github.com/en/articles/setting-guidelines-for-repository-contributors
[security]: https://docs.github.com/en/code-security/getting-started/adding-a-security-policy-to-your-repository
[support]: https://docs.github.com/en/articles/adding-support-resources-to-your-project
[it]: https://docs.github.com/en/communities/using-templates-to-encourage-useful-issues-and-pull-requests/configuring-issue-templates-for-your-repository#configuring-the-template-chooser
[prt]: https://docs.github.com/en/communities/using-templates-to-encourage-useful-issues-and-pull-requests/creating-a-pull-request-template-for-your-repository
[funding]: https://docs.github.com/en/articles/displaying-a-sponsor-button-in-your-repository
[ivancarlos]: https://ivancarlos.me
