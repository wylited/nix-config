#!/usr/bin/env bash
# warden-net-recovery — repair warden's only network path, or reboot.
#
# warden is reachable through exactly one USB Ethernet dongle that carries both
# the LAN and the tailnet. Nothing outside can fix that path, so this loop does
# the two things that can be done without a human at the desk:
#
#   * a live local path (NIC carrier + gateway answering) is the only thing
#     worth rebooting for — a reboot cannot fix a dark ISP, so upstream failures
#     get a service restart instead;
#   * escalation is measured on wall-clock from a stamp file, so an exit,
#     restart or full /var cannot reset the timer, and a reboot cannot loop.
set -uo pipefail

STATE_DIR=/var/lib/warden-net-recovery
PROBE_INTERVAL=30     # seconds between samples
SOFT_AFTER=600        # ~10 min of degraded network before restarting the stack
REBOOT_AFTER=1200     # ~20 min of *dead local path* before a reboot
SOFT_COOLDOWN=900     # at most one soft repair per 15 min
REBOOT_COOLDOWN=7200  # at most one reboot per 2 h (never boot-loop)

SINCE_STAMP="$STATE_DIR/since"
SOFT_STAMP="$STATE_DIR/soft"
REBOOT_STAMP="$STATE_DIR/reboot"

mkdir -p "$STATE_DIR"

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
now() { date +%s; }

# Seconds since a stamp file was written; "very old" if absent or corrupt.
stamp_age() {
  local file="$1" value
  if [ ! -f "$file" ]; then
    echo 999999999
    return
  fi
  value=$(cat "$file" 2>/dev/null || true)
  case "${value:-}" in
    '' | *[!0-9]*)
      echo 999999999
      return
      ;;
  esac
  echo $(( $(now) - value ))
}

default_iface() {
  ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* dev \([^ ]*\).*/\1/p'
}

default_gateway() {
  ip -4 route show default 2>/dev/null | sed -n 's/^default via \([^ ]*\).*/\1/p' | head -1
}

# Local path health: interface exists, carrier is up, and the gateway answers.
# Deliberately upstream-independent — this is what a reboot can actually fix.
path_ok() {
  local iface gateway
  iface=$(default_iface)
  [ -n "$iface" ] || return 1
  [ "$(cat "/sys/class/net/$iface/carrier" 2>/dev/null || echo 0)" = "1" ] || return 1
  gateway=$(default_gateway)
  [ -n "$gateway" ] || return 1
  timeout 6 ping -c 1 -W 2 -I "$iface" "$gateway" >/dev/null 2>&1
}

# Network health: the tailnet backend is genuinely connected, or plain internet
# works. Never trust `tailscale status` alone: tailscaled happily reports
# BackendState=Running with no network beneath it.
net_ok() {
  local state
  state=$(timeout 15 tailscale status --json 2>/dev/null || true)
  if printf '%s' "$state" |
    jq -e '.BackendState == "Running" and (.Self.Online // false)' >/dev/null 2>&1; then
    return 0
  fi
  timeout 6 ping -c 1 -W 2 1.1.1.1 >/dev/null 2>&1 && return 0
  timeout 6 ping -c 1 -W 2 8.8.8.8 >/dev/null 2>&1 && return 0
  return 1
}

while :; do
  if path_ok; then
    path=ok
  else
    path=dead
  fi
  if net_ok; then
    net=ok
  else
    net=degraded
  fi

  if [ "$path" = "ok" ] && [ "$net" = "ok" ]; then
    if [ -f "$SINCE_STAMP" ]; then
      log "network recovered after $(stamp_age "$SINCE_STAMP")s"
      rm -f "$SINCE_STAMP" "$SOFT_STAMP"
    fi
  else
    if [ ! -f "$SINCE_STAMP" ]; then
      now > "$SINCE_STAMP"
    fi
    down=$(stamp_age "$SINCE_STAMP")
    log "network not healthy (path=$path net=$net) for ${down}s"

    # Soft repair: restarting NetworkManager drops the dongle link (and any live
    # ssh session / in-flight deploy) for a few seconds, so it is throttled.
    if [ "$down" -ge "$SOFT_AFTER" ] && [ "$(stamp_age "$SOFT_STAMP")" -ge "$SOFT_COOLDOWN" ]; then
      now > "$SOFT_STAMP"
      log "degraded for ${down}s: restarting NetworkManager and tailscaled"
      systemctl restart NetworkManager 2>&1 | sed 's/^/  /' || true
      systemctl restart tailscaled 2>&1 | sed 's/^/  /' || true
    fi

    # Reboot only for a dead local path, and only once per REBOOT_COOLDOWN.
    if [ "$path" = "dead" ] && [ "$down" -ge "$REBOOT_AFTER" ] &&
      [ "$(stamp_age "$REBOOT_STAMP")" -ge "$REBOOT_COOLDOWN" ]; then
      now > "$REBOOT_STAMP"
      printf 'net-recovery reboot at %s: local path dead for %ss (path=%s net=%s)\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$down" "$path" "$net" > "$STATE_DIR/reboot-reason"
      log "local network path dead for ${down}s: rebooting (next allowed in ${REBOOT_COOLDOWN}s)"
      if ! systemctl reboot; then
        log "reboot request failed; clearing cooldown stamp so it can be retried"
        rm -f "$REBOOT_STAMP"
      fi
    fi
  fi
  sleep "$PROBE_INTERVAL"
done
