#!/bin/bash
set -euo pipefail

CONFIG_DIR="/home/bwdc/.config/Bitwarden Directory Connector"
DATA_FILE="${CONFIG_DIR}/data.json"
FILTER_DIR="${FILTER_DIR:-/filters}"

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
AUTO_CONFIRM_ENABLED="${AUTO_CONFIRM_ENABLED:-false}"

# ── Filter aus Textdateien bauen ─────────────────────────────
# Liest eine Filter-Datei und gibt LDAP-Ausschlüsse zurück.
# Argumente: $1=Dateipfad, $2=LDAP-Attribut (mail/cn)
build_exclusions() {
  local file="$1"
  local attr="$2"
  local exclusions=""

  if [[ ! -f "$file" ]]; then
    return
  fi

  while IFS= read -r line; do
    # Kommentare und Leerzeilen ignorieren
    line="${line%%#*}"
    line="$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    [[ -z "$line" ]] && continue
    exclusions+="(!($attr=$line))"
  done < "$file"

  echo "$exclusions"
}

# User-Filter bauen
USER_EXCLUSIONS="$(build_exclusions "${FILTER_DIR}/filter-users.txt" "mail")"
if [[ -n "$USER_EXCLUSIONS" ]]; then
  LDAP_USER_FILTER="(&${LDAP_USER_FILTER}${USER_EXCLUSIONS})"
  echo "[$(date -Iseconds)] User-Filter: $(echo "$USER_EXCLUSIONS" | grep -o '(!' | wc -l) Ausschlüsse geladen"
else
  echo "[$(date -Iseconds)] Keine User-Ausschlüsse gefunden"
fi

# Gruppen-Filter bauen
GROUP_EXCLUSIONS="$(build_exclusions "${FILTER_DIR}/filter-groups.txt" "cn")"
if [[ -n "$GROUP_EXCLUSIONS" ]]; then
  LDAP_GROUP_FILTER="(&${LDAP_GROUP_FILTER}${GROUP_EXCLUSIONS})"
  echo "[$(date -Iseconds)] Gruppen-Filter: $(echo "$GROUP_EXCLUSIONS" | grep -o '(!' | wc -l) Ausschlüsse geladen"
else
  echo "[$(date -Iseconds)] Keine Gruppen-Ausschlüsse gefunden"
fi

export LDAP_USER_FILTER LDAP_GROUP_FILTER

echo "========================================"
echo " Bitwarden Directory Connector"
echo " Server:        ${BW_URL}"
echo " LDAP:          ${LDAP_HOST}:${LDAP_PORT}"
echo " Root:          ${LDAP_ROOT_PATH}"
echo " Interval:      ${SYNC_INTERVAL}s"
echo " Auto-Confirm:  ${AUTO_CONFIRM_ENABLED}"
echo "========================================"

# ── data.json aus Template erzeugen ──────────────────────────
TEMPLATE="/home/bwdc/data.json.tmpl"
if [[ -f "/config/data.json.tmpl" ]]; then
  TEMPLATE="/config/data.json.tmpl"
fi

echo "[$(date -Iseconds)] Generating data.json from template..."
envsubst < "$TEMPLATE" > "$DATA_FILE"

# ── Server-URL und Login (Directory Connector) ──────────────
echo "[$(date -Iseconds)] Configuring server: ${BW_URL}"
bwdc config server "${BW_URL}"

echo "[$(date -Iseconds)] Logging in (Directory Connector)..."
if ! bwdc login "${BW_CLIENTID}" "${BW_CLIENTSECRET}" --nointeraction; then
  echo "FATAL: bwdc login failed." >&2
  exit 1
fi
echo "[$(date -Iseconds)] Directory Connector login successful."

# ── inviteUsersAfterProvisioning IMMER false ─────────────────
bwdc config sync.inviteUsersAfterProvisioning false
echo "[$(date -Iseconds)] inviteUsersAfterProvisioning = false (gesichert)"

# ── Auto-Confirm: Bitwarden CLI vorbereiten ──────────────────
if [[ "$AUTO_CONFIRM_ENABLED" == "true" ]]; then
  if [[ -z "${BW_ADMIN_CLIENTID:-}" || -z "${BW_ADMIN_CLIENTSECRET:-}" || -z "${BW_ADMIN_PASSWORD:-}" ]]; then
    echo "WARNING: AUTO_CONFIRM_ENABLED=true, aber BW_ADMIN_CLIENTID, BW_ADMIN_CLIENTSECRET oder BW_ADMIN_PASSWORD fehlt!" >&2
    echo "         Auto-Confirm wird deaktiviert." >&2
    AUTO_CONFIRM_ENABLED="false"
  else
    echo "[$(date -Iseconds)] Auto-Confirm aktiv — konfiguriere Bitwarden CLI..."
    bw config server "${BW_URL}" 2>/dev/null
    echo "[$(date -Iseconds)] Bitwarden CLI konfiguriert (API-Key-Login)."
  fi
fi

# ── Auto-Confirm Funktion ────────────────────────────────────
# Bestätigt automatisch Org-Mitglieder im Status "Accepted".
# Nutzt die Bitwarden CLI (bw) mit einem Admin-Account.
auto_confirm_members() {
  local org_id="${BW_CLIENTID#organization.}"

  # bw CLI nutzt eigene Auth — in Subshell um Env nicht zu verschmutzen
  (
    # BW_CLIENTID/BW_CLIENTSECRET sind fuer die Org-API (bwdc),
    # bw CLI braucht eigene Credentials (Personal API Key)
    export BW_CLIENTID="$BW_ADMIN_CLIENTID"
    export BW_CLIENTSECRET="$BW_ADMIN_CLIENTSECRET"

    # Login mit Personal API Key (umgeht SSO)
    if ! bw login --apikey --raw 2>/dev/null; then
      echo "[$(date -Iseconds)] [AUTO-CONFIRM] bw login --apikey fehlgeschlagen"
      return 1
    fi

    # Vault mit Master-Passwort entschluesseln
    local session
    session=$(echo "$BW_ADMIN_PASSWORD" | bw unlock --raw 2>&1) || {
      echo "[$(date -Iseconds)] [AUTO-CONFIRM] bw unlock fehlgeschlagen: $session"
      bw logout 2>/dev/null || true
      return 1
    }
    export BW_SESSION="$session"

    # Org-Mitglieder abrufen
    local members
    members=$(bw list org-members --organizationid "$org_id" 2>/dev/null) || {
      echo "[$(date -Iseconds)] [AUTO-CONFIRM] Konnte Mitgliederliste nicht abrufen"
      bw logout 2>/dev/null || true
      return 1
    }

    # Status 1 = Accepted (wartet auf Bestätigung)
    local accepted
    accepted=$(echo "$members" | jq -r '.[] | select(.status == 1) | .id')

    if [[ -z "$accepted" ]]; then
      echo "[$(date -Iseconds)] [AUTO-CONFIRM] Keine unbestätigten Mitglieder"
    else
      local count=0
      local failed=0
      for id in $accepted; do
        local name
        name=$(echo "$members" | jq -r --arg id "$id" '.[] | select(.id == $id) | .email // .name // "unbekannt"')
        if bw confirm org-member "$id" --organizationid "$org_id" 2>/dev/null; then
          echo "[$(date -Iseconds)] [AUTO-CONFIRM] Bestätigt: $name"
          ((count++))
        else
          echo "[$(date -Iseconds)] [AUTO-CONFIRM] Fehler bei: $name ($id)"
          ((failed++))
        fi
      done
      echo "[$(date -Iseconds)] [AUTO-CONFIRM] Ergebnis: $count bestätigt, $failed fehlgeschlagen"
    fi

    bw logout 2>/dev/null || true
  )
}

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

  # Auto-Confirm nach jedem Sync
  if [[ "$AUTO_CONFIRM_ENABLED" == "true" ]]; then
    auto_confirm_members || true
  fi

  sleep "${SYNC_INTERVAL}"
done
