{ ... }:

{
  imports = [
    ./cosmic-de/module.nix
    ./wm/module.nix
    ./quickshell
    ./gaming/module.nix
    ./no-rgb
    ./sshd
    ./silent-boot
    ./secure-boot
    ./ollama
    ./sleep-then-hibernate
    ./sops
    ./attic
    ./project-snapshots
    ./agentico-e2e
    ./agent-box
  ];
}
