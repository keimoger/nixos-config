# Automatically recovers this laptop's Intel ISH (Integrated Sensor
# Hub) after every real system resume -- runs the same full
# unbind/reload sequence rotation-lock.nix's tray toggle uses manually,
# but unconditionally, every wake, since the actual problem this works
# around has nothing to do with rotation-lock at all.
#
# Root cause (confirmed by reading the actual kernel driver,
# drivers/hid/intel-ish-hid/ishtp-hid-client.c, upstream Linux): on a
# normal light suspend (s2idle, what this laptop's `systemctl suspend`
# uses -- confirmed via `dmesg`: "PM: suspend entry (s2idle)"), the ISH
# device stays in the D0i3 low-power state rather than fully powering
# off. The driver's own resume path for that case
# (hid_ishtp_cl_resume_handler) does nothing but wait on a flag and
# clear it -- it never re-requests HID reports or reinitializes
# anything, assuming the ISH firmware will just keep sending sensor
# reports on its own once woken. There's a full reinit path
# (hid_ishtp_cl_reset_handler -> hid_ishtp_cl_init) that would actually
# fix this, but it only runs for a *deeper* D3 resume, which s2idle
# never triggers.
#
# Confirmed live, repeatedly, the night this was written: after a real
# suspend/resume, the proximity sensor's IIO devices exist and the
# kernel modules are loaded, but `in_attention_input` freezes at
# whatever it last read before suspend and never updates again --
# exactly the "no active reinitialization ever happens" symptom this
# driver-source reading predicts. The bug is genuinely in the ISH
# firmware's own D0i3 resume behavior, not fixable from Linux driver
# config alone; forcing the full unbind/reload is the only host-side
# recovery found so far, so it runs on every resume rather than relying
# on the tray toggle happening to get clicked.
{ pkgs, ... }:
let
  ish = import ./ish-sensor-scripts.nix { inherit pkgs; };
  ishResumeRecovery = pkgs.writeShellScript "ish-sensor-resume-recovery" ''
    ${ish.ishSuspend}
    ${ish.ishResume}
  '';
  displayResumeWake = pkgs.writeShellScript "display-resume-wake" ''
    set +e
    kscreen_doctor=${pkgs.kdePackages.libkscreen}/bin/kscreen-doctor
    grep=${pkgs.gnugrep}/bin/grep
    timeout=${pkgs.coreutils}/bin/timeout

    # KWin can briefly lose all DRM outputs while restoring from hibernate.
    # Wait up to 10 seconds for the internal panel to reappear, then explicitly
    # turn DPMS on so the already-active lock screen is visible without input.
    for attempt in $(${pkgs.coreutils}/bin/seq 1 20); do
      outputs=$("$timeout" 2 "$kscreen_doctor" -o 2>/dev/null)
      panel=$(printf '%s\n' "$outputs" | "$grep" -A8 'eDP-1')
      if printf '%s\n' "$panel" | "$grep" -q 'connected' \
        && printf '%s\n' "$panel" | "$grep" -q 'Panel'; then
        if "$timeout" 3 "$kscreen_doctor" --dpms on; then
          echo "Requested DPMS on after resume"
          exit 0
        fi
      fi
      ${pkgs.coreutils}/bin/sleep 0.5
    done

    echo "Internal panel did not become available for DPMS recovery"
    exit 0
  '';
in
{
  powerManagement.resumeCommands = ''
    # The ACPI power-button device can remain present but stop emitting
    # events after hibernation. Rebind just that device; leave the lid
    # switch (PNP0C0D:00) untouched.
    if [ -e /sys/bus/platform/drivers/acpi-button/LNXPWRBN:00 ]; then
      if echo LNXPWRBN:00 > /sys/bus/platform/drivers/acpi-button/unbind; then
        sleep 1
        echo LNXPWRBN:00 > /sys/bus/platform/drivers/acpi-button/bind || true
      fi
    fi

    # Tearing down and rebuilding the sensor hub can block for tens of
    # seconds after resume. Run it separately so it does not hold the
    # sleep target transition (and display wake-up) open.
    ${pkgs.systemd}/bin/systemd-run \
      --unit=ish-sensor-resume-recovery-$(${pkgs.coreutils}/bin/date +%s%N) \
      --collect \
      --no-block \
      ${ishResumeRecovery} || true

    # The user's Wayland manager is frozen while systemd-sleep runs its
    # resume hook. Schedule a system-manager timer so the user manager is
    # thawed before asking KScreen to wake the panel.
    ${pkgs.systemd}/bin/systemd-run \
      --unit=display-resume-wake-delay-$(${pkgs.coreutils}/bin/date +%s%N) \
      --on-active=2s \
      --collect \
      --no-block \
      ${pkgs.systemd}/bin/systemd-run \
        --machine=keimoger@.host \
        --user \
        --wait \
        --pipe \
        ${displayResumeWake} || true
  '';

  # Scoped precisely to these two exact, content-addressed script
  # paths -- not a broad NOPASSWD grant. Nix store immutability means
  # this rule can't be tricked into running anything else by editing
  # the target file; a content change produces a different store path
  # and this rule would need to be rebuilt to match it. Also covers
  # rotation-lock.nix's own manual tray-toggle use of these same two
  # scripts, since importing ish-sensor-scripts.nix with identical
  # arguments always produces identical store paths.
  security.sudo.extraRules = [
    {
      users = [ "keimoger" ];
      commands = [
        {
          command = "${ish.ishSuspend}";
          options = [ "NOPASSWD" ];
        }
        {
          command = "${ish.ishResume}";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];
}
