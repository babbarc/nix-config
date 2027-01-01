{ config, pkgs, dotfilesEnv, ... }:
let
  # Per-machine username from ~/.config/dotfiles/env (see env.example); the
  # committed example/placeholder keeps eval working on a fresh clone.
  username = dotfilesEnv.DOTFILES_USERNAME or "user";
in
{
  home.username = username;
  home.homeDirectory = "/home/${username}";

  # Pin to the home-manager release this config was first created against.
  # Do not bump this when nixpkgs/home-manager update later — see home-manager's
  # documentation on stateVersion for why.
  home.stateVersion = "24.11";

  programs.home-manager.enable = true;

  # Hybrid host, same split as hosts/server/home.nix: pacman owns the C
  # compiler, python3 and cmake. modules/session-path.nix puts the nix profile
  # first in PATH for the whole session here, so nix's copies would shadow
  # /usr/bin everywhere, not only in shells. Needs pacman's base-devel, python
  # and cmake installed.
  devToolchains.owner = "system";

  imports = [
    ../../modules/dev
    # Firstmate and its browser helper stay on the laptop; alps retired them.
    ../../modules/dev/firstmate.nix
    ../../modules/dev/browser-proxy-firstmate.nix
    ../../modules/session-path.nix
    ../../modules/wezterm.nix
    ../../modules/sway.nix
    ../../modules/waybar.nix
    ../../modules/gpg-agent-laptop.nix
    ../../modules/voice-dictation.nix
    ../../modules/fonts.nix
    ../../modules/podman.nix
  ];
}
