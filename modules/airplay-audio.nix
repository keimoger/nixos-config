{ ... }:
{
  # Discover AirPlay/RAOP receivers (such as an Apple TV) as PipeWire
  # output devices on the local network.
  services.avahi.enable = true;

  services.pipewire = {
    raopOpenFirewall = true;
    extraConfig.pipewire."10-airplay" = {
      "context.modules" = [
        {
          name = "libpipewire-module-raop-discover";
        }
      ];
    };
  };
}
