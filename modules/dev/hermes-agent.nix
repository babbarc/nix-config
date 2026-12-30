{ config, lib, pkgs, dotfilesEnv, ... }:
let
  # Pinned upstream release: tag v1.1.2 (commit d8778557, peeled from the tag).
  # The same base the joy-stack container image builds from (BASE_TAG v1.1.2;
  # see containers/systemd/hermes/hermes.container and modules/hermes-joy-stack.nix),
  # so the direct install and live Joy run one release. The Windows PC's Hermes
  # (the wsl host) reads this pin too, so a bump moves both. Do not bump casually:
  # a newer base needs the same review the joy-stack DEPLOY.md describes before adoption.
  hermesRev = "d8778557d325ba4ad5c7da02ec9717c7e7b72e66";
  hermesRepo = "https://github.com/NousResearch/hermes-agent.git";
  checkout = "${config.home.homeDirectory}/.local/share/hermes-agent";
  venv = "${checkout}/venv";
  hermesHome = "${config.home.homeDirectory}/.hermes";

  # Windows path of the Cua computer-use driver, installed per-user (no admin,
  # autostart off) by cua-driver-bootstrap.ps1 on the Windows host.
  # %LOCALAPPDATA%\Programs\Cua is the fixed install root the cua.ai installer
  # uses; only the `C:\Users\<user>` segment is per-machine, so it comes from
  # DOTFILES_WINDOWS_USER in ~/.config/dotfiles/env (setup.sh detects the
  # Windows username via WSL interop on the wsl role - see env.example). The
  # committed env.example placeholder keeps pure flake evaluation working on a
  # fresh clone; a real host overrides it with its own value.
  windowsUser = dotfilesEnv.DOTFILES_WINDOWS_USER or "your-windows-user";
  cuaDriverExe = ''C:\Users\${windowsUser}\AppData\Local\Programs\Cua\cua-driver\bin\cua-driver.exe'';

  # Declarative `mcp_servers.cua-driver` entry, deep-merged into
  # ~/.hermes/config.yaml at activation by the hermesCuaDriver step below.
  # Declarative is the ONLY non-interactive route: for stdio servers
  # `hermes mcp add` is discovery-first and always ends in an interactive
  # tool-selection prompt (hermes_cli/mcp_config.py in the pinned engine), and
  # on EOF (no TTY) it prints "Cancelled." and returns WITHOUT saving while
  # still exiting 0 - so an activation-time call can neither register from
  # home-manager activation nor surface the failure through `||`. The entry
  # shape (command/args/enabled) is exactly what `hermes mcp add` itself
  # writes, so the engine loads it unchanged. `builtins.toJSON` renders the
  # backslash/single-quote-heavy Windows path as a YAML flow sequence, which
  # avoids hand-escaping it into a YAML scalar (a double-quoted YAML scalar
  # would also mangle `\U` in `\Users`).
  cuaDriverMcpEntry = pkgs.writeText "hermes-cua-driver-mcp.yaml" ''
    mcp_servers:
      cua-driver:
        command: powershell.exe
        args: ${builtins.toJSON [ "-NoProfile" "-Command" "& '${cuaDriverExe}' mcp" ]}
        enabled: true
  '';
in
{
  options.hermesAgent = {
    # The wsl host imports the shared modules/dev list (cli-tools.nix /
    # dev-toolchains.nix), so git/ripgrep/nodejs/python3/etc. are already
    # declared there and must not be repeated. The alps `hermes` host imports
    # NO shared modules (hosts/hermes/home.nix carries only its own modules),
    # so it opts into declaring the full runtime dependency set itself.
    standaloneDeps = lib.mkEnableOption "declare the full Hermes runtime dependency set (for hosts that do not import the shared modules/dev list)";

    # wsl-only: the Hermes agent there operates the Windows desktop through
    # cua-driver (registered as a Hermes MCP server, reached over
    # powershell.exe interop). Off elsewhere - the alps host has no Windows
    # side. See README "Hermes desktop control (Cua driver)".
    cuaDriver = lib.mkEnableOption "register the Cua computer-use driver as a Hermes MCP server (wsl host only)";

    # alps-only: picks which Joy the profile installs, never both. Off: the
    # joy-stack container's quadlets (modules/hermes-joy-stack.nix). On: the
    # hermes-* user units in hermes-alps-services.nix and browser-proxy-linux.nix.
    # An apply starts any unit default.target wants, so units beside the container
    # would run a second Joy with no terminal or browser fence and fight it for
    # port 3333. Turning this on drops the quadlets but does not stop a running
    # container: stop it before that apply.
    directServices = lib.mkEnableOption "run Joy from the direct install's own systemd --user units instead of the joy-stack container (alps hermes host only)";
  };

  config = lib.mkMerge [ {
    # Hermes Agent engine, imported by two hosts:
    #   - wsl (hosts/wsl/configuration.nix, alongside modules/dev/hermes-home.nix)
    #   - alps hermes (hosts/hermes/home.nix, alongside modules/dev/joy-brain.nix)
    # Never the shared modules/dev list, which the laptop/server hosts also
    # import.
    #
    # Install model: a pinned `uv sync` of the upstream repo into a writable
    # checkout at ~/.local/share/hermes-agent, mirroring upstream's own
    # install.sh (clone + `uv sync --extra all --locked`) but with the revision
    # pinned here instead of a floating `curl | bash`. The checkout must be
    # writable: uv's setuptools editable build writes `hermes_agent.egg-info`
    # into the project tree, so a read-only nix-store source fails with
    # "could not create 'hermes_agent.egg-info': Permission denied" (verified).
    #
    # Deliberately NOT upstream's flake packages.default/homeManagerModules
    # (nix/*.nix): that builds the sealed venv through uv2nix plus the npm-built
    # TUI/web frontends, dragging in flake-parts/pyproject-nix/uv2nix/
    # pyproject-build-systems/npm-lockfile-fix and, with no public binary cache,
    # multi-hour from-source builds on a fresh host. This repo's standing
    # convention is install-at-activation with a pinned revision
    # (firstmate.nix, herdr.nix, agent-cli-tools.nix), so a pinned uv sync is
    # the consistent, simpler choice here.
    #
    # HERMES_HOME is ~/.hermes: on wsl the curated, self-contained home
    # materialized by modules/dev/hermes-home.nix; on alps the full joy-brain
    # materialized by modules/dev/joy-brain.nix - keep those in sync.
    home.packages = with pkgs; [
      uv      # drives the pinned install below (and later `hermes update`)
      ffmpeg  # runtime dep of several hermes tools/skills
    ] ++ lib.optionals config.hermesAgent.standaloneDeps [
      # Runtime deps the shared modules/dev list normally supplies
      # (cli-tools.nix / dev-toolchains.nix), plus the full brain's script
      # needs - the direct-install mirror of the joy-stack Containerfile.hermes
      # apt extras (git-lfs, sqlite3, netcat, pass+otp, poppler-utils,
      # python3-pil/imagemagick, Node LTS).
      #
      # nodejs_26 (the repo's usual line, matching the Node the joy-stack image
      # bundles) is the one Node line the direct
      # install uses: hermes-alps-services.nix runs baileys-watch on it and
      # hermes-browser-tools.nix installs with its npm, so npm packages run under
      # the node that installed them. Move all three together.
      git
      ripgrep
      nodejs_26
      python3
      poppler-utils
      imagemagick
      sqlite
      netcat-gnu
      (pass.withExtensions (exts: [ exts.pass-otp ]))
      git-lfs
    ];

    home.sessionVariables = {
      HERMES_HOME = hermesHome;
    };

    home.activation.hermesAgentInstall = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      _git=${pkgs.git}/bin/git
      _uv=${pkgs.uv}/bin/uv

      # 1. Materialize the pinned checkout (clone once, then enforce the pin on
      # every activation - a re-pin is a one-line edit to `hermesRev` above).
      if [ ! -d "${checkout}/.git" ]; then
        $DRY_RUN_CMD mkdir -p "$(dirname "${checkout}")"
        $DRY_RUN_CMD "$_git" clone --depth 1 ${lib.escapeShellArg hermesRepo} "${checkout}" \
          || echo "warning: could not clone hermes-agent into ${checkout} (offline?) - retry later: git clone ${hermesRepo} ${checkout}" >&2
      fi
      if [ -d "${checkout}/.git" ]; then
        $DRY_RUN_CMD "$_git" -C "${checkout}" fetch --depth 1 origin ${lib.escapeShellArg hermesRev} 2>/dev/null || true
        $DRY_RUN_CMD "$_git" -C "${checkout}" checkout --detach ${lib.escapeShellArg hermesRev} 2>/dev/null \
          || echo "warning: could not pin hermes-agent to ${hermesRev}" >&2
      fi

      # 2. uv sync the locked environment (idempotent; near-instant once the uv
      # cache is warm). Isolate ambient uv config the way upstream's install.sh
      # does, so a stray uv.toml cannot redirect the index or break --locked.
      if [ -f "${checkout}/pyproject.toml" ]; then
        _uv_conf="$(mktemp -d)" || _uv_conf=""
        (
          [ -n "$_uv_conf" ] && export XDG_CONFIG_HOME="$_uv_conf" XDG_CONFIG_DIRS="$_uv_conf"
          cd "${checkout}"
          UV_PROJECT_ENVIRONMENT="${venv}" "$_uv" sync --extra all --locked --python 3.14
        ) || echo "warning: hermes-agent uv sync failed (offline?) - retry later with: cd ${checkout} && uv sync --extra all --locked --python 3.14" >&2
        [ -n "$_uv_conf" ] && rmdir "$_uv_conf" 2>/dev/null || true
      fi

      # 3. Expose the CLI on PATH (~/.local/bin is prepended by
      # modules/dev/fish.nix on the wsl host; on the alps hermes host the
      # systemd --user units prepend it via their own Environment=PATH=).
      if [ -x "${venv}/bin/hermes" ]; then
        $DRY_RUN_CMD mkdir -p "${config.home.homeDirectory}/.local/bin"
        $DRY_RUN_CMD ln -sfn "${venv}/bin/hermes" "${config.home.homeDirectory}/.local/bin/hermes"
      fi
    '';

    # Native keyless web search for the Hermes agent. The `web` toolset is
    # enabled but ships no backend, so `web_search` returns nothing until one
    # is wired. `web-brave-free` is bundled but NOT keyless (it needs
    # BRAVE_SEARCH_API_KEY, unset here - its is_available() is False); `web-ddgs`
    # is the only bundled keyless backend, and all it needs is the `ddgs` Python
    # package importable in the Hermes venv - exactly what `hermes tools`
    # installs through its own post-setup hook (`uv pip install -U ddgs`). We do
    # the same, declaratively:
    #
    #   1. install `ddgs` into the venv - plain install, no `-U`, so it does not
    #      drift the uv.lock-pinned deps (ddgs only needs click>=8.1.8, which
    #      the lock already satisfies). This runs after hermesAgentInstall, so
    #      the `uv sync --locked` there - which prunes anything outside the lock,
    #      ddgs included - has already run; this step re-adds it every rebuild.
    #   2. enable the web-ddgs plugin (idempotent) so it shows in
    #      `hermes plugins list`.
    #   3. pin `web.search_backend: ddgs` so `web_search` selects it directly
    #      instead of laddering toward a managed/paid backend.
    #
    # Runs after hermesHomeInstantiate (wsl) / joyBrainInstantiate (alps) so the
    # seeded ~/.hermes/config.yaml is the file that gets the plugin + backend
    # entries. Warn-not-die, guarded on the hermes CLI and the venv being
    # present - same posture as hermesCuaDriver.
    home.activation.hermesWebSearch =
      lib.hm.dag.entryAfter [ "hermesHomeInstantiate" "joyBrainInstantiate" "hermesAgentInstall" ] ''
        PATH="$HOME/.local/bin:$PATH"
        export HERMES_HOME=${lib.escapeShellArg hermesHome}
        _uv=${pkgs.uv}/bin/uv
        _py=${lib.escapeShellArg "${venv}/bin/python"}
        if [ ! -x "$_py" ]; then
          echo "warning: hermes venv not built yet - web-ddgs setup skipped (rerun activation once hermes has installed)" >&2
        elif ! command -v hermes >/dev/null 2>&1; then
          echo "warning: hermes CLI not on PATH yet - web-ddgs setup skipped (rerun activation once hermes has installed)" >&2
        else
          $DRY_RUN_CMD "$_uv" pip install --python "$_py" ddgs \
            || echo "warning: could not install ddgs into the hermes venv (offline?) - retry later with: $_uv pip install --python $_py ddgs" >&2
          $DRY_RUN_CMD hermes plugins enable web-ddgs \
            || echo "warning: could not enable the web-ddgs plugin - retry later with: hermes plugins enable web-ddgs" >&2
          if [ "$(hermes config get web.search_backend 2>/dev/null || true)" != "ddgs" ]; then
            $DRY_RUN_CMD hermes config set web.search_backend ddgs \
              || echo "warning: could not set web.search_backend=ddgs - retry later with: hermes config set web.search_backend ddgs" >&2
          fi
        fi
      '';
  }

  (lib.mkIf config.hermesAgent.cuaDriver {
    # Register the Cua computer-use driver as a Hermes MCP server so the Hermes
    # agent on this host can operate the Windows desktop (screenshot,
    # mouse/keyboard, window control - e.g. Lightroom). cua-driver.exe is
    # installed on the Windows side by cua-driver-bootstrap.ps1 (per-user, no
    # admin); Hermes reaches it over WSL interop by spawning powershell.exe.
    # GUI/desktop only - no shell/filesystem/registry (reachable directly from
    # WSL when needed). Runs after hermesHomeInstantiate so the seeded
    # ~/.hermes/config.yaml is the file that gets the new mcp_servers entry.
    #
    # Registration is a yq deep-merge of cuaDriverMcpEntry, NOT a call to
    # `hermes mcp add` (see that binding's comment for why the CLI cannot work
    # from activation). It is idempotent AND self-healing: when the on-disk
    # entry already equals the declared one the merge is skipped entirely (the
    # old `grep -q cua-driver` skip, made content-aware), and a missing or
    # stale entry - e.g. after DOTFILES_WINDOWS_USER changes - is repaired on
    # the next activation. Every failure mode warns loudly and actionably
    # rather than exiting 0 silently.
    home.activation.hermesCuaDriver = lib.hm.dag.entryAfter [ "hermesHomeInstantiate" ] ''
      _cfg=${lib.escapeShellArg "${hermesHome}/config.yaml"}
      _merged="$_cfg.cua-driver.tmp"
      _yq=${pkgs.yq-go}/bin/yq
      if [ ${lib.escapeShellArg windowsUser} = "your-windows-user" ]; then
        echo "warning: DOTFILES_WINDOWS_USER is not set in ~/.config/dotfiles/env (still the env.example placeholder), so the Cua desktop-driver path cannot be built - cua-driver MCP registration skipped and the Windows desktop tools stay unavailable; set the real Windows account name (setup.sh --role wsl detects it) and re-run activation" >&2
      elif [ ! -f "$_cfg" ]; then
        echo "warning: $_cfg does not exist yet - cua-driver MCP registration skipped; hermesHomeInstantiate seeds that file, so re-run activation once it succeeds" >&2
      elif [ "$($_yq eval -o=json '.mcp_servers."cua-driver"' "$_cfg" 2>/dev/null)" \
             = "$($_yq eval -o=json '.mcp_servers."cua-driver"' ${cuaDriverMcpEntry})" ]; then
        : # already registered exactly - nothing to do
      else
        # Upsert just this entry (yq `*` merges maps recursively and takes the
        # right-hand side on conflict), leaving every other mcp_servers key and
        # every runtime-written config key untouched. `cmp` avoids rewriting
        # the file when the merge happens to change nothing.
        if ! $_yq eval-all 'select(fileIndex == 0) * select(fileIndex == 1)' \
               "$_cfg" ${cuaDriverMcpEntry} > "$_merged"; then
          echo "warning: could not write the merged cua-driver MCP entry into $_cfg (the yq merge or the temp-file write failed; see the error above) - the Windows desktop tools are NOT registered; fix the config and re-run activation" >&2
          $DRY_RUN_CMD rm -f "$_merged"
        elif cmp -s "$_cfg" "$_merged"; then
          $DRY_RUN_CMD rm -f "$_merged"
        elif $DRY_RUN_CMD mv "$_merged" "$_cfg"; then
          :
        else
          echo "warning: could not write the merged cua-driver MCP entry to $_cfg - the Windows desktop tools are NOT registered; check permissions and re-run activation" >&2
          $DRY_RUN_CMD rm -f "$_merged"
        fi
      fi
    '';
  })
  ];
}
