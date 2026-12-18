# Offloads Nix builds over SSH to the Ubuntu/WSL2 builder at gaming.gsp
# and retains the previous Arch builder as a secondary option.
#
# The SSH key was generated specifically for this (not this user's
# regular key) -- private half lives at ~/.ssh/nix-remote-builder,
# never committed; only the path is referenced here.
{ ... }:
{
  # Pin the WSL host's SSH host key system-wide so the Nix daemon (which
  # runs as root) can connect non-interactively on port 2222.
  programs.ssh.knownHosts."gaming-wsl" = {
    hostNames = [ "[gaming.gsp]:2222" ];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMlnqESHphibmYmYJEgMulx7F3TDQ9GV1xl9F9ZUQFjd";
  };

  # Was off for a while in favor of build-nix.nu's hand-picked
  # "heavy" package list -- that was a workaround for the remote
  # box's limited disk, not a preference: distributed builds send
  # *everything* Nix needs to build (including, it turns out, whole
  # dependency cascades from a single low-level patch -- e.g.
  # powerdevil rebuilding because it's built against plasma-workspace,
  # which is built against kwin, which is built against libinput),
  # not just a hardcoded list, which is what "heavy" mode couldn't do
  # and why it kept silently falling back to full local rebuilds.
  # Re-enabled on the understanding that the disk-space side needs
  # its own fix (see the remote-gc entry -- TODO once decided) rather
  # than staying off indefinitely.
  nix.distributedBuilds = true;
  nix.buildMachines = [
    {
      # Ubuntu 24.04 under WSL2 on gaming.gsp. The WSL virtual disk is
      # stored on D: and currently has ample free space for full builds.
      protocol = "ssh";
      hostName = "gaming.gsp:2222";
      sshUser = "keimoger";
      sshKey = "/home/keimoger/.ssh/nix-remote-builder";
      publicHostKey = "c3NoLWVkMjU1MTkgQUFBQUMzTnphQzFsWkRJMU5URTVBQUFBSU1sbnFFU0hwaGlibVltWUpFZ011bHg3RjNURFE5R1YxeGw5RjlaVVFGamQK";
      systems = [ "x86_64-linux" ];
      maxJobs = 2;
      speedFactor = 4;
    }
    {
      # There's no dedicated port field on this submodule (checked the
      # actual nixpkgs module source) -- but setting protocol="ssh"
      # here makes NixOS write this as a real ssh:// URI to
      # /etc/nix/machines (not a bare user@host positional argument),
      # and ssh:// URIs support a :port suffix natively, so it's
      # embedded directly in hostName instead of needing a separate
      # ~/.ssh/config entry.
      protocol = "ssh";
      hostName = "192.168.8.16:2222";
      sshUser = "builder";
      sshKey = "/home/keimoger/.ssh/nix-remote-builder";
      systems = [ "x86_64-linux" ];
      maxJobs = 8;
      speedFactor = 2;
    }
  ];
}
