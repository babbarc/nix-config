# NixOS-WSL host for the Windows machine's WSL2 distro. Unlike the Arch host
# (nix/home.nix), which runs home-manager standalone because Arch isn't NixOS
# and has nothing for a home-manager NixOS module to attach to, this host IS a
# NixOS system - so home-manager is wired in here as a NixOS module
# (home-manager.nixosModules.home-manager, imported in flake.nix) instead.
# That gives one `nixos-rebuild switch` for both system and home, which is the
# standard pattern for a single-user NixOS-WSL machine and avoids running two
# separate switch commands for one host.
#
# Only the shared nix/modules/dev - portable dev tooling with no display
# server or Arch-specific assumptions - is imported here. Secrets and machine
# identity (SSH/GPG keys) are not managed by this repo on any host; set those
# up on the WSL machine itself, same as the Arch host.
{ config, lib, pkgs, fisher, dotfilesEnv, ... }:
let
  # Per-machine username from ~/.config/dotfiles/env (see env.example); the
  # committed example/placeholder keeps eval working on a fresh clone.
  username = dotfilesEnv.DOTFILES_USERNAME or "user";
  # Optional directory of corporate root CAs to trust (see env.example):
  # every regular cert file (.pem/.crt/.cer/.cert) found directly inside it
  # is fed to security.pki.certificateFiles - however many are dropped in,
  # no fixed count or filename expected. Empty/unset on machines with no
  # TLS-intercepting proxy, and a missing or empty directory degrades to no
  # certs rather than a hard eval error (a captain typo'ing the path
  # shouldn't break the whole build). Each file path is converted from a
  # bare string to a real Nix path value via `/. + path` (not left as a bare
  # string): security.pki.certificateFiles feeds cacert's build, which runs
  # sandboxed with no access to arbitrary host paths, so each file must be
  # imported into the Nix store at eval time (a bare string builds the CA
  # bundle from that literal path at build time and fails with "No such file
  # or directory" inside the sandbox - confirmed by hand). Importing an
  # out-of-flake path also needs `nix build --impure` (flakes evaluate pure
  # by default, which otherwise refuses the path outright) - nix/setup.sh
  # adds that flag automatically, only when this key is set. This is only
  # the DECLARATIVE side, trusted by the activated system going forward
  # (e.g. lazy.nvim's later clone) - it cannot help nix/setup.sh's OWN
  # fetches of this flake's inputs, since those happen before this system
  # generation exists; setup.sh handles that earlier moment separately with
  # an ephemeral NIX_SSL_CERT_FILE/SSL_CERT_FILE export (see its comments).
  certDirStr = dotfilesEnv.DOTFILES_CORPORATE_CA_DIR or "";
  certExtensions = [ ".pem" ".crt" ".cer" ".cert" ];
  certFiles =
    if certDirStr == "" then
      [ ]
    else
      let
        certDirPath = /. + certDirStr;
      in
      if !(builtins.pathExists certDirPath) then
        [ ]
      else
        let
          entries = builtins.readDir certDirPath;
          isCertFile = name: type:
            type == "regular" && lib.any (ext: lib.hasSuffix ext name) certExtensions;
          certNames = builtins.attrNames (lib.filterAttrs isCertFile entries);
        in
        map (name: certDirPath + "/${name}") certNames;
in
{
  imports = [
    # nixos-wsl.nixosModules.default and home-manager.nixosModules.home-manager
    # are imported at the flake level (nix/flake.nix), not here.
  ];

  wsl.enable = true;
  wsl.defaultUser = username;

  # Windows interop for the Hermes Cua desktop driver
  # (modules/dev/hermes-agent.nix, hermesAgent.cuaDriver) and the
  # Windows-Chrome CDP proxy (modules/dev/browser-proxy-windows.nix): both
  # reach the Windows side by spawning powershell.exe, so Windows executables
  # must be runnable and on PATH from WSL.
  # Most of this is NixOS-WSL's own default, but it is pinned explicitly so a
  # fresh WSL build reproduces the working interop, and the binfmt_misc
  # registration (wsl.interop.register) is the opt-in half - without it, any
  # other boot.binfmt.registrations entry on this host would clobber WSL's
  # own WSLInterop handler and break running .exe files (see NixOS-WSL's
  # modules/interop.nix warning).
  wsl.interop.register = true;
  wsl.interop.includePath = true;
  wsl.wslConf.interop = {
    enabled = true;
    appendWindowsPath = true;
  };

  # Keep flakes enabled on the system itself: the flake-built system generates
  # /etc/nix/nix.conf from this config (it is read-only by hand), and without
  # this the installed NixOS-WSL system loses flakes after the bootstrap
  # session's NIX_CONFIG export goes away.
  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # SECURITY-SENSITIVE: grants this login user "trusted" status with the
  # nix-daemon (in addition to nixpkgs' own default of `[ "root" ]`, which
  # this list ADDS to rather than replaces - `nix.settings.trusted-users` is
  # a listOf-typed option, and NixOS's module system concatenates multiple
  # plain-priority definitions of a list option instead of the last one
  # winning, confirmed by reading nixpkgs' nixos/modules/config/nix.nix,
  # which sets its `[ "root" ]` default the same way, not via mkDefault).
  # A trusted user can pass arbitrary extra nix.conf settings to the daemon
  # (e.g. --option substituters/ssl-cert-file) AND submit pre-built,
  # unsandboxed store paths the daemon will accept without rebuilding them -
  # i.e. this is effectively root-equivalent access to the nix store, a
  # standard and well-known nix privilege grant, not a cosmetic setting.
  # This is deliberate here: it is what lets nix/setup.sh's
  # `--option ssl-cert-file <path>` (see the DOTFILES_CORPORATE_CA_DIR
  # comment above) actually take effect on a corporate network, since the
  # daemon otherwise silently ignores a client-specified option from an
  # untrusted user (confirmed by hand against nix 2.35.2).
  #
  # Deliberately the named user, not `@wheel`: nixos-wsl's own
  # `wsl.defaultUser` module (nixos-wsl's modules/wsl-distro.nix) already
  # puts this user in `wheel` unconditionally, for sudo, not as a
  # nix-trust decision - piggybacking on that would trust anyone else later
  # added to wheel for sudo-only reasons. On this single-user personal
  # machine, naming the user directly keeps the grant scoped to an explicit
  # decision instead of an incidental group membership.
  #
  # Bootstrap sequencing: this is a DECLARATIVE setting, so - like
  # security.pki.certificateFiles above - it only takes effect after a
  # successful activation. It does nothing for the very first bootstrap on
  # a fresh corporate-network machine (nix/setup.sh's own process, run as
  # the login user, is not yet trusted at that point). The captain's
  # workaround for that one-time first run is `sudo nix/setup.sh`, since
  # root is trusted by default; this setting is what makes every
  # subsequent run (updates, re-provisioning) work without sudo once the
  # first activation has succeeded.
  nix.settings.trusted-users = [ username ];

  # nixos-wsl's defaultUser account creation (isNormalUser/uid/extraGroups)
  # does not set a shell, so this is the only place the login shell is
  # decided - without it, opening a WSL2 terminal lands in bash even though
  # modules/dev/fish.nix's `programs.fish.enable` is home-manager's own
  # option, scoped to PATH/config, not the system login shell.
  # `programs.fish.enable` here is the NixOS-level option (registers fish in
  # /etc/shells, gives it the nix directories in PATH) - NixOS asserts it's
  # on whenever a user's shell is set to fish, so both lines are required.
  programs.fish.enable = true;
  users.users.${username}.shell = pkgs.fish;

  # curl-installed generic Linux binaries (treehouse - see
  # nix/modules/dev/firstmate.nix; no-mistakes - see
  # nix/modules/dev/agent-cli-tools.nix; herdr - see nix/modules/dev/herdr.nix;
  # none built through Nix) fail to run on NixOS: there is no
  # /lib64/ld-linux-x86-64.so.2 at the path a normal Linux binary expects,
  # since NixOS is not an FHS distro. The Arch laptop host never hits this
  # (Arch is a normal FHS distro); nix-ld provides that dynamic-linker shim
  # so these binaries execute unmodified.
  programs.nix-ld.enable = true;

  # Matches nix/flake.nix's allowUnfreePredicate for the Arch host's own pkgs
  # instance (unrar, pulled in by modules/dev/cli-tools.nix) - this host has
  # no custom `pkgs` passed to nixosSystem, so the same exception has to be
  # set here instead, via the module system.
  nixpkgs.config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [ "unrar" ];

  security.pki.certificateFiles = certFiles;

  # WSL is built fresh from scratch, so pin both stateVersions to the current
  # release (26.11) - the laptop/server hosts keep their first-install 24.11.
  system.stateVersion = "26.11";

  home-manager.useGlobalPkgs = true;
  home-manager.useUserPackages = true;
  home-manager.extraSpecialArgs = { inherit fisher dotfilesEnv; };
  home-manager.users.${username} = {
    home.username = username;
    home.homeDirectory = "/home/${username}";
    home.stateVersion = "26.11";
    programs.home-manager.enable = true;

    # On a fresh NixOS-WSL boot the home-manager activation runs via the
    # boot-time systemd service, which only spawns the user systemd manager
    # mid-activation ("Starting user manager for ..."). sd-switch then races
    # that just-started manager and fails to start units it cannot find yet
    # (upstream home-manager#6191, e.g. NoSuchUnit for gpg-agent-ssh.socket
    # with services.gpg-agent.enableSshSupport). Skip the hot-start during
    # activation: sockets/services are WantedBy sockets.target/default.target
    # and start normally at the next login. Works on both the pinned and the
    # newer home-manager ("suggest" is accepted by both).
    systemd.user.startServices = "suggest";

    services.gpg-agent.pinentry.package = pkgs.pinentry-curses;

    # Hermes desktop control: register cua-driver (installed on Windows by
    # cua-driver-bootstrap.ps1) as a Hermes MCP server at activation, so the
    # Hermes agent here can operate the Windows desktop over powershell.exe
    # interop. See modules/dev/hermes-agent.nix and README "Hermes desktop
    # control (Cua driver)".
    hermesAgent.cuaDriver = true;

    imports = [
      ../../modules/dev
      ../../modules/dev/firstmate.nix
      ../../modules/dev/browser-proxy-firstmate.nix
      # Windows-Chrome CDP proxy (WSL-only): a plain systemd --user service
      # that runs containers/systemd/browser-proxy-windows.py directly and
      # exposes localhost:3333 for a Hermes agent. See
      # modules/dev/browser-proxy-windows.nix.
      ../../modules/dev/browser-proxy-windows.nix
      # Hermes agent (wsl-only): the pinned uv-installed engine plus the
      # curated, self-contained Hermes home. Both need WSL interop / localhost
      # CDP proxy, so they are deliberately NOT in the shared modules/dev list
      # the laptop/server hosts import. See modules/dev/hermes-agent.nix and
      # modules/dev/hermes-home.nix. The alps full brain keeps
      # modules/dev/joy-brain.nix; the wsl path does not import it.
      ../../modules/dev/hermes-agent.nix
      # Fleet guardrails (wsl-only): the single source of truth for the
      # live-app / run-budget / heartbeat / loop-bound tunables, the rendered
      # SOULs + shared skills, the ~/.hermes/guardrails.yaml, and the
      # hermes-guardrails / hermes-desktop-lock CLIs. Imported before
      # hermes-home.nix, which consumes its rendered artifacts. See
      # modules/dev/hermes-guardrails.nix.
      ../../modules/dev/hermes-guardrails.nix
      ../../modules/dev/hermes-home.nix
      # Purpose-built, AXI-shaped Hermes skill set (browse / web-login /
      # pass-access / operate-desktop / recover-blocked-page / delegated-task),
      # vendored in this repo and symlinked into ~/.hermes/skills/. wsl-only.
      # See modules/dev/hermes-skills.nix.
      ../../modules/dev/hermes-skills.nix
      # Repo-vendored native Hermes plugins (wsl-only): the pass-enforcement
      # pre_tool_call hook that structurally blocks `pass show <path>` / bare
      # `pass <path>` in the terminal toolset - defense-in-depth for the
      # pass-access / web-login secret-hygiene design. See
      # modules/dev/hermes-plugins.nix.
      ../../modules/dev/hermes-plugins.nix
      # hermes-expert-new (wsl-only): the deterministic domain-expert profile
      # provisioning helper the orchestrator runs when a task lands in a new
      # domain. See modules/dev/hermes-expert-new.nix.
      ../../modules/dev/hermes-expert-new.nix
      # Hermes gateway (wsl-only): the systemd --user unit that hosts the
      # kanban dispatcher, so a fleet of expert profiles can actually drain
      # the board. See modules/dev/hermes-gateway.nix.
      ../../modules/dev/hermes-gateway.nix
    ];
  };
}
