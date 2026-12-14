# AMD SMU power/current envelope for warden (Ryzen 7 5800H, ASUS Vivobook M3401QC).
#
# Two reasons this exists:
#
# 1. Undervolting is firmware-locked here. Curve Optimizer (the usual Zen3
#    voltage-offset route) is rejected by this ASUS BIOS:
#      ryzenadj --enable-oc        -> "set_enable_oc is rejected by SMU"
#      ryzenadj --set-coall=-10    -> "set_coall is rejected by SMU"
#      ryzenadj --set-coper=-10    -> "set_coper is rejected by SMU"
#      ryzenadj --set-cogfx=-10    -> "set_cogfx is not supported on this SMU"
#    So there is no CPU voltage offset to be had; the SMU does accept the
#    power/current envelope, which is what we tune instead.
#
# 2. On 2026-12-14 the SMU sat at TDC LIMIT VDD = 4.5 A with no obvious trigger,
#    which pinned all-core work at ~0.43 GHz / 8 W / 55 degC — a server running
#    at a sixth of its speed. Writing back a sane envelope restored 3.1 GHz /
#    38 W. The EC re-pushes that throttled table on its own schedule, so the
#    timer below re-applies the envelope every 2 min and journals the before/after
#    limits — drift stays visible and no clamp survives longer than one interval, and logs the resulting table for drift tracking.
#
# Limits are deliberately conservative for a 24/7 box: 30 W sustained (STAPM),
# 45 W burst (PPT fast), 45 A TDC, 80 degC Tctl. Raise fast-limit only if
# sustained throughput matters more than fan noise.
{ pkgs, ... }:
let
  applyLimits = pkgs.writeShellScript "ryzen-power-apply" ''
    set -u
    ryz=${pkgs.ryzenadj}/bin/ryzenadj
    awk=${pkgs.gawk}/bin/awk

    # Compact one-line view of the limit columns, so every run records whether
    # the SMU envelope drifted since the last one (the EC re-pushes a throttled
    # 30 W / 4.5 A / 75 C table on its own schedule).
    limits() {
      "$ryz" -i 2>/dev/null \
        | "$awk" -F'|' 'NF > 2 && $2 ~ /LIMIT/ {
            gsub(/ +/, "", $2); gsub(/ +/, "", $3);
            printf "%s=%s|", $2, $3
          } END { print "" }'
    }

    echo "before: $(limits)"

    if ! out=$("$ryz" \
        --stapm-limit=30000 \
        --fast-limit=45000 \
        --slow-limit=30000 \
        --vrm-current=45000 \
        --vrmmax-current=110000 \
        --tctl-temp=80 2>&1); then
      echo "ryzenadj failed: $out"
      exit 1
    fi

    echo "after:  $(limits)"
  '';
in
{
  systemd.services.ryzen-power = {
    description = "Apply AMD SMU power/current envelope";
    wantedBy = [ "multi-user.target" ];
    # Needs /dev/mem (ryzenadj falls back to it; no ryzen_smu module is packaged
    # in nixpkgs and the fallback reads the Cezanne PM table fine).
    after = [ "dev-mem.mount" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${applyLimits}";
    };
  };

  # Runs at boot (above) and every 2 min afterwards, so an EC/SMU clamp that
  # reappears is corrected without a manual step.
  systemd.timers.ryzen-power = {
    description = "Re-apply the AMD SMU power envelope";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitInactiveSec = "2min";
      AccuracySec = "10s";
    };
  };
}
