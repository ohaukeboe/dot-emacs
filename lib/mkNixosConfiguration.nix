{
  inputs,
  nixpkgs,
  home-manager,
  emacs-overlay,
  flatpaks,
  lanzaboote,
  nix-index-database,
  private,
}:

{
  hostname,
  stateVersion ? "24.11",
  modules ? [ ],
  homeImports ? [
    ../workstation/home.nix
    ../common/system/home.nix
    ../common/options.nix
  ],
  enableSecureBoot ? true,
}:

let
  inherit (inputs.nixpkgs) lib;
  homeManagerNixosModule =
    { config, ... }:
    {
      imports = [
        home-manager.nixosModules.home-manager
        {
          nixpkgs.overlays = [
            emacs-overlay.overlays.default
            # Fix sops.el hanging on save (see the file for the why).
            (import ../common/emacs-sops-fix-overlay.nix)
            # pkgs.expiringOverride / pkgs.expiringSkipTests (see lib/expiring-override.nix)
            (import ../common/expiring-override-overlay.nix)
            # nvfetcher-managed sources (see nvfetcher.toml), exposed as pkgs.nvSources
            (final: prev: { nvSources = final.callPackage ../_sources/generated.nix { }; })
          ];
          nixpkgs.config.allowUnfreePredicate = import ../common/unfree-predicates.nix {
            inherit (nixpkgs) lib;
          };
          nixpkgs.config.permittedInsecurePackages = import ../common/insecure-packages.nix;
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.extraSpecialArgs.flake-inputs = inputs;
          home-manager.users.${config.user.username} = {
            imports = homeImports ++ [ flatpaks.homeManagerModules.nix-flatpak ];
            home.stateVersion = stateVersion;
            # Home Manager evaluates common/options.nix on its own; one
            # setting on the NixOS side drives both.
            user.workDir = config.user.workDir;
          };
          # The box policy depends on the MCP servers and harnesses, which Home
          # Manager configures; the root helper needs it in a root-owned file.
          modules.agent-box.policy = {
            inherit (config.home-manager.users.${config.user.username}.agents.box)
              statePaths
              hiddenPaths
              containerPaths
              secretFiles
              ;
          };
          home-manager.backupFileExtension = "backup";
          home-manager.extraSpecialArgs = {
            inherit inputs private;
            isNixos = true;
          };
        }
      ];
    };
in
nixpkgs.lib.nixosSystem {
  specialArgs = {
    inherit inputs;
  };
  modules = [
    inputs.sops-nix.nixosModules.sops
    # Inert unless the machine declares disko.devices (machines/<host>/disk.nix).
    inputs.disko.nixosModules.disko
    {
      system.stateVersion = stateVersion;
      networking.hostName = hostname;
    }
    nix-index-database.nixosModules.nix-index
    { programs.nix-index-database.comma.enable = true; }
    ../common/nixos-default.nix
    ../modules
    ../machines/${hostname}
    homeManagerNixosModule
  ]
  ++ lib.optionals enableSecureBoot [
    inputs.lanzaboote.nixosModules.lanzaboote
    { modules.secure-boot.enable = true; }
  ]
  ++ modules;
}
