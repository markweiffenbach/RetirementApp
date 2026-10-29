#!/bin/bash
# Richtet die automatische wöchentliche Neuinstallation der Rente-App ein (einmalig ausführen).
# Danach prüft macOS stündlich – solange der Mac an ist und du angemeldet bist –, ob ein
# gekoppeltes iPhone fällig und im selben WLAN erreichbar ist, und installiert dann neu.

set -e

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_DIR/Tools/auto-deploy/rente-deploy.sh"
STATE_DIR="$HOME/Library/Application Support/RenteAutoDeploy"
LABEL="local.rente.autodeploy"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/RenteAutoDeploy.log"

mkdir -p "$STATE_DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
chmod +x "$SCRIPT"

# Team-ID aus dem Xcode-Projekt übernehmen (wird in Xcode unter „Signing & Capabilities“ gesetzt)
TEAM_ID="$(grep -Eo 'DEVELOPMENT_TEAM = [A-Z0-9]+;' "$REPO_DIR/Rentenplanung.xcodeproj/project.pbxproj" 2>/dev/null \
    | head -1 | sed -E 's/DEVELOPMENT_TEAM = ([A-Z0-9]+);/\1/')"
if [[ -z "$TEAM_ID" ]]; then
    echo "Keine Team-ID im Xcode-Projekt gefunden."
    echo "Bitte in Xcode: Target „Rentenplanung“ → Signing & Capabilities → Team wählen, dann dieses Skript erneut starten."
    exit 1
fi
echo "$TEAM_ID" > "$STATE_DIR/team-id"
echo "Team-ID übernommen: $TEAM_ID"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$SCRIPT</string>
    </array>
    <key>StartInterval</key>
    <integer>3600</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>ProcessType</key>
    <string>Background</string>
    <key>StandardOutPath</key>
    <string>$LOG</string>
    <key>StandardErrorPath</key>
    <string>$LOG</string>
</dict>
</plist>
PLIST

launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"

echo
echo "Fertig. Die App wird jetzt automatisch erneuert, sobald ein iPhone 6 Tage alt und erreichbar ist."
echo "Protokoll:  $LOG"
echo "Sofort testen:  $SCRIPT --force"
