{ config, lib, pkgs, ... }:
let
  fromNix = lib.optional (config.devToolchains.owner == "nix");
in
{
  options.devToolchains.owner = lib.mkOption {
    type = lib.types.enum [ "nix" "system" ];
    default = "nix";
    example = "system";
    description = ''
      Who owns the build tools on this host: the C compiler (with the binutils
      its wrapper brings), python3 and cmake. One setting for all three, because
      a package build mixes them.

      "nix" (default): all three are in home.packages. Right for a NixOS host,
      where nix owns the whole system.

      "system": none of them is in the home profile; the distro's own in
      /usr/bin serve instead and must be installed there. Right for a hybrid
      host where pacman owns the system libraries. Nix's copies first in PATH
      break a default-PATH makepkg: cc links nix glibc, so the binary cannot
      load system libraries (a rebuilt yay could not dlopen libalpm.so);
      python3 installs under a /nix/store prefix and builds extensions against
      nix libpython; cmake does not search /usr by default, so it misses system
      libraries such as zlib.
    '';
  };

  # List order reaches the profile's derivation: moving an entry rebuilds every
  # host that has it.
  config.home.packages = with pkgs; [
    nodejs_26
  ]
  ++ fromNix python3
  ++ [
    # jdk resolves to OpenJDK 21 (nixpkgs' current default) rather than the
    # newer major pacman has (jdk-openjdk 26) — no matching nixpkgs build
    # exists yet; not a mistake, see migration design doc.
    jdk
    maven
  ]
  ++ fromNix cmake
  ++ [
    rust-analyzer
    luarocks
    # awscli is AWS CLI v1, deliberately — pacman's installed aws-cli on this
    # machine is also v1 (1.44.x). Do not "fix" this to awscli2 (v2) without
    # checking pacman's version first.
    awscli
    influxdb2-cli
    neovim
  ]
  # nvim-treesitter compiles parser C sources at runtime (`tree-sitter build`
  # runs `cc`; LazyVim's health check looks for `cc` or $CC), so every host
  # needs a C compiler on PATH, from here or from the system.
  ++ fromNix gcc;
}
