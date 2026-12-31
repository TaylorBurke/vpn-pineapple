#!/bin/bash
# Tests vpn-connect.sh against stub commands.
# Needs no root, VPN or Tailscale. Run: bash tests/vpn-connect.test.sh
repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
failures=0
mkdir "$tmp/bin" "$tmp/plugin"
export PATH="$tmp/bin:$PATH" LOG="$tmp/log" STATE="$tmp/state" POST="$tmp/post"
marker=$tmp/marker
# The marker path is fixed in the script, so test a copy that points elsewhere.
cp "$repo"/*.sh "$tmp/plugin/"
sed -i "s|^marker=.*|marker=$marker|" "$tmp/plugin/vpn-connect.sh"

stub() { printf '#!/bin/bash\n%s\n' "$2" > "$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
# Runs the stub instead of the real program when given a /usr/bin path.
stub sudo 'echo "sudo $*" >> "$LOG"
[[ $1 == -v ]] && exit 0
cmd=${1#/usr/bin/}; shift; exec "$cmd" "$@"'
stub tailscale 'echo "tailscale $*" >> "$LOG"
[[ -n $TAILSCALE_BROKEN ]] && exit 1
case "$1 $2" in
  "get accept-dns") cat "$STATE" ;;
  "set --accept-dns="*) [[ $2 == *"$SET_FAILS" && -n $SET_FAILS ]] && exit 1; echo "${2#*=}" > "$STATE" ;;
esac'
# Like systemd: ExecStartPre steps run first; if one fails, so does the call,
# after the ExecStopPost steps. Those are saved for vpn_exit otherwise.
stub systemd-run 'echo "systemd-run $*" >> "$LOG"
[[ -n $SYSTEMD_RUN_BROKEN ]] && exit 1
: > "$POST"
for a in "$@"; do [[ $a == --property=ExecStopPost=* ]] && echo "${a#*ExecStopPost=/usr/bin/}" >> "$POST"; done
for a in "$@"; do
  [[ $a == --property=ExecStartPre=* ]] || continue
  bash -c "${a#*ExecStartPre=/usr/bin/}" || { bash -e "$POST"; exit 1; }
done'
stub eddie-cli 'echo "eddie-cli pid=$$ dns=$(cat "$STATE") $*" >> "$LOG"'

reset() { : > "$LOG"; : > "$POST"; echo "$1" > "$STATE"; rm -f "$marker"; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; failures=$((failures + 1)); fi; }
connect() { echo | bash "$tmp/plugin/vpn-connect.sh" "$@" >/dev/null 2>&1; }
vpn_exit() { bash -e "$POST"; }

reset true; connect
check "without the option, Tailscale and sudo are never touched" '! grep -qE "^(tailscale|sudo) " "$LOG" && grep -q "eddie-cli .*dns=true .*--connect" "$LOG"'

reset true; connect --pause-tailscale-dns
check "DNS is off before Eddie starts" 'grep -q "eddie-cli .*dns=false .*--connect" "$LOG"'
check "a marker is left while paused" '[[ -e $marker ]]'
check "the restore waits on Eddie's own pid" 'grep -q -- "--pid=$(sed -n "s/^eddie-cli pid=\([0-9]*\).*/\1/p" "$LOG") " "$LOG"'
check "sudo runs only systemd-run, by full path" '! grep "^sudo " "$LOG" | grep -qvE "^sudo (-v$|/usr/bin/systemd-run )"'
check "nothing from the plugin folder is passed to root" '! grep "^sudo " "$LOG" | grep -qF "$tmp/plugin"'
check "root runs no shell, and every step uses a full path" '! grep "^sudo " "$LOG" | grep -qE "(ba)?sh( |$)|Exec[A-Za-z]*=[^/]"'
vpn_exit
check "DNS is back on and the marker gone when Eddie exits" '[[ $(cat "$STATE") == true && ! -e $marker ]]'

reset false; connect --pause-tailscale-dns
check "DNS is left alone when the user already has it off" '! grep -qE "systemd-run|tailscale set" "$LOG" && grep -q eddie-cli "$LOG"'

reset false; touch "$marker"; connect --pause-tailscale-dns; vpn_exit
check "DNS comes back on after an interrupted session" '[[ $(cat "$STATE") == true && ! -e $marker ]]'

reset true; connect --pause-tailscale-dns; SET_FAILS=true vpn_exit
check "the marker stays when DNS could not be turned back on" '[[ -e $marker ]]'

reset true; SET_FAILS=false connect --pause-tailscale-dns
check "a failed pause is undone and Eddie still starts" '[[ $(cat "$STATE") == true && ! -e $marker ]] && grep -q "eddie-cli .*--connect" "$LOG"'

reset true; SYSTEMD_RUN_BROKEN=1 connect --pause-tailscale-dns
check "DNS stays on and Eddie still starts when no unit can be created" '[[ $(cat "$STATE") == true && ! -e $marker ]] && grep -q eddie-cli "$LOG"'

reset true; TAILSCALE_BROKEN=1 connect --pause-tailscale-dns
check "Eddie still starts when Tailscale is unavailable" 'grep -q "eddie-cli .*--connect" "$LOG"'

if (( failures )); then echo "$failures failed"; exit 1; fi
echo "all passed"
