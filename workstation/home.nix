{
  inputs,
  lib,
  pkgs,
  config,
  isNixos ? false,
  ...
}:
let
  isLinux = pkgs.stdenv.hostPlatform.isLinux;
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
  system = pkgs.stdenv.hostPlatform.system;

  # ob-rust runs a Rust block with rust-script, which needs cargo. rustup
  # here has no default toolchain, so this rust-script brings Nix's cargo and
  # rustc for itself and leaves the rustup proxies on PATH alone. In the agent
  # sandbox ~/.cache is read-only; it then caches under the temp directory.
  rustScript = pkgs.writeShellApplication {
    name = "rust-script";
    runtimeInputs = [
      pkgs.cargo
      pkgs.rustc
    ];
    text = ''
      cache="''${XDG_CACHE_HOME:-$HOME/.cache}"
      if ! mkdir -p "$cache/rust-script" 2>/dev/null || [ ! -w "$cache/rust-script" ]; then
        export XDG_CACHE_HOME="''${TMPDIR:-/tmp}/rust-script-cache"
      fi
      exec ${lib.getExe pkgs.rust-script} "$@"
    '';
  };

  # Emacs 31 with the canvas image type of Emacs 32: an image whose pixels a
  # dynamic module writes, which ob-html.el and embr draw web pages in. The
  # patch's etc/NEWS hunk does not apply to 31.2 and is left out. From Emacs
  # 32 on the patch is not applied: then delete this, the emacs-canvas-patch
  # input and the version check in emacs/embr-canvas.nix.
  emacsBase =
    if lib.versionOlder pkgs.emacs-unstable-pgtk.version "32" then
      pkgs.emacs-unstable-pgtk.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [
          (pkgs.runCommand "canvas-31-without-news.patch" { nativeBuildInputs = [ pkgs.patchutils ]; } ''
            filterdiff -x '*/etc/NEWS' ${inputs.emacs-canvas-patch}/canvas-31.patch > $out
          '')
        ];
      })
    else
      lib.warn "emacs-unstable is Emacs 32 and has canvas images: delete emacsBase's patch in workstation/home.nix and the emacs-canvas-patch input" pkgs.emacs-unstable-pgtk;

  # The ghostel the Emacs below is built with; its shell scripts are sourced
  # in Rex terminals.
  ghostelPkg = (pkgs.emacsPackagesFor emacsBase).ghostel;

  # $EDITOR wrapper: reuse the current Emacs frame when launched from a
  # terminal living inside Emacs (vterm, ghostel or a rexel block); otherwise
  # pop a fresh frame. INSIDE_EMACS is "<version>,vterm" for vterm and
  # "ghostel" for ghostel. The Rex server starts the shells of rexel blocks,
  # so they have no INSIDE_EMACS, only TERM_PROGRAM=rex.
  #
  # Inside a remote Claude instance (CLAUDE_REMOTE_SESSION, spec 028) the
  # editor is the instance's owner Emacs, reached through claude-ui-emacsclient
  # under the owner's TRAMP prefix when it is on another machine.
  emacsEditor = pkgs.writeShellScript "emacs-editor" ''
    ${lib.optionalString config.agents.remoteSessions.enable ''
      if [ -n "''${CLAUDE_REMOTE_SESSION:-}" ]; then
        prefix=$(${lib.getExe pkgs.jq} -r '.owner.prefix // empty' \
          ${lib.escapeShellArg config.agents.remoteSessions.stateDir}/"$CLAUDE_REMOTE_SESSION".json 2>/dev/null)
        if [ -n "$prefix" ]; then
          ${lib.getExe config.agents.remoteSessions.uiEmacsclient} --tramp="$prefix" "$@"
        else
          ${lib.getExe config.agents.remoteSessions.uiEmacsclient} "$@"
        fi
        status=$?
        if [ "$status" = 3 ]; then
          echo "No Emacs holds this Claude instance; cannot open an editor." >&2
          exit 1
        fi
        exit "$status"
      fi
    ''}
    if [ "$TERM_PROGRAM" = rex ]; then
      exec ${config.programs.emacs.finalPackage}/bin/emacsclient "$@"
    fi
    case "$INSIDE_EMACS" in
      *vterm*|*ghostel*)
        exec ${config.programs.emacs.finalPackage}/bin/emacsclient "$@" ;;
      *)
        exec ${config.programs.emacs.finalPackage}/bin/emacsclient -c -a "" "$@" ;;
    esac
  '';

  # agent-workspace on PATH under a fixed name, so that the sandbox can exclude
  # it (agents.sandbox.excludedCommands) and config.org can name it.
  agentWorkspaceCli = pkgs.writeShellScriptBin "agent-workspace" ''
    if [ ! -S "''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/emacs/server" ]; then
      echo '{"ok":false,"error":"No Emacs socket here. In the agent sandbox only give, send and status work, each as one plain command on one line, without ; & | < > $ ` ( ) { } anywhere, the message included. Only && may join them, to each other or to bd."}'
      exit 3
    fi
    export EMACSCLIENT=${config.programs.emacs.finalPackage}/bin/emacsclient
    exec ${pkgs.bash}/bin/bash ${inputs.agent-workspace-src}/bin/agent-workspace "$@"
  '';

in
{
  imports = [
    ./ssh.nix
    ./sops.nix
    ./agents
    ./rm-push.nix
    ./worktree-include.nix
    inputs.zen-browser.homeModules.beta
    inputs.rex.homeManagerModules.default
  ];

  # Personal Rex server as a systemd user service, for rexel (config.org).
  # It also installs rex, its xterm-rex terminfo and the ssh guard.
  services.rex.enable = isLinux;

  # Home Manager needs a bit of information about you and the paths it should
  # manage.
  home.username = "oskar";

  home.homeDirectory = "/home/oskar";

  manual.manpages.enable = false;

  # Review the agent's commits in Magit instead of at a permission prompt, and
  # let it commit without asking in worktrees made for it. See
  # docs/adr/0006-agent-commit-gate.md.
  agents.commitGate.mainCheckout = "emacs";
  agents.commitGate.claudeWorktrees = "free";

  # This value determines the Home Manager release that your configuration is
  # compatible with. This helps avoid breakage when a new Home Manager release
  # introduces backwards incompatible changes.
  #
  # You should not change this value, even if you update Home Manager. If you do
  # want to update the value, then make sure to first check the Home Manager
  # release notes.
  # home.stateVersion = "23.05"; # Please read the comment before changing.

  #services.emacs.enable = true;
  programs.emacs = {
    enable = true;
    # package = pkgs.emacs-pgtk;
    package = (
      pkgs.emacsWithPackagesFromUsePackage {
        package = emacsBase;
        config = ./emacs/config.org;
        alwaysEnsure = false;
        alwaysTangle = true;
        # Org from its main branch (org-src) in place of the ELPA release, for
        # org-latex-preview. Replaced in the package set, so packages that
        # require org (org-roam, org-modern, ...) get this one and not a second
        # Org. Once nixpkgs' ELPA Org reaches 10.0 the override drops itself
        # and every build warns: then delete it, org-main.nix and org-src.
        override = final: prev: {
          org = pkgs.expiringOverride {
            pkg = prev.org;
            fixedIn = "10.0";
            reason = "org-latex-preview ships in Org 10.0; also delete workstation/emacs/org-main.nix and the org-src input";
          } (_: final.callPackage ./emacs/org-main.nix { src = inputs.org-src; });
          # The maintained fork; nixpkgs builds MELPA's vedang/pdf-tools.
          pdf-tools = prev.pdf-tools.overrideAttrs {
            version = lib.removePrefix "v" pkgs.nvSources.pdf-tools.version;
            inherit (pkgs.nvSources.pdf-tools) src;
          };
          # Two menus are defined behind autoload cookies as
          # `(when (require 'hydra ...) ...)` and the same for transient, so
          # the autoloads file loads both libraries at every Emacs start
          # (0.2 s). Without the cookies they are defined when
          # powerthesaurus itself loads, which its key binding triggers.
          powerthesaurus = prev.powerthesaurus.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              sed -i -z 's/;;;###autoload\n(when (require/(when (require/g' powerthesaurus.el
            '';
          });
        };
        extraEmacsPackages =
          epkgs:
          with epkgs;
          let
            # Shared so lsp-ltex-plus reuses the exact same derivation and we
            # don't end up with two lsp-mode copies of the same version.
            lspModePlist = lsp-mode.overrideAttrs (p: {
              buildPhase = ''
                export LSP_USE_PLISTS=true;
              ''
              + p.buildPhase;
            });
            # Not on MELPA yet. The package lives under lisp/ and its consult
            # extension under extensions/consult-rexel/.
            rexelPkg = epkgs.trivialBuild {
              pname = "rexel";
              version = pkgs.nvSources.rexel.version;
              src = pkgs.nvSources.rexel.src;
              postUnpack = ''sourceRoot="$sourceRoot/lisp"'';
              packageRequires = [
                ghostel
                websocket
              ];
            };
            # Shared by ob-html.el and embr.
            embrCanvasPkg = pkgs.callPackage ./emacs/embr-canvas.nix {
              inherit (epkgs) emacs;
            };
            # melpaBuild, unlike trivialBuild, also installs the folders that
            # the packages find beside their Lisp files.
            agentUiPkg = epkgs.melpaBuild {
              pname = "agent-ui";
              version = "0.1.0";
              src = inputs.agent-ui-src;
              files = ''(:defaults "bin" "skills" "assets")'';
              packageRequires = [
                agent-shell
                vui
              ];
            };
          in
          [
            (treesit-grammars.with-grammars (
              g:
              builtins.attrValues (
                g
                // {
                  tree-sitter-kotlin =
                    pkgs.expiringOverride
                      {
                        pkg = g.tree-sitter-kotlin;
                        brokenAt = "0.3.8";
                        reason = "kotlin-ts-mode queries null_literal and interpolation_*_start nodes, only on grammar master";
                      }
                      (
                        _:
                        pkgs.tree-sitter.buildGrammar {
                          language = "kotlin";
                          # Upstream base version; buildGrammar checks it against tree-sitter.json
                          version = "0.4.0+${inputs.tree-sitter-kotlin-src.shortRev or "unstable"}";
                          src = inputs.tree-sitter-kotlin-src;
                        }
                      );
                }
              )
            ))
            org # the overridden one above, from Org main
            edit-indirect # Edit codeblocks in markdown
            copilot
            jinx
            cdlatex
            auctex
            lspModePlist
            (lsp-ui.overrideAttrs (p: {
              buildPhase = ''
                export LSP_USE_PLISTS=true;
              ''
              + p.buildPhase;
            }))
            (dap-mode.overrideAttrs (p: {
              buildPhase = ''
                export LSP_USE_PLISTS=true;
              ''
              + p.buildPhase;
            }))
            (consult-lsp.overrideAttrs (p: {
              buildPhase = ''
                export LSP_USE_PLISTS=true;
              ''
              + p.buildPhase;
            }))
            (lsp-treemacs.overrideAttrs (p: {
              buildPhase = ''
                export LSP_USE_PLISTS=true;
              ''
              + p.buildPhase;
            }))
            (lsp-java.overrideAttrs (p: {
              buildPhase = ''
                export LSP_USE_PLISTS=true;
              ''
              + p.buildPhase;
            }))
            (lsp-docker.overrideAttrs (p: {
              buildPhase = ''
                export LSP_USE_PLISTS=true;
              ''
              + p.buildPhase;
            }))

            # Packages previously installed via use-package :vc, now built from
            # source. The branch-HEAD ones (claude-code-ide, gptel-quick,
            # consult-mu, agent-ui, agent-workspace) are flake inputs advancing
            # on `nix flake update`; the
            # version-pinned ones (pgmacs, lsp-ltex-plus, rexel) come from nvfetcher
            # (pkgs.nvSources) and move on `just update-sources`.
            (epkgs.trivialBuild {
              pname = "claude-code-ide";
              version = inputs.claude-code-ide-src.shortRev or "unstable";
              src = inputs.claude-code-ide-src;
              packageRequires = [
                websocket
                transient
                web-server
              ];
            })
            (epkgs.trivialBuild {
              pname = "gptel-quick";
              version = inputs.gptel-quick-src.shortRev or "unstable";
              src = inputs.gptel-quick-src;
              packageRequires = [
                compat
                gptel
              ];
            })
            (epkgs.trivialBuild {
              pname = "consult-mu";
              version = inputs.consult-mu-src.shortRev or "unstable";
              src = inputs.consult-mu-src;
              packageRequires = [
                consult
                embark
                mu4e
              ];
            })
            (epkgs.trivialBuild {
              pname = "pgmacs";
              version = pkgs.nvSources.pgmacs.version;
              src = pkgs.nvSources.pgmacs.src;
              packageRequires = [ pg ];
            })
            (epkgs.trivialBuild {
              pname = "lsp-ltex-plus";
              version = pkgs.nvSources.lsp-ltex-plus.version;
              src = pkgs.nvSources.lsp-ltex-plus.src;
              packageRequires = [ lspModePlist ];
            })
            # Mermaid in Org and Markdown; see emacs/pele.nix.
            (pkgs.callPackage ./emacs/pele.nix {
              inherit (epkgs) trivialBuild markdown-mode;
              src = inputs.pele-src;
              version = inputs.pele-src.shortRev or "unstable";
            })
            embrCanvasPkg # for ob-html.el (emacs/packages/), with websocket
            (pkgs.callPackage ./emacs/embr.nix {
              inherit (epkgs) melpaBuild;
              embr-canvas = embrCanvasPkg;
            })
            agentUiPkg
            (epkgs.melpaBuild {
              pname = "agent-workspace";
              version = "0.1.0";
              src = inputs.agent-workspace-src;
              files = ''(:defaults "bin" "starters")'';
              packageRequires = [
                agent-shell
                agentUiPkg
              ];
            })
            websocket
            rexelPkg
            (epkgs.trivialBuild {
              pname = "consult-rexel";
              inherit (rexelPkg) version src;
              postUnpack = ''sourceRoot="$sourceRoot/extensions/consult-rexel"'';
              packageRequires = [
                consult
                ghostel
                rexelPkg
              ];
            })
          ];
      }
    );
  };

  home.packages = (
    with pkgs;
    lib.lists.flatten [
      # pympress # pdf presenter
      git-agecrypt # age-encrypted git filter for private/**
      git-crypt # only needed to read pre-git-agecrypt history
      agentWorkspaceCli

      ### fish ###
      babelfish

      ### misc ###
      ripgrep
      fd
      jq # json processor
      yq # yaml processor
      awscli2
      fzf
      delta # syntax highlighted diffs in the terminal (git pager)
      difftastic # structural diffs (difftastic.el)
      dragon-drop # drag-andn-drop from terminal
      screen
      tmux
      sshfs
      samba # smbclient, for TRAMP's /smb: method
      ltex-ls-plus # languagetool lsp
      zoxide
      gnuplot
      ditaa
      pkg-config
      fastfetch
      gh # github cli
      emacs-lsp-booster
      trash-cli
      yaml-language-server

      ### spec-driven development ###
      # Neither ships global skills. spec-kit's workflow commands are templates
      # that `specify init --ai claude` renders into a project, together with
      # the `.specify/` scripts they call; openspec scaffolds per project the
      # same way. So only the CLIs are installed here -- run `specify init` or
      # `openspec init` inside each project.
      spec-kit
      openspec

      ### just ###
      just
      just-lsp

      ### nix ###
      # Needed on PATH before direnv evaluates: a devenv project's .envrc
      # starts with `eval "$(devenv direnvrc)"`, so it cannot bootstrap
      # itself from the environment it is about to enter.
      devenv
      # upstream has no aarch64-linux build
      (lib.optional (system != "aarch64-linux") proton-pass)
      proton-pass-cli

      ### terraform ###
      terraform
      terraform-ls

      ### Reading ###
      rmapi
      (lib.optional (system != "aarch64-linux") (
        lib.warnIfNot (lib.hasInfix "-firefox-esr-140-bin-unwrapped-" zotero.buildPhase)
          "expiring override: zotero no longer bundles firefox-esr-140-bin-unwrapped. Remove it from common/insecure-packages.nix and common/unfree-predicates.nix."
          zotero
      ))
      (callPackage ./packages/zotra-server.nix { src = inputs.zotra-server; })

      ### Java ###
      jdk
      maven
      gradle

      ### Kotlin ###
      (pkgs.callPackage "${inputs.kotlin-lsp}/package.nix" { })

      ### C ###
      man-pages
      man-pages-posix
      gnumake

      clang-tools
      clang
      # hiPrio: clang-tools also ships bin/scan-view since LLVM 21, and
      # clang-analyzer is the one that carries scan-build alongside it
      (lib.hiPrio clang-analyzer)
      (lib.hiPrio gcc)
      # Needed hiPrio to resolve conflict as both
      # clang and gcc provide C++ binary
      # ccls
      bear # useful for using clangd

      (lib.optionals isLinux (
        with pkgs;
        [
          gdb
          valgrind # is broken on darwin
        ]
      ))

      ### python ###
      uv
      ty
      (python313.withPackages (
        ps: with ps; [
          python-lsp-server
          (pkgs.expiringSkipTests python-lsp-ruff {
            brokenAt = "2.3.4";
            reason = "test suite flakily fails asserting 'E402' diagnostic ordering (test_ruff_settings/test_notebook_input); plugin itself works";
          })

          # I want these globally for use in org-mode
          matplotlib
          scipy
          pandas
          (pkgs.expiringSkipTests pandas-stubs {
            brokenAt = "3.0.5.260914";
            reason = "pytest suite fails against current numpy (deprecated 'generic' timedelta unit, dropped FutureWarnings); stubs themselves are fine";
            skipImportsCheck = true;
          })
        ]
      ))

      ### C# ###
      omnisharp-roslyn

      ### rust ###
      rustup
      rustScript # for ob-rust

      ### go ###
      go
      gopls
      golangci-lint-langserver

      ### maude ###
      # maude

      ### plantuml ###
      plantuml
      graphviz

      ### nix ###
      nixfmt
      nixd

      ### latex org ###
      # tectonic bundles its own TeX distribution and fetches packages on
      # demand, so no texlive scheme is needed. dvisvgm used to come along
      # with texlive and is still needed to turn org's LaTeX previews into
      # SVG. Its `out' output has to be requested explicitly, because
      # texlive packages leave `meta.outputsToInstall' empty.
      tectonic
      texlivePackages.dvisvgm.out

      ## org-inline-pdf
      pdf2svg
      imagemagick
      ghostscript
      ## clipboard image check before yank-media (config.org)
      wl-clipboard
      ## pandoc
      pandoc
      marksman
      # readability-cli
      # sqlite3
      sqlite

      enchant
      hunspellDicts.en_US
      hunspellDicts.nb_NO

      ### node ###
      nodejs
      typescript
      typescript-language-server

      ## mu4e (email)
      mu
      msmtp
      isync
      protonmail-bridge
      davmail # bridge allowing to use exchange through IMAP
      w3m # text based web-browser

      ### fonts ###
      nerd-fonts.roboto-mono
      nerd-fonts.symbols-only
      font-awesome # the icons of Mermaid diagrams in Org
      noto-fonts-color-emoji
      (callPackage ./packages/oslo-sans.nix { })

      ### Oslo kommune ###
      (callPackage ./packages/ok.nix { })
      (callPackage ./packages/boilerplate.nix { })
    ]
    ++ lib.optionals isLinux (
      lib.lists.flatten [
        vlc
        # python313Packages.weasyprint # website to pdf converter. Seems to be broken on mac
        tailscale
        # Emacs in a nested Wayland compositor; upstream builds x86_64 only
        (lib.optional (system == "x86_64-linux") (callPackage ./packages/emskin.nix { }))

        ### nixGL ###
        (lib.optional (!isNixos) pkgs.nixgl.nixVulkanIntel)
        # nixgl.auto.nixVulkanNvidia

        ### zsa keyboard ###
        zsa-udev-rules
        # keymapp
      ]
    )
    ++ lib.optionals isDarwin (
      lib.lists.flatten [
        coreutils # gets the gnu coreutils. Needed for ls --group-directories-first
        pngpaste
      ]
    )
  );

  programs = {
    starship.enable = true;
    bat.enable = true;
    tealdeer = {
      enable = true;
      enableAutoUpdates = true;
      settings.updates.auto_update = true;
    };
    zoxide.enable = true;
    atuin = {
      enable = true;
      daemon.enable = true;
    };
    nix-index.enable = true;
    nix-index.enableFishIntegration = true;

    zen-browser = {
      enable = true;
      # Set through policies rather than profiles.*.settings, which would
      # make Home Manager take over the existing profile.
      policies.Preferences = {
        # Load pinned tabs at startup instead of on first click.
        "browser.sessionstore.restore_pinned_tabs_on_demand" = {
          Value = false;
          Status = "default";
        };
        # Reset pinned tabs to their pinned URL when restoring.
        "zen.pinned-tab-manager.restore-pinned-tabs-to-pinned-url" = {
          Value = true;
          Status = "default";
        };
      };
    };

    # I mostly use fish, but since nix-shell uses bash it is nice to
    # also have it be managed by nix
    bash = {
      enable = true;
    };

    fish = {
      enable = true;
      interactiveShellInit = ''
        set fish_greeting # Disable greeting

        # The Rex server starts the shells of rexel blocks, so ghostel cannot
        # inject its integration there (OSC 7 directory, prompt marks).
        if test "$TERM_PROGRAM" = rex
          source ${ghostelPkg}/share/emacs/site-lisp/elpa/ghostel-${ghostelPkg.version}/etc/shell/ghostel.fish
        end
      '';

      functions = {
        gitignore = "curl -sL https://www.gitignore.io/api/$argv";

        # From km.oslo.systems/aws-account/access-to-aws (step 3). The
        # prompt part is covered by starship's aws module.
        aws-sso = {
          description = "Pick an AWS profile with fzf, export it and log in";
          body = ''
            set -l profile (aws configure list-profiles | fzf)
            or return
            set -gx AWS_PROFILE $profile
            aws sso login
          '';
        };
        aws-sso-browser = {
          description = "Pick an AWS profile with fzf and open its console in the browser";
          body = ''
            set -l profile (aws configure list-profiles | fzf)
            or return
            set -l sso_start_url "https://osloorigo.awsapps.com/start"
            set -l sso_role_name (aws configure --profile $profile get sso_role_name)
            set -l sso_account_id (aws configure --profile $profile get sso_account_id)
            set -l url "$sso_start_url/#/console?account_id=$sso_account_id&role_name=$sso_role_name"
            if command -q xdg-open
              xdg-open $url
            else if command -q open
              open $url
            else
              echo "Failed to open default web browser" >&2
              echo "Visit the following URL to log in: $url"
            end
          '';
        };
      };

      shellAliases = {
        edit = "emacsclient -r -n";
      }
      // lib.optionalAttrs isNixos {
        # No --flake needed: common/system/system.nix symlinks the checkout's
        # flake.nix to /etc/nixos/flake.nix, which nixos-rebuild resolves, and
        # the attribute comes from the hostname. Works from any directory.
        nrs = "sudo nixos-rebuild switch";
      };

      shellInit = ''
        if [ -e '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.fish' ]
          . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.fish'
        end

        if [ -e '/opt/homebrew/bin' ]
           fish_add_path /opt/homebrew/bin
        end

        fish_add_path ~/.local/bin/
        fish_add_path ~/.cargo/bin/
      '';

      shellInitLast = ''
        if test "$INSIDE_EMACS" = 'vterm'; and test -n "$EMACS_VTERM_PATH"; and test -f "$EMACS_VTERM_PATH/etc/emacs-vterm.fish"
          source "$EMACS_VTERM_PATH/etc/emacs-vterm.fish"
        end

        # Set EDITOR here, not via home.sessionVariables: a shell spawned inside
        # an already-running Emacs (vterm/ghostel/rexel buffer) inherits the exported
        # __HM_SESS_VARS_SOURCED guard, so hm-session-vars.fish short-circuits
        # and never re-exports EDITOR. This runs unconditionally, every shell.
        set -gx EDITOR ${emacsEditor}

        # make fish update fish_complete_path when XDG_DATA_DIRS
        # changes. This is necessary to make fish apply shell
        # completions from direnv. This will not be necessary anymore
        # when https://github.com/direnv/direnv/issues/1539 is merged
        function __direnv_update_fish_complete_path --on-variable XDG_DATA_DIRS
          for dir in (string split ':' -- $XDG_DATA_DIRS)
            set -l completions_dir "$dir/fish/vendor_completions.d"
            if test -d "$completions_dir"
              if not contains -- "$completions_dir" $fish_complete_path
                set -g fish_complete_path $fish_complete_path $completions_dir
              end
            end
          end
        end
      '';
    };

    direnv = {
      enable = true;
      nix-direnv.enable = true;
    };

    chromium = lib.mkIf isLinux {
      enable = true;
      extensions = [
        # "aeblfdkhhhdcdjpifhhbdiojplfjncoa" # 1password
        "ghmbeldphafepmbegfdlkpapadhbakde" # Proton Pass
      ];
    };
  };

  services.flatpak = {
    enable = isNixos;
    overrides = {
      global = {
        Environment = {
          # Fix un-themed cursor in some Wayland apps
          XCURSOR_PATH = "/run/host/user-share/icons:/run/host/share/icons";
        };
      };
    };

    update.auto = {
      enable = true;
      onCalendar = "weekly";
    };

    packages = [
      "com.github.tchx84.Flatseal"
    ];
  };

  systemd.user.services = {
    protonmail-bridge = {
      Unit = {
        Description = "ProtonMail Bridge";
        After = [ "network.target" ];
      };

      Service = {
        ExecStart = "${pkgs.protonmail-bridge}/bin/protonmail-bridge --noninteractive";
        Restart = "on-failure";
        Environment = "PATH=${pkgs.pass}/bin:${pkgs.gnupg}/bin:$PATH";
      };

      Install = {
        WantedBy = [ "default.target" ];
      };

    };

    davmail = {
      Unit = {
        Description = "DavMail Exchange Gateway";
        After = [ "network.target" ];
      };

      Service = {
        Type = "simple";
        ExecStart = "${pkgs.davmail}/bin/davmail";
        Restart = "on-failure";
      };

      Install = {
        WantedBy = [ "default.target" ];
      };
    };

  };

  # Allow home-manager to install fonts
  fonts.fontconfig.enable = true;

  # Home Manager is pretty good at managing dotfiles. The primary way to manage
  # plain files is through 'home.file'.
  home.file = {
    ".mbsyncrc".source = ./dotfiles/mbsyncrc.conf;
    ".aws/config".source = ../private/aws.config;
    ".screenrc".text = "termcapinfo xterm*|rxvt*|kterm*|Eterm*|vterm* ti@:te@";

    ".local/share/ditaa/ditaa.jar".source = "${pkgs.ditaa}/lib/ditaa.jar";

    # Emacs
    "${config.xdg.configHome}/emacs/init.el".source = ./emacs/init.el;
    "${config.xdg.configHome}/emacs/special-symbols.el".source = ./emacs/special-symbols.el;
    "${config.xdg.configHome}/emacs/config.org".source = ./emacs/config.org;
    "${config.xdg.configHome}/emacs/packages/" = {
      source = ./emacs/packages;
      recursive = true;
    };

  };

  # Only create initial config if it doesn't exist
  home.activation = {
    starshipConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD ${pkgs.starship}/bin/starship preset nerd-font-symbols > $HOME/.config/starship.toml
    '';

    createDavmailConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      if [ ! -f $HOME/.davmail.properties ]; then
        $DRY_RUN_CMD cp ${./dotfiles/davmail.properties} $HOME/.davmail.properties
      fi
      $DRY_RUN_CMD chmod 664 $HOME/.davmail.properties
    '';

    copyMsmtpConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD cp ${./dotfiles/msmtprc.conf} $HOME/.msmtprc
      $DRY_RUN_CMD chmod 600 $HOME/.msmtprc
    '';

  };

  programs.git = {
    enable = true;
    signing.format = null; # openpgp

    # Linked worktrees live in .worktrees/ at the top of the main checkout
    # (magit-read-worktree-directory-function in config.org).
    ignores = [ "/.worktrees/" ];

    settings = {
      user = {
        name = "Oskar Haukebøe";
        signingkey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILToVl9RmOhn1TaQHiDPIS1/TGbHeA6ssTTocJmv5Yvf";
      };

      init.defaultBranch = "main";
      github.user = "ohaukeboe";
      gitlab.user = "ohaukeboe";
      "github \"github.uio.no/api/v3\"".user = "oskah";
      "gitea \"codeberg.org/api/v1\"".user = "ohaukeboe";
      "github \"api.github.uio.no\"".user = "oskah";

      core = {
        preloadindex = true;
        fscache = true;
      };

      log.decorate = "full";
      gc.auto = 256;

      gpg.format = "ssh";
      commit.gpgsign = true;
      credential.helper = "store";

    };

    includes = [
      {
        contents.user = {
          email = "ohaukeboe@pm.me";
        };
      }
      {
        condition = "gitdir:**/${config.user.workDir}/**/.git";
        contents.user = {
          email = "oskar.haukeboe@dig.oslo.kommune.no";
        };
      }
    ];

    maintenance = {
      enable = true;
      repositories = [
        "~/projects/*"
        "~/${config.user.workDir}/*"
      ];
    };
  };

  xdg.mimeApps = {
    enable = isLinux;
    defaultApplications = {
      "text/html" = "zen-beta.desktop";
      "x-scheme-handler/http" = "zen-beta.desktop";
      "x-scheme-handler/https" = "zen-beta.desktop";
      "x-scheme-handler/about" = "zen-beta.desktop";
      "x-scheme-handler/unknown" = "zen-beta.desktop";
      "application/pdf" = "zen-beta.desktop";
    };
  };

  home.sessionVariables = {
    EDITOR = "${emacsEditor}";
    LSP_USE_PLISTS = "true";
  };

  # Let Home Manager install and manage itself.
  programs.home-manager.enable = true;

  # Enable man cache. -- Needed for consult-man
  programs.man.generateCaches = true;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Raises GitHub's anonymous API rate limit for flake input fetches (nix flake update, nix build).
  # Token lives in a sops-rendered, untracked file — never inline it here.
  nix.extraOptions = ''
    !include ${config.sops.templates."nix-github-token".path}
  '';
}
