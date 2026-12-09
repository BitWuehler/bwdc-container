#!/bin/bash
set -euo pipefail

# ── D-Bus Session starten (bwdc braucht Secret Service/Keyring) ──
if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
  eval "$(dbus-launch --sh-syntax)"
  export DBUS_SESSION_BUS_ADDRESS
fi

CONFIG_DIR="/home/bwdc/.config/Bitwarden Directory Connector"
DATA_FILE="${CONFIG_DIR}/data.json"

# ── Validierung ──────────────────────────────────────────────
required_vars=(
  BW_CLIENTID BW_CLIENTSECRET BW_URL
  LDAP_HOST LDAP_PORT LDAP_ROOT_PATH LDAP_BIND_DN LDAP_BIND_PASSWORD
)
for var in "${required_vars[@]}"; do
  if [[ -z "${!var:-}" ]]; then
    echo "FATAL: Environment variable $var is not set." >&2
    exit 1
  fi
done

SYNC_INTERVAL="${SYNC_INTERVAL:-300}"

echo "========================================"
echo " Bitwarden Directory Connector"
echo " Server:   ${BW_URL}"
echo " LDAP:     ${LDAP_HOST}:${LDAP_PORT}"
echo " Root:     ${LDAP_ROOT_PATH}"
echo " Interval: ${SYNC_INTERVAL}s"
echo "========================================"

# ── data.json aus Template erzeugen ──────────────────────────
# ConfigMap-Mount hat Vorrang, sonst Fallback auf eingebautes Template
TEMPLATE="/home/bwdc/data.json.tmpl"
if [[ -f "/config/data.json.tmpl" ]]; then
  TEMPLATE="/config/data.json.tmpl"
fi

echo "[$(date -Iseconds)] Generating data.json from template..."
envsubst < "$TEMPLATE" > "$DATA_FILE"

# ── Server-URL und Login ────────────────────────────────────
echo "[$(date -Iseconds)] Configuring server: ${BW_URL}"
bwdc config server "${BW_URL}"

echo "[$(date -Iseconds)] Logging in..."
if ! bwdc login "${BW_CLIENTID}" "${BW_CLIENTSECRET}" --nointeraction; then
  echo "FATAL: bwdc login failed." >&2
  exit 1
fi
echo "[$(date -Iseconds)] Login successful."

# ── LDAP-Passwort setzen (verschlüsselt in data.json) ───────
echo "[$(date -Iseconds)] Setting LDAP bind password..."
bwdc config ldap.password --secretenv LDAP_BIND_PASSWORD

# ── inviteUsersAfterProvisioning sicherheitshalber setzen ────
bwdc config sync.inviteUsersAfterProvisioning false

# ── Sync-Loop ────────────────────────────────────────────────
echo "[$(date -Iseconds)] Starting sync loop (every ${SYNC_INTERVAL}s)..."
while true; do
  echo ""
  echo "[$(date -Iseconds)] ── Sync starting ──"
  if bwdc sync; then
    echo "[$(date -Iseconds)] ── Sync complete ──"
  else
    echo "[$(date -Iseconds)] ── Sync FAILED (exit code: $?) ──"
  fi
  sleep "${SYNC_INTERVAL}"
done
