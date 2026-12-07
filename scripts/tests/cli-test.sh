#!/usr/bin/env bash
# ==============================================================================
# SentinelForge CLI test suite
#
# Exercises scripts/sentinelforge and scripts/install-cli.sh without a Docker
# daemon by putting deterministic stubs (docker, docker-compose, curl, uname) on
# PATH. All state lives in a mktemp directory; real installations, volumes and
# Kubernetes resources are never touched.
#
# Usage: bash scripts/tests/cli-test.sh
# ==============================================================================

set -Eeuo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)
CLI_SCRIPT="${ROOT_DIR}/scripts/sentinelforge"
INSTALL_CLI_SCRIPT="${ROOT_DIR}/scripts/install-cli.sh"
INSTALL_SCRIPT="${ROOT_DIR}/scripts/install.sh"
UNINSTALL_SCRIPT="${ROOT_DIR}/scripts/uninstall.sh"

WORK_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/sentinelforge-cli-tests.XXXXXX")
STUB_BIN="${WORK_ROOT}/bin"
PASS_COUNT=0
FAIL_COUNT=0
CURRENT_CASE=""

TEST_PASSWORD="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
TEST_JWT="bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
CLI_PATH="${CLI_SCRIPT}"
PORT=""

cleanup() {
    rm -rf "$WORK_ROOT"
}
trap cleanup EXIT

# ------------------------------------------------------------------------------
# Test harness helpers
# ------------------------------------------------------------------------------
ok() {
    PASS_COUNT=$((PASS_COUNT + 1))
    printf '  %sok%s   %s\n' $'\033[0;32m' $'\033[0m' "$1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    printf '  %sFAIL%s %s\n' $'\033[0;31m' $'\033[0m' "$1"
    if [[ -n "${LAST_OUTPUT:-}" ]]; then
        printf '       --- last output ---\n'
        printf '%s\n' "$LAST_OUTPUT" | sed 's/^/       /'
        printf '       -------------------\n'
    fi
}

assert_eq() {
    local expected="$1" actual="$2" label="$3"
    if [[ "$expected" == "$actual" ]]; then ok "$label"; else fail "$label (expected '$expected', got '$actual')"; fi
}

assert_contains() {
    local haystack="$1" needle="$2" label="$3"
    if [[ "$haystack" == *"$needle"* ]]; then ok "$label"; else fail "$label (missing: $needle)"; fi
}

assert_not_contains() {
    local haystack="$1" needle="$2" label="$3"
    if [[ -z "$needle" ]]; then
        fail "$label (internal error: empty needle)"
    elif [[ "$haystack" != *"$needle"* ]]; then
        ok "$label"
    else
        fail "$label (secret or forbidden text was printed)"
    fi
}

assert_file() {
    local path="$1" label="$2"
    if [[ -f "$path" ]]; then ok "$label"; else fail "$label (missing $path)"; fi
}

assert_not_file() {
    local path="$1" label="$2"
    if [[ ! -e "$path" ]]; then ok "$label"; else fail "$label (unexpected $path)"; fi
}

assert_mode() {
    local path="$1" expected="$2" label="$3" actual
    actual=$(stat -c '%a' "$path" 2>/dev/null || stat -f '%Lp' "$path" 2>/dev/null || true)
    assert_eq "$expected" "$actual" "$label"
}

env_get() {
    awk -v key="$2" 'BEGIN { FS = "=" } $1 == key { sub(/^[^=]*=/, ""); sub(/\r$/, ""); print; exit }' "$1"
}

begin_case() {
    CURRENT_CASE="$1"
    CASE_DIR="${WORK_ROOT}/${CURRENT_CASE}"
    export STUB_STATE="${CASE_DIR}/state"
    mkdir -p "$CASE_DIR/home" "$CASE_DIR/state" "$CASE_DIR/install" "$CASE_DIR/tmp"

    export STUB_DOCKER_RUNNING=1
    export STUB_COMPOSE_V1=0
    export STUB_UNAME=Linux
    export STUB_VOLUME_NAMES=$'sentinelforge_postgres_data\nsentinelforge_redis_data'
    export STUB_UNHEALTHY_SERVICES=""
    export STUB_EXITED_SERVICES=""
    export STUB_MISSING_SERVICES=""
    export STUB_PULL_FAIL=0
    export STUB_PULL_CHANGES=0
    export STUB_MIGRATE_FAIL=0
    export STUB_MIGRATE_LEAK=0
    export STUB_BACKUP_FAIL=0
    export STUB_BACKUP_LEAK=0
    export STUB_RESTORE_FAIL=0
    export STUB_RESTORE_LEAK=0
    export STUB_UP_FAIL=0
    export STUB_STOP_FAIL=0
    export STUB_RESTART_FAIL=0
    export STUB_DOWN_FAIL=0
    export STUB_HTTP_FAIL=0
    export STUB_FRONTEND_HTTP_FAIL=0
    export STUB_API_HTTP_FAIL=0
    export STUB_DOWNLOAD_FAIL=0

    CLI_PATH="${CLI_SCRIPT}"
    LAST_OUTPUT=""
    LAST_STATUS=0
    printf '\n%s\n' "== ${CURRENT_CASE} =="
}

use_isolated_cli() {
    mkdir -p "${CASE_DIR}/cli"
    cp "$CLI_SCRIPT" "${CASE_DIR}/cli/sentinelforge"
    chmod +x "${CASE_DIR}/cli/sentinelforge"
    CLI_PATH="${CASE_DIR}/cli/sentinelforge"
}

run_cli() {
    local workdir="$1"
    shift
    local out="${CASE_DIR}/output.log"

    set +e
    ( cd "$workdir" && env \
        PATH="${STUB_BIN}:${PATH}" \
        HOME="${CASE_DIR}/home" \
        TMPDIR="${CASE_DIR}/tmp" \
        NO_COLOR=1 \
        STUB_STATE="${STUB_STATE}" \
        SENTINELFORGE_DATA_DIR="${CASE_DIR}/data" \
        SENTINELFORGE_BACKUP_DIR="${CASE_DIR}/backups" \
        SENTINELFORGE_HEALTH_TIMEOUT=3 \
        SENTINELFORGE_VERIFY_TIMEOUT=1 \
        SENTINELFORGE_POLL_INTERVAL=1 \
        bash "$CLI_PATH" "$@" ) < /dev/null >"$out" 2>&1
    LAST_STATUS=$?
    set -e
    LAST_OUTPUT=$(cat "$out")
}

run_cli_env() {
    local workdir="$1"
    shift
    local out="${CASE_DIR}/output.log"

    set +e
    ( cd "$workdir" && env \
        PATH="${STUB_BIN}:${PATH}" \
        HOME="${CASE_DIR}/home" \
        TMPDIR="${CASE_DIR}/tmp" \
        NO_COLOR=1 \
        STUB_STATE="${STUB_STATE}" \
        SENTINELFORGE_DATA_DIR="${CASE_DIR}/data" \
        SENTINELFORGE_BACKUP_DIR="${CASE_DIR}/backups" \
        SENTINELFORGE_HEALTH_TIMEOUT=3 \
        SENTINELFORGE_VERIFY_TIMEOUT=1 \
        SENTINELFORGE_POLL_INTERVAL=1 \
        "$@" ) < /dev/null >"$out" 2>&1
    LAST_STATUS=$?
    set -e
    LAST_OUTPUT=$(cat "$out")
}

run_install_cli() {
    local script="$1"
    shift
    local out="${CASE_DIR}/install-cli.log"

    set +e
    ( cd "$CASE_DIR" && env \
        PATH="${STUB_BIN}:${PATH}" \
        HOME="${CASE_DIR}/home" \
        TMPDIR="${CASE_DIR}/tmp" \
        NO_COLOR=1 \
        STUB_STATE="${STUB_STATE}" \
        bash "$script" "$@" ) < /dev/null >"$out" 2>&1
    LAST_STATUS=$?
    set -e
    LAST_OUTPUT=$(cat "$out")
}

docker_log() {
    cat "${STUB_STATE}/docker.log" 2>/dev/null || true
}

make_no_docker_path() {
    local dir="${CASE_DIR}/nodocker" cmd src
    mkdir -p "$dir"
    for cmd in bash env mktemp uname dirname cat rm sed awk stat chmod mkdir \
        head tr grep date tar sleep basename ls find sort; do
        src=$(type -P "$cmd" 2>/dev/null || true)
        if [[ -n "$src" ]]; then
            ln -sf "$src" "${dir}/${cmd}"
        fi
    done
    printf '%s' "$dir"
}

free_port() {
    if command -v python3 >/dev/null 2>&1; then
        python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PY
    else
        printf '18765'
    fi
}

make_install() {
    local dir="$1"
    mkdir -p "$dir/config"
    chmod 700 "$dir"
    cat > "$dir/.env" <<EOF
POSTGRES_USER=sentinelforge
POSTGRES_PASSWORD=${TEST_PASSWORD}
POSTGRES_DB=sentinelforge
JWT_SECRET_KEY=${TEST_JWT}
JWT_ALGORITHM=HS256
ACCESS_TOKEN_EXPIRE_MINUTES=15
REFRESH_TOKEN_EXPIRE_DAYS=7
COMPOSE_PROJECT_NAME=sentinelforge
SENTINELFORGE_PORT=${PORT}
SENTINELFORGE_BIND=127.0.0.1
SENTINELFORGE_BACKEND_IMAGE=joypatel2403/sentinelforge-backend:latest
SENTINELFORGE_FRONTEND_IMAGE=joypatel2403/sentinelforge-frontend:latest
SENTINELFORGE_GATEWAY_IMAGE=nginxinc/nginx-unprivileged:1.27-alpine
EOF
    chmod 600 "$dir/.env"
    printf 'services: {}\n' > "$dir/docker-compose.yml"
    printf 'server { listen 8080; }\n' > "$dir/config/nginx.conf"
    printf 'installer 1.0.0\n' > "$dir/.installer-version"
}

make_dump() {
    local path="$1"
    printf 'PGDMPstubdump\n' > "$path"
    chmod 600 "$path"
}

# ------------------------------------------------------------------------------
# Stubs
# ------------------------------------------------------------------------------
write_stubs() {
    mkdir -p "$STUB_BIN"

    cat > "${STUB_BIN}/docker" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail

log_file="${STUB_STATE:-/tmp}/docker.log"
printf '%s\n' "$*" >> "$log_file"

contains_service() {
    local list="$1" service="$2"
    [[ ",${list}," == *",${service},"* ]]
}

compose_subcommand_index() {
    local args=("$@") i=0 arg
    while (( i < ${#args[@]} )); do
        arg="${args[$i]}"
        case "$arg" in
            --project-directory|--env-file|--project-name|--profile|-f) i=$((i + 2)) ;;
            --project-directory=*|--env-file=*|--project-name=*|--profile=*) i=$((i + 1)) ;;
            -*) i=$((i + 1)) ;;
            *) printf '%s' "$i"; return 0 ;;
        esac
    done
    printf '%s' "-1"
}

case "${1:-}" in
    --version)
        echo "Docker version 27.0.0, build stub"
        ;;
    info)
        if [[ "${STUB_DOCKER_RUNNING:-1}" != "1" ]]; then
            echo "Cannot connect to the Docker daemon" >&2
            exit 1
        fi
        echo "27.0.0"
        ;;
    volume)
        if [[ "${2:-}" == "ls" ]]; then
            if [[ -n "${STUB_VOLUME_NAMES:-}" ]]; then
                printf '%s\n' "$STUB_VOLUME_NAMES"
            fi
        fi
        ;;
    image)
        if [[ "${2:-}" == "inspect" ]]; then
            ref="${@: -1}"
            if [[ "${STUB_PULL_CHANGES:-0}" == "1" && -f "${STUB_STATE}/pulled" ]]; then
                printf 'sha256:new-%s\n' "$ref"
            else
                printf 'sha256:old-%s\n' "$ref"
            fi
        fi
        ;;
    pull)
        ref="${@: -1}"
        if [[ "${STUB_PULL_FAIL:-0}" == "1" ]]; then
            echo "pull access denied for ${ref}" >&2
            exit 1
        fi
        touch "${STUB_STATE}/pulled"
        ;;
    inspect)
        container="${@: -1}"
        service="${container#stub-}"
        if [[ "$*" == *"State.Status"* ]]; then
            if contains_service "${STUB_EXITED_SERVICES:-}" "$service"; then
                printf 'exited|none'
            elif contains_service "${STUB_UNHEALTHY_SERVICES:-}" "$service"; then
                printf 'running|unhealthy'
            else
                printf 'running|healthy'
            fi
        elif [[ "$*" == *"NetworkSettings.Ports"* ]]; then
            if [[ "$service" == "gateway" ]]; then
                printf '127.0.0.1:%s->8080/tcp' "${STUB_PORT:-8080}"
            fi
        fi
        ;;
    compose)
        shift
        if [[ "${1:-}" == "version" ]]; then
            if [[ "${STUB_COMPOSE_V1:-0}" == "1" ]]; then
                echo "docker-compose version 1.29.2, build unknown" >&2
                exit 1
            fi
            if [[ "${2:-}" == "--short" ]]; then
                echo "2.29.7"
            else
                echo "Docker Compose version v2.29.7"
            fi
            exit 0
        fi

        sub_index=$(compose_subcommand_index "$@")
        if [[ "$sub_index" == "-1" ]]; then
            exit 0
        fi
        args=("$@")
        sub="${args[$sub_index]}"
        sub_args=("${args[@]:$((sub_index + 1))}")

        case "$sub" in
            ps)
                service=""
                for ((i = 0; i < ${#sub_args[@]}; i++)); do
                    if [[ "${sub_args[$i]}" == "-q" ]]; then
                        service="${sub_args[$((i + 1))]:-}"
                        break
                    fi
                done
                if [[ -n "$service" ]]; then
                    if ! contains_service "${STUB_MISSING_SERVICES:-}" "$service"; then
                        printf 'stub-%s\n' "$service"
                    fi
                else
                    echo "stub service table"
                fi
                ;;
            logs)
                echo "fatal: could not connect to database"
                echo "POSTGRES_PASSWORD=${STUB_LOG_SECRET:-leaked-password}"
                echo "postgresql+asyncpg://sentinelforge:supersecret@postgres:5432/sentinelforge"
                echo "Authorization: Bearer abc.def.ghi"
                echo "password=hunter2"
                echo "token=abc123"
                echo "secret=topsecret"
                ;;
            pull)
                if [[ "${STUB_PULL_FAIL:-0}" == "1" ]]; then
                    echo "pull access denied" >&2
                    exit 1
                fi
                touch "${STUB_STATE}/pulled"
                ;;
            up)
                if [[ "${STUB_UP_FAIL:-0}" == "1" ]]; then
                    echo "up failed" >&2
                    exit 1
                fi
                ;;
            stop)
                if [[ "${STUB_STOP_FAIL:-0}" == "1" ]]; then
                    echo "stop failed" >&2
                    exit 1
                fi
                ;;
            restart)
                if [[ "${STUB_RESTART_FAIL:-0}" == "1" ]]; then
                    echo "restart failed" >&2
                    exit 1
                fi
                ;;
            down)
                if [[ "${STUB_DOWN_FAIL:-0}" == "1" ]]; then
                    echo "down failed" >&2
                    exit 1
                fi
                ;;
            exec)
                if [[ "${sub_args[*]}" == *"pg_dump"* ]]; then
                    if [[ "${STUB_BACKUP_FAIL:-0}" == "1" ]]; then
                        if [[ "${STUB_BACKUP_LEAK:-0}" == "1" ]]; then
                            echo "pg_dump failed: password=${STUB_BACKUP_SECRET:-leaked-password}" >&2
                        else
                            echo "pg_dump failed" >&2
                        fi
                        exit 1
                    fi
                    printf 'PGDMPstubdump\n'
                elif [[ "${sub_args[*]}" == *"pg_restore"* ]]; then
                    cat >/dev/null
                    if [[ "${STUB_RESTORE_FAIL:-0}" == "1" ]]; then
                        if [[ "${STUB_RESTORE_LEAK:-0}" == "1" ]]; then
                            echo "pg_restore failed: password=${STUB_RESTORE_SECRET:-leaked-password}" >&2
                        else
                            echo "pg_restore failed" >&2
                        fi
                        exit 1
                    fi
                fi
                ;;
            run)
                if [[ "${STUB_MIGRATE_FAIL:-0}" == "1" ]]; then
                    if [[ "${STUB_MIGRATE_LEAK:-0}" == "1" ]]; then
                        echo "alembic failed: password=${STUB_MIGRATE_SECRET:-leaked-password}" >&2
                    else
                        echo "alembic failed" >&2
                    fi
                    exit 1
                fi
                ;;
            config)
                echo "name: stub"
                ;;
            *)
                ;;
        esac
        ;;
    *)
        ;;
esac

exit 0
STUB

    cat > "${STUB_BIN}/docker-compose" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
echo "docker-compose version 1.29.2, build unknown"
STUB

    cat > "${STUB_BIN}/curl" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail

out_file=""
url=""
want_code=0
prev=""
for arg in "$@"; do
    case "$arg" in
        -o) : ;;
        -w) want_code=1 ;;
    esac
    if [[ "$prev" == "-o" ]]; then
        out_file="$arg"
    fi
    case "$arg" in
        http://*|https://*) url="$arg" ;; # NOSONAR test stub parses both schemes
    esac
    prev="$arg"
done

if [[ "$url" == *"raw.githubusercontent.com"* ]]; then
    if [[ "${STUB_DOWNLOAD_FAIL:-0}" == "1" ]]; then
        echo "curl: (22) 404" >&2
        exit 22
    fi
    if [[ -n "$out_file" && "$out_file" != "/dev/null" ]]; then
        mkdir -p "$(dirname "$out_file")"
        case "$url" in
            */scripts/sentinelforge) printf '#!/usr/bin/env bash\necho "stub sentinelforge"\n' > "$out_file" ;;
            */scripts/install.sh) printf '#!/usr/bin/env bash\necho "stub installer"\n' > "$out_file" ;;
            */scripts/uninstall.sh) printf '#!/usr/bin/env bash\necho "stub uninstaller"\n' > "$out_file" ;;
            */deploy/docker-compose.yml) printf 'services: {}\n' > "$out_file" ;;
            */deploy/.env.example) printf 'POSTGRES_PASSWORD=placeholder\n' > "$out_file" ;;
            */deploy/config/nginx.conf) printf 'server { listen 8080; }\n' > "$out_file" ;;
            *) printf 'stub\n' > "$out_file" ;;
        esac
    fi
    exit 0
fi

if (( want_code == 1 )); then
    if [[ "${STUB_HTTP_FAIL:-0}" == "1" ]]; then
        printf '000'
    elif [[ "$url" == *"/healthz"* ]]; then
        printf '200'
    elif [[ "$url" == *"/api/"* ]]; then
        if [[ "${STUB_API_HTTP_FAIL:-0}" == "1" ]]; then printf '500'; else printf '422'; fi
    elif [[ "$url" == */ ]]; then
        if [[ "${STUB_FRONTEND_HTTP_FAIL:-0}" == "1" ]]; then printf '500'; else printf '200'; fi
    else
        printf '200'
    fi
fi
exit 0
STUB

    cat > "${STUB_BIN}/uname" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
case "${1:-}" in
    -m) echo "x86_64" ;;
    -s) echo "${STUB_UNAME:-Linux}" ;;
    *) echo "${STUB_UNAME:-Linux}" ;;
esac
STUB

    chmod +x "${STUB_BIN}/docker" "${STUB_BIN}/docker-compose" "${STUB_BIN}/curl" "${STUB_BIN}/uname"
}

# ------------------------------------------------------------------------------
# Tests: help, usage and version
# ------------------------------------------------------------------------------
test_help_and_version() {
    begin_case "help-and-version"
    if bash -n "$CLI_SCRIPT" && bash -n "$INSTALL_CLI_SCRIPT"; then
        ok "bash -n passes for sentinelforge and install-cli.sh"
    else
        fail "bash -n failed"
    fi

    run_cli "$CASE_DIR" --help
    assert_eq "0" "$LAST_STATUS" "--help exits 0"
    assert_contains "$LAST_OUTPUT" "Commands:" "--help lists commands"
    assert_contains "$LAST_OUTPUT" "backup" "--help documents backup"
    assert_contains "$LAST_OUTPUT" "restore" "--help documents restore"

    run_cli "$CASE_DIR" help
    assert_eq "0" "$LAST_STATUS" "help exits 0"

    run_cli "$CASE_DIR" --version
    assert_eq "0" "$LAST_STATUS" "--version exits 0"
    assert_contains "$LAST_OUTPUT" "sentinelforge CLI 1.0.0" "--version prints the CLI version"

    run_cli "$CASE_DIR" version
    assert_eq "0" "$LAST_STATUS" "version exits 0"
    assert_contains "$LAST_OUTPUT" "Installer marker" "version reports the installer marker"

    run_cli "$CASE_DIR" version --json
    assert_eq "0" "$LAST_STATUS" "version --json exits 0"
    assert_contains "$LAST_OUTPUT" '"cliVersion":"1.0.0"' "version --json emits a CLI version"

    run_cli "$CASE_DIR" bogus
    assert_eq "2" "$LAST_STATUS" "unknown command is a usage error"
    assert_contains "$LAST_OUTPUT" "Unknown command" "reports the unknown command"

    run_cli "$CASE_DIR" --dir
    assert_eq "2" "$LAST_STATUS" "--dir without a value is a usage error"

    run_cli "$CASE_DIR" status --bogus
    assert_eq "2" "$LAST_STATUS" "unknown status option is a usage error"

    run_cli "$CASE_DIR" logs --tail nope
    assert_eq "2" "$LAST_STATUS" "invalid log tail is a usage error"

    run_cli "$CASE_DIR" restore
    assert_eq "2" "$LAST_STATUS" "restore without a dump is a usage error"

    run_cli "$CASE_DIR" backup --backup-dir
    assert_eq "2" "$LAST_STATUS" "backup --backup-dir without a value is a usage error"

    run_cli "$CASE_DIR" start --timeout 0
    assert_eq "2" "$LAST_STATUS" "invalid start timeout is a usage error"

    run_cli_env "$CASE_DIR" SENTINELFORGE_HEALTH_TIMEOUT=abc bash "$CLI_SCRIPT" status
    assert_eq "2" "$LAST_STATUS" "invalid timeout environment value is a usage error"
}

# ------------------------------------------------------------------------------
# Tests: Docker and configuration preconditions
# ------------------------------------------------------------------------------
test_preconditions() {
    begin_case "docker-missing"
    local nodocker_path status
    nodocker_path=$(make_no_docker_path)
    set +e
    env -i PATH="$nodocker_path" HOME="$CASE_DIR/home" TMPDIR="${CASE_DIR}/tmp" NO_COLOR=1 \
        bash "$CLI_SCRIPT" --dir "${CASE_DIR}/install" status >"${CASE_DIR}/missing.log" 2>&1
    status=$?
    set -e
    LAST_OUTPUT=$(cat "${CASE_DIR}/missing.log")
    assert_eq "1" "$status" "fails when Docker is missing"
    assert_contains "$LAST_OUTPUT" "Docker is not installed" "reports missing Docker"

    begin_case "daemon-down"
    make_install "${CASE_DIR}/install"
    export STUB_DOCKER_RUNNING=0
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" start --no-http
    assert_eq "1" "$LAST_STATUS" "fails when the daemon is down"
    assert_contains "$LAST_OUTPUT" "daemon is not running" "reports the daemon"

    begin_case "compose-v1"
    make_install "${CASE_DIR}/install"
    export STUB_COMPOSE_V1=1
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" start --no-http
    assert_eq "1" "$LAST_STATUS" "rejects Docker Compose v1"
    assert_contains "$LAST_OUTPUT" "Compose v2" "explains the Compose v2 requirement"

    begin_case "not-installed"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/missing" status
    assert_eq "3" "$LAST_STATUS" "missing installation exits 3"
    assert_contains "$LAST_OUTPUT" "not installed" "explains that SentinelForge is not installed"

    begin_case "invalid-config"
    make_install "${CASE_DIR}/install"
    sed -i 's/^JWT_SECRET_KEY=.*/JWT_SECRET_KEY=replace_with_openssl_rand_hex_32/' "${CASE_DIR}/install/.env"
    chmod 600 "${CASE_DIR}/install/.env"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" status
    assert_eq "1" "$LAST_STATUS" "invalid configuration fails"
    assert_contains "$LAST_OUTPUT" "placeholder" "reports placeholder secrets"
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "does not print the database password"

    begin_case "project-mismatch"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" --project-name other status
    assert_eq "1" "$LAST_STATUS" "project mismatch is refused"
    assert_contains "$LAST_OUTPUT" "orphan" "explains the volume-orphan risk"
}

# ------------------------------------------------------------------------------
# Tests: status
# ------------------------------------------------------------------------------
test_status() {
    begin_case "status-healthy"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" status
    assert_eq "0" "$LAST_STATUS" "status exits 0 when healthy"
    assert_contains "$LAST_OUTPUT" "gateway" "status lists the gateway"
    assert_contains "$LAST_OUTPUT" "backend" "status lists the backend"
    assert_contains "$LAST_OUTPUT" "All required services are healthy" "status reports health"
    assert_contains "$LAST_OUTPUT" "http://localhost:${PORT}" "status prints the application URL" # NOSONAR test assertion
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "status never prints the database password"
    assert_not_contains "$LAST_OUTPUT" "$TEST_JWT" "status never prints the JWT secret"

    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" status --json
    assert_eq "0" "$LAST_STATUS" "status --json exits 0"
    assert_contains "$LAST_OUTPUT" '"healthy":true' "status --json reports healthy"
    assert_contains "$LAST_OUTPUT" '"http":{"gateway":"200"' "status --json quotes HTTP codes"
    assert_contains "$LAST_OUTPUT" '"name":"postgres"' "status --json lists services"
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "status --json never prints secrets"

    begin_case "status-unhealthy"
    make_install "${CASE_DIR}/install"
    export STUB_UNHEALTHY_SERVICES="backend"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" status --no-http
    assert_eq "1" "$LAST_STATUS" "status exits 1 when a service is unhealthy"
    assert_contains "$LAST_OUTPUT" "not healthy" "status warns about unhealthy services"

    begin_case "status-missing-service"
    make_install "${CASE_DIR}/install"
    export STUB_MISSING_SERVICES="redis"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" status --no-http
    assert_eq "1" "$LAST_STATUS" "status exits 1 when a service is missing"
    assert_contains "$LAST_OUTPUT" "missing" "status shows a missing service"

    begin_case "status-http-failure"
    make_install "${CASE_DIR}/install"
    export STUB_HTTP_FAIL=1
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" status
    assert_eq "0" "$LAST_STATUS" "status still reports container health when HTTP fails"
    assert_contains "$LAST_OUTPUT" "gateway=000" "status shows the failed HTTP code"
}

# ------------------------------------------------------------------------------
# Tests: start, stop and restart
# ------------------------------------------------------------------------------
test_start_stop_restart() {
    begin_case "start"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" start --no-http
    assert_eq "0" "$LAST_STATUS" "start exits 0"
    assert_contains "$LAST_OUTPUT" "SentinelForge started successfully" "start reports success"
    assert_contains "$LAST_OUTPUT" "http://localhost:${PORT}" "start prints the URL" # NOSONAR test assertion
    assert_contains "$(docker_log)" "up -d --remove-orphans" "start converges the stack"
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "start never prints secrets"

    begin_case "start-dry-run"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" start --dry-run
    assert_eq "0" "$LAST_STATUS" "start --dry-run exits 0"
    assert_contains "$LAST_OUTPUT" "Dry run" "start --dry-run explains the plan"
    assert_not_contains "$(docker_log)" "up -d" "start --dry-run does not start containers"

    begin_case "start-up-failure"
    make_install "${CASE_DIR}/install"
    export STUB_UP_FAIL=1
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" start --no-http
    assert_eq "1" "$LAST_STATUS" "start fails when Compose up fails"
    assert_contains "$LAST_OUTPUT" "Unable to start" "start reports the failure"

    begin_case "stop"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" stop
    assert_eq "0" "$LAST_STATUS" "stop exits 0"
    assert_contains "$(docker_log)" "stop --timeout 15" "stop uses the default timeout"
    assert_contains "$LAST_OUTPUT" "preserved" "stop confirms data preservation"

    begin_case "stop-custom-timeout"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" stop --timeout 5
    assert_eq "0" "$LAST_STATUS" "stop --timeout exits 0"
    assert_contains "$(docker_log)" "stop --timeout 5" "stop honours --timeout"

    begin_case "stop-without-images"
    make_install "${CASE_DIR}/install"
    sed -i '/^SENTINELFORGE_BACKEND_IMAGE=/d; /^SENTINELFORGE_FRONTEND_IMAGE=/d; /^SENTINELFORGE_GATEWAY_IMAGE=/d' "${CASE_DIR}/install/.env"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" stop
    assert_eq "0" "$LAST_STATUS" "stop does not require image references"

    begin_case "stop-dry-run"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" stop --dry-run
    assert_eq "0" "$LAST_STATUS" "stop --dry-run exits 0"
    assert_not_contains "$(docker_log)" "stop --timeout" "stop --dry-run does not stop containers"

    begin_case "restart-all"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restart --no-http
    assert_eq "0" "$LAST_STATUS" "restart exits 0"
    assert_contains "$(docker_log)" "restart --timeout 15" "restart uses Compose restart"
    assert_contains "$LAST_OUTPUT" "Restart completed" "restart reports success"

    begin_case "restart-service"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restart backend --no-http
    assert_eq "0" "$LAST_STATUS" "restart of one service exits 0"
    assert_contains "$(docker_log)" "restart --timeout 15 backend" "restart targets the selected service"

    begin_case "restart-invalid-service"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restart database
    assert_eq "2" "$LAST_STATUS" "unknown restart service is a usage error"

    begin_case "restart-dry-run"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restart --dry-run
    assert_eq "0" "$LAST_STATUS" "restart --dry-run exits 0"
    assert_not_contains "$(docker_log)" "restart --timeout" "restart --dry-run does not restart containers"
}

# ------------------------------------------------------------------------------
# Tests: logs and redaction
# ------------------------------------------------------------------------------
test_logs() {
    begin_case "logs-redaction"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" logs backend --no-follow --tail 5
    assert_eq "0" "$LAST_STATUS" "logs exits 0"
    assert_contains "$(docker_log)" "logs --no-color --tail=5 backend" "logs passes service and tail"
    assert_contains "$LAST_OUTPUT" "[REDACTED]" "logs marks redacted content"
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "logs suppress the database password"
    assert_not_contains "$LAST_OUTPUT" "$TEST_JWT" "logs suppress the JWT secret"
    assert_not_contains "$LAST_OUTPUT" "supersecret" "logs suppress credentials in connection strings"
    assert_not_contains "$LAST_OUTPUT" "hunter2" "logs suppress password= values"
    assert_not_contains "$LAST_OUTPUT" "abc123" "logs suppress token= values"
    assert_not_contains "$LAST_OUTPUT" "topsecret" "logs suppress secret= values"
    assert_not_contains "$LAST_OUTPUT" "Bearer abc" "logs suppress bearer tokens"

    begin_case "logs-since"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" logs --since 10m --no-follow
    assert_eq "0" "$LAST_STATUS" "logs --since exits 0"
    assert_contains "$(docker_log)" "logs --no-color --tail=100 --since 10m" "logs passes --since"

    begin_case "logs-invalid-service"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" logs database
    assert_eq "2" "$LAST_STATUS" "unknown log service is a usage error"
}

# ------------------------------------------------------------------------------
# Tests: backup
# ------------------------------------------------------------------------------
test_backup() {
    begin_case "backup-default"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" backup --backup-dir "${CASE_DIR}/backups"
    assert_eq "0" "$LAST_STATUS" "backup exits 0"
    local dump config manifest
    dump=$(find "${CASE_DIR}/backups" -maxdepth 1 -name '*.dump' | head -n 1)
    config=$(find "${CASE_DIR}/backups" -maxdepth 1 -name '*-config.tar.gz' | head -n 1)
    manifest=$(find "${CASE_DIR}/backups" -maxdepth 1 -name '*.manifest' | head -n 1)
    assert_file "$dump" "creates a PostgreSQL dump"
    assert_file "$config" "creates a configuration archive"
    assert_file "$manifest" "creates a manifest"
    assert_mode "${CASE_DIR}/backups" "700" "backup directory is 0700"
    assert_mode "$dump" "600" "dump is 0600"
    assert_mode "$config" "600" "configuration archive is 0600"
    assert_mode "$manifest" "600" "manifest is 0600"
    assert_eq "PGDMP" "$(head -c 5 "$dump")" "dump has a PostgreSQL custom-format header"
    assert_contains "$(cat "$manifest")" "database=sentinelforge" "manifest records the database"
    assert_not_contains "$(cat "$manifest")" "$TEST_PASSWORD" "manifest never contains the password"
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "backup output never contains the password"
    assert_not_contains "$LAST_OUTPUT" "$TEST_JWT" "backup output never contains the JWT secret"

    begin_case "backup-no-config"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" backup --backup-dir "${CASE_DIR}/backups" --no-config
    assert_eq "0" "$LAST_STATUS" "backup --no-config exits 0"
    if find "${CASE_DIR}/backups" -maxdepth 1 -name '*-config.tar.gz' | grep -q .; then
        fail "backup --no-config created a configuration archive"
    else
        ok "backup --no-config skips the configuration archive"
    fi

    begin_case "backup-unhealthy-postgres"
    make_install "${CASE_DIR}/install"
    export STUB_UNHEALTHY_SERVICES="postgres"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" backup --backup-dir "${CASE_DIR}/backups"
    assert_eq "1" "$LAST_STATUS" "backup fails when PostgreSQL is unhealthy"
    assert_contains "$LAST_OUTPUT" "not healthy" "backup explains the unhealthy database"
    assert_not_file "${CASE_DIR}/backups/does-not-exist.dump" "no dump placeholder is created"

    begin_case "backup-failure"
    make_install "${CASE_DIR}/install"
    export STUB_BACKUP_FAIL=1
    export STUB_BACKUP_LEAK=1
    export STUB_BACKUP_SECRET="$TEST_PASSWORD"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" backup --backup-dir "${CASE_DIR}/backups"
    assert_eq "1" "$LAST_STATUS" "backup fails when pg_dump fails"
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "backup suppresses secrets in pg_dump errors"
    assert_contains "$LAST_OUTPUT" "[REDACTED]" "backup redacts pg_dump errors"

    begin_case "backup-dry-run"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" backup --backup-dir "${CASE_DIR}/backups" --dry-run
    assert_eq "0" "$LAST_STATUS" "backup --dry-run exits 0"
    assert_contains "$LAST_OUTPUT" "Dry run" "backup --dry-run explains the plan"
    assert_not_file "${CASE_DIR}/backups" "backup --dry-run creates no directory"
}

# ------------------------------------------------------------------------------
# Tests: restore
# ------------------------------------------------------------------------------
test_restore() {
    begin_case "restore"
    make_install "${CASE_DIR}/install"
    make_dump "${CASE_DIR}/sample.dump"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restore "${CASE_DIR}/sample.dump" \
        --yes --no-safety-backup --no-http
    assert_eq "0" "$LAST_STATUS" "restore exits 0"
    assert_contains "$LAST_OUTPUT" "Restore completed successfully" "restore reports success"
    assert_contains "$(docker_log)" "pg_restore" "restore runs pg_restore"
    assert_contains "$(docker_log)" "stop backend frontend gateway" "restore stops application containers"
    assert_contains "$(docker_log)" "up -d --remove-orphans" "restore restarts the stack"

    begin_case "restore-safety-backup"
    make_install "${CASE_DIR}/install"
    make_dump "${CASE_DIR}/sample.dump"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restore "${CASE_DIR}/sample.dump" --yes --no-http
    assert_eq "0" "$LAST_STATUS" "restore with a safety backup exits 0"
    assert_contains "$LAST_OUTPUT" "Safety backup" "restore reports the safety backup"
    if find "${CASE_DIR}/backups" -maxdepth 1 -name '*.dump' | grep -q .; then
        ok "restore creates a safety backup by default"
    else
        fail "restore did not create a safety backup"
    fi

    begin_case "restore-dry-run"
    make_install "${CASE_DIR}/install"
    make_dump "${CASE_DIR}/sample.dump"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restore "${CASE_DIR}/sample.dump" --dry-run
    assert_eq "0" "$LAST_STATUS" "restore --dry-run exits 0"
    assert_contains "$LAST_OUTPUT" "Dry run" "restore --dry-run explains the plan"
    assert_not_contains "$(docker_log)" "pg_restore" "restore --dry-run does not run pg_restore"

    begin_case "restore-missing-file"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restore "${CASE_DIR}/missing.dump" --yes
    assert_eq "1" "$LAST_STATUS" "restore fails for a missing dump"
    assert_contains "$LAST_OUTPUT" "not found" "restore explains the missing dump"

    begin_case "restore-invalid-file"
    make_install "${CASE_DIR}/install"
    printf 'not a dump\n' > "${CASE_DIR}/invalid.dump"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restore "${CASE_DIR}/invalid.dump" --yes
    assert_eq "1" "$LAST_STATUS" "restore rejects a non-custom dump"
    assert_contains "$LAST_OUTPUT" "Not a PostgreSQL" "restore explains the format error"

    begin_case "restore-failure"
    make_install "${CASE_DIR}/install"
    make_dump "${CASE_DIR}/sample.dump"
    export STUB_RESTORE_FAIL=1
    export STUB_RESTORE_LEAK=1
    export STUB_RESTORE_SECRET="$TEST_PASSWORD"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" restore "${CASE_DIR}/sample.dump" \
        --yes --no-safety-backup --no-http
    assert_eq "1" "$LAST_STATUS" "restore fails when pg_restore fails"
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "restore suppresses secrets in pg_restore errors"
    assert_contains "$LAST_OUTPUT" "[REDACTED]" "restore redacts pg_restore errors"
}

# ------------------------------------------------------------------------------
# Tests: update
# ------------------------------------------------------------------------------
test_update() {
    begin_case "update-check"
    make_install "${CASE_DIR}/install"
    export STUB_PULL_CHANGES=1
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" update --check
    assert_eq "0" "$LAST_STATUS" "update --check exits 0"
    assert_contains "$LAST_OUTPUT" "Update available" "update --check reports an available update"
    assert_eq "joypatel2403/sentinelforge-backend:latest" \
        "$(env_get "${CASE_DIR}/install/.env" SENTINELFORGE_BACKEND_IMAGE)" \
        "update --check does not change image references"

    begin_case "update-check-current"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" update --check
    assert_eq "0" "$LAST_STATUS" "update --check exits 0 when current"
    assert_contains "$LAST_OUTPUT" "already up to date" "update --check reports current images"

    begin_case "update"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" update --yes --no-backup --no-http
    assert_eq "0" "$LAST_STATUS" "update exits 0"
    assert_contains "$LAST_OUTPUT" "Update completed successfully" "update reports success"
    assert_contains "$(docker_log)" "pull backend frontend gateway" "update pulls application images"
    assert_contains "$(docker_log)" "--profile tools run --rm --no-deps -T migrate" "update runs migrations"
    assert_contains "$(docker_log)" "up -d --remove-orphans" "update recreates the stack"

    begin_case "update-tag"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" update --tag 9.9.9 --yes --no-backup --no-http
    assert_eq "0" "$LAST_STATUS" "update --tag exits 0"
    assert_eq "joypatel2403/sentinelforge-backend:9.9.9" \
        "$(env_get "${CASE_DIR}/install/.env" SENTINELFORGE_BACKEND_IMAGE)" \
        "update --tag updates the backend image"
    assert_eq "joypatel2403/sentinelforge-frontend:9.9.9" \
        "$(env_get "${CASE_DIR}/install/.env" SENTINELFORGE_FRONTEND_IMAGE)" \
        "update --tag updates the frontend image"
    assert_eq "$TEST_PASSWORD" "$(env_get "${CASE_DIR}/install/.env" POSTGRES_PASSWORD)" \
        "update --tag does not change secrets"

    begin_case "update-backup"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" update --yes --no-http
    assert_eq "0" "$LAST_STATUS" "update with a backup exits 0"
    assert_contains "$LAST_OUTPUT" "Pre-update backup" "update reports the pre-update backup"
    if find "${CASE_DIR}/backups" -maxdepth 1 -name '*.dump' | grep -q .; then
        ok "update creates a pre-update backup by default"
    else
        fail "update did not create a pre-update backup"
    fi

    begin_case "update-dry-run"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" update --tag 9.9.9 --dry-run
    assert_eq "0" "$LAST_STATUS" "update --dry-run exits 0"
    assert_contains "$LAST_OUTPUT" "Dry run" "update --dry-run explains the plan"
    assert_eq "joypatel2403/sentinelforge-backend:latest" \
        "$(env_get "${CASE_DIR}/install/.env" SENTINELFORGE_BACKEND_IMAGE)" \
        "update --dry-run does not change image references"
    assert_not_contains "$(docker_log)" "pull backend" "update --dry-run does not pull images"

    begin_case "update-requires-confirmation"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" update --no-backup --no-http
    assert_eq "4" "$LAST_STATUS" "update without --yes is cancelled without a terminal"
    assert_contains "$LAST_OUTPUT" "Interactive confirmation" "update explains the confirmation requirement"

    begin_case "update-pull-failure"
    make_install "${CASE_DIR}/install"
    export STUB_PULL_FAIL=1
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" update --tag 9.9.9 --yes --no-backup --no-http
    assert_eq "1" "$LAST_STATUS" "update fails when images cannot be pulled"
    assert_eq "joypatel2403/sentinelforge-backend:latest" \
        "$(env_get "${CASE_DIR}/install/.env" SENTINELFORGE_BACKEND_IMAGE)" \
        "update restores the backend image after a pull failure"
    assert_eq "joypatel2403/sentinelforge-frontend:latest" \
        "$(env_get "${CASE_DIR}/install/.env" SENTINELFORGE_FRONTEND_IMAGE)" \
        "update restores the frontend image after a pull failure"

    begin_case "update-migration-failure"
    make_install "${CASE_DIR}/install"
    export STUB_MIGRATE_FAIL=1
    export STUB_MIGRATE_LEAK=1
    export STUB_MIGRATE_SECRET="$TEST_PASSWORD"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" update --tag 9.9.9 --yes --no-backup --no-http
    assert_eq "1" "$LAST_STATUS" "update fails when migrations fail"
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "update suppresses secrets in migration errors"
    assert_contains "$LAST_OUTPUT" "[REDACTED]" "update redacts migration errors"
    assert_eq "joypatel2403/sentinelforge-backend:latest" \
        "$(env_get "${CASE_DIR}/install/.env" SENTINELFORGE_BACKEND_IMAGE)" \
        "update restores the backend image after a migration failure"
}

# ------------------------------------------------------------------------------
# Tests: uninstall
# ------------------------------------------------------------------------------
test_uninstall() {
    begin_case "uninstall-preserves-data"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" uninstall --yes
    assert_eq "0" "$LAST_STATUS" "uninstall --yes exits 0"
    assert_contains "$(docker_log)" "down --remove-orphans" "uninstall removes containers and network"
    assert_not_contains "$(docker_log)" "down --volumes" "uninstall does not delete volumes by default"
    assert_file "${CASE_DIR}/install/.env" "uninstall preserves the environment file"
    assert_contains "$LAST_OUTPUT" "Persistent volumes were preserved" "uninstall confirms data preservation"

    begin_case "uninstall-dry-run"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" uninstall --dry-run
    assert_eq "0" "$LAST_STATUS" "uninstall --dry-run exits 0"
    assert_contains "$LAST_OUTPUT" "Nothing was changed" "uninstall --dry-run reports no changes"
    assert_not_contains "$(docker_log)" "down --remove-orphans" "uninstall --dry-run does not remove containers"

    begin_case "uninstall-purge-dry-run"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" uninstall --purge-data --dry-run
    assert_eq "0" "$LAST_STATUS" "uninstall --purge-data --dry-run exits 0"
    assert_contains "$LAST_OUTPUT" "PURGE MODE" "purge dry run warns about data loss"
    assert_contains "$LAST_OUTPUT" "would additionally run" "purge dry run describes the destructive action"
    assert_not_contains "$(docker_log)" "--volumes" "purge dry run does not delete volumes"

    begin_case "uninstall-purge-requires-typed-confirmation"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" uninstall --purge-data --yes
    assert_eq "4" "$LAST_STATUS" "--yes does not bypass the typed DELETE DATA confirmation"
    assert_contains "$LAST_OUTPUT" "Interactive confirmation" "purge still requires an interactive confirmation"
    assert_not_contains "$(docker_log)" "down --volumes" "purge does not delete volumes without confirmation"
    assert_file "${CASE_DIR}/install/.env" "cancelled purge preserves the environment file"

    begin_case "uninstall-without-config"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/missing" uninstall --yes
    assert_eq "3" "$LAST_STATUS" "uninstall without configuration exits 3"
}

# ------------------------------------------------------------------------------
# Tests: doctor
# ------------------------------------------------------------------------------
test_doctor() {
    begin_case "doctor-healthy"
    make_install "${CASE_DIR}/install"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" doctor
    assert_eq "0" "$LAST_STATUS" "doctor exits 0 when healthy"
    assert_contains "$LAST_OUTPUT" "All doctor checks passed" "doctor reports success"
    assert_contains "$LAST_OUTPUT" "Service backend: healthy" "doctor checks services"
    assert_contains "$LAST_OUTPUT" "Gateway HTTP health endpoint responded" "doctor checks HTTP routing"
    assert_not_contains "$LAST_OUTPUT" "$TEST_PASSWORD" "doctor never prints secrets"

    begin_case "doctor-daemon-down"
    make_install "${CASE_DIR}/install"
    export STUB_DOCKER_RUNNING=0
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" doctor
    assert_eq "1" "$LAST_STATUS" "doctor exits 1 when the daemon is down"
    assert_contains "$LAST_OUTPUT" "Docker daemon is not reachable" "doctor reports the daemon"

    begin_case "doctor-invalid-config"
    make_install "${CASE_DIR}/install"
    sed -i 's/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=short/' "${CASE_DIR}/install/.env"
    chmod 600 "${CASE_DIR}/install/.env"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" doctor
    assert_eq "1" "$LAST_STATUS" "doctor exits 1 for invalid configuration"
    assert_contains "$LAST_OUTPUT" "Configuration validation failed" "doctor reports invalid configuration"

    begin_case "doctor-help"
    run_cli "$CASE_DIR" doctor --help
    assert_eq "0" "$LAST_STATUS" "doctor --help exits 0"

    begin_case "doctor-invalid-option"
    run_cli "$CASE_DIR" doctor --bogus
    assert_eq "2" "$LAST_STATUS" "doctor rejects unknown options"
}

# ------------------------------------------------------------------------------
# Tests: install delegation
# ------------------------------------------------------------------------------
test_install_delegation() {
    begin_case "install-help"
    run_cli "$CASE_DIR" install --help
    assert_eq "0" "$LAST_STATUS" "install --help exits 0"
    assert_contains "$LAST_OUTPUT" "Delegates to the audited" "install explains delegation"

    begin_case "install-missing-installer"
    use_isolated_cli
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" install
    assert_eq "1" "$LAST_STATUS" "install fails when no installer is available"
    assert_contains "$LAST_OUTPUT" "Installer script not found" "install explains the missing installer"

    begin_case "install-dry-run"
    use_isolated_cli
    make_install "${CASE_DIR}/install"
    mkdir -p "${CASE_DIR}/data/scripts"
    cat > "${CASE_DIR}/data/scripts/install.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_STATE}/installer.log"
exit 0
STUB
    chmod +x "${CASE_DIR}/data/scripts/install.sh"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" install --dry-run --port 9999
    assert_eq "0" "$LAST_STATUS" "install --dry-run exits 0"
    assert_contains "$LAST_OUTPUT" "Dry run" "install --dry-run explains the plan"
    assert_not_file "${STUB_STATE}/installer.log" "install --dry-run does not run the installer"

    begin_case "install-delegates"
    use_isolated_cli
    make_install "${CASE_DIR}/install"
    mkdir -p "${CASE_DIR}/data/scripts"
    cat > "${CASE_DIR}/data/scripts/install.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_STATE}/installer.log"
exit 0
STUB
    chmod +x "${CASE_DIR}/data/scripts/install.sh"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" --project-name sentinelforge install --port 9999
    assert_eq "0" "$LAST_STATUS" "install delegates successfully"
    assert_contains "$(cat "${STUB_STATE}/installer.log" 2>/dev/null || true)" \
        "--dir ${CASE_DIR}/install" "install passes --dir to the installer"
    assert_contains "$(cat "${STUB_STATE}/installer.log" 2>/dev/null || true)" \
        "--project-name sentinelforge" "install passes --project-name to the installer"
    assert_contains "$(cat "${STUB_STATE}/installer.log" 2>/dev/null || true)" \
        "--port 9999" "install passes installer options through"

    begin_case "install-failure"
    use_isolated_cli
    make_install "${CASE_DIR}/install"
    mkdir -p "${CASE_DIR}/data/scripts"
    cat > "${CASE_DIR}/data/scripts/install.sh" <<'STUB'
#!/usr/bin/env bash
echo "installer failed" >&2
exit 1
STUB
    chmod +x "${CASE_DIR}/data/scripts/install.sh"
    run_cli "$CASE_DIR" --dir "${CASE_DIR}/install" install
    assert_eq "1" "$LAST_STATUS" "install propagates installer failure"
}

# ------------------------------------------------------------------------------
# Tests: install-cli.sh
# ------------------------------------------------------------------------------
test_install_cli() {
    begin_case "install-cli-help"
    run_install_cli "$INSTALL_CLI_SCRIPT" --help
    assert_eq "0" "$LAST_STATUS" "install-cli --help exits 0"
    assert_contains "$LAST_OUTPUT" "--bin-dir" "install-cli documents --bin-dir"
    assert_contains "$LAST_OUTPUT" "--uninstall" "install-cli documents --uninstall"

    run_install_cli "$INSTALL_CLI_SCRIPT" --version
    assert_eq "0" "$LAST_STATUS" "install-cli --version exits 0"
    assert_contains "$LAST_OUTPUT" "installer 1.0.0" "install-cli prints its version"

    begin_case "install-cli-local"
    local bin="${CASE_DIR}/bin" data="${CASE_DIR}/data"
    run_install_cli "$INSTALL_CLI_SCRIPT" --bin-dir "$bin" --data-dir "$data"
    assert_eq "0" "$LAST_STATUS" "install-cli local install exits 0"
    assert_file "${bin}/sentinelforge" "install-cli creates the launcher"
    assert_file "${data}/scripts/sentinelforge" "install-cli installs the CLI"
    assert_file "${data}/scripts/install.sh" "install-cli installs the companion installer"
    assert_file "${data}/scripts/uninstall.sh" "install-cli installs the companion uninstaller"
    assert_file "${data}/deploy/docker-compose.yml" "install-cli installs the Compose file"
    assert_file "${data}/deploy/.env.example" "install-cli installs the environment example"
    assert_file "${data}/deploy/config/nginx.conf" "install-cli installs the gateway configuration"
    assert_file "${data}/.sentinelforge-cli" "install-cli writes a data-directory marker"
    assert_mode "${bin}/sentinelforge" "755" "launcher is 0755"
    assert_mode "${data}/scripts/sentinelforge" "755" "CLI is 0755"
    assert_not_file "${CASE_DIR}/home/.sentinelforge" "install-cli does not create a deployment"

    run_cli_env "$CASE_DIR" "$bin/sentinelforge" --version
    assert_eq "0" "$LAST_STATUS" "installed launcher runs the CLI"
    assert_contains "$LAST_OUTPUT" "sentinelforge CLI 1.0.0" "launcher reports the CLI version"

    run_install_cli "$INSTALL_CLI_SCRIPT" --bin-dir "$bin" --data-dir "$data"
    assert_eq "0" "$LAST_STATUS" "install-cli can reinstall over its own files"

    begin_case "install-cli-dry-run"
    local bin="${CASE_DIR}/bin" data="${CASE_DIR}/data"
    run_install_cli "$INSTALL_CLI_SCRIPT" --bin-dir "$bin" --data-dir "$data" --dry-run
    assert_eq "0" "$LAST_STATUS" "install-cli --dry-run exits 0"
    assert_contains "$LAST_OUTPUT" "Dry run" "install-cli --dry-run explains the plan"
    assert_not_file "${bin}/sentinelforge" "install-cli --dry-run creates no launcher"

    begin_case "install-cli-refuses-unmarked-data"
    mkdir -p "${CASE_DIR}/data"
    printf 'do not overwrite\n' > "${CASE_DIR}/data/important.txt"
    run_install_cli "$INSTALL_CLI_SCRIPT" --bin-dir "${CASE_DIR}/bin" --data-dir "${CASE_DIR}/data"
    assert_eq "1" "$LAST_STATUS" "install-cli refuses a non-empty unmarked data directory"
    assert_contains "$LAST_OUTPUT" "Refusing to install" "install-cli explains the refusal"
    assert_file "${CASE_DIR}/data/important.txt" "install-cli does not overwrite user files"

    begin_case "install-cli-uninstall"
    local bin="${CASE_DIR}/bin" data="${CASE_DIR}/data"
    run_install_cli "$INSTALL_CLI_SCRIPT" --bin-dir "$bin" --data-dir "$data"
    assert_eq "0" "$LAST_STATUS" "baseline install-cli succeeds"
    mkdir -p "${CASE_DIR}/home/.sentinelforge"
    printf 'keep me\n' > "${CASE_DIR}/home/.sentinelforge/keep"
    mkdir -p "${CASE_DIR}/backups"
    printf 'keep me too\n' > "${CASE_DIR}/backups/keep"

    run_install_cli "$INSTALL_CLI_SCRIPT" --bin-dir "$bin" --data-dir "$data" --uninstall
    assert_eq "1" "$LAST_STATUS" "install-cli --uninstall requires --yes without a terminal"
    assert_file "${bin}/sentinelforge" "cancelled uninstall keeps the launcher"

    run_install_cli "$INSTALL_CLI_SCRIPT" --bin-dir "$bin" --data-dir "$data" --uninstall --yes
    assert_eq "0" "$LAST_STATUS" "install-cli --uninstall --yes exits 0"
    assert_not_file "${bin}/sentinelforge" "uninstall removes the launcher"
    assert_not_file "${data}" "uninstall removes the CLI data directory"
    assert_file "${CASE_DIR}/home/.sentinelforge/keep" "uninstall preserves deployment data"
    assert_file "${CASE_DIR}/backups/keep" "uninstall preserves backups"

    begin_case "install-cli-remote"
    mkdir -p "${CASE_DIR}/solo/scripts"
    cp "$INSTALL_CLI_SCRIPT" "${CASE_DIR}/solo/scripts/install-cli.sh"
    local bin="${CASE_DIR}/bin" data="${CASE_DIR}/data"
    run_install_cli "${CASE_DIR}/solo/scripts/install-cli.sh" --bin-dir "$bin" --data-dir "$data"
    assert_eq "0" "$LAST_STATUS" "install-cli remote mode exits 0"
    assert_contains "$LAST_OUTPUT" "Downloading SentinelForge CLI" "install-cli reports remote downloads"
    assert_file "${data}/scripts/sentinelforge" "remote mode installs the CLI"
    assert_file "${data}/scripts/install.sh" "remote mode installs the installer"
    assert_file "${data}/deploy/docker-compose.yml" "remote mode installs deployment assets"
    assert_file "${bin}/sentinelforge" "remote mode creates the launcher"

    begin_case "install-cli-remote-failure"
    mkdir -p "${CASE_DIR}/solo/scripts"
    cp "$INSTALL_CLI_SCRIPT" "${CASE_DIR}/solo/scripts/install-cli.sh"
    export STUB_DOWNLOAD_FAIL=1
    run_install_cli "${CASE_DIR}/solo/scripts/install-cli.sh" \
        --bin-dir "${CASE_DIR}/bin" --data-dir "${CASE_DIR}/data"
    assert_eq "1" "$LAST_STATUS" "install-cli fails when downloads fail"
    assert_contains "$LAST_OUTPUT" "Unable to download" "install-cli explains the download failure"
    assert_not_file "${CASE_DIR}/bin/sentinelforge" "failed remote install creates no launcher"
}

# ------------------------------------------------------------------------------
# Run
# ------------------------------------------------------------------------------
main() {
    write_stubs
    PORT=$(free_port)
    export PORT

    printf 'SentinelForge CLI test suite\n'
    printf 'Work directory: %s\n' "$WORK_ROOT"

    test_help_and_version
    test_preconditions
    test_status
    test_start_stop_restart
    test_logs
    test_backup
    test_restore
    test_update
    test_uninstall
    test_doctor
    test_install_delegation
    test_install_cli

    printf '\n%s\n' "----------------------------------------"
    printf 'Passed: %s   Failed: %s\n' "$PASS_COUNT" "$FAIL_COUNT"

    if (( FAIL_COUNT > 0 )); then
        exit 1
    fi
}

main "$@"
