{ config, lib, pkgs, ... }:
{
  # ~/firstmate is a plain git clone (of github:babbarc/firstmate on a fresh
  # host), not nix-tracked — same posture as ~/.dotfiles itself and wezterm's
  # upstream config clone (see wezterm.nix). Update it via firstmate's own
  # /updatefirstmate skill or `git pull`, not via this module.
  #
  # Pi's firstmate-supervision watcher extension lives inside that clone
  # (~/firstmate/.pi/extensions/*.ts) and auto-loads once `pi` is launched
  # from ~/firstmate and the project trust prompt is approved once — no nix
  # wiring needed for it.
  # gh and jq are not declared here: cli-tools.nix installs them on every host,
  # so they stay on alps when this module is not imported there.

  # home.sessionVariables only reaches interactive shells (via
  # hm-session-vars) — same gap nix/modules/session-path.nix documents for
  # PATH: systemd --user never sources that file, so anything launched
  # outside a shell wouldn't see these. Not an issue today since firstmate
  # and herdr are both terminal-launched here, not GUI-launched. If that ever
  # changes (a .desktop entry, a systemd unit), FM_HOME/FM_BACKEND would need
  # their own environment.d fix the way session-path.nix does for PATH.
  home.sessionVariables = {
    FM_HOME = "${config.home.homeDirectory}/firstmate";
    # Pins the runtime backend declaratively instead of relying on
    # HERDR_ENV auto-detection, per firstmate's backend precedence
    # (docs/configuration.md: --backend flag > FM_BACKEND > config/backend
    # file > auto-detect > default tmux).
    FM_BACKEND = "herdr";
  };

  # One-time bootstrap: clone firstmate on a fresh machine. Never touch an
  # existing clone - it holds the captain's own in-progress work, not
  # something this module should ever overwrite, stash, or update.
  #
  # The guard is the clone itself (a `.git` dir), not just the directory: a
  # partial clone or a same-named non-git directory is repaired by cloning,
  # where an `-d` guard would leave it broken forever.
  #
  # An existing clone may have either deliberate layout: origin on the babbarc
  # fork (what this step clones), or origin on upstream with that fork as the
  # remote `fork`. setup.sh's verify phase accepts the same two - keep them in
  # lockstep. Any other layout is only *reported* and left alone - this module
  # never rewrites a remote, and only the canonical https URLs count (an
  # equivalent ssh-form remote therefore warns rather than being silently
  # accepted).
  # `||`-guarded so a failed clone (no network) only warns on stderr instead
  # of failing the whole `home-manager switch`; see agent-cli-tools.nix for
  # the same posture applied to the shared CLI tools in agent-cli-tools.nix.
  home.activation.firstmateClone = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    firstmate_dir="${config.home.homeDirectory}/firstmate"
    firstmate_url="https://github.com/babbarc/firstmate.git"
    firstmate_expected="https://github.com/babbarc/firstmate"
    firstmate_upstream="https://github.com/kunchenguid/firstmate"
    # Repo identity, not spelling: a trailing slash or ".git" is not a
    # different repo. `|| true` because home-manager activates with errexit and
    # pipefail, where a remote that does not exist would abort the switch.
    firstmate_remote_url() {
      { ${pkgs.git}/bin/git -C "$firstmate_dir" config --get "remote.$1.url" 2>/dev/null || true; } \
        | ${pkgs.gnused}/bin/sed -e 's#/*$##' -e 's#\.git$##'
    }
    if [ ! -d "$firstmate_dir/.git" ]; then
      $DRY_RUN_CMD ${pkgs.git}/bin/git clone "$firstmate_url" "$firstmate_dir" \
        || echo "warning: could not clone firstmate into $firstmate_dir (offline?) - retry later with: git clone $firstmate_url $firstmate_dir" >&2
    else
      firstmate_origin="$(firstmate_remote_url origin)"
      firstmate_fork="$(firstmate_remote_url fork)"
      if [ "$firstmate_origin" != "$firstmate_expected" ] \
        && [ "$firstmate_origin $firstmate_fork" != "$firstmate_upstream $firstmate_expected" ]; then
        echo "warning: $firstmate_dir has origin '$firstmate_origin' and fork '$firstmate_fork' - leaving it untouched (expected origin $firstmate_expected, or origin $firstmate_upstream with $firstmate_expected as the remote 'fork')" >&2
      fi
    fi
  '';

  # The tools only firstmate uses: treehouse (its worktrees) and the npm batch
  # below. Kept out of the shared agent-cli-tools.nix so alps, which retires
  # firstmate, no longer installs them; the laptop and wsl hosts keep them.
  home.activation.treehouseInstall = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    # treehouse/install.sh needs curl and tar by bare name in the stripped
    # activation PATH (grep/sed/tr/uname are already pinned); ~/.local/bin
    # first so an already-installed treehouse is seen by the guard.
    PATH="$HOME/.local/bin:${pkgs.curl}/bin:${pkgs.gnutar}/bin:${pkgs.gzip}/bin:$PATH"
    if ! command -v treehouse >/dev/null 2>&1; then
      if [ -n "$DRY_RUN_CMD" ]; then
        echo "$DRY_RUN_CMD would install treehouse via: curl -fsSL https://kunchenguid.github.io/treehouse/install.sh | sh"
      else
        ${pkgs.curl}/bin/curl -fsSL https://kunchenguid.github.io/treehouse/install.sh | PATH="${pkgs.curl}/bin:${pkgs.gnutar}/bin:${pkgs.gzip}/bin:$PATH" sh \
          || echo "warning: treehouse install failed (offline?) - retry later with: curl -fsSL https://kunchenguid.github.io/treehouse/install.sh | sh" >&2
      fi
    fi
  '';

  home.activation.firstmateToolsInstall = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    # ~/.local/bin first so already-installed tools are seen by the guard; curl's
    # dir so the install can fetch if it needs to. The explicit --prefix keeps
    # this out of the read-only nix store, as agent-cli-tools.nix explains.
    PATH="$HOME/.local/bin:${pkgs.curl}/bin:$PATH"
    fm_tools="lavish-axi tasks-axi quota-axi gnhf"
    missing=0
    for t in $fm_tools; do
      command -v "$t" >/dev/null 2>&1 || missing=1
    done
    if [ "$missing" = 1 ]; then
      $DRY_RUN_CMD ${pkgs.nodejs_26}/bin/npm install --prefix "$HOME/.local" -g $fm_tools \
        || echo "warning: firstmate tools npm install failed (offline?) - retry later with: npm install --prefix \"$HOME/.local\" -g $fm_tools" >&2
    fi
  '';

  # gh auth login is an interactive OAuth device-code flow - it is never
  # scripted here. This only prints a one-line reminder when not yet
  # authenticated; it never blocks or fails the switch either way.
  home.activation.ghAuthReminder = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ${pkgs.gh}/bin/gh auth status >/dev/null 2>&1 \
      || echo "hint: run 'gh auth login' to authenticate the GitHub CLI (firstmate needs it for PR creation)" >&2
  '';
}
