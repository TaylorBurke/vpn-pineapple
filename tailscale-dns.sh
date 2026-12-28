#!/bin/bash
# Turns Tailscale's DNS off while Eddie runs, so the two do not fight over
# /etc/resolv.conf. Run as root by vpn-connect.sh:
#   tailscale-dns.sh pause <pid>   off now, back on when <pid> exits
#   tailscale-dns.sh restore       back on
# The marker means "we turned it off". It outlives a power cut, so the next
# session does not mistake a leftover off for the user's own choice.
marker=${VPN_PINEAPPLE_MARKER:-/var/lib/vpn-pineapple-tailscale-dns-paused}

restore() {
  tailscale set --accept-dns=true && rm -f "$marker"
}

pause() {
  local pid=$1 current
  [[ $pid =~ ^[0-9]+$ ]] || { echo "tailscale-dns: bad pid" >&2; return 2; }
  current=$(tailscale get accept-dns) || return 1
  # Off by the user's own choice: leave it that way.
  [[ $current == true || -e $marker ]] || return 0

  touch "$marker" && tailscale set --accept-dns=false || { restore; return 1; }
  # A system unit, not a child of the terminal, so closing the window cannot
  # stop it. ExecStopPost also runs at shutdown; After= puts that before
  # tailscaled stops.
  systemd-run --quiet --collect \
    --description="Restore Tailscale DNS after VPN (pid $pid)" \
    --property=After=tailscaled.service \
    --property="ExecStopPost=/bin/sh -c 'tailscale set --accept-dns=true && rm -f $marker'" \
    tail --pid="$pid" -f /dev/null || { restore; return 1; }
}

case "$1" in
  pause) pause "$2" ;;
  restore) restore ;;
  *) echo "usage: tailscale-dns.sh pause <pid> | restore" >&2; exit 2 ;;
esac
