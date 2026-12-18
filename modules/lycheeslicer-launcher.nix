# Official Lychee AppImage with NixOS integration.
{ pkgs }:
let
  version = "8.0.7";
  src = pkgs.fetchurl {
    url = "https://mango-lychee.nyc3.cdn.digitaloceanspaces.com/LycheeSlicer-${version}-linux-x86_64.GLIBC-235.AppImage";
    hash = "sha256-RiaP0u6oKTz5BVlEAVKdUbiKjnQ/Fzf9xmxqHQHfl6o=";
  };
  extracted = pkgs.appimageTools.extract {
    pname = "lycheeslicer";
    inherit version src;
  };
  run = pkgs.writeShellScript "lycheeslicer-launch" ''
    export APPDIR=${extracted}
    handler="''${HOME}/.local/share/applications/lycheeslicer-url-handler.desktop"
    app="${extracted}/opt/Lychee/LycheeSlicer"

    # Lychee recreates this desktop file with a direct executable path. That
    # skips the FHS wrapper when the browser returns a lycheeslicer:// link.
    # Let Lychee register it, then route callbacks through this package again.
    if ${pkgs.procps}/bin/pgrep -u "$UID" -f "^''${app} --no-sandbox( |$)" > /dev/null; then
      exec "$app" --no-sandbox "$@"
    fi

    ${pkgs.coreutils}/bin/mkdir -p "''${HOME}/.local/share/applications"
    ${pkgs.coreutils}/bin/rm -f "$handler"
    "$app" --no-sandbox "$@" &
    app_pid=$!

    for _ in $(${pkgs.coreutils}/bin/seq 1 100); do
      if [ -f "$handler" ] && ${pkgs.gnugrep}/bin/grep -Fq "''${app}" "$handler"; then
        ${pkgs.gnused}/bin/sed -i \
          's|^Exec=.*|Exec=/run/current-system/sw/bin/lycheeslicer %u|' "$handler"
        break
      fi
      if ! kill -0 "$app_pid" 2>/dev/null; then
        break
      fi
      ${pkgs.coreutils}/bin/sleep 0.1
    done

    wait "$app_pid"
  '';
  desktop = pkgs.makeDesktopItem {
    name = "LycheeSlicer";
    desktopName = "Lychee Slicer";
    genericName = "3D Slicer";
    exec = "lycheeslicer %U";
    icon = "lycheeslicer";
    startupWMClass = "LycheeSlicer";
    categories = [ "Graphics" ];
    mimeTypes = [
      "model/stl"
      "x-scheme-handler/lycheeslicer"
    ];
    terminal = false;
  };
in
pkgs.buildFHSEnv (
  pkgs.appimageTools.defaultFhsEnvArgs
  // {
    pname = "lycheeslicer";
    inherit version;
    targetPkgs = p: pkgs.appimageTools.defaultFhsEnvArgs.targetPkgs p ++ [ p.libxshmfence ];
    # Emeraude only reads the legacy D-Bus machine ID. Give Lychee a
    # private /var/lib so bubblewrap can create that path on NixOS.
    extraBwrapArgs = [
      "--tmpfs /var/lib"
      "--ro-bind /etc/machine-id /var/lib/dbus/machine-id"
    ];
    runScript = run;
    extraInstallCommands = ''
      install -Dm444 ${desktop}/share/applications/LycheeSlicer.desktop $out/share/applications/LycheeSlicer.desktop
      substituteInPlace $out/share/applications/LycheeSlicer.desktop \
        --replace-fail 'Exec=lycheeslicer %U' "Exec=$out/bin/lycheeslicer %U"
      install -Dm444 ${extracted}/LycheeSlicer.svg $out/share/icons/hicolor/scalable/apps/lycheeslicer.svg
    '';
    meta = {
      description = "Lychee Slicer 3D printing preparation software";
      homepage = "https://lychee.co/";
      platforms = [ "x86_64-linux" ];
      sourceProvenance = with pkgs.lib; [ sourceTypes.binaryNativeCode ];
    };
  }
)
