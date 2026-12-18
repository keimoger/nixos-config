{ pkgs, ... }:
{
  # Flatpak is used for upstream desktop builds whose bundled runtime is
  # more complete than the Nix package (for example OrcaSlicer nightly).
  services.flatpak.enable = true;

  # Restore the exact local bundle on demand. Keep network access and
  # Flatpak's mutable runtime deployment out of system activation.
  environment.systemPackages = [
    (pkgs.writeShellApplication {
      name = "restore-orca-nightly";
      runtimeInputs = [ pkgs.flatpak pkgs.coreutils ];
      text = ''
        ref=app/com.orcaslicer.OrcaSlicer/x86_64/master
        commit=bbda24506b36e7cddb2605f2a50cdfee00653d36cddd4f0cf79294a0d83ccbfd
        if installed=$(flatpak info --user --show-commit "$ref" 2>/dev/null); then
          if [[ "$installed" != "$commit" ]]; then
            echo "Another OrcaSlicer master build is installed. Leaving it untouched." >&2
            exit 1
          fi
          echo "OrcaSlicer nightly already installed."
          exit 0
        fi
        bundle="''${1:-$HOME/Downloads/OrcaSlicer-nightly.flatpak}"
        hash=adeacd8048d2a0067551bbead714c47e174850091195f4a3de0305fd79a0933c
        if [[ ! -f "$bundle" || "$(sha256sum < "$bundle")" != "$hash  -" ]]; then
          echo "Missing or unexpected OrcaSlicer bundle at $bundle" >&2
          exit 1
        fi
        flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
        flatpak install --user --bundle "$bundle"
        [[ "$(flatpak info --user --show-commit "$ref")" == "$commit" ]]
      '';
    })
  ];
}
