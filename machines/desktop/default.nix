{ ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  # Keep the RX 7900 XTX out of runtime suspend. With every monitor unplugged
  # (a KVM restart), amdgpu puts the card in D3hot and then misses the replug
  # hotplug: all connectors stay "disconnected" and the screens stay black
  # until something opens the GPU. Costs a few watts while no display is on.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x1002", ATTR{device}=="0x744c", ATTR{power/control}="on"
  '';
}
