# iiko RMS BackOffice, run under Wine. Declares the Wine build, the
# prefix location, and two wrapper commands -- the rest (actually
# downloading iiko's installer and running the one-time setup) is a
# manual step, since the installer is a large proprietary binary the
# user downloads themselves, not something that belongs in this flake
# or the Nix store.
#
# Getting this working at all took real investigation (session history
# has the full trail); the two load-bearing, non-obvious facts baked
# into iikoBackofficeInstall below are:
#
#   1. WINEARCH=win32 is mandatory, which rules out pkgs.wineWow64Packages
#      entirely (NixOS's default "unified" Wine build explicitly refuses
#      WINEARCH=win32: "this is not supported in wow64 mode"). Plain
#      pkgs.wine (the traditional, non-WOW64 build) supports it and is
#      still cache.nixos.org-cached, no source compile needed. This
#      isn't just an arbitrary choice -- `winetricks dotnet472` hangs
#      indefinitely under both wow64-new and wow64-old (i.e. under
#      wineWow64Packages entirely, regardless of WINEARCH) but installs
#      cleanly under a genuine win32 prefix (confirmed against multiple
#      2026-dated tester reports on Winetricks/winetricks#2138), and
#      iiko's installer needs .NET Framework 4.7.2 to get anywhere.
#
#   2. The bundled "Microsoft POS for .NET" prerequisite
#      (PosForDotNet_1.14.1.msi) will reliably fail during install --
#      not a Wine/prefix misconfiguration, but a genuine, deep gap in
#      Wine's WMI support: InstallUtil.exe runs for real and gets as far
#      as registering the Microsoft.PointOfService.WMI.dll provider, then
#      dies with `System.Management.ManagementException: Error code:
#      0x80041017` -- Wine ships WMI's stub DLLs but doesn't implement
#      actual class/schema registration. This package isn't needed for
#      BackOffice itself, so the installer's bootstrapper (Setup.RMS.
#      BackOffice.exe, a WiX Burn bundle) is deliberately allowed to
#      "fail" here and its actual application MSI is installed directly
#      afterwards instead of relying on the bundle to finish end-to-end.
#
#      That failure triggers Burn's rollback logic, which can race the
#      *unrelated*, already-successful async caching of BackOffice's own
#      payload cabinet (RMS.Office.cab) -- rollback cleanup of the shared
#      temp extraction directory can delete that cabinet's source file out
#      from under the in-flight move into Package Cache, leaving a bare
#      .msi with no sibling .cab (`ready_media cabinet not found`). This
#      is a genuine race, not deterministic -- hence the retry loop below,
#      which just re-runs the bootstrapper (a few seconds each time, the
#      541MB payload is already unpacked in the .exe's own temp dir after
#      the first run) until a `7z t` integrity check on the landed cab
#      passes clean.
#
#   3. A fresh prefix has no real fonts and defaults to Wine's XWayland
#      driver, which is bitmap-upscaled wholesale by KWin to match this
#      laptop's 125% display scale -- both combine to make the app look
#      broken even once it runs. See the detailed comments inline below
#      (font substitution, and the crisp-text-vs-working-dropdowns
#      trade-off between Wine's XWayland and native Wayland drivers).
{ pkgs, ... }:
let
  wine32 = pkgs.wine;
  # Keep Wine's ordinary mouse and keyboard input. Let XWayland emulate
  # clicks for older WinForms controls instead of selecting XI2 touch.
  iikoXi = pkgs.pkgsi686Linux.libxi.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/XISelEv.c --replace-fail \
        'memcpy(buff, current->mask, current->mask_len);' \
        'memcpy(buff, current->mask, current->mask_len);
         if (current->mask_len >= XIMaskLen(XI_TouchEnd)) {
             XIClearMask(buff, XI_TouchBegin);
             XIClearMask(buff, XI_TouchUpdate);
             XIClearMask(buff, XI_TouchEnd);
         }'
    '';
  });
  winePrefix = "$HOME/.local/share/wine-iiko-9.8";

  iikoBackofficeInstall = pkgs.writeShellApplication {
    name = "iiko-backoffice-install";
    runtimeInputs = [
      wine32
      pkgs.winetricks
      pkgs.cabextract
      pkgs.p7zip
      pkgs.unrar-free
    ];
    text = ''
      installer="''${1:-$HOME/Downloads/iiko_9.8.1146.0_RMS_BackOffice.exe}"
      if [ ! -f "$installer" ]; then
        echo "iiko installer not found at: $installer" >&2
        echo "Usage: iiko-backoffice-install [/path/to/Setup.RMS.BackOffice.exe]" >&2
        exit 1
      fi

      export WINEARCH=win32
      export WINEPREFIX="${winePrefix}"
      unset WAYLAND_DISPLAY
      export WINEDLLOVERRIDES="winemenubuilder.exe=d"
      mkdir -p "$WINEPREFIX"

      echo "==> Initializing win32 Wine prefix at $WINEPREFIX"
      wineboot -u
      timeout 30 wineserver -w || true

      echo "==> Installing .NET Framework 4.7.2 (winetricks dotnet472)"
      winetricks -q dotnet472

      # A fresh prefix ships zero real fonts (drive_c/windows/Fonts is
      # empty) -- BackOffice is a DevExpress WinForms app that asks for
      # "Segoe UI" for its default UI font. With nothing installed and no
      # substitution rule, Wine's fallback landed on whatever font it
      # happened to enumerate next after Arial in registration order,
      # which was Comic Sans MS (confirmed live via screenshot -- the
      # entire UI rendered in a comic/handwriting-style face). corefonts
      # gets real Tahoma/Arial/etc TrueType files installed; the
      # FontSubstitutes entries below are what actually route "Segoe UI"
      # requests to Tahoma instead of Wine's undefined fallback (no
      # winetricks verb installs Segoe UI itself, and Tahoma is the
      # closest metrically-compatible stand-in).
      echo "==> Installing real fonts (corefonts, tahoma) + Segoe UI -> Tahoma substitution"
      winetricks -q corefonts tahoma
      wine reg.exe add "HKLM\Software\Microsoft\Windows NT\CurrentVersion\FontSubstitutes" /v "Segoe UI" /d "Tahoma" /f
      wine reg.exe add "HKLM\Software\Microsoft\Windows NT\CurrentVersion\FontSubstitutes" /v "Segoe UI Light" /d "Tahoma" /f
      wine reg.exe add "HKLM\Software\Microsoft\Windows NT\CurrentVersion\FontSubstitutes" /v "Segoe UI Semibold" /d "Tahoma" /f

      # Native Wayland drops focus on DevExpress popups.
      wine reg.exe add "HKCU\Software\Wine\Drivers" /v Graphics /d x11 /f

      cache_root="$WINEPREFIX/drive_c/ProgramData/Package Cache"
      msi=""
      for attempt in 1 2 3 4 5; do
        echo "==> Running iiko bootstrapper (attempt $attempt/5) -- PosForDotNet is expected to fail here, that's fine"
        wine "$(${pkgs.coreutils}/bin/realpath "$installer")" /quiet || true
        # Bounded, not unconditional: the bootstrapper leaves background
        # helper processes (winedevice.exe etc.) running that a plain
        # `wineserver -w` can block on for a long time even though the
        # files we actually care about are already fully written -- seen
        # live taking ~15 minutes to return on an otherwise-successful
        # run. The find/7z checks below are the real synchronization.
        timeout 30 wineserver -w || true

        msi=$(find "$cache_root" -iname "iikoRMS.BackOffice.x86.msi" 2>/dev/null | head -1)
        if [ -z "$msi" ]; then
          echo "    BackOffice.x86.msi not cached yet, retrying..."
          continue
        fi
        cab="$(dirname "$msi")/RMS.Office.cab"
        if [ -f "$cab" ] && 7z t "$cab" > /dev/null 2>&1; then
          echo "    RMS.Office.cab present and verified intact."
          break
        fi
        echo "    RMS.Office.cab missing or corrupt (known Burn rollback race), retrying..."
        msi=""
      done

      if [ -z "$msi" ]; then
        echo "Failed to obtain a valid iikoRMS.BackOffice.x86.msi + RMS.Office.cab after 5 attempts." >&2
        exit 1
      fi

      echo "==> Installing BackOffice directly from $msi"
      wine msiexec /i "$(${pkgs.wine}/bin/winepath -w "$msi")" /qn
      timeout 30 wineserver -w || true

      echo "==> Done. Launch with: iiko-backoffice"
    '';
  };

  iikoBackoffice = pkgs.writeShellApplication {
    name = "iiko-backoffice";
    runtimeInputs = [ wine32 ];
    text = ''
      export WINEARCH=win32
      export WINEPREFIX="${winePrefix}"
      if [[ "''${1:-}" == --legacy ]]; then
        export WINEPREFIX="$HOME/.local/share/wine-iiko-backoffice"
        shift
      fi
      # Use XWayland for both the regular window and the fallback desktop.
      unset WAYLAND_DISPLAY
      export WINEDLLOVERRIDES="winemenubuilder.exe=d"
      export WINEDEBUG=-all
      if [[ "''${IIKO_TOUCH:-mouse}" == mouse ]]; then
        export LD_LIBRARY_PATH="${iikoXi}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      fi
      cd "$WINEPREFIX/drive_c/Program Files/iiko/iikoRMS/Office"
      if [[ "''${1:-}" == --desktop ]]; then
        shift
        exec wine explorer "/desktop=iiko,''${IIKO_SIZE:-1600x1000}" BackOffice.exe "$@"
      fi
      exec wine BackOffice.exe "$@"
    '';
  };

  iikoBackofficeDesktopItem = pkgs.makeDesktopItem {
    name = "iiko-backoffice";
    desktopName = "iiko BackOffice";
    exec = "${iikoBackoffice}/bin/iiko-backoffice";
    icon = "3C1B_BackOffice.0";
    categories = [ "Office" ];
  };
in
{
  environment.systemPackages = [
    iikoBackofficeInstall
    iikoBackoffice
    iikoBackofficeDesktopItem
  ];
}
