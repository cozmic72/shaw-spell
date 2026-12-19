#!/bin/bash
# Tests install-service.sh in a throwaway home directory, with a stand-in for
# launchctl that records the calls and keeps "loaded" as a file.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAILED: $1" >&2; exit 1; }

mkdir "$WORK/bin" "$WORK/new.service"
echo new > "$WORK/new.service/version"
cat > "$WORK/bin/launchctl" <<'STUB'
#!/bin/bash
installed="$(cat "$HOME/Library/Services/Shaw-Spell.service/version" 2>/dev/null || echo none)"
case "$1" in
    print)
        [ -e "$WORK/loaded" ] || exit 113
        if [ -e "$WORK/die-at-launch" ]; then echo "	state = spawn scheduled"; else echo "	state = running"; fi ;;
    bootout) echo "stop with $installed" >> "$WORK/calls"; rm "$WORK/loaded"; exit 36 ;;
    bootstrap)
        echo "start with $installed" >> "$WORK/calls"
        [ ! -e "$WORK/refuse-start" ] || { echo "Bootstrap failed" >&2; exit 5; }
        [ ! -e "$WORK/die-at-launch" ] || echo "no dictionary" >> "$HOME/Library/Logs/Shaw-Spell.log"
        touch "$WORK/loaded" ;;
    *) echo "unexpected: $*" >> "$WORK/calls"; exit 1 ;;
esac
STUB
printf '#!/bin/bash\n' > "$WORK/bin/sleep"
chmod +x "$WORK/bin/launchctl" "$WORK/bin/sleep"

run_install() {
    HOME="$WORK/home" WORK="$WORK" PATH="$WORK/bin:$PATH" \
        "$SCRIPT_DIR/install-service.sh" "$1" "${2:-$SCRIPT_DIR/io.joro.Shaw-Spell.plist}" >"$WORK/output" 2>&1
}

start_from_version_1_3() {
    rm -rf "$WORK/home" "$WORK/calls" "$WORK/refuse-start" "$WORK/die-at-launch"
    mkdir -p "$WORK/home/Library/Services/Shaw-Spell.service/Contents/Frameworks" "$WORK/home/Library/Spelling"
    echo old > "$WORK/home/Library/Services/Shaw-Spell.service/version"
    touch "$WORK/home/Library/Spelling/"{io.joro.shaw-spell.en_GB.dic,io.joro.shaw-spell.shavian-gb.aff,en_GB,LocalDictionary}
    touch "$WORK/loaded"
}

SERVICE_DIR="$WORK/home/Library/Services"

start_from_version_1_3
run_install "$WORK/new.service" || fail "an upgrade reports failure"
[ "$(cat "$WORK/calls")" = $'stop with old\nstart with new' ] || fail "the server is not stopped, replaced and started in order"
[ ! -e "$SERVICE_DIR/Shaw-Spell.service/Contents" ] || fail "files of the old service are left in the new one"
[ "$(ls -A "$SERVICE_DIR")" = "Shaw-Spell.service" ] || fail "the staging directory is left behind"
[ "$(LC_ALL=C ls "$WORK/home/Library/Spelling")" = $'LocalDictionary\nen_GB' ] || fail "the wrong files were removed from ~/Library/Spelling"
grep -q "$WORK/home/Library/Services" "$WORK/home/Library/LaunchAgents/io.joro.Shaw-Spell.plist" || fail "the LaunchAgent does not name the installed service"

rm -rf "$WORK/home" "$WORK/calls" "$WORK/loaded"
run_install "$WORK/new.service" || fail "a first installation reports failure"
[ "$(cat "$WORK/calls")" = "start with new" ] || fail "a first installation does not just start the server"

start_from_version_1_3
touch "$WORK/refuse-start"
! run_install "$WORK/new.service" || fail "a server that does not start goes unreported"

start_from_version_1_3
! run_install "$WORK/missing.service" || fail "a failed copy goes unreported"
[ ! -e "$WORK/calls" ] || fail "a failed copy stops the running server"
[ "$(cat "$SERVICE_DIR/Shaw-Spell.service/version")" = old ] || fail "a failed copy damages the installed service"

start_from_version_1_3
! run_install "$WORK/new.service" "$WORK/missing.plist" || fail "a missing LaunchAgent goes unreported"
[ ! -e "$WORK/calls" ] || fail "a missing LaunchAgent stops the running server"

start_from_version_1_3
mkdir -p "$WORK/home/Library/Logs"
echo "an older message" > "$WORK/home/Library/Logs/Shaw-Spell.log"
touch "$WORK/die-at-launch"
! run_install "$WORK/new.service" || fail "a server that dies at launch goes unreported"
grep -q "no dictionary" "$WORK/output" || fail "the reason a server died is not shown"
! grep -q "an older message" "$WORK/output" || fail "old log messages are shown as the reason"

echo "✓ install-service.sh tests pass"
