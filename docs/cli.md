# SentinelForge CLI

The `sentinelforge` command is a small operator interface for a single
self-hosted Docker Compose installation. It wraps the audited installer and the
Compose stack in `deploy/`; it does not rebuild the application and it does not
manage Kubernetes.

The CLI is a single Bash entrypoint. It reads `.env` with `awk` (never by
sourcing or evaluating it), redacts secrets before printing logs, and refuses to
delete persistent data without a separate typed confirmation.

---

## Contents

- [Install the CLI](#install-the-cli)
- [Quick start](#quick-start)
- [Commands](#commands)
- [Global options](#global-options)
- [Command reference](#command-reference)
  - [`install`](#install)
  - [`start`](#start)
  - [`stop`](#stop)
  - [`restart`](#restart)
  - [`status`](#status)
  - [`logs`](#logs)
  - [`update`](#update)
  - [`backup`](#backup)
  - [`restore`](#restore)
  - [`uninstall`](#uninstall)
  - [`doctor`](#doctor)
  - [`version`](#version)
- [Environment variables](#environment-variables)
- [Security and data safety](#security-and-data-safety)
- [Exit codes](#exit-codes)
- [Troubleshooting](#troubleshooting)
- [Known limitations](#known-limitations)
- [Migration from manual Compose commands](#migration-from-manual-compose-commands)

---

## Install the CLI

Install the launcher from a Git checkout:

```bash
git clone https://github.com/jay240322/sentinelforge.git
cd sentinelforge
./scripts/install-cli.sh
```

The installer places:

| Path | Purpose |
| :--- | :--- |
| `~/.local/bin/sentinelforge` | Launcher on `PATH` |
| `~/.local/share/sentinelforge/scripts/sentinelforge` | CLI implementation |
| `~/.local/share/sentinelforge/scripts/install.sh` | Installer used by `sentinelforge install` |
| `~/.local/share/sentinelforge/scripts/uninstall.sh` | Companion uninstaller |
| `~/.local/share/sentinelforge/deploy/` | Compose file and gateway configuration |

The script works without a checkout by downloading the same files from the
official repository:

```bash
curl -fsSL https://raw.githubusercontent.com/jay240322/sentinelforge/main/scripts/install-cli.sh | bash
```

Options:

```text
--bin-dir PATH       Directory for the launcher (default: ~/.local/bin)
--data-dir PATH      Companion files (default: ~/.local/share/sentinelforge)
--uninstall          Remove the launcher and companion files
--yes                Skip the uninstall confirmation
--dry-run            Print actions without changing anything
--version            Print the installer version
-h, --help           Show help
```

`install-cli.sh` never creates or modifies a SentinelForge deployment. Removing
the CLI leaves `~/.sentinelforge`, Docker volumes, `.env` and backups untouched:

```bash
./scripts/install-cli.sh --uninstall
```

If `~/.local/bin` is not on `PATH`, add it:

```bash
export PATH="$HOME/.local/bin:$PATH"
```

Then install the stack:

```bash
sentinelforge install
```

---

## Quick start

```bash
# Install or reconcile the Docker Compose stack
sentinelforge install

# Check the stack
sentinelforge status

# Follow logs with secrets redacted
sentinelforge logs backend

# Take a backup before an upgrade
sentinelforge backup

# Upgrade images and run forward migrations
sentinelforge update --tag v1.1.0
```

The default application URL is <http://localhost:8080>. PostgreSQL and Redis are
internal-only and are never published on host ports.

---

## Commands

| Command | Purpose |
| :--- | :--- |
| `install` | Install or reconcile the stack; delegates to `scripts/install.sh` |
| `start` | Start containers and wait for health |
| `stop` | Stop containers without removing them or their data |
| `restart [service ...]` | Restart all services or selected services |
| `status` | Show container health, ports, URL and data volumes |
| `logs [service]` | Show redacted logs |
| `update` | Pull images, back up, migrate, recreate and verify |
| `backup` | Create a PostgreSQL dump, configuration archive and manifest |
| `restore <dump>` | Restore a dump with explicit confirmation |
| `uninstall` | Remove containers and network, preserving data by default |
| `doctor` | Run read-only diagnostics |
| `version` | Print CLI, installer and component versions |
| `help` | Show command help |

---

## Global options

Global options may appear before or after the command.

| Option | Behaviour |
| :--- | :--- |
| `--dir PATH` | Installation directory (default: `~/.sentinelforge`) |
| `--project-name NAME` | Compose project name; must match the existing installation |
| `--env-file PATH` | Advanced: override the environment file |
| `--compose-file PATH` | Advanced: override the Compose file |
| `--no-color` | Disable ANSI colour (`NO_COLOR` is also honoured) |
| `--quiet`, `-q` | Only errors and requested output |
| `--json` | Machine-readable output where supported (`status`, `version`) |
| `--yes`, `-y` | Skip non-destructive confirmations; never bypasses data purge |
| `--dry-run` | Show actions without changing state |
| `-h`, `--help` | Show help |
| `--version` | Print the CLI version |

Changing `--project-name` after installation is refused because Compose would
create new volumes and orphan the existing data.

---

## Command reference

### `install`

```bash
sentinelforge install [installer options]
```

Delegates to the audited `scripts/install.sh` installer. It reuses an existing
`.env` and data volumes, refuses to regenerate secrets when data exists without
configuration, pulls images, starts PostgreSQL and Redis, applies migrations, and
verifies health and routing.

Common installer options:

```bash
sentinelforge install --port 9090
sentinelforge install --bind 0.0.0.0
sentinelforge install --tag v1.0.0
sentinelforge install --skip-pull
sentinelforge install --skip-migrations
```

Run `sentinelforge install --help` for the complete list.

### `start`

```bash
sentinelforge start [--timeout SECONDS] [--no-http] [--dry-run]
```

Runs `docker compose up -d --remove-orphans`, waits for PostgreSQL, Redis,
backend, frontend and gateway health, then verifies `/healthz`, `/` and
`/api/v1/auth/login` through the gateway.

`start` does not run migrations. Use `install` or `update` for schema changes.

### `stop`

```bash
sentinelforge stop [--timeout SECONDS] [--dry-run]
```

Runs `docker compose stop`. Containers, volumes, `.env` and all data are kept.

### `restart`

```bash
sentinelforge restart [service ...] [--timeout SECONDS] [--no-wait] [--no-http] [--dry-run]
```

Restarts all services, or only the named services (`gateway`, `frontend`,
`backend`, `postgres`, `redis`). Health is verified unless `--no-wait` is used.
Volumes and configuration are never removed.

### `status`

```bash
sentinelforge status [--json] [--no-http]
```

Shows container state, health, published ports, the application URL and the
project-labelled data volumes. Exits non-zero if a required service is missing or
unhealthy.

`--json` emits a stable object:

```json
{
  "cliVersion": "1.0.0",
  "installDir": "/home/user/.sentinelforge",
  "project": "sentinelforge",
  "url": "http://localhost:8080",
  "images": {
    "backend": "joypatel2403/sentinelforge-backend:latest",
    "frontend": "joypatel2403/sentinelforge-frontend:latest",
    "gateway": "nginxinc/nginx-unprivileged:1.27-alpine"
  },
  "http": { "gateway": "200", "frontend": "200", "api": "422" },
  "services": [
    { "name": "gateway", "state": "running", "health": "healthy", "ports": "127.0.0.1:8080->8080/tcp" }
  ],
  "dataVolumes": ["sentinelforge_postgres_data", "sentinelforge_redis_data"],
  "healthy": true
}
```

HTTP codes are strings so unreachable endpoints can be represented as `"000"`.
Secret values are never included.

### `logs`

```bash
sentinelforge logs [service] [--tail N] [--since DURATION] [--no-follow] [--follow]
```

Shows logs from all services or one of `gateway`, `frontend`, `backend`,
`postgres`, `redis`, `migrate`. Follow mode is enabled automatically when stdout
is a terminal; use `--no-follow` for scripts or `--follow` to force streaming.

Known secret values from `.env`, connection strings, bearer tokens and
credential-shaped `password=`, `secret=`, `token=` and `Authorization:` text are
replaced with `[REDACTED]` before display. Logs can still contain personal data.

```bash
sentinelforge logs backend --tail 200 --no-follow
sentinelforge logs gateway --since 10m
```

### `update`

```bash
sentinelforge update [--tag TAG] [--check] [--yes] [--no-backup]
                     [--skip-migrations] [--timeout SECONDS] [--no-http] [--dry-run]
```

1. Optionally resolves a new tag for the backend and frontend images.
2. With `--check`, pulls the images, reports whether they changed, and exits
   without changing anything.
3. Unless `--yes` is supplied, requires an interactive `update` confirmation.
4. Creates a pre-update backup unless `--no-backup` is supplied.
5. Updates image references in `.env` when `--tag` is used.
6. Pulls the application images, runs forward Alembic migrations, recreates the
   stack, refreshes the gateway and verifies health and routing.
7. On a pull or migration failure, restores the previous image references in
   `.env` and aborts before recreating containers.

```bash
sentinelforge update --check
sentinelforge update --tag v1.1.0
sentinelforge update --yes --no-http
```

Migrations are forward-only. If a release changes the schema incompatibly,
restore the pre-update backup before rolling the application back.

### `backup`

```bash
sentinelforge backup [--backup-dir PATH] [--no-config] [--dry-run]
```

Creates, in a mode `0700` directory:

| File | Contents |
| :--- | :--- |
| `sentinelforge-<database>-<UTC timestamp>.dump` | PostgreSQL custom-format dump |
| `sentinelforge-<database>-<UTC timestamp>-config.tar.gz` | `.env`, Compose file and gateway config |
| `sentinelforge-<database>-<UTC timestamp>.manifest` | Non-secret metadata |

Files are mode `0600`. The default directory is `~/sentinelforge-backups`.
`--no-config` skips the configuration archive. The command refuses to create a
dump when PostgreSQL is not healthy.

```bash
sentinelforge backup
sentinelforge backup --backup-dir /secure/backups
sentinelforge backup --no-config
```

Backups contain sensitive data, including the configuration archive with `.env`.
Encrypt them with `age`, `gpg` or your storage platform before transfer.

### `restore`

```bash
sentinelforge restore <dump> [--yes] [--no-safety-backup]
                        [--skip-migrations] [--timeout SECONDS] [--no-http] [--dry-run]
```

Restores a custom-format dump created by `sentinelforge backup` or `pg_dump
--format=custom`. It overwrites the current schema and data.

By default it:

1. Requires an interactive `RESTORE DATA` confirmation (`--yes` skips it for
   automation).
2. Creates a safety backup first (`--no-safety-backup` skips it).
3. Stops `backend`, `frontend` and `gateway`.
4. Runs `pg_restore --clean --if-exists --no-owner --no-privileges --exit-on-error`.
5. Applies migrations unless `--skip-migrations` is supplied.
6. Restarts the stack, waits for health and verifies routing.

Volumes are never deleted. The dump must be readable and start with the
PostgreSQL custom-format header (`PGDMP`).

```bash
sentinelforge restore "$HOME/sentinelforge-backups/sentinelforge-20260101T000000Z.dump"
sentinelforge restore ./backup.dump --yes --no-http
```

### `uninstall`

```bash
sentinelforge uninstall [--purge-data] [--yes] [--dry-run]
```

By default runs `docker compose down --remove-orphans` and preserves:

- PostgreSQL and Redis Docker volumes
- The installation directory and `.env`
- All backups
- Kubernetes resources and PVCs (never touched by this CLI)

`--purge-data` additionally deletes the project-labelled volumes. It always
requires a separate typed `DELETE DATA` confirmation; `--yes` only skips the
non-destructive confirmation and does **not** bypass the purge confirmation.

```bash
sentinelforge uninstall
sentinelforge uninstall --yes
sentinelforge uninstall --purge-data
```

Purging deletes all user accounts, audit logs and security alerts stored in
PostgreSQL. There is no undo. Take a backup first.

### `doctor`

```bash
sentinelforge doctor
```

Runs read-only checks and exits `0` only if all pass:

- Docker CLI, Compose v2 and daemon reachability
- Installation directory and `.env` permissions
- Required environment keys, placeholder detection and value validation
- Container health for every required service
- Gateway `/healthz` HTTP response

`doctor` never prints secret values and never changes state.

### `version`

```bash
sentinelforge version [--json]
```

Prints the CLI version, installer marker (`~/.sentinelforge/.installer-version`),
installation directory, Compose project, image references and Docker Compose
version. It does not require a running stack and never prints secrets.

---

## Environment variables

| Variable | Purpose |
| :--- | :--- |
| `SENTINELFORGE_HOME` | Default installation directory |
| `SENTINELFORGE_ENV_FILE` | Default `.env` override |
| `SENTINELFORGE_COMPOSE_FILE` | Default Compose file override |
| `SENTINELFORGE_PROJECT` | Default Compose project name |
| `SENTINELFORGE_BACKUP_DIR` | Default backup directory |
| `SENTINELFORGE_HEALTH_TIMEOUT` | Health wait in seconds (default `240`) |
| `SENTINELFORGE_VERIFY_TIMEOUT` | HTTP verification wait in seconds (default `60`) |
| `SENTINELFORGE_STOP_TIMEOUT` | Default stop/restart timeout (default `15`) |
| `SENTINELFORGE_POLL_INTERVAL` | Health poll interval in seconds (default `3`) |
| `SENTINELFORGE_DATA_DIR` | Companion script directory (default `~/.local/share/sentinelforge`) |
| `SENTINELFORGE_BIN_DIR` | Launcher directory for `install-cli.sh` |
| `SENTINELFORGE_INSTALL_SCRIPT` | Explicit path to `install.sh` |
| `SENTINELFORGE_REPO` | GitHub `owner/repo` for downloads |
| `SENTINELFORGE_REF` | Git ref for downloads (default `main`) |

Command-line options take precedence over environment variables. Invalid timeout
or interval values are rejected as usage errors before any Docker operation.

---

## Security and data safety

- `.env` is read with `awk`; it is never sourced, `eval`ed or passed through the
  shell.
- Secret values are never printed. Logs and command output are redacted before
  display.
- Docker Compose is invoked with an explicit project name, environment file and
  Compose file so ambient shell variables cannot silently retarget the stack.
- PostgreSQL and Redis are never published on host ports by the CLI.
- `stop`, `restart` and default `uninstall` never delete volumes or `.env`.
- `restore` and `uninstall --purge-data` require explicit confirmation.
- `uninstall --purge-data` requires the typed phrase `DELETE DATA`; `--yes` does
  not bypass it.
- Kubernetes resources and PVCs are never modified.

Run mutating commands as the same user who installed SentinelForge. Do not run
the CLI with `sudo` unless the installation itself is owned by `root`.

---

## Exit codes

| Code | Meaning |
| :--- | :--- |
| `0` | Success |
| `1` | Runtime, health, configuration or installer failure |
| `2` | Usage or validation error |
| `3` | Not installed or required configuration is missing |
| `4` | Operation cancelled by the user |

`status` exits `1` when a required service is missing or unhealthy. `doctor`
exits `1` when any check fails.

---

## Troubleshooting

### `Docker is not installed` or `daemon is not running`

Install Docker Engine or Docker Desktop, start the daemon, and ensure your user
can access it. On Linux, add your user to the `docker` group and start a new
shell. Native Windows shells are not supported; run the CLI inside WSL2 or on
Linux/macOS.

### `Docker Compose v2 is not available`

Install the Compose v2 plugin. The legacy `docker-compose` v1 binary is not
supported.

### `SentinelForge is not installed`

The CLI could not find `~/.sentinelforge/.env` or the Compose file. Run
`sentinelforge install`, or pass the correct `--dir`.

### `This installation already uses project ...`

`--project-name` must match the project recorded in `.env`. Changing it would
create new volumes and orphan the existing database.

### Configuration validation failed

Run `sentinelforge doctor` for a read-only summary. Common causes are placeholder
secrets, a missing key, a non-URL-safe password, or permissions other than `0600`
on `.env`.

### A service is unhealthy

```bash
sentinelforge status
sentinelforge logs <service> --tail 200 --no-follow
sentinelforge doctor
```

### Logs were redacted

The CLI replaces known secret values and credential-shaped text before display.
If you need unredacted output for local debugging, use Docker Compose directly
and treat the output as sensitive.

### Update failed

Pull and migration failures restore the previous image references in `.env`
before aborting. The pre-update backup path is printed in the error output.
Restore it if a migration changed the schema incompatibly.

---

## Known limitations

- The CLI manages one Docker Compose installation on one host. It does not
  manage Kubernetes, Minikube or Argo CD.
- There is no TLS certificate management, reverse proxy, or automatic background
  update scheduling.
- Database migrations are forward-only. Rollback after an incompatible migration
  requires restoring a backup.
- The CLI does not create user accounts or default credentials. Register through
  the UI and promote an administrator with the documented SQL operation.
- Backups are local files. Operators are responsible for encryption, retention
  and off-host storage.
- Published images are currently `linux/amd64`; arm64 hosts may use emulation.

---

## Migration from manual Compose commands

| Manual operation | CLI |
| :--- | :--- |
| `./scripts/install.sh` | `sentinelforge install` |
| `docker compose ... up -d` | `sentinelforge start` |
| `docker compose ... stop` | `sentinelforge stop` |
| `docker compose ... restart` | `sentinelforge restart` |
| `docker compose ... ps` | `sentinelforge status` |
| `docker compose ... logs -f` | `sentinelforge logs` |
| `pull && migrate && up -d` | `sentinelforge update` |
| `pg_dump ...` | `sentinelforge backup` |
| `pg_restore ...` | `sentinelforge restore` |
| `./scripts/uninstall.sh` | `sentinelforge uninstall` |

The lower-level installer and uninstaller remain supported and are documented in
[docs/installation.md](installation.md).
