# Power tuning for warden (Ryzen 7 5800H, ASUS Vivobook M3401QC) — 24/7 server.
#
# Goals: idle as close to nothing as this silicon allows, sustained load capped
# low, bursts unrestricted-ish. Two facts drive the implementation:
#
# 1. The ASUS platform profile drives the SMU power table. Measured tables:
#      quiet        STAPM 15 W, PPT fast 65 W, PPT slow 45 W, TDC 58 A, Tctl 85 C
#      balanced     STAPM 30 W, PPT fast 45 W, PPT slow 30 W, TDC 45 A, Tctl 80 C
#      performance  STAPM 50 W, PPT fast 65 W, PPT slow 54 W, TDC 58 A, Tctl 95 C
#    "quiet" is already the shape we want (low sustained, high burst), so we pin
#    it instead of leaving the EC free to pick (it wandered into a throttled
#    table on 2026-12-14 that pinned all-core work at 0.43 GHz / 7 W).
#
# 2. Undervolting is firmware-locked: `ryzenadj --enable-oc`, `--set-coall`,
#    `--set-coper` are rejected by this ASUS SMU, and `--set-cogfx` is unsupported
#    on Cezanne APUs. So the only sane knobs are the power/current envelope
#    (below) plus scheduler/idle levers.
#
# The unit is idempotent, runs at boot and every 2 min, and journals the
# before/after SMU table so drift stays visible: journalctl -u warden-power.
{ pkgs, ... }:
let
  applyPower = pkgs.writeShellScript "warden-power-apply" ''
    set -u
    ryz=${pkgs.ryzenadj}/bin/ryzenadj
    awk=${pkgs.gawk}/bin/awk
    rfkill=${pkgs.util-linux}/bin/rfkill

    limits() {
      "$ryz" -i 2>/dev/null \
        | "$awk" -F'|' 'NF > 2 && $2 ~ /LIMIT/ {
            gsub(/ +/, "", $2); gsub(/ +/, "", $3);
            printf "%s=%s|", $2, $3
          } END { print "" }'
    }

    # --- EC/BIOS profile: quiet = 15 W sustained, 65 W burst, lowest fan curve.
    echo quiet > /sys/firmware/acpi/platform_profile 2>/dev/null || true

    # --- Idle: bias every policy to its lowest-energy state and let clocks drop
    #     below the "lowest nonlinear" floor (1.1 GHz -> 403 MHz).
    for pol in /sys/devices/system/cpu/cpufreq/policy*; do
      echo power > "$pol/energy_performance_preference" 2>/dev/null || true
      echo 403488 > "$pol/scaling_min_freq" 2>/dev/null || true
    done

    # --- Radios are unused (Ethernet + tailnet only); soft-blocking them keeps
    #     mt7921/BT from burning power on RF scans. Reversed with `rfkill unblock`.
    "$rfkill" block wlan bluetooth 2>/dev/null || true

    # --- Explicit envelope: 15 W sustained, 25 W over the 30 s window, 55 W
    #     burst. This is the anti-drift guard: it wins even if the EC rewrites
    #     the table, and it runs often enough that a clamp cannot stick.
    echo "before: $(limits)"
    if ! out=$("$ryz" \
        --stapm-limit=15000 \
        --slow-limit=25000 \
        --fast-limit=55000 \
        --vrm-current=58000 \
        --vrmmax-current=110000 \
        --tctl-temp=85 2>&1); then
      echo "ryzenadj failed: $out"
      exit 1
    fi
    echo "after:  $(limits)"
  '';
in
{
  systemd.services.warden-power = {
    description = "warden power tuning (profile, EPP, radios, SMU envelope)";
    wantedBy = [ "multi-user.target" ];
    after = [ "dev-mem.mount" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${applyPower}";
    };
  };

  systemd.timers.warden-power = {
    description = "Re-apply warden power tuning";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitInactiveSec = "2min";
      AccuracySec = "10s";
    };
  };
}
