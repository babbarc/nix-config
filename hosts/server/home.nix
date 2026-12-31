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

  services.gpg-agent.pinentry.package = pkgs.pinentry-curses;

  # Hybrid host: pacman owns the C compiler, python3 and cmake, so default-PATH
  # makepkg builds use the system's own; modules/dev/dev-toolchains.nix says
  # what breaks otherwise. Needs pacman's base-devel, python and cmake
  # installed.
  devToolchains.owner = "system";

  imports = [
    ../../modules/dev
  ];
}
