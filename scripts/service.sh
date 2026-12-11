#!/bin/sh
# Runs aRSS as a macOS LaunchAgent: starts at login, restarts if it stops.
# Usage: npm run service -- install|uninstall|restart|status|logs
# install picks up ARSS_NODE, PORT, HOST and ARSS_TOKEN from the environment (run it again to change them).
set -eu

LABEL=app.arss
DIR=$(cd "$(dirname "$0")/.." && pwd)
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/arss.log"
DOMAIN="gui/$(id -u)"
# A stable path, not an nvm one: nvm paths include the version and vanish when you switch.
NODE=${ARSS_NODE:-$(command -v /opt/homebrew/bin/node /usr/local/bin/node 2>/dev/null | head -1)}

xml() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
env_entry() { [ -n "${2:-}" ] && printf '    <key>%s</key><string>%s</string>\n' "$1" "$(xml "$2")"; return 0; }

# bootout returns before the job is gone, and bootstrapping it again too soon fails with error 5.
stop() {
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || return 0
  i=0; while launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1 && [ $i -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
}

install() {
  [ -x "${NODE:-}" ] || { echo "Node not found. Set ARSS_NODE=/path/to/node" >&2; exit 1; }
  "$NODE" -e 'const [a,b]=process.versions.node.split(".").map(Number); if (a<22||(a===22&&b<13)) process.exit(1)' \
    || { echo "$NODE is $("$NODE" -v); aRSS needs 22.13+" >&2; exit 1; }
  mkdir -p "$(dirname "$PLIST")" "$(dirname "$LOG")"
  cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$(xml "$NODE")</string><string>src/server.js</string></array>
  <key>WorkingDirectory</key><string>$(xml "$DIR")</string>
  <key>EnvironmentVariables</key><dict>
    <key>ARSS_DB</key><string>$(xml "${ARSS_DB:-$DIR/data/arss.db}")</string>
$(env_entry PORT "${PORT:-}")
$(env_entry HOST "${HOST:-}")
$(env_entry ARSS_TOKEN "${ARSS_TOKEN:-}")
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>StandardOutPath</key><string>$(xml "$LOG")</string>
  <key>StandardErrorPath</key><string>$(xml "$LOG")</string>
</dict></plist>
EOF
  chmod 600 "$PLIST" # may hold ARSS_TOKEN
  plutil -lint "$PLIST" >/dev/null
  stop
  launchctl enable "$DOMAIN/$LABEL"
  launchctl bootstrap "$DOMAIN" "$PLIST"
  echo "Installed $PLIST (node $("$NODE" -v)). Logs: $LOG"
}

case "${1:-}" in
  install) install ;;
  uninstall) stop; rm -f "$PLIST"; echo "Removed $LABEL" ;;
  restart) launchctl kickstart -k "$DOMAIN/$LABEL" ;;
  status) launchctl print "$DOMAIN/$LABEL" | grep -E '^\t(state|pid|last exit code|runs) =' ;;
  logs) tail -n 50 -f "$LOG" ;;
  *) echo "Usage: $0 install|uninstall|restart|status|logs" >&2; exit 1 ;;
esac
