#!/usr/bin/env bash
# warden-health — outward heartbeat plus on-box alerting.
#
# Order matters: checks run first, the heartbeat is pushed last, so a checker
# that dies mid-run produces a *missing* heartbeat instead of a false "all good".
#
# Endpoints live outside the repo in /etc/warden-alert/ (created by tmpfiles,
# filled in by hand):
#   heartbeat-url  URL GET-ed after a clean run (healthchecks.io style)
#   notify-url     URL receiving alert text as a POST body (ntfy style)
# When missing, that channel is disabled and this script says so every run.
set -uo pipefail

ALERT_DIR=/etc/warden-alert
STATE_DIR=/var/lib/warden-health
HEARTBEAT_URL_FILE="$ALERT_DIR/heartbeat-url"
NOTIFY_URL_FILE="$ALERT_DIR/notify-url"
COOLDOWN=1800 # seconds before the same alert may repeat
BOOT_ID_FILE="$STATE_DIR/boot-id"

mkdir -p "$STATE_DIR"

alerts=0
log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
url_of() { tr -d '\r\n' < "$1"; }

# notify <key> <message> [cooldown-seconds]
notify() {
  local key="$1" msg="$2" cooldown="${3:-$COOLDOWN}" stamp="$STATE_DIR/$1.stamp" age value
  age=999999999
  if [ -f "$stamp" ]; then
    value=$(cat "$stamp" 2>/dev/null || true)
    case "${value:-}" in
      '' | *[!0-9]*) age=999999999 ;;
      *) age=$(( $(date +%s) - value )) ;;
    esac
  fi
  [ "$age" -lt "$cooldown" ] && return 0

  alerts=$((alerts + 1))
  log "ALERT [$key] $msg"

  if [ -s "$NOTIFY_URL_FILE" ]; then
    if curl -fsS -m 10 --retry 1 --data-binary "$msg" "$(url_of "$NOTIFY_URL_FILE")" >/dev/null 2>&1; then
      date +%s > "$stamp"
    else
      # Do not set the stamp: retry on the next run instead of going quiet.
      log "push failed for $key"
    fi
  else
    date +%s > "$stamp"
  fi
}

# ---- first run after a boot: say what happened ------------------------------
boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)
previous_boot_id=$(cat "$BOOT_ID_FILE" 2>/dev/null || true)
if [ "$boot_id" != "$previous_boot_id" ]; then
  printf '%s\n' "$boot_id" > "$BOOT_ID_FILE"
  reason=$(cat "$STATE_DIR/../warden-net-recovery/reboot-reason" 2>/dev/null || true)
  log "boot detected: boot_id=$boot_id uptime=$(cut -d. -f1 /proc/uptime)s reason=${reason:-unknown}"
  pstore=""
  for entry in /sys/fs/pstore/*; do
    [ -e "$entry" ] && pstore="$pstore $(basename "$entry")"
  done
  if [ -n "${pstore// /}" ]; then
    notify pstore "previous run left pstore records: $pstore" 300
  fi
  prev_errors=$(journalctl -b -1 -p err --no-pager -n 3 -o cat 2>/dev/null | tr '\n' '; ')
  if [ -n "${prev_errors// /}" ]; then
    log "previous boot errors: $prev_errors"
  fi
  rm -f "$STATE_DIR/../warden-net-recovery/reboot-reason"
fi

# ---- failed units ----------------------------------------------------------
failed=$(systemctl list-units --failed --plain --no-legend --state=failed 2>/dev/null |
  cut -d' ' -f1 | tr '\n' ' ')
if [ -n "${failed// /}" ]; then
  notify failed-units "failed systemd units: $failed"
fi

# ---- root and boot filesystems ---------------------------------------------
for mount in / /boot; do
  used=$(df --output=pcent "$mount" 2>/dev/null | tail -1 | tr -dc '0-9')
  if [ -n "$used" ] && [ "$used" -ge 85 ]; then
    notify "disk-$mount" "$mount is ${used}% used"
  fi
done

# ---- CPU package temperature ------------------------------------------------
tctl=0
for hwmon in /sys/class/hwmon/hwmon*; do
  if [ "$(cat "$hwmon/name" 2>/dev/null)" = "k10temp" ]; then
    raw=$(cat "$hwmon/temp1_input" 2>/dev/null || true)
    case "${raw:-}" in
      '' | *[!0-9]*) raw=0 ;;
    esac
    tctl=$(( raw / 1000 ))
  fi
done
if [ "$tctl" -ge 92 ]; then
  notify temp "CPU package temperature ${tctl}C"
fi

# ---- AC power transitions --------------------------------------------------
ac=$(cat /sys/class/power_supply/AC0/online 2>/dev/null || echo 1)
ac_state="$STATE_DIR/ac"
if [ -f "$ac_state" ]; then
  previous_ac=$(cat "$ac_state" 2>/dev/null || true)
  if [ "$previous_ac" != "$ac" ]; then
    if [ "$ac" = "0" ]; then
      capacity=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || echo '?')
      notify ac "AC power lost, on battery (${capacity}%)" 300
    else
      notify ac "AC power restored" 300
    fi
  fi
fi
printf '%s\n' "$ac" > "$ac_state"

# ---- core services ---------------------------------------------------------
for unit in tailscaled NetworkManager sshd caddy docker t3server immich-server postgresql warden-net-recovery; do
  state=$(systemctl is-active "$unit" 2>/dev/null || true)
  if [ "$state" != "active" ]; then
    notify "unit-$unit" "$unit is ${state:-unknown}"
  fi
done

# ---- heartbeat last, so silence means "the checks did not finish" -----------
if [ -s "$HEARTBEAT_URL_FILE" ]; then
  heartbeat_url=$(url_of "$HEARTBEAT_URL_FILE")
  if [ "$alerts" -gt 0 ]; then
    # healthchecks.io style: a failing run is reported instead of a green ping.
    curl -fsS -m 10 --retry 1 "${heartbeat_url}/fail" >/dev/null 2>&1 ||
      curl -fsS -m 10 --retry 1 "$heartbeat_url" >/dev/null 2>&1 ||
      log "heartbeat push failed"
  else
    curl -fsS -m 10 --retry 1 "$heartbeat_url" >/dev/null 2>&1 || log "heartbeat push failed"
  fi
else
  log "alerting disabled: $HEARTBEAT_URL_FILE missing (journal-only)"
fi
