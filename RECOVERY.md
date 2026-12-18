# Rebuilding keibook

Audit date 2026-12-18. This inventory covers the flake, active and booted
generations, common install locations, service overrides, firmware settings,
and the application data found on this laptop. It cannot establish that every
project, hidden file or application preference has been captured.

## What a switch restores

| Area | Restored from the repository | Outside the build |
| --- | --- | --- |
| Boot and storage | Limine, three generations, signing policy, Windows chainloader path, Plymouth, kernel parameters, Btrfs mounts, swap and hibernate target | Partition layout, filesystems, EFI keys and enrollment, Microsoft boot files, firmware settings |
| Desktop | SDDM, Plasma, patched KWin and libinput, login and lock artwork, shortcuts, keyboard layouts, selected panel and touchpad keys, power profiles, vboard keep-above rule, fonts, IBus | Full panel layout and widget IDs, per-display modes and HDR, stylus mapping, other GUI preferences, application profiles |
| Software | Nix packages, Home Manager packages, Nu autoloads, Python 3.12 link, aria2, EPS launcher, SolidCraft, UVtools, Lychee, Wine and iiko launcher | iiko installation and settings, Orca Flatpak deployment, account logins, licenses, slicer profiles, SDKs, IDE extensions and downloaded models |
| Input and identity | PAM configuration, Howdy, fprintd, IR service, ISH firmware, touch wake hook, SpaceMouse daemon, OpenLogi agent and selected bindings | Face and finger enrollment, IR calibration, Bluetooth bonds, OpenLogi device profiles, app-specific SpaceMouse switches |
| Network | NetworkManager, resolved, Tailscale and tray, SSH builder declarations, Samba, AirPlay discovery | Connection profiles and secrets, tailnet enrollment and operator, private keys, remote hosts, Samba credentials |
| Virtualization | Docker, KVM, libvirt, virt-manager, SPICE USB support, VM share directory | VM definitions, disks, firmware state, libvirt networks, container data, databases and media |
| Development | Plover package, plugins and autostart, toolchains and project helpers | Two local plugin inputs, dictionaries, Git identity, SSH settings, project files, authentication and caches |

## Before rebuilding on a new installation

1. Bring the intended working tree, including `flake.lock`, patches, fonts,
   artwork, and firmware. Check `git status --short` and `git diff --cached`.
   This laptop had uncommitted changes during the audit. A GitHub clone alone
   may therefore differ from the installed system. Keep proprietary files,
   private keys, tokens and credentials outside Git and the Nix store.
2. Restore the two editable Plover trees at the paths in `flake.nix` before
   evaluation. Preserve uncommitted changes in those trees as well.
   Restore `~/.config/plover` separately, especially user dictionaries.
3. Verify the disks with `lsblk -f`, `sudo btrfs filesystem show /` and
   `swapon --show`. The current Btrfs filesystem spans **two partitions**
   on one NVMe drive, p5 and p7. The 2 GiB NixOS ESP is p9. The original
   Windows ESP is p1. Match UUIDs in `hardware-configuration.nix` and
   `modules/boot.nix` to the actual installation. The larger swap is the
   resume target. Do not blindly reuse partition numbers on another disk.
4. Verify Secure Boot with `sudo sbctl status`. The current private key
   material is under `/var/lib/sbctl`. Recover it securely or plan fresh
   enrollment with the appropriate firmware and Windows recovery access.
   Confirm `/boot/EFI/Microsoft/Boot/bootmgfw.efi` exists on the NixOS ESP
   for the current Limine Windows entry. A switch does not provision Windows.
5. Ensure the local account has a usable password and recovery access before
   relying on biometrics. The current host has passwordless wheel sudo,
   a trusted Nix user and Docker membership. Review these privileges before
   reusing this configuration on another computer.

Run these commands from Nushell after the prerequisites are in place.

```nu
cd ~/nix-config
nix build --no-link --print-out-paths --builders '' .#nixosConfigurations.keibook.config.system.build.toplevel
sudo nixos-rebuild switch --flake '.#keibook' --builders ''
systemctl --failed
systemctl --user --failed
systemctl status home-manager-keimoger.service
```

The audited machine also resolves `/etc/nixos` to `~/nix-config`. Explicit
flake paths work independently of that link. Reboot for a kernel change and
sign out and back in for changes to the running Plasma compositor.

## Restore mutable state

### Accounts and devices

- Restore network access using Plasma or NetworkManager. There were 18
  system connection files in `/etc/NetworkManager/system-connections`.
  Recreate or securely provision them with restrictive permissions.
- Restore SSH keys and `~/.ssh/config` privately. Check both remote
  builders and verify host keys out of band. The Nix daemon expects
  `~/.ssh/nix-remote-builder` for keimoger. The remote Nix installation,
  authorized keys, WSL startup and port forwarding live on those machines.
- Use `tailscale status`. If enrollment is missing, use `sudo tailscale up`
  with the intended control server and complete sign-in. If the tray cannot
  manage the daemon, use `sudo tailscale set --operator=keimoger` on
  this personal machine. Do not copy live node identities between machines.
- Pair devices again through Plasma. Configure the mouse in OpenLogi before
  relying on the Home Manager gesture edits. They currently match one device
  and existing binding sections in `~/.config/openlogi/config.toml`.
  Leave OpenLogi's own launch-at-login toggle off. NixOS starts the agent.
- For fresh biometric setup, verify the IR camera, run
  `sudo linux-enable-ir-emitter configure`, then enroll with
  `sudo howdy -U keimoger add` and `fprintd-enroll` as appropriate.
  Verify with `fprintd-verify` and `pamtester biometric-race-test keimoger authenticate`
  while keeping an unlocked session. Enrollment data and emitter calibration
  are local to the machine.
- Restore app credentials through their normal sign-in flows. Git identity,
  `~/.config/gh`, keyrings and browser profiles have their own lifecycle.

### Applications

- **OrcaSlicer** uses an upstream master Flatpak bundle, version 2.5.0-dev
  at audit time. Keep `OrcaSlicer-nightly.flatpak` outside the repo. Run
  `restore-orca-nightly` with the file in Downloads, or pass a path.
  The helper checks the recorded SHA-256 and commit, leaves another build
  alone and uses Flathub for dependencies. The runtime was GNOME 50.
  Launch with `orca-slicer-nightly` for the locale workaround. Preserve
  presets under `~/.var/app/com.orcaslicer.OrcaSlicer`. The AppImage in
  `~/Applications` is a separate old download.
- **iiko** runs with Wine, Microsoft .NET Framework 4.7.2 and the x86
  client. Restore closed Wine prefixes privately to the same home path.
  `~/.local/share/wine-iiko-9.8` is the default, and
  `~/.local/share/wine-iiko-backoffice` is 9.2. Use `iiko-backoffice` or
  `iiko-backoffice --legacy` to match the server. Append `--desktop` if
  popups misbehave. For a fresh 9.8 setup use `iiko-backoffice-install`
  with the original installer path. The existing 9.8 setup was upgraded
  from a copy of 9.2 using the embedded x86 MSI and its matching
  `RMS.Office.cab`. A clean install via the bootstrapper still needs
  validation. The helper does not recreate the legacy prefix.
- **Android** has Studio and adb in Nix. Reinstall SDK components in
  Studio's SDK Manager under `~/Android/Sdk`. Observed platform android-37.0,
  build tools 36.0.0 and NDK 30.0.16248370. Restore emulators and accept
  licenses as needed. In Nushell, set
  `$env.ANDROID_NDK_HOME = ($env.HOME | path join Android Sdk ndk 30.0.16248370)`
  for projects requiring that version.
- **Local utilities** in `~/.local/bin` include `lfff`, `lfff-gui` and
  `payload_dumper`. Recover trusted installers or source before packaging
  them. The LFFF desktop entry is local. Old Waydroid desktop entries and
  data remain, but the Waydroid service is absent. Avoid treating old menu
  entries as proof of installation.
- **Plasma** has hand-edited settings in `~/.config/kwinoutputconfig.json`,
  `kcminputrc`, `plasmashellrc` and `plasma-org.kde.plasma.desktop-appletsrc`.
  Match the panel and launcher IDs before expecting the panel 49 and widget
  50 overrides to apply. Recheck display scaling, HDR and stylus assignment
  in System Settings. Preserve editable vboard settings separately.

### Workloads

- The libvirt domain is named `win11` regardless of the installed guest OS.
  Preserve its inactive XML, any NVRAM and TPM state, and the powered-off
  disk at `/var/lib/libvirt/images/win11.qcow2`. Review referenced installation
  ISOs before defining it. Inspect `sudo virsh -c qemu:///system net-list --all`
  and restore the default network and its autostart if missing. For the Samba
  share, restore `~/vm-share` and use `sudo smbpasswd -a keimoger` on a
  fresh system. The guest path is `\\192.168.122.1\vm-share`.
- Recreate Docker workloads from their Compose files or project instructions.
  A PostgreSQL 17 Alpine container was present. Preserve its database with
  an application-appropriate export. Enabling Docker does not restore volumes.
- The model helpers under `tools/` have separate instructions. Model weights
  and generated output may be outside this tree.

## Touch wake from ordinary suspend

HP firmware must have **Wake on Touch** enabled. The laptop uses s2idle.
The OmniBook module arms the ELAN client and temporarily resumes its I2C
controller before suspend. It restores the previous automatic runtime policy
afterwards. This is an experiment for missed double taps. It does not enable
touch power-on from hibernation or shut down.

Save work, suspend from Plasma, wait a few seconds, double-tap the panel,
then use the power button if needed. Inspect the last cycle with:

```nu
sudo journalctl -b -u omnibook-touch-wake.service -n 12 --no-pager
cat /sys/bus/i2c/devices/i2c-ELAN2513:00/power/wakeup
cat /sys/power/pm_wakeup_irq
^grep -E 'ELAN2513|acpi' /proc/interrupts
```

Compare the armed and after counters and the reported IRQ. On the audited
boot ELAN used IRQ 108 and ACPI used IRQ 9. These numbers can change.
A counter change is evidence of a wake event, not proof the display lit up.
If the service shows no cycle, check the sleep operation in the journal.

## Repeat the audit

```nu
git -C ~/nix-config status --short
nix profile list
sudo nix profile list
flatpak list --app --columns=application,origin,branch,installation
systemctl --user show -p FragmentPath -p ExecStart openlogi-agent tailscale-systray
ls -la ~/.local/bin
ls -la ~/.config/systemd/user
sudo virsh -c qemu:///system list --all
docker ps -a --format '{{.Image}}'
```

Check user service paths before debugging an outdated package. A unit under
`~/.config/systemd/user` can shadow the version in `/etc/systemd/user`.
Home Manager also creates legitimate user units such as IBus. Inspect the
target before moving any file. Keep machine secrets out of shared audit logs.
