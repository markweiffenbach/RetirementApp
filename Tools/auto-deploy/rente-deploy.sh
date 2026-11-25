#!/bin/bash
# Installiert die Rente-App automatisch neu auf allen gekoppelten iPhones, deren letzte
# Installation mindestens DEPLOY_INTERVAL_DAYS her ist – sofern sie (per WLAN oder Kabel)
# erreichbar sind. Wird stündlich von launchd aufgerufen (siehe install-auto-deploy.sh).
#
# Mit kostenloser Apple-ID ist jede Installation nur 7 Tage gültig. Damit die Frist wirklich
# verlängert wird, löscht das Skript vor dem Bauen das zwischengespeicherte Signier-Profil
# dieser App; Xcode holt dann ein neues, wieder 7 Tage gültiges Profil.
#
# Aufruf von Hand:  Tools/auto-deploy/rente-deploy.sh [--force]

set -o pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STATE_DIR="$HOME/Library/Application Support/RenteAutoDeploy"
BUILD_DIR="${STATE_DIR}/build"
LOCK_DIR="${STATE_DIR}/lock"
DEPLOY_INTERVAL_DAYS="${DEPLOY_INTERVAL_DAYS:-6}"
FORCE=0
[[ "${1:-}" == "--force" ]] && FORCE=1

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p "${STATE_DIR}"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S')  $*"; }

notify() {
    /usr/bin/osascript -e "display notification \"$2\" with title \"$1\"" >/dev/null 2>&1 || true
}

# Nur eine Instanz gleichzeitig. Bricht ein Lauf ab (z. B. Ruhezustand), bleibt die Sperre
# liegen – sie wird freigegeben, wenn der eingetragene Prozess nicht mehr läuft.
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    holder="$(cat "$LOCK_DIR/pid" 2>/dev/null)"
    if [[ -n "${holder}" ]] && kill -0 "${holder}" 2>/dev/null; then
        log "Läuft bereits (Prozess ${holder}) – übersprungen."
        exit 0
    fi
    log "Verwaiste Sperre gefunden – wird entfernt."
    rm -rf "$LOCK_DIR"
    mkdir "$LOCK_DIR" || exit 0
fi
echo $$ > "$LOCK_DIR/pid"
trap 'rm -rf "$LOCK_DIR"' EXIT

BUNDLE_ID="$(grep -E '^[[:space:]]*PRODUCT_BUNDLE_IDENTIFIER:' "$REPO_DIR/project.yml" | head -1 \
    | sed -E 's/.*:[[:space:]]*//; s/[[:space:]]*$//')"
# Team-ID wird beim Einrichten gespeichert (xcodegen würde sie sonst aus dem Projekt entfernen)
TEAM_ID="$(cat "${STATE_DIR}/team-id" 2>/dev/null)"
if [[ -z "${BUNDLE_ID}" ]]; then
    log "Bundle-ID nicht in project.yml gefunden."
    exit 1
fi

# --- 1. Welche iPhones sind fällig und erreichbar? -------------------------------------------
DEVICES_JSON="${STATE_DIR}/devices.json"
if ! xcrun devicectl list devices --json-output "$DEVICES_JSON" >/dev/null 2>&1; then
    log "devicectl nicht verfügbar (Xcode installiert?)."
    exit 1
fi

# Geräte, die nie automatisch installiert werden sollen (ein Name oder eine Kennung pro Zeile)
IGNORE_FILE="${STATE_DIR}/ignore-devices.txt"
is_ignored() {
    [[ -f "$IGNORE_FILE" ]] || return 1
    grep -Fxq -- "$1" "$IGNORE_FILE" || grep -Fxq -- "$2" "$IGNORE_FILE"
}

DUE_DEVICES=()
while IFS=$'\t' read -r identifier name; do
    [[ -z "${identifier}" ]] && continue
    is_ignored "${identifier}" "${name}" && continue
    stamp="${STATE_DIR}/last-deploy-${identifier}"
    if [[ $FORCE -eq 0 && -f "$stamp" ]]; then
        age_days=$(( ( $(date +%s) - $(stat -f %m "$stamp") ) / 86400 ))
        if (( age_days < DEPLOY_INTERVAL_DAYS )); then
            continue
        fi
    fi
    DUE_DEVICES+=("${identifier}|${name}")
done < <(/usr/bin/python3 - "$DEVICES_JSON" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for device in data.get("result", {}).get("devices", []):
    hardware = device.get("hardwareProperties", {})
    connection = device.get("connectionProperties", {})
    # Nur echte iPhones/iPads – simulierte Geräte aus Xcode überspringen
    if hardware.get("platform") != "iOS" or hardware.get("reality", "physical") != "physical":
        continue
    if "simulator" in str(hardware.get("deviceType", "")).lower():
        continue
    if connection.get("pairingState") != "paired":
        continue
    name = device.get("deviceProperties", {}).get("name", "iPhone")
    print(f"{device.get('identifier', '')}\t{name}")
PY
)

if (( ${#DUE_DEVICES[@]} == 0 )); then
    log "Kein iPhone fällig."
    exit 0
fi

# Erreichbarkeit prüfen (baut bei Bedarf die WLAN-Verbindung auf)
REACHABLE=()
for entry in "${DUE_DEVICES[@]}"; do
    identifier="${entry%%|*}"; name="${entry#*|}"
    if xcrun devicectl device info details --device "${identifier}" >/dev/null 2>&1; then
        REACHABLE+=("$entry")
    else
        log "„${name}“ ist fällig, aber gerade nicht erreichbar (anderes WLAN, gesperrt oder aus)."
    fi
done

if (( ${#REACHABLE[@]} == 0 )); then
    exit 0
fi

# --- 2. Altes Signier-Profil dieser App entfernen, damit ein neues (7 Tage) geholt wird ------
for profile_dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" \
                   "$HOME/Library/MobileDevice/Provisioning Profiles"; do
    [[ -d "$profile_dir" ]] || continue
    for profile in "$profile_dir"/*.mobileprovision; do
        [[ -f "$profile" ]] || continue
        decoded="${STATE_DIR}/profile.plist"
        /usr/bin/security cms -D -i "$profile" > "$decoded" 2>/dev/null || continue
        app_id="$(/usr/bin/plutil -extract Entitlements.application-identifier raw -o - "$decoded" 2>/dev/null)"
        rm -f "$decoded"
        if [[ "$app_id" == *".${BUNDLE_ID}" ]]; then
            rm -f "$profile"
            log "Altes Profil entfernt: $(basename "$profile")"
        fi
    done
done

# --- 3. Bauen -----------------------------------------------------------------------------
cd "$REPO_DIR" || exit 1
if command -v xcodegen >/dev/null 2>&1; then
    xcodegen generate --quiet >/dev/null 2>&1 || log "xcodegen fehlgeschlagen – nutze vorhandenes Projekt."
fi

log "Baue App (Bundle-ID ${BUNDLE_ID}) …"
if ! xcodebuild build \
        -project Rentenplanung.xcodeproj \
        -scheme Rentenplanung \
        -configuration Release \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "$BUILD_DIR" \
        -allowProvisioningUpdates \
        -allowProvisioningDeviceRegistration \
        ${TEAM_ID:+DEVELOPMENT_TEAM="$TEAM_ID"} \
        -quiet > "${STATE_DIR}/last-build.log" 2>&1; then
    log "Build fehlgeschlagen – Details: ${STATE_DIR}/last-build.log"
    if grep -qiE 'No Accounts|sign in|session has expired|Unable to log in' "${STATE_DIR}/last-build.log"; then
        log "  → Xcode ist nicht mehr mit der Apple-ID angemeldet: Xcode → Settings → Accounts → Apple-ID neu anmelden."
        notify "Rente: Apple-ID in Xcode abgemeldet" "Xcode → Settings → Accounts öffnen und die Apple-ID neu anmelden. Danach Xcode schließen."
    else
        notify "Rente: Neuinstallation fehlgeschlagen" "Details im Protokoll: ~/Library/Logs/RenteAutoDeploy.log"
    fi
    exit 1
fi

APP_PATH="$BUILD_DIR/Build/Products/Release-iphoneos/Rentenplanung.app"
if [[ ! -d "${APP_PATH}" ]]; then
    log "App nicht gefunden: ${APP_PATH}"
    exit 1
fi

# --- 4. Installieren (Daten bleiben erhalten) ---------------------------------------------
for entry in "${REACHABLE[@]}"; do
    identifier="${entry%%|*}"; name="${entry#*|}"
    log "Installiere auf „${name}“ …"
    install_log="${STATE_DIR}/install-${identifier}.log"
    if xcrun devicectl device install app --device "${identifier}" "${APP_PATH}" > "${install_log}" 2>&1; then
        touch "${STATE_DIR}/last-deploy-${identifier}"
        log "„${name}“: erneuert, wieder 7 Tage gültig."
        notify "Rente-App erneuert" "„${name}“ ist wieder 7 Tage gültig."
    else
        reason="$(grep -iE 'error|fehler|failed|locked|gesperrt|provision|profile' "${install_log}" | head -3 | tr '\n' ' ')"
        log "„${name}“: Installation fehlgeschlagen – nächster Versuch in einer Stunde. Grund: ${reason:-siehe $install_log}"
        if grep -qiE 'error 4016|usage assertion' "${install_log}"; then
            log "  → Das iPhone hat den Zugriff abgelehnt: gesperrt, Bildschirm aus oder die Verbindung wurde auf dem iPhone beendet."
            log "    Hilft entsperren nicht: iPhone neu starten oder einmal per Kabel anschließen und erneut versuchen."
        elif grep -qiE 'provision|profile|not registered|nicht registriert' "${install_log}"; then
            log "  → Tipp: Dieses iPhone einmal per Kabel anschließen und in Xcode mit ihm als Ziel auf ▶ drücken."
        fi
    fi
done
