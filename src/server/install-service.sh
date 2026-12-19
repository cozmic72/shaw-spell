#!/bin/bash
# Install the spell server for the current user, replacing any earlier one.
# Usage: install-service.sh <Shaw-Spell.service> <LaunchAgent plist template>
#
# Run by the installer app and by `make install`.

set -euo pipefail

BUNDLE="$1"
PLIST_TEMPLATE="$2"

LABEL="io.joro.Shaw-Spell"
SERVICE="gui/$(id -u)/$LABEL"
SERVICES_DIR="$HOME/Library/Services"
INSTALLED_BUNDLE="$SERVICES_DIR/Shaw-Spell.service"
AGENT_PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/Shaw-Spell.log"
STOP_TIMEOUT_SECONDS=10
# launchd waits ten seconds before restarting a server that died, so one that died
# at launch is still down after this.
STARTUP_SECONDS=3

is_loaded() {
    launchctl print "$SERVICE" >/dev/null 2>&1
}

stop_server() {
    is_loaded || return 0
    # bootout can report "in progress" and finish later, so the test of success
    # is that the service has gone.
    launchctl bootout "$SERVICE" || true
    local deadline=$((SECONDS + STOP_TIMEOUT_SECONDS))
    while is_loaded; do
        if [ "$SECONDS" -ge "$deadline" ]; then
            echo "The running spell server did not stop." >&2
            exit 1
        fi
        sleep 0.1
    done
}

log_size() {
    if [ -e "$LOG" ]; then stat -f %z "$LOG"; else echo 0; fi
}

start_server() {
    local log_size_before status
    log_size_before="$(log_size)"
    launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST"
    sleep "$STARTUP_SECONDS"
    status="$(launchctl print "$SERVICE")"
    if ! grep -q 'state = running' <<< "$status"; then
        echo "The spell server stopped as soon as it started. It logged:" >&2
        tail -c "+$((log_size_before + 1))" "$LOG" | tail -n 5 >&2
        exit 1
    fi
}

mkdir -p "$SERVICES_DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"

# Prepare everything before stopping, so that a failure here leaves the old server running.
STAGING="$(mktemp -d "$SERVICES_DIR/.Shaw-Spell.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
cp -R "$BUNDLE" "$STAGING/Shaw-Spell.service"
sed "s|__HOME__|$HOME|g" "$PLIST_TEMPLATE" > "$STAGING/$LABEL.plist"

echo "Stopping any running spell server..."
stop_server

echo "Installing the spell server..."
rm -rf "$INSTALLED_BUNDLE"
mv "$STAGING/Shaw-Spell.service" "$INSTALLED_BUNDLE"
mv "$STAGING/$LABEL.plist" "$AGENT_PLIST"

# Version 1.3 and earlier kept Hunspell dictionaries here. The other files in the
# folder are the user's own learned words.
rm -f "$HOME/Library/Spelling/io.joro.shaw-spell."*

echo "Starting the spell server..."
start_server
