#!/bin/bash
# Launched in a terminal by the VPN Pineapple widget's Connect button.
# Same as the `vpn-up` alias. Eddie uses the login saved by --remember.
# --pause-tailscale-dns: keep Tailscale's DNS off for as long as Eddie runs.
dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
pause_dns=false
if [[ $1 == --pause-tailscale-dns ]]; then
  pause_dns=true
  # Ask for the password now, so typing it does not count as Eddie's run time.
  sudo -v
fi
start=$SECONDS
(
  if $pause_dns && ! sudo bash "$dir/tailscale-dns.sh" pause "$BASHPID"; then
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
