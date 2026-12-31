#!/bin/bash
# Launched in a terminal by the VPN Pineapple widget's Connect button.
# Same as the `vpn-up` alias. Eddie uses the login saved by --remember.
# --pause-tailscale-dns: keep Tailscale's DNS off for as long as Eddie runs,
# so the two do not fight over /etc/resolv.conf.

# Means "we turned Tailscale's DNS off". It outlives a power cut, so the next
# session does not mistake a leftover off for the user's own choice.
marker=/var/lib/vpn-pineapple-tailscale-dns-paused

# Tailscale's DNS off now, back on when process $1 exits.
# Root must never run a file from this folder: the user can write to it, so
# its contents could change before sudo runs. Only system programs, by full
# path, go through sudo.
pause_tailscale_dns() {
  local pid=$1 current
  current=$(tailscale get accept-dns) || return 1
  # Off by the user's own choice: leave it that way.
  [[ $current == true || -e $marker ]] || return 0

  # A system unit, not a child of the terminal, so closing the window cannot
  # stop it. systemd-run returns once the ExecStartPre steps are done, and
  # fails if one of them does. ExecStopPost runs in that case too, and at
  # shutdown, where After= puts it before tailscaled stops. If turning DNS
  # back on fails, the marker stays.
  sudo /usr/bin/systemd-run --quiet --collect \
    --description="Restore Tailscale DNS after VPN (pid $pid)" \
    --property=After=tailscaled.service \
    --property="ExecStartPre=/usr/bin/touch $marker" \
    --property="ExecStartPre=/usr/bin/tailscale set --accept-dns=false" \
    --property="ExecStopPost=/usr/bin/tailscale set --accept-dns=true" \
    --property="ExecStopPost=/usr/bin/rm -f $marker" \
    /usr/bin/tail --pid="$pid" -f /dev/null
}

pause_dns=false
if [[ $1 == --pause-tailscale-dns ]]; then
  pause_dns=true
  # Ask for the password now, so typing it does not count as Eddie's run time.
  sudo -v
fi
start=$SECONDS
(
  if $pause_dns && ! pause_tailscale_dns "$BASHPID"; then
    echo "Could not pause Tailscale DNS. Connecting anyway."
  fi
  # exec keeps this PID, which the restore waits on.
  # --elevation=sudo: Eddie's auto-detect parses `groups` output and can fall
  # back to `su` (root password, which Omarchy doesn't use).
  exec eddie-cli --mode.type=wireguard --elevation=sudo --connect
)
rc=$?
# A quick exit means it never stayed connected (no saved login, bad sudo,
# etc.), so keep the window open to read why. A normal disconnect from the
# widget closes the window on its own.
if (( SECONDS - start < 20 )); then
  echo
  echo "Eddie exited ($rc) without staying connected. Press Enter to close."
  read -r
fi
