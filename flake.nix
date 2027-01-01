{
  description = "Personal home-manager configuration";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # fisher isn't packaged in nixpkgs and has no flake of its own — it's just
    # two plain fish files (functions/fisher.fish, completions/fisher.fish).
    # `flake = false` pulls the raw source tree instead of expecting flake outputs.
    fisher = {
      url = "github:jorgebucaran/fisher";
      flake = false;
    };
    # No nixosModules/homeManagerModules — a plain package (packages.<system>.default)
    # plus a systemd user unit copied into $out/lib/systemd/user. Its own unit's
    # ExecStart is a NixOS system-profile path, so voice-dictation.nix defines its
    # own systemd.user.services entry against this package's real store path
    # instead of linking theirs. Arch-host-only input - voice-dictation.nix is a
    # desktop-only module, never imported by the wsl host below.
    whisper-dictation.url = "github:jacopone/whisper-dictation";
    # NixOS running as the WSL2 distro itself, for the wsl host below.
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Machine-specific personal values (usernames, hostnames, LAN endpoints)
    # live in ~/.config/dotfiles/env on each machine, never in this repo. Pure
    # eval forbids reading that file directly (builtins.readFile of an absolute
    # path errors, builtins.getEnv returns ""), so it is fed in as a flake
    # input instead: the committed env.example is the default, and each machine
    # overrides it at build time with
    #   --override-input dotfiles-env path:$HOME/.config/dotfiles/env
    # (verified working in pure mode; the override is not written to flake.lock).
    dotfiles-env = {
      url = "path:./env.example";
      flake = false;
    };
    # Restores the captain's GPG/SSH key material at activation time, decrypting
    # against an identity that must already exist on the host (see secrets.nix
    # and each host's age.identityPaths below - agenix never provisions that
    # first identity itself, only decrypts against it).
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, home-manager, fisher, whisper-dictation, nixos-wsl, dotfiles-env, agenix, ... }:
    let
      # Per-machine architecture from the dotfiles-env flake input (defaults
      # to x86_64-linux via the committed env.example). setup.sh writes it from
      # uname -m, so aarch64 WSL hosts (ARM Windows / Apple Silicon) build too.
      system = dotfilesEnv.DOTFILES_SYSTEM or "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        # unrar is nixpkgs' unfreeRedistributable; keep this exception list to
        # explicitly-audited packages only, don't widen it casually.
        config.allowUnfreePredicate = pkg: builtins.elem (nixpkgs.lib.getName pkg) [ "unrar" ];
      };

      # Parse the env file (KEY=VALUE lines, '#' comments and blanks ignored)
      # into an attrset so host configs can read e.g. dotfilesEnv.DOTFILES_USERNAME.
      dotfilesEnv = let
        lines = builtins.filter (l: l != "" && builtins.substring 0 1 l != "#")
          (builtins.filter builtins.isString
            (builtins.split "\n" (builtins.replaceStrings [ "\r" ] [ "" ] (builtins.readFile dotfiles-env))));
        parse = acc: line: let m = builtins.match "([^=]+)=(.*)" line; in
          if m == null then acc else acc // { ${builtins.head m} = builtins.elemAt m 1; };
      in builtins.foldl' parse {} lines;

      # Standalone home-manager (Arch has no NixOS module system to hang
      # agenix's NixOS module off of, so both Arch hosts use agenix's separate
      # homeManagerModules.default instead - see ryantm/agenix's flake.nix).
      # Unlike the wsl host below, home-manager's agenix module has no default
      # age.identityPaths (NixOS's config.services.openssh.hostKeys default is
      # a NixOS-only mechanism), so it must be set explicitly here. Uses a
      # dedicated per-machine ~/.ssh/id_agenix identity (generated once per
      # host, outside git, no passphrase - agenix has no ssh-agent
      # integration, see the migration report SS3.2) rather than the system
      # SSH host key: the host key is root-only-readable (mode 600, owned
      # root:root), which standalone home-manager's normal-user activation
      # can't read.
      #
      # This list is shared between laptop and server, but the identity path
      # below still resolves per-host: dotfilesEnv itself is overridden at
      # build time to each real host's own ~/.config/dotfiles/env (see the
      # dotfiles-env input above), so laptop's real build sees its own
      # DOTFILES_USERNAME (phoenix) and server's sees its own (yeti) without
      # this list needing to become per-host itself.
      agenixHomeModules = [
        agenix.homeManagerModules.default
        { age.identityPaths = [ "/home/${dotfilesEnv.DOTFILES_USERNAME or "user"}/.ssh/id_agenix" ]; }
      ];
    in
    {
      homeConfigurations.laptop = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = { inherit system fisher whisper-dictation dotfilesEnv; };
        modules = [ ./hosts/laptop/home.nix ] ++ agenixHomeModules ++ [
          # Laptop-only: the captain's real GPG/SSH key backups, already
          # encrypted. Same pattern as homeConfigurations.server below -
          # verification (fingerprints/diff against the live host) is done,
          # so this uses agenix's plain default runtime location
          # ($XDG_RUNTIME_DIR/agenix/<name>, tmpfs) instead of a custom path.
          # Deliberately not in agenixHomeModules above: server must never
          # receive these.
          ({ config, lib, pkgs, ... }: {
            age.secrets.gpg-laptop-key = {
              file = ./gpg-laptop-key.age;
              mode = "0400";
            };
            age.secrets.gpg-laptop-aws-tokyo = {
              file = ./gpg-laptop-aws-tokyo.age;
              mode = "0400";
            };
            age.secrets.ssh-laptop-key = {
              file = ./ssh-laptop-key.age;
              mode = "0400";
            };
            age.secrets.ssh-laptop-github = {
              file = ./ssh-laptop-github.age;
              mode = "0400";
            };

            # Restore each decrypted secret into its real, usable location -
            # but each restore is skip-if-exists: a captain's already-live
            # real key on an existing machine must never be overwritten by
            # this decrypted backup. This only matters for a genuinely fresh
            # host that has none yet.
            home.activation.restoreLaptopSshKeys = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              $DRY_RUN_CMD mkdir -p -m 700 "${config.home.homeDirectory}/.ssh"
              if [ ! -e "${config.home.homeDirectory}/.ssh/id_ed25519" ]; then
                $DRY_RUN_CMD install -m 600 "${config.age.secrets.ssh-laptop-key.path}" "${config.home.homeDirectory}/.ssh/id_ed25519"
              fi
              if [ ! -e "${config.home.homeDirectory}/.ssh/id_github_pv" ]; then
                $DRY_RUN_CMD install -m 600 "${config.age.secrets.ssh-laptop-github.path}" "${config.home.homeDirectory}/.ssh/id_github_pv"
              fi
            '';

            home.activation.restoreLaptopGpgKeys = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              PATH="${pkgs.gnupg}/bin:$PATH"
              if ! gpg --list-secret-keys 1926726E2449CF81 >/dev/null 2>&1; then
                $DRY_RUN_CMD gpg --batch --import "${config.age.secrets.gpg-laptop-key.path}"
              fi
              if ! gpg --list-secret-keys 505AFBD78E48B270 >/dev/null 2>&1; then
                $DRY_RUN_CMD gpg --batch --import "${config.age.secrets.gpg-laptop-aws-tokyo.path}"
              fi
            '';
          })
        ];
      };

      # Arch server host - same standalone home-manager shape as the laptop
      # (Arch isn't NixOS, so no NixOS module system to hang home-manager off
      # of), but only imports the portable nix/modules/dev bucket: a server
      # has no display, so none of the laptop's desktop/GUI modules apply.
      homeConfigurations.server = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        extraSpecialArgs = { inherit fisher dotfilesEnv; };
        modules = [ ./hosts/server/home.nix ] ++ agenixHomeModules ++ [
          # Server-only: the captain's real GPG key backup, already encrypted.
          # Previously restored to a side path (~/.agenix-verify/...) so the
          # captain could inspect and verify it before trusting the pipeline -
          # see the migration report SS10.2 "Agenix-specific rollback". That
          # verification is done (fingerprints matched on the live host), so
          # this now uses agenix's plain default runtime location
          # ($XDG_RUNTIME_DIR/agenix/<name>, tmpfs) instead of a custom path.
          # Deliberately not in agenixHomeModules above: laptop must never
          # receive this.
          ({ config, ... }: {
            age.secrets.gpg-server-key = {
              file = ./gpg-server-key.age;
              mode = "0400";
            };
            # Same pattern as gpg-server-key above: the captain's real SSH
            # private key. Verification (diff against the live ~/.ssh key)
            # is done, so this also uses agenix's plain default runtime
            # location rather than the old ~/.agenix-verify/ side path.
            age.secrets.ssh-server-key = {
              file = ./ssh-server-key.age;
              mode = "0400";
            };
          })
        ];
      };

      # The `hermes` system user on the joy host (alps), running the joy
      # hermes-agent stack rootless under podman from joy-stack's own files.
      # This profile holds the direct install that will replace it. This is a SECOND, independent home-manager configuration on
      # that machine - standalone home-manager activates per-user, and the
      # units must land in /home/hermes/.config/, which yeti's
      # homeConfigurations.server can't reach. Deliberately carries none of
      # the shared dev modules and no agenix wiring: it leaves hermes' existing
      # hand-managed dotfiles alone.
      # Activated on the live host by the captain, as the hermes user:
      #   nix run home-manager -- switch -b hm-bak --flake ~/.nix-config#hermes
      # No dotfiles-env override is needed here (this config reads nothing
      # from it). -b backs up any plain file the profile would replace in
      # hermes' home; rollback = `home-manager generations` + the previous
      # generation's `activate`.
      homeConfigurations.hermes = home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [ ./hosts/hermes/home.nix ];
      };

      checks.${system} = {
        # Run by `nix flake check`: the direct install must never run a second,
        # unfenced Joy beside the container. Off, login starts nothing; on, it
        # starts the four direct units, and each refuses to start while the
        # container's file exists.
        hermes-one-joy =
          let
            inherit (self.homeConfigurations) hermes;
            direct = hermes.extendModules { modules = [ { hermesAgent.directServices = true; } ]; };
          in
          pkgs.runCommand "hermes-one-joy" { } ''
            shopt -s nullglob
            cd ${hermes.config.home-files}/.config/systemd/user
            wants=$(echo default.target.wants/*)
            if [ -n "$wants" ]; then
              echo "with hermesAgent.directServices off, login starts: $wants" >&2
              exit 1
            fi
            cd ${direct.config.home-files}/.config/systemd/user/default.target.wants
            wants=$(echo *)
            want="hermes-baileys-watch.service hermes-browser-proxy.service hermes-gateway.service hermes-vision-bridge.service"
            if [ "$wants" != "$want" ]; then
              echo "with hermesAgent.directServices on, login starts: $wants" >&2
              exit 1
            fi
            for unit in $want; do
              if ! grep -qxF 'ConditionPathExists=!%h/.config/containers/systemd/hermes.container' "$unit"; then
                echo "$unit starts even while Joy's container file exists" >&2
                exit 1
              fi
            done
            touch $out
          '';

        # Run by `nix flake check`: on the Arch hosts no profile may put a build tool
        # in front of pacman's, whichever package brings it in; the NixOS host has no
        # other copy, so its profile must hold all of them.
        build-tools-owner =
          let
            wsl = self.nixosConfigurations.wsl.config.home-manager.users;
            arch = map (host: self.homeConfigurations.${host}.config.home.path) [ "laptop" "server" ];
            nixos = map (user: user.home.path) (builtins.attrValues wsl);
          in
          pkgs.runCommand "build-tools-owner" { } ''
            for tool in cc gcc c++ g++ cpp ld as ar python python3 cmake ctest; do
              for profile in ${toString arch}; do
                if [ -e "$profile/bin/$tool" ]; then
                  echo "an Arch host's profile puts nix's $tool before pacman's: $(readlink -f "$profile/bin/$tool")" >&2
                  exit 1
                fi
              done
              for profile in ${toString nixos}; do
                if [ ! -e "$profile/bin/$tool" ]; then
                  echo "the NixOS host's profile has no $tool" >&2
                  exit 1
                fi
              done
            done
            touch $out
          '';

        # Run by `nix flake check`: alps no longer carries firstmate or its
        # browser helper, so its profile must hold none of their entries. Its
        # laptop profile keeps them, so that is the one the clone check reads.
        alps-retires-firstmate =
          let
            cfg = self.homeConfigurations.server.config;
            leftover = cfg.home.activation ? firstmateClone
              || cfg.home.sessionVariables ? FM_HOME
              || cfg.home.sessionVariables ? FM_BACKEND
              || cfg.xdg.configFile ? "containers/systemd/browser-proxy-firstmate.container"
              || cfg.xdg.configFile ? "containers/systemd/browser-proxy-firstmate.py";
          in
          assert !leftover;
          pkgs.runCommand "alps-retires-firstmate" { } "touch $out";

        # Run by `nix flake check`: the laptop profile's firstmateClone step must
        # stay silent on both deliberate ~/firstmate layouts, only warn on any
        # other, and clone the fork when there is no clone. It runs under the
        # shell options home-manager activates with, where one unguarded lookup
        # of a missing remote would abort the whole switch.
        firstmate-clone-layouts =
          let
            inherit (self.homeConfigurations.laptop.config) home;
            step = pkgs.writeText "firstmate-clone-step" (builtins.replaceStrings
              [ home.homeDirectory ] [ "$HOME" ] home.activation.firstmateClone.data);
          in
          pkgs.runCommand "firstmate-clone-layouts" { nativeBuildInputs = [ pkgs.git ]; } ''
            fork=https://github.com/babbarc/firstmate
            upstream=https://github.com/kunchenguid/firstmate
            expect() { # <output pattern> <origin> <fork>, an empty URL: no such remote
              export HOME=$(mktemp -d)
              git init -q "$HOME/firstmate"
              [ -z "$2" ] || git -C "$HOME/firstmate" remote add origin "$2"
              [ -z "$3" ] || git -C "$HOME/firstmate" remote add fork "$3"
              check "$1" "origin '$2', fork '$3'"
            }
            warns() { # <origin> <fork>: the warning names both, and both accepted layouts
              expect "warning: *origin '$1' and fork '$2' - leaving it untouched (expected origin $fork, or origin $upstream with $fork as the remote 'fork')" "$1" "$2"
            }
            check() { # <output pattern> <layout>
              if ! said=$(DRY_RUN_CMD=echo bash -eu -o pipefail ${step} 2>&1); then
                echo "firstmateClone fails the switch with $2: $said" >&2
                exit 1
              fi
              if [[ "$said" != $1 ]]; then
                echo "firstmateClone with $2 printed: $said" >&2
                exit 1
              fi
            }
            expect "" "$fork.git" ""
            expect "" "$fork/" ""
            expect "" "$upstream.git" "$fork.git"
            warns "$upstream" ""
            warns "$upstream" https://github.com/someone/else
            warns https://github.com/someone/else ""
            warns https://github.com/someone/else "$fork"
            warns "" "$fork"
            warns "" ""
            export HOME=$(mktemp -d)
            check "*git clone $fork.git $HOME/firstmate" "no ~/firstmate"
            touch $out
          '';
      };

      # NixOS-WSL host on the Windows machine. home-manager is wired in as a
      # NixOS module (rather than standalone, as the Arch host above uses)
      # because this output is itself a NixOS system - see hosts/wsl/configuration.nix's
      # header comment for why that's the natural fit here, not a style pick made
      # in a vacuum.
      nixosConfigurations.wsl = nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit fisher dotfilesEnv; };
        modules = [
          nixos-wsl.nixosModules.default
          home-manager.nixosModules.home-manager
          # NixOS's own default (age.identityPaths defaults to
          # config.services.openssh.hostKeys) is exactly the machine's own SSH
          # host key already generated at first boot - don't override it.
          agenix.nixosModules.default
          ./hosts/wsl/configuration.nix
        ];
      };
    };
}
