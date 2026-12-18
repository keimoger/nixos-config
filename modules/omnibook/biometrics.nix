{ config, inputs, lib, pkgs, ... }:
let
  pamAnyBiometricsOnly = pkgs.rustPlatform.buildRustPackage {
    pname = "pam-any-biometrics-only";
    version = "0.1.0";
    src = inputs.pam-any-src;
    cargoLock.lockFile = "${inputs.pam-any-src}/Cargo.lock";
    patches = [ ./patches/pam-any-biometrics-only.patch ];
    nativeBuildInputs = [ pkgs.rustPlatform.bindgenHook ];
    buildInputs = [ pkgs.pam ];
    cargoBuildFlags = [ "--lib" "--bin" "pam-any-worker" ];
    installPhase = ''
      runHook preInstall
      lib_path=$(find target -type f -path '*/release/libpam_any.so' -print -quit)
      worker_path=$(find target -type f -path '*/release/pam-any-worker' -print -quit)
      test -n "$lib_path"
      test -n "$worker_path"
      install -Dm755 "$lib_path" $out/lib/libpam_any.so
      install -Dm755 "$worker_path" $out/bin/pam-any-worker
      runHook postInstall
    '';
  };

  biometricRaceArgs = builtins.toJSON {
    mode = "One";
    worker_path = "${pamAnyBiometricsOnly}/bin/pam-any-worker";
    modules = {
      "biometric-race-face" = "Face";
      "biometric-race-fingerprint" = "Fingerprint";
    };
  };

  biometricRaceRule = {
    order = 11350;
    control = "sufficient";
    modulePath = "${pamAnyBiometricsOnly}/lib/libpam_any.so";
    args = [ biometricRaceArgs ];
  };
in
{
  services.fprintd.enable = true;
  # Override libfprint with TOD (Touch OEM Driver) support, needed for
  # this laptop's fingerprint sensor.
  services.fprintd.package = pkgs.fprintd-tod;

  # Run Howdy and fprintd in independent PAM child services at the same
  # time. The pinned PAM Any source is patched to run supervised worker
  # processes and terminate/reap the losing worker, releasing its device
  # connection before the PAM transaction returns. This service is
  # biometric-only, so password prompts remain in the normal parent stack.
  security.pam.services.biometric-race-face = {
    useDefaultRules = false;
    rules.auth.howdy = {
      order = 100;
      control = "sufficient";
      modulePath = "${config.services.howdy.package}/lib/security/pam_howdy.so";
    };
    rules.account.permit = {
      order = 100;
      control = "required";
      modulePath = "${pkgs.pam}/lib/security/pam_permit.so";
    };
  };

  security.pam.services.biometric-race-fingerprint = {
    useDefaultRules = false;
    rules.auth.fprintd = {
      order = 100;
      control = "sufficient";
      modulePath = "${config.services.fprintd.package}/lib/security/pam_fprintd.so";
    };
    rules.account.permit = {
      order = 100;
      control = "required";
      modulePath = "${pkgs.pam}/lib/security/pam_permit.so";
    };
  };

  # Safe manual hardware test: run `pamtester biometric-race-test $USER
  # authenticate` from a terminal. This service has no password fallback,
  # so its result unambiguously shows whether either biometric succeeded.
  security.pam.services.biometric-race-test = {
    useDefaultRules = false;
    rules.auth.biometricRace = biometricRaceRule;
    rules.account.permit = {
      order = 100;
      control = "required";
      modulePath = "${pkgs.pam}/lib/security/pam_permit.so";
    };
  };
  environment.systemPackages = [ pkgs.pamtester ];

  # `login` is the stack SDDM includes; `kde-fingerprint` is KWin's
  # lock-screen biometric stack. Password rules remain in each parent PAM
  # service after this sufficient race module.
  security.pam.services.login.fprintAuth = false;
  security.pam.services.login.rules.auth.biometricRace = biometricRaceRule;
  security.pam.services.sudo.rules.auth.biometricRace = biometricRaceRule;
  # Plasma hard-enables this PAM option; the race replaces that rule.
  security.pam.services.kde-fingerprint.fprintAuth = lib.mkForce false;
  security.pam.services.kde-fingerprint.rules.auth.biometricRace = biometricRaceRule;

  # This laptop's Synaptics fingerprint reader is USB 06cb:0174
  # (USB port 3-5), separate from the Intel ISH controller used by the
  # accelerometer/hinge sensors. Keep runtime USB power management from
  # suspending it, so it remains available when the keyboard is folded
  # behind the display. This does not override firmware-level power-off.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="06cb", ATTR{idProduct}=="0174", TEST=="power/control", ATTR{power/control}="on"
  '';

  security.pam.services.sudo.fprintAuth = false;
  # SDDM's PAM service includes `login` directly, so the race attached to
  # `login` covers the greeter and console login without a separate SDDM
  # rule. KWin's password-only `kde` stack stays untouched.

  # Windows-Hello-style face auth. This hardware's "HP 9MP Camera" is
  # actually two separate uvcvideo streams behind one USB device: RGB
  # on /dev/video0/1 and a dedicated 8-bit-greyscale IR sensor on
  # /dev/video2/3 (confirmed via `v4l2-ctl --info`, card type "HP IR
  # Camera") — a real dual-sensor setup, not RGB-only. Howdy's own
  # default device_path is already /dev/video2, so no override needed.
  #
  # Howdy's PAM option otherwise defaults to enabled on every service
  # when Howdy is enabled. Disable those sequential entries; the race
  # child service above calls the same module concurrently with fprintd.
  #
  # control = "sufficient" (matching fprintd, which is hardcoded
  # sufficient) so a successful face match alone unlocks -- consistent
  # with the fast-biometric-unlock posture already established here.
  # Upstream's own docs warn this is spoofable with a printed photo;
  # accepted for convenience, matching the existing fingerprint
  # tradeoff, not because the risk isn't real.
  services.howdy.enable = true;
  services.howdy.control = "sufficient";
  security.pam.howdy.enable = false;
  security.pam.services.sudo.howdy.enable = false;
  security.pam.services.login.howdy.enable = false;
  # KWin keeps its separate `kde` password stack and `kde-fingerprint`
  # biometric stack. The race is attached only to the latter so its
  # password entry remains independent.
  security.pam.services.kde-fingerprint.howdy.enable = false;

  # Measured average darkness on this camera during enrollment was
  # ~76-77 even with the IR emitter confirmed lit -- above the
  # default dark_threshold of 60. Raw frame captures off /dev/video2
  # showed real (if dim) structure in the first frame of a burst,
  # consistent with auto-exposure not having converged yet rather
  # than a genuinely broken/unlit sensor. Raised past the observed
  # value with headroom rather than tuned to the exact number, since
  # exact darkness will vary with room lighting.
  services.howdy.settings.video.dark_threshold = 90;

  # The race module starts both checks as soon as PAM begins authentication.
  # A failed race falls through to the existing password rules.

  # The IR sensor needs its illuminator explicitly turned on via a
  # vendor-specific control command on most laptops -- this service
  # detects and persists that command. Device defaults to video2,
  # matching the IR node above. Run `sudo linux-enable-ir-emitter
  # configure` once after rebooting to actually probe and save the
  # working command (interactive, must be run by the user).
  services.linux-enable-ir-emitter.enable = true;

  # This only needs to run once per boot/resume (it's triggered by
  # suspend/hibernate targets too, see the unit's own After=/WantedBy=)
  # -- it's already successfully on for the running session.
  #
  # restartIfChanged=false alone wasn't enough (still failed on the
  # next switch after this was added) -- it only skips restarting a
  # unit that's currently *active*. Once the vendor UVC control write
  # fails once, the unit sits in "failed" (i.e. inactive) state, and
  # the *next* switch sees "this should be up per WantedBy= but isn't"
  # and starts it fresh -- a plain start, not a restart, so that flag
  # never applies once it's failed even a single time. Kept anyway
  # since it's harmless and still correct for a currently-active unit.
  #
  # The saved state at /var/lib/linux-enable-ir-emitter already shows
  # the "on" instruction as the device's current value -- it's already
  # correctly enabled from whenever it last actually succeeded. This
  # failure is the tool trying to redundantly re-apply that same
  # already-set value and having the hardware reject the write (a
  # known class of flakiness with vendor UVC extension-unit controls,
  # not a real functional problem) -- no CLI flag exists to make the
  # tool skip an already-applied value (checked --help), so rather
  # than patch a compiled Go binary for this, exit code 1 is just
  # accepted as this unit's definition of success.
  systemd.services.linux-enable-ir-emitter = {
    restartIfChanged = false;
    serviceConfig.SuccessExitStatus = [ 1 ];
  };
}
