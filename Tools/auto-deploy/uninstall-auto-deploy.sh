#!/bin/bash
# Entfernt die automatische Neuinstallation wieder.
LABEL="local.rente.autodeploy"
launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Library/Application Support/RenteAutoDeploy"
echo "Automatische Neuinstallation entfernt."
