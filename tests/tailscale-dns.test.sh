#!/bin/bash
# Tests tailscale-dns.sh and vpn-connect.sh against stub commands.
# Needs no root, VPN or Tailscale. Run: bash tests/tailscale-dns.test.sh
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failures=0
mkdir "$tmp/bin"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" STATE="$tmp/state"
export VPN_PINEAPPLE_MARKER="$tmp/marker"

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
stub sudo '[[ $1 == -v ]] && exit "${SUDO_RC:-0}"; exec "$@"'
stub tailscale 'echo "tailscale $*" >> "$LOG"
[[ -n $TAILSCALE_BROKEN ]] && exit 1
case "$1 $2" in
  "get accept-dns") cat "$STATE" ;;
  "set --accept-dns="*) echo "${2#*=}" > "$STATE" ;;
esac'
stub systemd-run 'echo "systemd-run $*" >> "$LOG"; exit "${SYSTEMD_RUN_RC:-0}"'
stub eddie-cli 'echo "eddie-cli dns=$(cat "$STATE") $*" >> "$LOG"'

reset() { : > "$LOG"; echo "$1" > "$STATE"; rm -f "$VPN_PINEAPPLE_MARKER"; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failures=$((failures + 1)); fi; }
helper() { bash "$repo/tailscale-dns.sh" "$@" 2>/dev/null; }
connect() { echo | bash "$repo/vpn-connect.sh" "$@" >/dev/null 2>&1; }

reset true; helper pause 4242
check "pause turns DNS off" '[[ $(cat "$STATE") == false ]]'
check "pause schedules a restore for the given pid" 'grep -q "systemd-run.*ExecStopPost=.*4242" "$LOG"'
check "pause leaves a marker" '[[ -e $VPN_PINEAPPLE_MARKER ]]'

helper restore
check "restore turns DNS back on" '[[ $(cat "$STATE") == true ]]'
check "restore clears the marker" '[[ ! -e $VPN_PINEAPPLE_MARKER ]]'

reset false; helper pause 4242
check "pause leaves DNS alone when the user already has it off" '! grep -qE "systemd-run|set " "$LOG"'

reset false; touch "$VPN_PINEAPPLE_MARKER"; helper pause 4242
check "pause still schedules a restore after an interrupted session" 'grep -q systemd-run "$LOG"'

reset true; SYSTEMD_RUN_RC=1 helper pause 4242; rc=$?
check "pause fails and keeps DNS on when no restore can be scheduled" '[[ $rc -ne 0 && $(cat "$STATE") == true && ! -e $VPN_PINEAPPLE_MARKER ]]'

reset true; helper pause "1;id"; rc=$?
check "pause rejects a pid that is not a number" '[[ $rc -ne 0 && $(cat "$STATE") == true ]]'

reset true; TAILSCALE_BROKEN=1 helper restore; rc=$?
check "restore reports a failure" '[[ $rc -ne 0 ]]'

reset true; connect
check "connect without the option never touches Tailscale" '! grep -q tailscale "$LOG" && grep -q "eddie-cli dns=true .*--connect" "$LOG"'

reset true; connect --pause-tailscale-dns
check "connect with the option pauses DNS before Eddie starts" 'grep -q "eddie-cli dns=false .*--connect" "$LOG"'

reset true; TAILSCALE_BROKEN=1 connect --pause-tailscale-dns
check "connect still starts Eddie when Tailscale is unavailable" 'grep -q "eddie-cli .*--connect" "$LOG"'

if (( failures )); then echo "$failures failed"; exit 1; fi
echo "all passed"
