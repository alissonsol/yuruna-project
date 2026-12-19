#!/bin/bash
# Version: 2026.12.18
# LICENSEURI https://yuruna.link/license
# Copyright (c) 2019-2026 by Alisson Sol et al.
# GUID: 4249dfed-2f1f-40bf-b2f9-d7c3cdd04860
# --- REGION: Initialize environment
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export NONINTERACTIVE=1

# --- REGION: Load retry helpers
# See https://yuruna.link/4220a755-0003
. /usr/local/lib/yuruna/yuruna-retry.sh

# --- REGION: Resolve guest user
REAL_USER="${SUDO_USER:-$USER}"
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
if [ -z "$REAL_HOME" ]; then
    echo "ERROR: no home directory found for guest user ${REAL_USER}." >&2
    exit 1
fi

# --- REGION: Configuration
# See https://yuruna.link/4286c679-0008
SCHEMA_SQL="$REAL_HOME/yuruna/data/work/project/example/text-to-sql/db/schema.sql"
DBNAME="yuruna_demo"
APP_ROLE="yuruna_agent_ro"
# Owner-only copy of the role's password, read by Set-DatabaseSecret.ps1 when the
# workload step publishes it to the cluster.
APP_PW_DIR="$REAL_HOME/.text-to-sql"
APP_PW_FILE="$APP_PW_DIR/agent_ro.password"
PGCONF="/etc/postgresql/18/main/postgresql.conf"
PGHBA="/etc/postgresql/18/main/pg_hba.conf"
POD_CIDR="10.244.0.0/16"

# Password handling must suspend the fetch-and-execute trace.
# See https://yuruna.link/4286c679-0008
XTRACE_WAS_ON=false
# --- REGION: xtrace_off
xtrace_off() {
  case $- in *x*) XTRACE_WAS_ON=true ;; *) XTRACE_WAS_ON=false ;; esac
  set +x
}
# --- REGION: xtrace_restore
xtrace_restore() {
  if $XTRACE_WAS_ON; then set -x; fi
}

# --- REGION: set_app_role_password
# Keep the role password out of arguments, traces, and database statement logs.
# See https://yuruna.link/4286c679-0008
set_app_role_password() {
  local pw err
  xtrace_off
  pw=$(openssl rand -hex 24)
  if [[ ! "$pw" =~ ^[0-9a-f]{48}$ ]]; then
    echo "ERROR: openssl did not return 24 random bytes as 48 hex characters." >&2
    exit 1
  fi
  # The script stops SQL logs for the password change. It removes the password from psql errors.
  # See https://yuruna.link/4286c679-0008
  if ! err=$(printf "SET log_statement = 'none';\nSET log_min_duration_statement = -1;\nSET log_min_error_statement = 'panic';\nALTER ROLE %s LOGIN PASSWORD '%s';\n" "$APP_ROLE" "$pw" \
      | sudo -u postgres psql -v ON_ERROR_STOP=1 -d "$DBNAME" -f - 2>&1 >/dev/null); then
    echo "ERROR: could not set the ${APP_ROLE} password:" >&2
    printf '%s\n' "${err//"$pw"/<redacted>}" >&2
    exit 1
  fi
  # The test user must be the owner of the password file. The permissions also apply to existing paths.
  # See https://yuruna.link/4286c679-0008
  (
    umask 077
    mkdir -p "$APP_PW_DIR"
    chmod 700 "$APP_PW_DIR"
    rm -f "$APP_PW_FILE"
    printf '%s\n' "$pw" > "$APP_PW_FILE"
    chmod 600 "$APP_PW_FILE"
  )
  chown "$REAL_USER:" "$APP_PW_DIR" "$APP_PW_FILE"
  xtrace_restore
  echo "  ${APP_ROLE} password set; a copy is stored in ${APP_PW_FILE}"
}

# --- REGION: app_role_tcp_login
# This TCP login uses the password file for the read-only role.
# If the password is incorrect or the test cannot read the file, the test fails before deployment.
# The -w option prevents a password prompt if the password is empty.
app_role_tcp_login() {
  local host="$1" pw='' ok=false
  xtrace_off
  IFS= read -r pw < "$APP_PW_FILE" || true
  if PGPASSWORD="$pw" psql -w -h "$host" -U "$APP_ROLE" -d "$DBNAME" \
       -tAc 'SELECT count(*) FROM customer' >/dev/null 2>&1; then
    ok=true
  fi
  pw=''
  xtrace_restore
  $ok
}

# --- REGION: Validate schema source
if [ ! -r "$SCHEMA_SQL" ]; then
  echo "ERROR: schema not found at $SCHEMA_SQL" >&2
  echo "       The project repo must be synced to the guest (~/yuruna/data/work/project)." >&2
  exit 1
fi

# --- REGION: Configure PostgreSQL
echo ""
echo -e "\e[1;36m==== configure PostgreSQL cluster (ssl off, listen, pg_hba) ====\e[0m"
# An empty guest certificate can prevent this demo cluster from starting.
# See https://yuruna.link/4286c679-0008
if grep -qE '^[[:space:]]*ssl[[:space:]]*=[[:space:]]*on' "$PGCONF"; then
  sudo sed -i 's/^[[:space:]]*ssl[[:space:]]*=[[:space:]]*on/ssl = off/' "$PGCONF"
  echo "  ssl = off"
fi
# Listen on all interfaces so in-cluster pods can dial the node IP (default is
# 'localhost', which only accepts the loopback the pod network never reaches).
if ! grep -qE "^[[:space:]]*listen_addresses[[:space:]]*=[[:space:]]*'\*'" "$PGCONF"; then
  if grep -qE "^[[:space:]]*#?[[:space:]]*listen_addresses" "$PGCONF"; then
    sudo sed -i "s/^[[:space:]]*#\?[[:space:]]*listen_addresses[[:space:]]*=.*/listen_addresses = '*'/" "$PGCONF"
  else
    echo "listen_addresses = '*'" | sudo tee -a "$PGCONF" >/dev/null
  fi
  echo "  listen_addresses = '*'"
fi
# Admit the Flannel pod CIDR and directly connected node networks using SCRAM.
# See https://yuruna.link/4286c679-0008
HBA_MARK="# yuruna text-to-sql: allow in-cluster pods to reach the DB"
if ! grep -qF "$HBA_MARK" "$PGHBA"; then
  sudo tee -a "$PGHBA" >/dev/null <<EOF

$HBA_MARK
host    all    all    ${POD_CIDR}    scram-sha-256
host    all    all    samenet        scram-sha-256
EOF
  echo "  pg_hba: host all all ${POD_CIDR} + samenet (scram-sha-256)"
fi

# --- REGION: Wait for readiness
echo ""
echo -e "\e[1;36m==== ensure PostgreSQL is accepting connections ====\e[0m"
# The restart applies the configuration changes. With the wrapper, the cluster can stay offline.
# The script uses pg_ctlcluster to restart the cluster directly.
sudo pg_ctlcluster 18 main restart 2>/dev/null \
  || sudo pg_ctlcluster 18 main start 2>/dev/null || true
pg_ready=false
for i in $(seq 1 30); do
  if sudo -u postgres psql -tAc 'SELECT 1' >/dev/null 2>&1; then pg_ready=true; break; fi
  sudo pg_ctlcluster 18 main start 2>/dev/null || true
  echo "  waiting for postgres cluster ($i/30)..."
  sleep 2
done
if [ "$pg_ready" != true ]; then
  echo "ERROR: PostgreSQL cluster did not become ready." >&2
  sudo pg_lsclusters 2>&1 || true
  sudo tail -n 30 /var/log/postgresql/postgresql-18-main.log 2>&1 || true
  exit 1
fi
sudo -u postgres psql -tAc "SHOW server_version;" | sed 's/^/  server_version: /'

# --- REGION: Load database schema
echo ""
echo -e "\e[1;36m==== create ${DBNAME} + load schema ====\e[0m"
if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='${DBNAME}'" | grep -q 1; then
  sudo -u postgres createdb "$DBNAME"
  echo "  created database: $DBNAME"
else
  echo "  database $DBNAME already present"
fi
# The postgres account cannot read files in the home directory of the test user (0750).
# The test user opens the SQL file and sends the data to psql on standard input.
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "$DBNAME" -f - < "$SCHEMA_SQL" >/dev/null
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "$DBNAME" -f - \
  < "$(dirname "$SCHEMA_SQL")/test-agent-permissions.sql" >/dev/null
echo "  schema loaded into $DBNAME"

# schema.sql creates the read-only agent role without a password, and only
# when it is absent. Every run sets a new password, so a role that pre-existed
# gets one too.
set_app_role_password

# --- REGION: Verify database access
echo ""
echo -e "\e[1;36m==== verify seed data + role TCP login ====\e[0m"
rows=$(sudo -u postgres psql -tA -d "$DBNAME" -c "SELECT count(*) FROM customer" 2>/dev/null | tr -d '[:space:]')
echo "  customer rows: ${rows:-0}"
if [ "${rows:-0}" -lt 1 ]; then
  echo "ERROR: schema/seed did not load (customer table empty)." >&2
  exit 1
fi
# The page can give HTTP 200 while all queries fail.
# A login failure at the IP address of the node must stop the test.
# See https://yuruna.link/4286c679-0008
NODE_IP=$(ip -4 route get 1.1.1.1 2>/dev/null \
  | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
[ -z "${NODE_IP:-}" ] && NODE_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
if [ -z "${NODE_IP:-}" ]; then
  echo "ERROR: could not determine the node IP address the deployed pod dials." >&2
  exit 1
fi
echo "  node IP (pods dial this): ${NODE_IP}"
# The cluster restarted moments ago, so a few short retries let its listener
# on the node address come up before the probe counts as failed.
tcp_login_ok=false
for i in 1 2 3 4 5; do
  if app_role_tcp_login "$NODE_IP"; then tcp_login_ok=true; break; fi
  if [ "$i" -lt 5 ]; then sleep 2; fi
done
if [ "$tcp_login_ok" != true ]; then
  echo "ERROR: TCP login as ${APP_ROLE} to ${NODE_IP}:5432 failed." >&2
  echo "       The deployed pod uses this path, so its queries would fail." >&2
  echo "       Check listen_addresses/pg_hba and that PostgreSQL restarted." >&2
  exit 1
fi
echo "  ${APP_ROLE} TCP login over ${NODE_IP}:5432 OK (the deployed pod uses this path)"

# --- REGION: Completion
# Definite end-of-script line keeps the headless Hyper-V console repainting up
# to the fetch-and-execute handoff.
echo -e "\e[1;32m==== text-to-sql PostgreSQL ready (${DBNAME} + ${APP_ROLE}). ====\e[0m"
