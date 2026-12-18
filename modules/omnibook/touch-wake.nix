{ pkgs, ... }:
let
  device = "/sys/bus/i2c/devices/i2c-ELAN2513:00";
  hook = pkgs.writeShellScript "omnibook-touch-wake" ''
    set -u
    dev=${device}
    state=/run/omnibook-touch-wake
    read_attr() {
      cat "$1" 2>/dev/null || printf unknown
    }
    controller=$(realpath -e "$dev/../.." 2>/dev/null) || exit 0
    report() {
      echo "$1 wake=$(read_attr "$dev/power/wakeup") count=$(read_attr "$dev/power/wakeup_count") controller=$(read_attr "$controller/power/runtime_status") irq=$(read_attr /sys/power/pm_wakeup_irq)"
    }
    report "$1"
    if [ "$1" = before ]; then
      echo enabled > "$dev/power/wakeup" || echo "Cannot arm touch wake"
      # The HID client has no runtime PM. Bring its own controller out
      # of runtime suspend for the transition into s2idle.
      if [[ "$controller" == */i2c_designware.* ]] &&
         [ "$(read_attr "$controller/power/control")" = auto ]; then
        echo "$controller" > "$state/controller" &&
          echo on > "$controller/power/control" || echo "Cannot resume I2C controller"
      fi
      report armed
    elif [ -f "$state/controller" ] && [ "$(cat "$state/controller")" = "$controller" ]; then
      echo auto > "$controller/power/control" || echo "Cannot restore runtime PM"
    fi
    exit 0
  '';
in
{
  services.udev.extraRules = ''
    SUBSYSTEM=="i2c", KERNEL=="i2c-ELAN2513:00", ATTR{power/control}="on", TEST=="power/wakeup", ATTR{power/wakeup}="enabled"
  '';

  systemd.services.omnibook-touch-wake = {
    description = "Arm the OmniBook touchscreen for suspend";
    wantedBy = [ "suspend.target" ];
    before = [ "systemd-suspend.service" ];
    unitConfig = {
      StopWhenUnneeded = true;
      ConditionPathExists = "${device}/power/wakeup";
    };
    path = [ pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "omnibook-touch-wake";
      ExecStart = "${hook} before";
      ExecStop = "${hook} after";
    };
  };
}
