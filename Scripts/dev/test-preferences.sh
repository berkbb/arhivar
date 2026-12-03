#!/bin/bash
# Checks that a test run left no test settings file in ~/Library/Preferences.
#
# Usage: test-preferences.sh snapshot FILE   Write matching preference filenames to FILE
#        test-preferences.sh check FILE      Exit 1 and list new files if any appeared since snapshot
set -euo pipefail

PREFERENCES="${TEST_PREFERENCES_DIR:-$HOME/Library/Preferences}"

list() {
  { ls -1 "$PREFERENCES" 2>/dev/null || true; } \
    | { grep -E '[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}\.plist$' || true; } \
    | { grep -Ev '^com\.apple\.' || true; } \
    | LC_ALL=C sort
}

case "${1:-}" in
  snapshot)
    [ -n "${2:-}" ] || { echo "usage: $0 snapshot FILE" >&2; exit 2; }
    list > "$2"
    ;;
  check)
    [ -f "${2:-}" ] || { echo "usage: $0 check FILE (from snapshot)" >&2; exit 2; }
    # cfprefsd writes asynchronously: give a write the last test started time to land.
    sleep 2
    NEW="$(list | LC_ALL=C comm -13 "$2" -)"
    if [ -n "$NEW" ]; then
      COUNT="$(printf '%s\n' "$NEW" | wc -l | tr -d ' ')"
      echo "✘ The tests left $COUNT settings file(s) in $PREFERENCES:" >&2
      printf '%s\n' "$NEW" | head -20 | sed 's/^/   /' >&2
      exit 1
    fi
    echo "✓ The tests left no settings file in $PREFERENCES."
    ;;
  *)
    sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
