{ ... }:

{
  imports = [
    ./caches.nix
    ./options.nix
    ./system
  ];

  modules.agent-box.enable = true;
}
