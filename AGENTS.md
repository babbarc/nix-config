# Project agent memory

This file is the project's committed home for project-intrinsic agent knowledge: build, test, release, architecture, and sharp-edge notes that should travel with the code.

## Origin and status

Split fresh (no preserved history) from the `dotfiles` repo's `nix/` directory - see
that repo's migration report at
`dotfiles-nix-chezmoi-agenix-migration-plan/report.md` for full design rationale.
This repo started as Phase 1 of that plan (scaffolding + agenix wiring),
validated by pure Nix evaluation only - see "Validating changes" below for
what an agent session can itself verify. Since then, the `laptop`,
`server`, and `wsl` hosts have all been built and activated end-to-end on
their real hardware and validated there by the captain directly; real
activation is run by hand on the actual machine, not from an agent
session, so it leaves no trace in this repo's git history - don't expect a
commit to corroborate it. For `wsl` this covers repeated `nixos-rebuild
switch` runs on a real NixOS-WSL machine with the Hermes agent, the
Windows-Chrome CDP proxy, the cua-driver desktop path, the vendored skill
set, and the `pass-enforcement` plugin all live and exercised.

## Validating changes

Pure evaluation only - never `home-manager switch` or `nixos-rebuild switch` from an
agent session (that's real system activation, out of scope for automated work here):

```
nix build .#homeConfigurations.laptop.activationPackage --no-link
nix build .#homeConfigurations.server.activationPackage --no-link
nix build .#homeConfigurations.hermes.activationPackage --no-link
nix build .#nixosConfigurations.wsl.config.system.build.toplevel --no-link
nix flake check .
```

`setup.sh` lifecycle changes also have a hermetic end-to-end gate:
`bash tests/setup-shim-test.sh` runs the REAL `install`/`update` flows (not
`--dry-run`) in a throwaway `HOME`/checkout with no-op PATH shims for every
side-effecting command, asserting argv, call order and a byte-identical env
file. A dry-run returns before `build_and_activate` runs, so it cannot catch a
variable only one lifecycle assigns - that class of bug once killed a real
update run. Keep that harness green; its header documents the cases and the
isolation guarantees.

Flakes only see git-tracked files - `git add` (even just `-N` to stage-track a new
file) before any of the above, or evaluation fails with "not tracked by Git" on
anything newly created.

## Install vs update lifecycle

One entry point, two lifecycles: `./setup.sh` is the interactive install, run
once per machine, and `./setup.sh update` is the non-interactive update, run
as often as needed. Both build and activate with the same
`set_role_plan`/`build_and_activate` helpers, so there is no per-host update
path to keep in sync. Install owns everything that must happen exactly once:
the role prompts, writing `~/.config/dotfiles/env` (and its rewrite/drop-keys
semantics), and the pass-store prompt. Update never prompts and never writes
the env file (it refuses when the file is missing - that means install never
ran). It pulls the checkout with `git pull --ff-only` (`nix flake update`
only with `--bump`), builds/activates with the identical command, re-applies
chezmoi with the identical `init --apply --force --no-tty --purge`
invocation, then refreshes the self-updating runtimes (pi, hermes, herdr, npm
axi suite, firstmate via `fm-update.sh`) unless `--skip-runtime`, and finishes
with the readiness report.

Guard rule for future modules: a bootstrap step is either install-time-only or
absence-guarded in activation, and it never re-runs on a plain switch. That is
what keeps `update` safe to repeat - the pi, firstmate, herdr and hermes
installs are guarded activations, so a switch on a provisioned host stays a
local no-op, and re-running an installer is not how drift gets fixed (the
verify phase reports it instead). `--role hermes` is the fourth target: a
standalone `nix run home-manager -- switch -b hm-bak --flake
<checkout>#hermes` with no env file, no chezmoi and no runtime refresh,
because that profile must not touch the hermes user's hand-managed dotfiles.
That profile fixes `home.username`/`home.homeDirectory` to the `hermes`
account, so setup.sh refuses the role as any other user and operates only on
that user's own checkout: `sudo -iu hermes --
/home/hermes/.nix-config/setup.sh update --role hermes`.

The verify phase is shared and report-only (PASS/FAIL/SKIP, never fails the
run); it is the thing that surfaces a stale checkout, a nix-store `pi`, or a
missing per-role env key instead of leaving them silent. Design rationale and
the evidence for each phase: `data/nix-unified-system-design/report.md` in
the firstmate repo, sections 3, 4 and 6.

## Chezmoi cutover: this repo now matches dotfiles' real, landed state

`dotfiles` has since completed its real chezmoi cutover for every applicable
dotfile, and this repo's modules were synced to match that landed end state
(not re-derived independently - see git log for the sync commit). Result:

- `pi.nix` carries no config content - settings.json merging and the
  `.pi`/`.claude`/`.codex` symlinks moved to chezmoi in `dotfiles` (it only
  bootstraps the pi binary; see "Pi agent config" below). Git
  identity did NOT move there: `modules/dev/git.nix` sets it directly, via a
  `home.activation` that runs `git config --global user.name/user.email`
  from the prompted per-machine `DOTFILES_USERNAME`/`DOTFILES_USER_EMAIL`
  values (`~/.config/dotfiles/env`; see `env.example`). It skips entirely,
  warning instead of writing, when either value is empty or still the
  committed `env.example` placeholder - a switch without the documented env
  override never stamps placeholder identity into git config. `dotfiles`
  PR #4 removed a whole-file chezmoi template for this same reason
  (`gh auth setup-git` writes its credential helper into the same
  `~/.config/git/config` file, and the template clobbered it on every
  apply); this activation uses `git config --global` - not a file template -
  for the same reason: `--global` edits that file in place, alongside
  whatever `gh auth setup-git` already wrote there (see README "Deploying to
  a new machine" step 5).
- `nvim.nix`, `lazygit.nix`, `cli-tools.nix` (`starship.toml`), `fish.nix`
  (its second, dotfiles-content `xdg.configFile` block), and `herdr.nix`
  (`config.toml`) had their content declarations removed outright - no
  `TODO(phase2/chezmoi)` markers remain in any of these. Packages declared in
  the same modules (e.g. `pkgs.lazygit`, the `cli-tools.nix` package list,
  `fish.nix`'s `nix-path.fish`/`interactiveShellInit`) are untouched and still
  active.

`wezterm.nix`, `sway.nix`, and `waybar.nix` are the deliberate exception:
`dotfiles` never migrated these to chezmoi (laptop-only desktop tools, never
exercised on the `server` host), so they're intentionally left as-is here too
- still fully commented-out/neutralized pending a real `dotfiles`-side cutover
that hasn't happened yet. Don't "finish" these to match the other modules;
resync them only once `dotfiles` itself lands a real chezmoi migration for
them (confirm via `git log -- nix/modules/{wezterm,sway,waybar}.nix` in
`dotfiles` for a "relinquish ... to chezmoi" commit before touching them).

`setup.sh` now runs `nix shell nixpkgs#git nixpkgs#jq nixpkgs#curl nixpkgs#chezmoi
-c chezmoi init "$DOTFILES_REPO_URL" --apply --force --no-tty --purge` right
after build+activate. `--purge` is chezmoi's own one-command
fetch+apply+purge: it clones the sibling `dotfiles` repo's chezmoi source
into a throwaway directory, applies it, and purges that directory again, all
in one invocation - no persistent `~/.dotfiles` checkout is left on the host.
The four tools come from nixpkgs because fresh NixOS-WSL images carry none of
them, and the dotfiles' own chezmoi scripts need git (clone + externals), jq
(modify_settings.json) and curl (run_once_install-fisher.sh). `--one-shot` is
deliberately NOT used: it implies `--purge-binary`, which tries to unlink
chezmoi's own binary - impossible from the read-only nix store
('unlinkat ...: read-only file system'). This is a deliberate trade, not
an oversight: every apply (initial or later) redoes the full clone+apply+purge
cycle rather than reusing a local checkout. It closes the gap where a real
host still running an old, pre-cutover home-manager generation would lose its
chezmoi-owned content (`.claude`, `.codex`, `.pi`, nvim, lazygit, herdr,
wezterm, fish functions) on activation with nothing there yet to replace it.

The single `init --apply --purge` invocation passes both `--no-tty` and
`--force`: chezmoi's default behavior on a target file that drifted
since it last wrote it (herdr rewrites its own `~/.config/herdr/config.toml`
at runtime, so this isn't hypothetical) is to prompt
`diff/overwrite/all-overwrite/skip/quit` - with no TTY attached that prompt
just fails immediately (`chezmoi: <file>: EOF`), confirmed by hand against
this repo's pinned chezmoi (2.72.0). `--force` is chezmoi's own documented
flag for exactly this ("make all changes without prompting") - it always
overwrites the drifted file with the source's target state, never skips or
excludes it. This is a deliberate captain decision, not a default worth
reconsidering casually.

`browser-proxy-firstmate.nix` is a separate, permanent exception: the
migration report says it stays permanently nix-owned (vendored infra config,
not a personal dotfile), so its two files are vendored directly into this
repo at `containers/systemd/`.

## hermes joy-stack (Phase 6)

`homeConfigurations.hermes` (`flake.nix` -> `hosts/hermes/home.nix` ->
`modules/hermes-joy-stack.nix`) is a second, independent standalone
home-manager config for the `hermes` system user (uid 1003) on the joy host,
alongside `homeConfigurations.server` (yeti) on the same machine - needed
because standalone home-manager activates per-user and the joy-stack quadlets
must land in `/home/hermes/.config/`. It vendors two quadlets
(`containers/systemd/hermes/{hermes,browser-proxy}.container`) synced
verbatim from the joy-stack overlay (`gitea:babbarc/joy-stack.git`) with
`Image=` pinned to `localhost/*:v1.1.2-babbarc.9` (hermes) and `v1.0.7-babbarc.6` (browser images); re-sync from the
overlay when it bumps the tag. Deliberately does NOT adopt upstream
`nix/nixosModules.nix` (builds a different image). Named volumes, image
build/pull, and the root-only pieces (user creation,
`loginctl enable-linger hermes`, `/mnt/nebula` ACL, and `/etc/joy-fence`, which
Joy's container does not start without) stay imperative and out of this repo -
all four root pieces are already live on the host. Activation
is captain-run as the hermes user: `nix run home-manager -- switch -b hm-bak
--flake ~/.nix-config#hermes` (the `-b` is required on first activation - the
`.container` files pre-exist as plain files).

Direct-install migration (Phase B, 2026-09-09) now declares the future
container-free shape ALONGSIDE the quadlets in the same profile
(`hosts/hermes/home.nix` imports
`modules/dev/{hermes-agent,joy-brain,browser-proxy-linux,hermes-alps-services,hermes-browser-tools}.nix`
with `hermesAgent.standaloneDeps = true`): engine
(same `hermesRev`), full-brain instantiation, a Linux host-Chrome browser
proxy (`containers/systemd/browser-proxy-linux.py`, Q1a), systemd --user
units for gateway/vision-bridge/baileys-watch (Q3a host CUPS is a
documented root step, not a unit), and the browser-automation
CLI/MCP pair the joy-stack container image bakes
(`modules/dev/hermes-browser-tools.nix`: guarded `npm install --prefix
~/.local -g chrome-devtools-axi chrome-devtools-mcp`, same pattern as
`modules/dev/agent-cli-tools.nix`'s `axiSuiteInstall` but kept as its own
module since the hermes profile imports no shared `modules/dev` list;
`CHROME_DEVTOOLS_AXI_BROWSER_URL` is set alongside `BROWSER_CDP_URL` on the
gateway unit in `hermes-alps-services.nix`). The profile installs one Joy,
never both: `hermesAgent.directServices` is off until the captain's Phase C/D
cut-over and ships the quadlets; on, it ships the four direct units instead.
Both together would run a second Joy, with no terminal or browser fence, beside
the container and fight it for port 3333, so `nix flake check` fails on that.
Turning it on drops the quadlets but does not stop a running container: stop it
first. To roll back, turn it off, apply and start the container again.
The direct units are deliberately named `hermes-*` to avoid colliding with the
podman quadlet-generated `hermes.service`/`browser-proxy.service`.
See the scoping report (firstmate data dir) for the full design; do NOT
retire the quadlets (Phase E, removing the module) until the direct install is
proven.

## agenix bootstrap identity

The `laptop`/`server` (standalone home-manager) hosts use a dedicated,
agenix-only identity at `~/.ssh/id_agenix` (private, no passphrase - agenix has
no ssh-agent integration, see the migration report §3.2) / `~/.ssh/id_agenix.pub`
(public), generated once per host, outside git. This replaced an earlier design
that pointed `age.identityPaths` at the system SSH host key
(`/etc/ssh/ssh_host_ed25519_key`): that file is mode `600`, owned `root:root`,
and standalone home-manager's `home-manager switch` activates as a normal user,
which can't read it - a real, confirmed gap, not a hypothetical one. Only the
`.pub` half ever belongs in `secrets.nix` (see its own comment block); the
private key is never committed anywhere.

The identity path itself (`flake.nix`'s `agenixHomeModules`) is built from
`dotfilesEnv.DOTFILES_USERNAME`, not hardcoded to either host's real
username - each host's own build overrides the `dotfiles-env` input to its
own `~/.config/dotfiles/env`, so the same shared module list still resolves
to the right per-host path. Don't reintroduce a hardcoded username there.

`homeConfigurations.laptop` in `flake.nix` now wires its 4 secrets
(`ssh-laptop-key`, `ssh-laptop-github`, `gpg-laptop-key`,
`gpg-laptop-aws-tokyo`) the same way `homeConfigurations.server` wires its
2 - an extra module appended after `agenixHomeModules`, not folded into it,
decrypting to agenix's plain default runtime location. See the comment on
the server block for the rationale in full.

The `wsl` host is unaffected by this - its NixOS module still relies on
`config.services.openssh.hostKeys` (NixOS's own `age.identityPaths` default,
not overridden), which wasn't independently re-checked for the same
permission question.

## pass password-store sync

`modules/dev/pass-git-sync.nix` (imported by all three hosts via
`modules/dev/default.nix`) auto-syncs the captain's `pass` store
(`~/.password-store`) after every mutation, via a `post-commit` git hook -
deliberately not a wrapper around the `pass` binary, since `pass` already
runs `git commit` internally on every mutating command. The activation only
wires the hook into a store that's already cloned onto the host; it never
creates or initializes one. `setup.sh`'s "Password store" step (after
build+activate) is the separate, independent piece that clones a fresh store
onto a brand-new host that doesn't have one yet - a warn-not-die step, same
posture as `firstmate.nix`'s clone-on-first-boot.

## setup.sh is this repo's own root-level script

`setup.sh` lives at the flake root (no `nix/` subdirectory - that layout was
`dotfiles`' `nix/` submodule, not this repo's). Its self-fetch logic clones
to `~/.nix-config` and builds `path:<repo>#<attr>` with no `?dir=nix`. The
`DOTFILES_*` env-var names, the `dotfiles-env` flake input, and the
`~/.config/dotfiles/env` file path are a deliberate, unchanged-on-purpose
naming choice carried over from before the split (same rationale as the
Chezmoi cutover section above) - don't "fix" those to match the repo rename.

## Session secrets: gpg-agent is the SSH agent everywhere

`gpg-agent` (`modules/dev/gpg-agent.nix`, imported on all three hosts) is the
sole SSH-agent provider everywhere. Laptop additionally runs gnome-keyring
for Secret Service only (`services.gnome-keyring.components = [ "secrets" ]`
- never `"ssh"`, since gpg-agent already owns that role) and masks
`ssh-agent.socket`/`gcr-ssh-agent.socket` so gcr's separate SSH-agent binary
(`gcr_4`'s `gcr-ssh-agent`, independent of gnome-keyring-daemon's own
`--components` flag) can't race gpg-agent for `SSH_AUTH_SOCK`
(`modules/gpg-agent-laptop.nix`, laptop-only sibling to `wezterm.nix`/
`sway.nix`/`waybar.nix`). Server/wsl run no Secret Service at all, just a
curses pinentry set directly in their own host files. Full rationale:
migration report §3.3, decision §5.5.

Pinentry is `services.gpg-agent.pinentry.package` (a package) in this repo's
pinned home-manager - not `pinentryFlavor` (removed) or the flat
`pinentryPackage` (renamed to the nested form). Generic web docs may describe
a different version; re-verify against the actual pinned source before
trusting any option name here:
`grep -n pinentry $(nix eval --impure --raw --expr '(builtins.getFlake "path:'"$(pwd)"'").inputs.home-manager.outPath')/modules/services/gpg-agent.nix`

## Hermes desktop control: Cua driver (wsl host)

The `wsl` host's Hermes agent drives the Windows desktop through
[cua-driver](https://cua.ai/cua-driver), registered as a Hermes MCP server.
`modules/dev/hermes-agent.nix` (option `hermesAgent.cuaDriver`, enabled in
`hosts/wsl/configuration.nix`; off on the alps `hermes` host, which has no
Windows side) runs at activation after `hermesHomeInstantiate` and
`yq`-deep-merges the `mcp_servers.cua-driver` entry into the seeded
`~/.hermes/config.yaml` - it does NOT call `hermes mcp add`, which is
interactive-only for stdio servers and silently no-ops (exit 0, `Cancelled.`)
without a TTY, i.e. could never register from activation and never surfaced
the failure. The entry (`command: powershell.exe`, the args list,
`enabled: true`) matches what `hermes mcp add` writes, so the engine loads it
unchanged.

The `C:\Users\<user>` segment is not hardcoded: `hermes-agent.nix` reads
`dotfilesEnv.DOTFILES_WINDOWS_USER` (default: the `env.example` placeholder,
which keeps pure eval working) and `setup.sh` detects the real Windows
account on the `wsl` role via WSL interop (`powershell.exe`/`cmd.exe`, then
a `/mnt/c/Users` scan) and writes it to `~/.config/dotfiles/env`.

The merge is idempotent and self-healing (content-aware skip when the entry
already matches; repairs a missing/stale entry, e.g. after a
`DOTFILES_WINDOWS_USER` change) and warn-not-die: a placeholder user, a
missing config, or a failed write all warn loudly instead of silently doing
nothing. The Windows-side install (per-user, no
admin, autostart off) is `cua-driver-bootstrap.ps1` at the repo root, which
invokes the
official `https://cua.ai/driver/install.ps1` with `-NoAutoStart`. Hermes
reaches the driver over WSL interop (`powershell.exe`), so the interop pins
in `hosts/wsl/configuration.nix` are load-bearing. cua-driver is
GUI/desktop-only (no shell/filesystem/registry) - a deliberate capability
drop from the removed windows-mcp bridge; PowerShell and `/mnt/c` are
reachable directly from WSL. Full usage in README "Hermes desktop control
(Cua driver)".

## Herdr runtime backend

Herdr is the runtime backend (firstmate's `FM_BACKEND=herdr`) and is now
pinned, not curl-installed: `modules/dev/herdr.nix` fetches the exact
v0.8.2 release binary (protocol 20, `github.com/herdrdev/herdr`) via
`fetchurl` with per-arch sha256 from `herdr.dev/latest.json`, installs once
under `~/.local/bin/herdr` when missing, and leaves `herdr update` to
self-update. No nixpkgs package exists (no binary cache; single Go binary).
That module also installs herdr integrations for pi + the five extra agent
harnesses (claude, codex, kimi, opencode, grok) via `herdr integration
install`, after `mkdir -p`ing each config dir herdr requires to pre-exist.
firstmate's herdr backend floor is protocol 14 (needs `herdr` + `jq`;
`python3` only for optional protocol-16 event push/ordering); all three are
present on every host (jq in `firstmate.nix`; python3 from
`dev-toolchains.nix`, except where a host sets `devToolchains.python3 =
"system"` so the distro's serves, as the Arch `server` does). Fish is the default shell everywhere; on wsl it lands
at `/etc/profiles/per-user/<user>/bin/fish` (`programs.fish.enable` +
`useUserPackages`), which herdr's chezmoi `default_shell` points at, and the
integration hooks are POSIX `sh` + `python3` so they are shell-agnostic.

## Harness auto-compaction windows

Pi and Claude Code are pinned to auto-compact at the model's *real* context
window instead of an early default ("correct the window" approach). Both
halves of this now live in `dotfiles` (chezmoi), not here - this repo
dropped its `~/.pi/agent/models.json` symlink and its
`~/.claude/settings.json` `autoCompactWindow` jq-merge outright (see "Pi
agent config: chezmoi + pi-managed extensions" below and the "Chezmoi
cutover" section above). Check `dotfiles` for the current mechanism and
numbers; `modules/dev/pi.nix` and `modules/dev/claude-code.nix` here carry
no compaction-window content any more.

## Pi agent config: chezmoi + pi-managed extensions

Aligned to "Kun's Pi Agent Config"
(https://blog.kunchenguid.com/p/kuns-pi-agent-config), split the same way as
the rest of the Chezmoi cutover: `dotfiles` owns `~/.pi/agent/settings.json`
content outright (theme, pi's own `packages` array, `extensions` array, and
so on), `~/.claude/settings.json` content outright, and seeds
`~/.pi/agent/models.json` CREATE-ONLY (chezmoi's `create_` file class) so
the captain can hand-edit it forever after without either repo fighting the
edit. `modules/dev/pi.nix` here carries no pi config - its former
`home.file ".pi/agent/models.json"` read-only symlink is retired outright,
not replaced. On a host whose home-manager generation still
carries that old symlink, the next switch removes it cleanly (home-manager
only ever deletes a target it finds symlinked into an OLD generation's own
`*-home-manager-files` store path - verified against
`modules/lib-bash`'s `files.nix` `cleanup()` function in the pinned
home-manager source); a plain file at that path (chezmoi's seed, or a
hand-written pre-existing one) is never touched, since its `readlink`
doesn't match that pattern and cleanup only warns and skips. Landing order
therefore matters for a smooth transition (this nix-config PR first, then
the `dotfiles` PR that seeds the file) but is not load-bearing for
correctness either way.

The guide's three third-party extensions (`npm:pi-web-access`,
`npm:@ryan_nookpi/pi-extension-codex-fast-mode`,
`git:github.com/algal/pi-openai-server-compaction`) are pi-managed: `dotfiles`
seeds them into settings.json `packages` and pi installs them itself, so
`pi update --extensions` / `pi update --all` keeps them current and `pi list`
shows them. They were previously nix-packaged as read-only symlinks under
`~/.pi/agent/extensions/<name>/` (`modules/dev/pi-extensions.nix`, since
deleted - that reversed the earlier "deliberate exception" stance); nix here
packages none of them. Herdr's own
`~/.pi/agent/extensions/herdr-agent-state.ts` (`modules/dev/herdr.nix`) is
unaffected. Landing order: apply the `dotfiles` seeding BEFORE this change's
`home-manager switch`, or the extensions vanish until it is applied.

pi itself is NOT nix-pinned: like treehouse/no-mistakes/the axi suite
(`modules/dev/agent-cli-tools.nix`), `modules/dev/pi.nix` only bootstraps it
once (guarded `piInstall` activation running the official
`https://pi.dev/install.sh` when `command -v pi` fails), and each host then
self-updates with `pi update --self` / `pi update --all`. The installer's
managed install puts releases under `~/.pi/agent/install/`, a launcher at
`~/.pi/agent/bin/pi`, and the `~/.local/bin/pi` symlink. It was previously
`pkgs.pi-coding-agent` in `home.packages`, a read-only store path that
`pi update --self` could not replace. Sharp edge: every installer prompt
reads `/dev/tty`, not stdin, so the activation runs it under `setsid` (plus
pinned `nodejs_26` on its PATH so it never offers its interactive Node.js
install, and `TERM=dumb` so its animation cannot clear the switch output) -
redirecting stdin alone still hangs on the install menu when `home-manager
switch` runs from a terminal (verified).

## Windows Chrome CDP proxy (wsl host)

`modules/dev/browser-proxy-windows.nix` (imported only by
`hosts/wsl/configuration.nix`, NOT the shared `modules/dev` list - it needs WSL
interop) deploys `containers/systemd/browser-proxy-windows.py` as a plain
systemd --user service (`browser-proxy-windows.service`) that runs the proxy
directly as the login user. The script path is wired through the nix store, not
a bind mount. It exposes `http://localhost:3333` for a Hermes agent's
`browser.cdp_url`; the proxy lazily launches the captain's Windows Chrome on
`127.0.0.1:9222` and stops it after `IDLE_TIMEOUT`. It owns exactly one Chrome
via a `--user-data-dir=C:\Users\Public\Hermes\ChromeProfile` marker and never
touches the captain's browsing Chrome. No podman, quadlet, or container image
is involved: the original podman quadlet was dropped because its WSL interop is
broken (`powershell.exe` unreachable from inside the container -> Chrome launch
loop), and running the script directly is verified end-to-end (real Chrome 152).
Manage it as any user service: `systemctl --user status/start
browser-proxy-windows` (WantedBy=default.target, Restart=on-failure starts it
at session start).

Sharp edges that forced the reverse-tunnel design (all verified live):
- Chrome 152 removed `--remote-debugging-address` (string absent from chrome.dll;
only `remote-debugging-port`/`-pipe`/`-targets` remain), so Chrome binds DevTools
to `127.0.0.1` and ignores `0.0.0.0`.
- WSL2 NAT inbound to Windows is firewalled (Public profile), and `netsh
portproxy` needs elevation the interop user lacks.
- So the proxy never dials the WSL gateway. It spawns a detached Windows-side
helper (`powershell.exe` + `Add-Type` C# socket bridge, embedded in the .py) that
connects OUTBOUND back into WSL via WSL2 localhost forwarding and bridges to
Chrome `127.0.0.1:9222`. Gateway IP is resolved at runtime for diagnostics only.
- Running directly on the WSL host (not in a container), the proxy has the WSL
interop surface natively: `/mnt/c`, `/init`, and `/run/WSL`, so
`powershell.exe` execs directly - no bind mounts. The dropped podman container
required those mounts and still failed interop, which is why it was removed.
- Control API on loopback `CONTROL_PORT` (default 3335): `POST /show` and
`POST /hide` toggle the managed Chrome window via Win32 `ShowWindow` (scoped to
the marker process, never the captain's Chrome), and `GET /status` reports
`{chrome, visible}`. It does not start/stop Chrome, so single-instance +
idle-stop invariants hold.
## Hermes agent on wsl (install + self-contained home)

`modules/dev/hermes-agent.nix` and `modules/dev/hermes-home.nix` (imported only
by `hosts/wsl/configuration.nix`, never the shared `modules/dev` list) install
the Hermes agent and materialize a generic, self-contained Hermes home - no
private clone and no SSH to `alps`. Full rationale + the curated skill subset
+ the not-vendored list live in README "Hermes agent (wsl)"; the sharp edges
worth knowing here:

- Hermes is a pinned `uv sync --extra all --locked --python 3.14` of
  `github:NousResearch/hermes-agent` at tag `v1.1.2` (revision
  `d8778557d325ba4ad5c7da02ec9717c7e7b72e66`), into the writable checkout
  `~/.local/share/hermes-agent`. The checkout MUST be writable: uv's setuptools
  editable build writes `hermes_agent.egg-info` into the project tree, so a
  read-only nix-store source fails ("could not create 'hermes_agent.egg-info':
  Permission denied" - verified). Upstream's flake packaging (uv2nix + npm
  TUI/web) is deliberately not adopted (5 extra inputs, no binary cache,
  multi-hour builds) - see the module header.
- `modules/dev/hermes-home.nix` materializes `~/.hermes` (HERMES_HOME) from
  repo-owned content only: a minimal `config.yaml` seed (provider/model,
  `web.search_backend: ddgs`, `browser.cdp_url`) that is deep-merged with
  `browser.cdp_url` on every activation (yq `*`, so runtime edits survive);
  `~/.hermes/SOUL.md` re-pinned to `modules/dev/hermes-soul.md` (the
  firstmate-delegated browsing + Windows-desktop specialist role); the vendored
  `~/.hermes/bin` pass helpers (`pass-to`/`pass-inspect`/`pass-env`, byte-for-byte
  from the private clone's `scripts/`, committed under `modules/dev/hermes-bin/`);
  and real `skills/` + `plugins/` dirs. It also removes any stale clone-pointing
  dir symlink left by an older generation. The private clone now lives only on
  the alps full brain (`modules/dev/joy-brain.nix`, `joyBrainRev` pin
  `c05472776a387aca23893afe0044816258a7f93c`; empty degrades to clone HEAD + warn),
  which the wsl host does not import.
- The curated instance runs a purpose-built, AXI-shaped skill set vendored in
  this repo at
  `modules/dev/hermes-skills/<skill>/SKILL.md` (`axi-authoring`, `browse`,
  `web-login`, `pass-access`, `operate-desktop`, `recover-blocked-page`,
  `delegated-task`), symlinked into `~/.hermes/skills/` by
  `modules/dev/hermes-skills.nix` (imported only by
  `hosts/wsl/configuration.nix`, `entryAfter hermesHomeInstantiate`).
  `axi-authoring` is the spec for building a missing capability as a reusable
  AXI artifact (CLI / plugin / skill, the 10 AXI principles, artifact layout,
  validation checklist); both SOULs point at it.
  `pass-axi` (the `pass-access` CLI) is packaged by `hermes-skills.nix`
  (`pkgs.writeShellApplication`, on PATH): metadata-only by construction (no
  show/get/cat), `inspect`/`otp` decrypt only via the `~/.hermes/bin` helpers +
  the `pass-otp` extension, `doctor` is the GPG/env pass-fail matrix. It reads
  the captain's real store at `~/.password-store`. `hermes-web-login` (the
  `web-login` CLI) is packaged the same way (`writeShellApplication` execing a
  vendored python3+websockets script,
  `modules/dev/hermes-skills/web-login/scripts/hermes-web-login`): the secret
  is read inside the script via the `~/.hermes/bin/pass-to` helper and pushed
  GPG -> pipe -> memory -> CDP `Runtime.evaluate` -> DOM (never an arg, stdout,
  or tool-call record); CDP target auto-discovered from
  `http://localhost:3333/json/version`. `hermes-browse` (the `browse` CLI) is
  packaged the same way (`writeShellApplication` reading
  `modules/dev/hermes-skills/browse/scripts/hermes-browse`): a thin launcher
  that points `chrome-devtools-axi` at the CDP proxy, does the cold-start
  warm-up (`POST :3335/show`, poll `:3333/json/version` for
  `webSocketDebuggerUrl`), and retries once on a lost target. `chrome-devtools-axi`
  is resolved from PATH at runtime (npm global pinned by
  `modules/dev/agent-cli-tools.nix`), deliberately not a nix runtimeInput, and
  the wrapper never installs it. Standalone web search is the native
  `web_search` tool: `modules/dev/hermes-agent.nix` (`hermesWebSearch`
  activation) `uv pip install`s `ddgs` into the Hermes venv - re-added every
  rebuild since the preceding `uv sync --locked` prunes it - enables the
  bundled keyless `web-ddgs` plugin, and pins `web.search_backend: ddgs`
  (`web-brave-free` is bundled but needs `BRAVE_SEARCH_API_KEY`, so it stays
  disabled). `recover-page` (the `recover-blocked-page` CLI) is packaged the
  same way (`writeShellApplication`, `python3`-only): the recovery logic is
  `modules/dev/hermes-skills/recover-blocked-page/scripts/recover_page.py`,
  vendored BYTE-IDENTICAL from Hermes core (MIT) - re-sync from a fresh Hermes
  install, do not fork - and the thin `recover-page` wrapper beside it only
  reshapes the output (content-first no-arg view, one-line `ok: {route,
  provenance, snapshot_date, saved}` with snapshot-age disclosure,
  `ALL_ROUTES_FAILED` route trace on total failure). All the SKILL.md interim
  notes are now gone; every skill's wrapper binary ships.
  Skill discovery needs NO trust
  step: Hermes scans
  `~/.hermes/skills/` recursively (`os.walk` follows symlinks) and any
  `SKILL.md` dir registers as a `local` skill; `hermes skills trust` is only
  for repo-local `./.hermes/skills`. Verify after activation with `hermes
  skills list` (source `local`, must show the seven). Design report:
  `firstmate/data/hermes-axi-skills-design/report.md`. The alps full brain is
  unaffected - `modules/dev/joy-brain.nix` still symlinks its whole tree.
- The wsl seed declares no MCP servers; `modules/dev/hermes-agent.nix` adds
  the one it uses (`cua-driver`) itself. The alps full brain takes its MCP
  servers from joy-brain's own `config.yaml`, which declares none since
  joy-brain dropped qmd. See README "MCP
  servers".
- `HERMES_HOME` is `home.sessionVariables`, so it reaches interactive shells
  only (same gap firstmate.nix documents). The gateway is now a declared unit
  (`modules/dev/hermes-gateway.nix`, see the fleet section below); other
  long-running `hermes` subcommands are still launched by hand.
- `hermes mcp serve` runs Hermes as a stdio MCP server (no transport flags)
  that exposes its conversations to other agents. Nothing in this repo
  registers it now that the windows-mcp harness selector is gone; a caller
  that wants to delegate to Hermes over MCP wires up that entry itself
  (`<harness> mcp add hermes -- hermes mcp serve` or equivalent).

## Hermes orchestrator + domain-expert fleet (wsl)

The default profile is the captain-facing ORCHESTRATOR; each domain expert is a
runtime-created Hermes profile. Authoritative design (read before changing any
of this): `firstmate/data/hermes-orchestrator-design/report.md` (captain
approved all ten calls 2026-09-09). What the code shows plus the sharp edges:

- **SOULs.** `modules/dev/hermes-soul.md` -> `~/.hermes/SOUL.md` is the
  orchestrator (intake -> classify -> delegate via the board; never executes).
  Creating an expert is a captain decision: when no existing expert fits, the
  orchestrator proposes one to three candidate profiles (name, domain, scope)
  with a recommendation and waits - it only runs `hermes-expert-new` after the
  captain agrees on name and scope. Candidates are sized broadly (a whole
  capability domain, not a task-specific sliver), and an existing broad expert
  that plausibly covers the task is delegated to, not replaced by a narrow one.
  `modules/dev/hermes-expert-soul.md` ->
  `~/.hermes/templates/domain-expert-SOUL.md` is the domain-expert template,
  stamped per expert by `hermes-expert-new` (placeholders `{{EXPERT_NAME}}`,
  `{{DOMAIN}}`, `{{DOMAIN_SCOPE}}`).
- **Kanban enablement is a two-key gate.** `tools/kanban_tools.py`
  `_profile_has_kanban_toolset()` gates the kanban tools on the TOP-LEVEL
  `toolsets` key, while the actual CLI schema comes from
  `platform_toolsets.cli`. `modules/dev/hermes-home.nix` deep-merges an
  orchestrator override (yq `*`, arrays replaced) forcing
  `toolsets: [kanban, terminal, file, skills, memory, web]`,
  `platform_toolsets.cli` to the same list, `kanban.auto_decompose: false`, and
  `kanban.max_in_progress_per_profile: 1`. Verified with the engine probe: gate
  true, resolved CLI set = those six + the MCP-derived `cua-driver` toolset.
- **Dispatcher lives in the gateway.** `modules/dev/hermes-gateway.nix` declares
  `hermes-gateway.service` (`hermes gateway run --external-supervisor`, PATH
  must include `/etc/profiles/per-user/<user>/bin` because home.packages land
  there on this host, plus `~/.local/bin` for the CLI). systemd's INVOCATION_ID
  (or `--external-supervisor`) satisfies the engine's supervised-gateway
  conflict guard, so no `--force` is needed. Without the unit, ready cards never
  spawn workers. The same module also runs `hermesKanbanInit` (`hermes kanban
  init`), so a fresh host gets `~/.hermes/kanban.db` - the board the dispatcher
  drains; it is idempotent, CLI-guarded, and warn-not-die like the other Hermes
  activations.
- **`hermes-expert-new`** (`modules/dev/hermes-expert-new.nix` packaging
  `modules/dev/hermes-expert-new`, runtimeInputs python3): the deterministic
  profile provisioning flow - clone, drop `toolsets`/`platform_toolsets`, set
  `skills.external_dirs` to the DEFAULT home's `skills/`, empty the cloned local
  skills, clear cloned `memories/MEMORY.md`/`USER.md`, gate the credential
  skills (`skills.disabled` is read by the engine but absent from the config
  defaults table, hence `config set --force`), stamp SOUL from the template,
  copy + enable the repo base plugins `pass-enforcement` + `guardrails`
  (`--clone` never copies plugins). Credential
  skills are opt-in via `--with-credentials`. Refuses an existing profile
  without `--force` (which deletes and recreates). Run it from the
  orchestrator's shell: `--clone` copies the ACTIVE profile. It stamps SOUL
  via a temp file + `os.replace` (`rename`), never an in-place write:
  `--clone`'s `shutil.copy2` follows the Nix-store `SOUL.md` symlink and
  preserves its 0444 mode, so writing in place fails EACCES, while rename
  atomically replaces the read-only file/link without touching the store
  target (a crash there previously aborted the helper before the plugin copy).
  `--sync-plugins <name>|--all` is the idempotent fix path for an expert created
  before a base plugin existed: it copies + enables the same base plugins on an
  existing profile (the live incident left `photo-book-curator` without
  `guardrails`, so its live-app gate never loaded).
- **Experts are self-contained; no shared AXI registry.** An expert's built
  AXIs live in its own writable area (profile `skills/`, `plugins/`, or a
  writable PATH dir such as `~/.local/bin` for a CLI) and are not shared across
  experts. `axi-authoring` is the shared spec. Every expert sees the shared
  base skills read-only via `skills.external_dirs`; a rebuilt host or deleted
  profile loses runtime-created experts and their learned skills.

## Hermes fleet guardrails (wsl host)

Added after the 2026-09-10 live incident (the `photo-book-curator` expert ground
~44 min driving the captain's live Lightroom, 25 window raises, no interim
report). A first pass of prose-only rules then failed again when the fleet was
un-paused: the dispatcher reclaimed an orphaned card and the same expert drove
the captain's LIVE Lightroom a second time, because the rule only blocked
driving "without an explicit task instruction" - and the orchestrator-authored
card carried one - and because `guardrails` was orchestrator-only, so the expert
profile never loaded it. `modules/dev/hermes-guardrails.nix` (imported only by
`hosts/wsl/configuration.nix`) is the single source of truth:

- **Tunables are home-manager options** `hermesGuardrails.*`
  (`runBudgetSeconds` 1800, `heartbeatSeconds` 300, `retryBound` 3,
  `desktopLockTtlSeconds` 1800, `desktopLockWaitSeconds` 120, `desktopLockPath`,
  `liveAppAuthDir`, `liveAppGrantTtlSeconds` 7200).
  Never hardcode these numbers in prose: the module renders
  `modules/dev/{hermes-soul,hermes-expert-soul}.md` and every
  `modules/dev/hermes-skills/*/SKILL.md` through `@PLACEHOLDER@` substitution
  and exposes the results as read-only `hermesGuardrails.{soulFile,
  expertSoulTemplate,skillsDir}` options; `hermes-home.nix` /
  `hermes-skills.nix` consume those paths. Placeholders use `@NAME@`, NOT
  `{{ }}` - the expert template's `{{EXPERT_NAME}}` / `{{DOMAIN}}` /
  `{{DOMAIN_SCOPE}}` must survive for `hermes-expert-new`.
- **`~/.hermes/guardrails.yaml`** is the machine-readable copy the CLIs read
  (flat `key: value`, parsed with sed - no yq needed).
- **CLIs** (packaged by the module, on PATH for orchestrator + workers):
  `hermes-guardrails` prints the tunables (`show`/`values`/`budget-seconds`/
  `heartbeat-seconds`/`retry-bound`/`lock-path`/`live-app-auth-dir`);
  `hermes-desktop-lock` is the fleet-wide live-desktop lock
  (`status`/`acquire`/`renew`/`release`/`run`, TTL-based lock dir + owner file,
  shared because all profiles run as one unix user; a dead holder's lock expires
  and is reclaimed); `hermes-live-app-authorize` is the CAPTAIN-only per-task
  live-app grant (`grant`/`revoke`/`list`/`check`/`show`).
  Source: `modules/dev/hermes-guardrails-bin/`.
- **`guardrails` plugin** (`modules/dev/hermes-plugins/guardrails/`) does two
  things in one `pre_tool_call` hook:
  (1) **live-app control is default-deny** - it blocks the cua-driver MCP tools,
  the native `computer_use` wrapper, the `browser_*` toolset and the
  `hermes-browse`/`chrome-devtools-axi` mutating subcommands unless the CURRENT
  task (`HERMES_KANBAN_TASK`) has an unexpired captain grant at
  `$HERMES_HOME/live-app-authorization/<task>.grant`. An orchestrator-authored
  card, a task body, or the expert's reasoning is deliberately NOT
  authorization; read-only capture (`get_window_state`, `browser_snapshot`, ...)
  is deliberately not gated. cua-driver tools are default-deny (allowlist of
  read-only tools), `computer_use` is default-deny by action, browser tools by
  tool name. (2) it injects the fleet default `max_runtime_seconds` into any
  `kanban_create` lacking a usable positive value - Hermes has no board-level
  default for the dispatcher's hard stop, so this is what makes "no unbounded
  card" structurally true. Enabled alongside `pass-enforcement` by
  `hermes-plugins.nix` for BOTH the orchestrator and every expert
  (`hermes-expert-new` copies the base plugins in; `--sync-plugins` fixes an
  existing profile). The grant CLI is packaged by the same module;
  `liveAppAuthDir`/`liveAppGrantTtlSeconds` are the yaml keys both it and the
  plugin read.
- **The alps full brain is unaffected** - `joy-brain.nix` keeps its own
  SOUL/skills and does not import the guardrails module.

## Hermes pass-enforcement plugin (wsl host)

`modules/dev/hermes-plugins.nix` (imported only by
`hosts/wsl/configuration.nix`) vendors native Hermes plugins under
`modules/dev/hermes-plugins/<name>/` (`plugin.yaml` + `__init__.py`,
`provides_hooks: [pre_tool_call]` + a `register(ctx)`) and materializes them
into `~/.hermes/plugins/`. Currently two: `pass-enforcement`, a `pre_tool_call`
hook that structurally blocks the secret-dumping `pass` forms
(`pass show <path>` and a bare `pass <path>`, incl. `-c`/`-q`, pipes,
`sudo`/env/`bash -c` wrappers) in the `terminal` toolset - captain decision #8,
DD7 cap.3 of the Hermes AXI-skills design. It deliberately does NOT touch
`pass-axi`/`pass-to`/`pass-env`, `pass otp|ls|find|grep|insert|edit|git|init`,
`hermes-web-login`, or unrelated commands containing "pass". Precedent for the
hook shape: Hermes's bundled `approval-gates` plugin (alps full brain).
Validate a plugin dir with `hermes plugins doctor <path>`;
the runtime dispatch entry point is
`hermes_cli.plugins._dispatch_pre_tool_call_hooks`.

`modules/dev/hermes-home.nix` creates `~/.hermes/plugins` as a real directory,
so `modules/dev/hermes-plugins.nix` simply symlinks this repo's plugin in.
Unlike skills, a plugin also needs `hermes plugins enable <name>` (activation
does this idempotently with `--no-allow-tool-override`, warn-not-die).

## Host package ownership

Host package ownership. The NixOS/WSL host stays fully declarative: no imperative user-profile installs and no channel-style drift. On a hybrid Arch host (the server and the laptop today), pacman owns the system toolchain and system libraries and nix owns user-level apps and dev environments, so nix must never come first in PATH for a compiler; devToolchains.cCompiler is the pattern. That shadowing broke yay on 2026-11-09.

## Maintaining this file

Keep this file for knowledge useful to almost every future agent session in this project.
Do not repeat what the codebase already shows; point to the authoritative file or command instead.
Prefer rewriting or pruning existing entries over appending new ones.
When updating this file, preserve this bar for all agents and keep entries concise.
