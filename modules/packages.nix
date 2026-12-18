{ config, pkgs, ... }:
let
  solidcraft = let
    pname = "solidcraft";
    version = "0.67.0";
    src = pkgs.fetchurl {
      url = "https://github.com/tangency-labs/solidcraft/releases/download/v${version}/solidcraft-linux-x86_64.AppImage";
      hash = "sha256-f1kEg3XXTs8p9vOIERtdRCp4t0RtV8ESh8AXikeRz7k=";
    };
    contents = pkgs.appimageTools.extractType2 { inherit pname version src; };
  in pkgs.appimageTools.wrapType2 {
    inherit pname version src;
    extraInstallCommands = ''
      install -Dm644 ${contents}/io.tangencylabs.solidcraft.desktop $out/share/applications/io.tangencylabs.solidcraft.desktop
      install -Dm644 ${contents}/io.tangencylabs.solidcraft.png $out/share/pixmaps/io.tangencylabs.solidcraft.png
    '';
  };

  orcaSlicerNightly = pkgs.writeShellScriptBin "orca-slicer-nightly" ''
    exec ${pkgs.flatpak}/bin/flatpak run \
      --env=LANG=en_US.UTF-8 \
      --env=LANGUAGE=en_US \
      --env=LC_ALL=en_US.UTF-8 \
      --env=LC_CTYPE=en_US.UTF-8 \
      com.orcaslicer.OrcaSlicer "$@"
  '';

  # `atuin init nu` just prints a static script derived from the atuin
  # binary itself, so generating it at build time keeps it pinned to
  # whatever atuin version this nixpkgs revision carries.
  atuinNuAutoload = pkgs.runCommand "atuin-nu-autoload" { } ''
    export HOME=$TMPDIR
    mkdir -p $out/share/nushell/vendor/autoload
    ${pkgs.atuin}/bin/atuin init nu > $out/share/nushell/vendor/autoload/atuin.nu

    # `atuin init nu` (still true as of 18.19.0) defines two separate
    # keybindings -- Ctrl+R search and Up-arrow search -- both literally
    # named "atuin" instead of unique names, which nushell warns about
    # on every startup ("Multiple keybindings share a name"). Cosmetic
    # only (both bindings still work either way, per nushell's own
    # warning text), but trivial to fix here since this script is
    # already regenerated and pinned at build time.
    ${pkgs.perl}/bin/perl -0777 -pi -e '
      s/name: atuin(\s*\n\s*modifier: control)/name: atuin_ctrl_r$1/;
      s/name: atuin(\s*\n\s*modifier: none)/name: atuin_up$1/;
    ' $out/share/nushell/vendor/autoload/atuin.nu
  '';

  # Nushell prints a startup banner (version, tips, GitHub link) by
  # default -- this is its own documented off switch.
  noBannerNuAutoload = pkgs.writeTextDir "share/nushell/vendor/autoload/no-banner.nu" ''
    $env.config.show_banner = false
  '';

  carapaceNuAutoload = pkgs.writeTextDir "share/nushell/vendor/autoload/carapace.nu" ''
    $env.config.completions.external = {
        enable: true
        completer: {|spans| carapace $spans.0 nushell ...$spans | from json }
    }
  '';

  # `nix-shell -p foo` always drops into bash, ignoring $SHELL — a long
  # standing nix-shell quirk, not fixable via config. `nix shell
  # nixpkgs#foo` (the modern CLI) execs $SHELL properly and stays in
  # nu, so this just restores the old `-p pkg1 pkg2` ergonomics on top
  # of it: `nsp foo bar` -> `nix shell nixpkgs#foo nixpkgs#bar`.
  nixShellPkgNuAutoload = pkgs.writeTextDir "share/nushell/vendor/autoload/nsp.nu" ''
    def nsp [...pkgs: string] {
        nix shell ...($pkgs | each {|p| $"nixpkgs#($p)" })
    }
  '';

in
{
  # Open-source userspace driver for 3Dconnexion SpaceMouse devices.
  # NixOS provides the systemd service and device access rules.
  hardware.spacenavd.enable = true;
  # Lychee reads joystick events directly alongside spacenavd clients.
  environment.etc."spnavrc".text = "grab = false\n";
  systemd.services.spacenavd.restartTriggers = [ config.environment.etc."spnavrc".source ];

  services.printing.enable = true;

  # fwupd-refresh calls fwupdmgr, which asks PolicyKit for authorization.
  # The timer can otherwise race polkit during boot and fail with
  # "PolicyKit daemon is not available", causing nixos-rebuild activation
  # to report a failed unit even though fwupd itself is healthy.
  systemd.services.fwupd-refresh = {
    wants = [
      "network-online.target"
      "polkit.service"
    ];
    after = [
      "network-online.target"
      "polkit.service"
    ];
  };

  programs.nushell = {
    enable = true;
    autoloads = [
      atuinNuAutoload
      noBannerNuAutoload
      carapaceNuAutoload
      nixShellPkgNuAutoload
    ];
  };
  programs.atuin.enable = true;
  # The NixOS module unconditionally points atuin at ATUIN_CONFIG_DIR=
  # /etc/atuin (atuin only reads that or XDG_CONFIG_HOME, not
  # XDG_CONFIG_DIRS), but only actually writes /etc/atuin/config.toml
  # when settings is non-empty (nixos/modules/programs/atuin.nix:
  # `lib.mkIf (cfg.settings != { })`). We never set .settings, so the
  # file never existed — every atuin invocation was pointed at a
  # config path with nothing there (`atuin status` errored outright:
  # "failed to create file /etc/atuin/config.toml: No such file or
  # directory"), and since daemon.enable also defaults to true on
  # Linux, the daemon was very likely failing on the same missing file
  # — together showing up as history search "partially" broken rather
  # than a clean failure. fuzzy is also just a better default than
  # atuin's own "prefix" for interactive Up-arrow search.
  programs.atuin.settings = {
    search_mode = "fuzzy";
  };

  # VS Code extensions (and similar tools) sometimes bundle a prebuilt
  # dynamically-linked Linux binary that expects the standard FHS
  # /lib64/ld-linux-x86-64.so.2 loader path, which NixOS doesn't have
  # (e.g. the Claude Code VS Code extension's native-binary/claude).
  # nix-ld provides that stub loader system-wide so such binaries run
  # unmodified. https://nix.dev/permalink/stub-ld
  programs.nix-ld.enable = true;

  hardware.intel-gpu-tools.enable = true;

  # openlogi is a plain package, not a NixOS module, so its udev rules
  # (hidraw + mouse evdev-node access for Logitech's HID++ devices) and
  # its systemd --user agent unit need to be pulled in explicitly.
  # openlogi's udev rules live at the conventional lib/udev/rules.d/,
  # so services.udev.packages picks them up fine. Its systemd user unit
  # is instead shipped at share/systemd/user/ (not lib/systemd/user/,
  # the path systemd.packages actually scans), so it's never imported
  # that way — defining the service directly here, mirroring the
  # package's own unit file, actually works instead.
  services.udev.packages = [ pkgs.openlogi ];
  systemd.user.services.openlogi-agent = {
    description = "OpenLogi background agent (Logitech HID++ device control)";
    after = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.openlogi}/bin/openlogi-agent";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };

  environment.systemPackages = with pkgs; [
    sbctl
    git
    gh
    nodejs
    codex
    helix
    nixd
    nixfmt
    carapace
    openlogi
    spnavcfg
    btop
    anydesk
    nix-output-monitor
    jetbrains.idea
    bun
    pkgs.bubblewrap
    android-studio
    android-tools
    (import ./lycheeslicer-launcher.nix { inherit pkgs; })
    tree
    vlc
    wl-clipboard
    openscad
    drawio
    rnote
    orcaSlicerNightly
    freecad
    solidcraft
    uvtools
    discord
    pkgs.rustdesk
    winbox
  ];

  # btop's own "show_cpu_watts" (on by default) reads
  # /sys/class/powercap/intel-rapl:0/energy_uj directly (confirmed in
  # its source, src/linux/btop_collect.cpp) -- confirmed live this file
  # is root-only (-r--------), so it silently comes up blank for a
  # normal user. btop's own Makefile documents the fix: grant the
  # binary these two capabilities instead of full setuid/sudo.
  # /run/wrappers/bin is ahead of the regular profile in PATH, so
  # plain `btop` picks up this wrapped version automatically.
  security.wrappers.btop = {
    owner = "root";
    group = "root";
    capabilities = "cap_dac_read_search,cap_perfmon=+ep";
    source = "${pkgs.btop}/bin/btop";
  };
}
