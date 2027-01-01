# nix-config

Nix flake for a personal home-manager (and one NixOS) setup across three
hosts:

- **laptop** - Arch Linux, standalone home-manager, desktop tools included
- **server** - Arch Linux, standalone home-manager, headless
- **wsl** - NixOS-WSL, a real NixOS system config (not standalone
  home-manager)

Split out of the `dotfiles` repo (see `AGENTS.md`'s "Origin and status" for
the full history). This repo owns the Nix side: package sets, home-manager
modules, agenix-encrypted secrets, and per-host wiring. The sibling
`dotfiles` repo owns chezmoi-managed personal dotfile content (shell,
editor, terminal, agent configs, and more - see its own README) and is
applied as the last step of this repo's own bootstrap, below.

## Status

Every host config evaluates successfully and builds its full closure via
pure Nix evaluation (`nix build`/`nix flake check`, no impure inputs) - see
`AGENTS.md`'s "Validating changes" section for the exact commands, which
is the extent of what any agent session here can itself verify.

Beyond that: **laptop**, **server**, and **wsl** have all been built and
activated end-to-end on their real hardware and validated there by the
captain directly (real activation is run by hand, not from an agent
session per this repo's own posture, so it leaves no trace in this repo's
git history). For **wsl** specifically this covers repeated
`nixos-rebuild switch` runs on a real NixOS-WSL machine, with the Hermes
agent, the Windows-Chrome CDP proxy, the cua-driver desktop path, the
vendored skill set, and the `pass-enforcement` plugin all live and
exercised.

## Relationship to `dotfiles`

This repo is Nix-only: package management, home-manager/NixOS module
wiring, and agenix secrets. It does not carry any dotfile *content* itself
- `claude-code.nix` is effectively empty, `nvim.nix`, `lazygit.nix`,
`cli-tools.nix`, `fish.nix`, and `herdr.nix` only declare packages, and
`pi.nix` only bootstraps a self-updating pi, not config content - because
`dotfiles` completed its chezmoi cutover and now owns that content directly, including
`~/.pi/agent/settings.json` and `~/.claude/settings.json` (see `AGENTS.md`'s
"Chezmoi cutover" section for the exact split, including the `wezterm.nix`/
`sway.nix`/`waybar.nix` exception that hasn't been migrated yet). `git.nix`
is NOT part of that chezmoi cutover, and it is no longer empty: git identity
is nix-managed here, set at activation from the prompted per-machine
`DOTFILES_USERNAME`/`DOTFILES_USER_EMAIL` values (see AGENTS.md's "Chezmoi
cutover" section and "Deploying to a new machine" step 5 below). The `gh`
credential helper in the same `~/.config/git/config` file stays
`gh auth setup-git`'s to manage.
`~/.pi/agent/models.json` is the one deliberate exception inside that split:
chezmoi seeds it CREATE-ONLY, then the captain owns it outright - neither
repo manages it after the first write (see `AGENTS.md`'s "Harness
auto-compaction windows"). The three third-party pi extensions are pi-managed too (seeded into
settings.json `packages` by `dotfiles`); nix packages none of them.

The two repos are stitched together at bootstrap time: this repo's
`setup.sh` builds and activates the right host, then applies `dotfiles`'
chezmoi source with chezmoi's own `init --apply --purge` as its
final step - a single command that clones, applies, and purges its own
source directory, leaving no persistent local checkout behind. (`--purge`,
not `--one-shot`: the latter also deletes the chezmoi binary itself, which
fails from the read-only nix store.)

## Bootstrap

Run `setup.sh` from a checkout, or fetch-and-run it directly on a bare
machine with only `nix` installed (no git, no editors required):

```sh
./setup.sh [--role <laptop|server|wsl|hermes>] [--dry-run]
```

It's a guided installer that:

1. detects the host role (laptop/server/wsl/hermes) from the environment,
   with a prompt fallback
2. asks where to fetch this repo from (a Gitea remote, the public GitHub
   mirror, or an existing local checkout) and prompts for only the
   per-machine env values that role needs (`hermes` reads no env file, so
   it skips every env question)
3. writes `~/.config/dotfiles/env`, builds and activates the right target
   (`homeConfigurations.laptop`/`.server` via `home-manager switch`-style
   activation, or `nixosConfigurations.wsl` via
   `switch-to-configuration` on NixOS)
4. applies the sibling `dotfiles` repo's chezmoi-managed content via
   chezmoi's own init+apply+purge (`--purge`) - no persistent checkout is
   cloned or left behind on the host
5. prints a readiness report (checkout drift, `pi`/`hermes`/firstmate
   resolution, Hermes units, `gh`/`gpg`/`pass`, per-role env keys) - report
   only, it never fails the run

Use `--dry-run` to see every command it would run without changing
anything. See `setup.sh --help` and its own header comment for the full
behavior, including non-interactive/scripted use.

### Updating a machine

Install runs once per machine; `update` maintains it from then on, with the
same entry point and the same per-host build/activate command:

```sh
./setup.sh update [--role <laptop|server|wsl|hermes>] [--dry-run]
```

| | `./setup.sh` (install) | `./setup.sh update` |
| --- | --- | --- |
| prompts | yes, once | never |
| `~/.config/dotfiles/env` | written | read only - refused if missing (that means install never ran) |
| repo | cloned/unpacked, or pulled if already there | `git pull --ff-only` in the checkout |
| build + activate | per-host command | the identical per-host command |
| chezmoi | `init --apply --force --no-tty --purge` | the identical command (skipped for `hermes`) |
| runtime refresh | no | `pi`, `hermes`, `herdr`, npm axi suite, firstmate (skipped for `hermes`, and for the server profile, which retires firstmate) |
| readiness report | yes | yes |

`update` runs from a checkout (the one it is invoked from, else
`~/.nix-config`), refuses a checkout with uncommitted tracked changes, and
is pull-only by default - the flake lock bumps are committed in this repo,
so pulling is normally all that is needed. The flags:

- `--bump` - also run `nix flake update` in the checkout before building
  (freshest nixpkgs/home-manager, at the cost of an update that can fail on
  an unrelated upstream change)
- `--allow-dirty` - proceed despite uncommitted tracked changes
- `--skip-runtime` - skip the runtime refresh (pi/hermes/herdr/npm axi
  suite/firstmate); the Nix + chezmoi halves still run
- `--dry-run` - print every command instead of running it (nothing is
  pulled, built, applied or refreshed)

Bootstrap steps never re-run on update: `pi`, firstmate, herdr and the other
install-once tools are either guarded home-manager activations or
install-only phases, so a switch on a provisioned machine is a local no-op.
Update only adds what Nix cannot express - pulling the checkout, re-applying
chezmoi, and refreshing the runtimes that self-update outside Nix. The
guarded refresh commands are warn-not-die: a failure is reported and the run
continues.

Runtime refresh is also where firstmate advances: `~/firstmate/bin/fm-update.sh`
fast-forwards its tracked files only and never touches `data/`, `state/`,
`config/`, or `projects/`. The server profile (alps) no longer carries
firstmate or its browser helper, so that refresh and the firstmate readiness
row are skipped there; the laptop and wsl hosts keep both.

`--role hermes` targets the joy host's standalone `homeConfigurations.hermes`
profile (`nix run home-manager -- switch -b hm-bak --flake <checkout>#hermes`;
`-b` backs up any plain file the profile would replace). That profile pins `home.username`/`home.homeDirectory` to the
`hermes` account, so this role must be run as that account from its own
checkout - setup.sh refuses any other user before doing anything:

```sh
sudo -iu hermes -- /home/hermes/.nix-config/setup.sh update --role hermes
```

It deliberately has no env file, no chezmoi apply, and no runtime refresh -
that profile must not touch the hermes user's hand-managed dotfiles.

Both lifecycles end with the same readiness report: checkout HEAD vs its
upstream, `pi` resolving into `~/.pi/agent/install/` rather than the nix
store, `~/firstmate` remotes on the hosts that keep firstmate (origin on the
babbarc fork, or on upstream with that fork as the `fork` remote; the server
profile skips this row), `hermes --version` and its venv path, the
curated skills and plugins, the host's Hermes user units, `gh auth status`,
`gpg` secret keys, `~/.password-store`, and the per-role env keys. Every
line is PASS/FAIL/SKIP and each FAIL names the one command that fixes it.

### One command

On a host that already runs NixOS-WSL (or any NixOS/Nix host), the whole
bootstrap can run non-interactively in a single command:

```sh
curl -fsSL https://raw.githubusercontent.com/babbarc/nix-config/master/setup.sh | \
  SETUP_SOURCE=2 SETUP_USERNAME=your-user SETUP_USER_EMAIL=you@example.com SETUP_YES=1 \
  bash -s -- --role wsl
```

`SETUP_SOURCE=2` picks the public GitHub mirror, `SETUP_USERNAME`/
`SETUP_USER_EMAIL` answer the two required prompts, and `SETUP_YES=1`
auto-confirms. `SETUP_SYSTEM` is normally detected from `uname -m` but can
be forced (`x86_64-linux` or `aarch64-linux`).

### From scratch on bare Windows

A pre-built WSL tarball is published as a release asset (push a `v*` tag to
trigger the build, or run the `Build WSL tarball` workflow manually). Import
it on any machine with WSL2 enabled, then run the one-command step above to
personalize the machine:

```powershell
wsl --import NixOS C:\WSL\NixOS nixos.wsl --version 2
```

## Per-machine values

Machine-specific values (username, email, host role, a handful of
laptop-only keys like the home server hostname, and on `wsl` the Windows
account name for the Cua driver path) live in a plain
`KEY=VALUE` file at `~/.config/dotfiles/env` - never in this repo.
`env.example` documents every key. `setup.sh` writes this file for you,
asking only the keys the detected role's matrix needs; a manual copy also
works:

```sh
cp env.example ~/.config/dotfiles/env
# edit it - env.example documents every key
```

Pure Nix evaluation can't read an arbitrary path off disk, so the file is
threaded in as a flake input override at build time:

```sh
nix build path:.#homeConfigurations.laptop.activationPackage \
  --override-input dotfiles-env "path:$HOME/.config/dotfiles/env"
```

(`setup.sh` does this for you; `env.example` itself is the default when no
override is given, which is what pure-evaluation validation below relies
on.)

## Secrets

The captain's GPG/SSH key material (laptop: SSH key + GitHub deploy key,
GPG key, and a GPG AWS-Tokyo key; server: GPG key + SSH key) is
committed to this repo encrypted with [agenix](https://github.com/ryantm/agenix)
(`*.age` files at the repo root, keyed to each host in `secrets.nix`) and
decrypted back into place at home-manager activation time.

Decryption requires a dedicated, agenix-only identity that must already
exist on the host - a passphrase-less `~/.ssh/id_agenix` keypair, generated
once per laptop/server host, outside git (never committed; only the
`.pub` half goes into `secrets.nix`). This is deliberately not the
system SSH host key: standalone home-manager activates as a normal user,
which can't read root-only key material. The `wsl` host is unaffected and
uses NixOS's own default (`config.services.openssh.hostKeys`). Full
rationale in `AGENTS.md`'s "agenix bootstrap identity" section.

## Hermes desktop control (Cua driver)

The `wsl` host's Hermes agent operates the Windows desktop (screenshots,
mouse/keyboard, window control - e.g. Lightroom) through
[cua-driver](https://cua.ai/cua-driver), registered as a Hermes MCP server.
The driver runs on the Windows host; Hermes reaches it over WSL interop by
spawning `powershell.exe` - no ports, firewall rules, or auth.

cua-driver is GUI/desktop-only: it has no shell, filesystem, or registry
tools. Those are reachable directly from WSL (`powershell.exe`, `/mnt/c`)
when needed - dropping them is a deliberate trade for the simpler driver
(this replaces the earlier windows-mcp bridge).

Two halves:

- **Windows side** (not Nix-managed - it runs on Windows): run the
  checked-in bootstrap once from Windows PowerShell. It installs cua-driver
  per-user (no admin) with autostart disabled, via the official
  `https://cua.ai/driver/install.ps1` installer:

  ```powershell
  powershell.exe -ExecutionPolicy Bypass -File .\cua-driver-bootstrap.ps1
  ```

  Installed path: `%LOCALAPPDATA%\Programs\Cua\cua-driver\bin\cua-driver.exe`,
  i.e. `C:\Users\<user>\AppData\Local\Programs\Cua\...`.

- **WSL/NixOS side** (declarative): `hosts/wsl/configuration.nix` pins the
  WSL interop settings (`wsl.interop.register`, `wsl.wslConf.interop`, ...)
  so `powershell.exe` is reachable and sets `hermesAgent.cuaDriver = true`.
  `modules/dev/hermes-agent.nix` then registers the driver with Hermes at
  activation by `yq`-deep-merging the `mcp_servers.cua-driver` entry
  (`command: powershell.exe`, the args list, `enabled: true`) into the seeded
  `~/.hermes/config.yaml` - exactly the entry `hermes mcp add` would write.
  It is deliberately not a call to `hermes mcp add`: that CLI is
  discovery-first and always ends in an interactive tool-selection prompt for
  stdio servers, and without a TTY (how activation runs) it prints
  `Cancelled.`, returns without saving, and still exits 0 - so it could never
  register on a fresh host and its failure was invisible.

  The `C:\Users\<user>` segment of that path is the one per-machine piece,
  so it is not hardcoded: it comes from `DOTFILES_WINDOWS_USER` in
  `~/.config/dotfiles/env`, which `setup.sh` fills in on the `wsl` role by
  detecting the Windows account over WSL interop (`powershell.exe`, then
  `cmd.exe`, then a `/mnt/c/Users` scan). The committed `env.example`
  placeholder keeps pure evaluation working; a real host carries its actual
  value.

  The merge is idempotent and self-healing: when the on-disk entry already
  matches the declared one activation writes nothing at all (the old "skip
  when present" guard, made content-aware), and a missing or stale entry -
  e.g. after `DOTFILES_WINDOWS_USER` changes - is repaired on the next
  activation. If `DOTFILES_WINDOWS_USER` is still the placeholder, or the
  merge fails, activation warns loudly instead of silently no-opping. A
  fresh host is ready after a rebuild + one bootstrap run, in either order.

On the `wsl` host the raw `cua-driver` MCP tools are the working desktop
surface. Hermes's native `computer_use` wrapper cannot run there (it needs
an X11 client library that is absent on NixOS-WSL), so the
`operate-desktop` skill drives the `cua-driver` tools directly; the wrapper
stays enabled only as a no-op fallback. When the agent works out how to
drive a new app it saves that as its own `operate-<app>` skill in the
writable `~/.hermes/skills/` (the vendored skills are read-only Nix
symlinks and cannot be patched) - those learned skills persist across
rebuilds.

## Windows Chrome CDP proxy

For the `wsl` host only: a lazy CDP proxy that gives a Hermes agent running in
NixOS-WSL a stable `http://localhost:3333` endpoint driving the captain's real
Windows Chrome (installed on the Windows host, not a Linux Chromium container).

Set the Hermes agent's browser endpoint to:

```
browser.cdp_url=http://localhost:3333
```

It runs as a plain systemd `--user` service (`browser-proxy-windows.service`)
that executes the proxy script (`containers/systemd/browser-proxy-windows.py`)
directly as the login user. `modules/dev/browser-proxy-windows.nix` wires the
script into the nix store and declares the unit with its env (`PROXY_PORT=3333`,
`CONTROL_PORT=3335`, `CHROME_PORT=9222`, `IDLE_TIMEOUT=3600`,
`PYTHONUNBUFFERED=1`); it is imported only by `hosts/wsl/configuration.nix` (it
needs WSL interop, so it is deliberately not in the shared `modules/dev` list
used by the Arch hosts).

The original deployment ran the script inside a rootless-podman container, but
that container's WSL interop is broken - `powershell.exe` is unreachable from
inside it, so the Windows Chrome launch looped. Running the script directly is
verified end-to-end (the CDP probe returns real Windows Chrome 152), so the
container, the podman dependency, and the interop bind mounts are gone.

The unit is `WantedBy=default.target` with `Restart=on-failure`, so it starts on
session start; manage it like any user service:

    systemctl --user status browser-proxy-windows
    systemctl --user start browser-proxy-windows

Lifecycle: the proxy listens on `3333`, lazily launches Windows Chrome with
`--remote-debugging-port=9222` on the first CDP request, tracks active
connections, and stops that Chrome after `IDLE_TIMEOUT` seconds of inactivity.
It owns exactly one Chrome, identified by a dedicated
`--user-data-dir=C:\Users\Public\Hermes\ChromeProfile` marker, and never touches
the captain's browsing Chrome. Before launching it checks - under a lock - for an
existing Chrome with that marker or already on port 9222 and reuses it, so there
is never more than one remote-debugging Chrome.

Two Chrome/Windows facts matter here and shape the design:

- **Chrome 152 removed `--remote-debugging-address`.** The flag is gone from
  `chrome.dll` (only `remote-debugging-port`/`remote-debugging-pipe`/
  `remote-debugging-targets` remain), so Chrome always binds its DevTools HTTP
  server to `127.0.0.1` and ignores `0.0.0.0`. WSL2 cannot reach Windows's
  loopback. The `--remote-debugging-address=0.0.0.0` flag is still passed (a
  harmless no-op here, useful on older Chrome), but it is not what makes the
  connection work.
- **WSL2 NAT inbound is firewalled.** Windows Firewall (Public profile) drops
  WSL->Windows inbound connections, and `netsh portproxy` needs elevation the
  interop user does not have. So the proxy never dials the WSL gateway.

Instead the proxy drives a small Windows-side helper (launched via
`powershell.exe`) that makes an *outbound* connection back into WSL over WSL2's
localhost forwarding and bridges it to Chrome's `127.0.0.1:9222`. The helper is
embedded in the proxy script (an `Add-Type` C# socket bridge) and is spawned
detached per CDP connection. The WSL gateway IP is still resolved at runtime,
but for diagnostics only; nothing in the data path hardcodes it.

Because the proxy runs directly on the WSL host (not inside a container), it
has the WSL interop surface available natively - `/mnt/c` (the Windows drive),
`/init` (the binfmt interpreter), and `/run/WSL` (the interop sockets) - so
`powershell.exe` execs directly without any bind mounts.

### Control API: show / hide the managed Chrome window

The proxy also listens on a loopback-only control port (`CONTROL_PORT`, default
`3335`) that lets the agent show or hide the managed Chrome window on demand
(via Win32 `ShowWindow`, scoped to the managed Chrome's process only - never
the captain's Chrome):

```
POST http://localhost:3335/hide    # hide the managed Chrome window(s)
POST http://localhost:3335/show    # show the managed Chrome window(s)
GET  http://localhost:3335/status  # {"chrome": "OURS|FOREIGN|NONE|...", "visible": "VISIBLE|HIDDEN|NOT_RUNNING"}
```

- `POST /hide` / `POST /show` return `200` with `HIDDEN <n>` / `SHOWN <n>`
  (`<n>` is the number of top-level windows toggled), or `404 NOT_RUNNING` when
the managed Chrome is not running.
- `GET /status` reports the lifecycle state and window visibility.

Show/hide does not start or stop Chrome, so the single-instance and idle-stop
invariants are unchanged. The window search targets only the Chrome browser
process whose command line carries the `--user-data-dir` marker and no
`--type=` child flag, so the captain's browsing Chrome is never affected.
## Hermes agent (wsl)

For the `wsl` host only: installs the Nous Research
[Hermes Agent](https://hermes-agent.nousresearch.com) gateway and materializes
a **generic, self-contained** Hermes home (browser + Windows-desktop operator)
driving Windows Chrome through the CDP proxy on `http://localhost:3333` (see
the PR that adds `modules/dev/browser-proxy-windows.nix`). It depends on no
private external clone and no SSH to `alps`: every piece of its home is
generated by Nix or vendored in this repo. These modules are imported only by
`hosts/wsl/configuration.nix` - deliberately not the shared `modules/dev` list,
because the laptop/server hosts run no Hermes agent and no WSL interop:

- `modules/dev/hermes-agent.nix` - the engine. A pinned `uv sync` of
  `github:NousResearch/hermes-agent` into `~/.local/share/hermes-agent`, with
  the `hermes` CLI symlinked into `~/.local/bin`. Pin: tag `v1.1.2`
  (revision `d8778557d325ba4ad5c7da02ec9717c7e7b72e66`) - the
  same base the joy-stack container image builds from, so both instances run one
  release. Upstream's own flake packaging (uv2nix + npm-built TUI/web) is not
  adopted: it drags in five extra flake inputs and, with no public binary
  cache, multi-hour from-source builds on a fresh host - this repo's
  install-at-activation convention (see `firstmate.nix`, `herdr.nix`) is the
  smaller, consistent fit. On the `wsl` host this module also registers the
  Cua desktop driver as a Hermes MCP server (`hermesAgent.cuaDriver`) - see
  "Hermes desktop control (Cua driver)". `hermes mcp serve` (Hermes as a
  stdio MCP server, no transport flags) still exists as an entrypoint but
  nothing in this repo registers it.
- `modules/dev/hermes-home.nix` - the curated home. Materializes `~/.hermes`
  (the `HERMES_HOME`) from repo-owned content only: a minimal `config.yaml`
  seed (provider/model, `web.search_backend: ddgs`, `browser.cdp_url`), the
  repo-tracked orchestrator `SOUL.md`, the domain-expert SOUL template at
  `~/.hermes/templates/domain-expert-SOUL.md`, the vendored `~/.hermes/bin`
  pass helpers, and real `skills/` + `plugins/` dirs. No clone, no SSH, no
  `alps`. The alps full brain is a separate module
  (`modules/dev/joy-brain.nix`, see "What is deliberately NOT vendored" below)
  that the wsl host does not import.
- `modules/dev/hermes-expert-new.nix` - packages `hermes-expert-new`, the
  deterministic profile-provisioning helper the orchestrator runs to create a
  domain expert. See "Orchestrator + domain-expert fleet (wsl)".
- `modules/dev/hermes-gateway.nix` - the `hermes-gateway` systemd `--user`
  unit. It hosts the kanban dispatcher, so the fleet can actually drain the
  board. See "Orchestrator + domain-expert fleet (wsl)".

### Browser wiring

Hermes treats `{HERMES_HOME}/config.yaml` as optional per-user state (its own
first runtime persist creates it from defaults when absent).
`modules/dev/hermes-home.nix` therefore seeds `~/.hermes/config.yaml` on first
activation from a minimal config - provider/model, `web.search_backend: ddgs`,
and this override - and deep-merges this override into it on every activation
(the alps full brain does the same from its clone's own `config.yaml` when it
carries one):

```yaml
browser:
  cdp_url: "http://localhost:3333"
```

That is the stable contract the Windows-Chrome CDP proxy exposes (see the
proxy's own README section). The merge only forces `browser.cdp_url`; every
other config key - the seed's provider/web settings plus Hermes's runtime edits
via `hermes config set` / the TUI - is preserved.

### Skills: a purpose-built set, vendored in this repo

The curated wsl instance no longer borrows any skills from joy-brain - it
fetches no clone at all (see the `hermes-home.nix` note above). It runs a
small, purpose-built, [AXI](https://axi.md/)-shaped set tailored to the
delegated-orchestrator/expert role, **vendored in this repo** under
`modules/dev/hermes-skills/<skill>/SKILL.md` (same posture as
`modules/dev/hermes-soul.md`) and symlinked into `~/.hermes/skills/` by
`modules/dev/hermes-skills.nix`:

| Skill | Purpose |
| --- | --- |
| `axi-authoring` | The spec for building a missing capability as a reusable AXI artifact (an executable CLI, a Hermes plugin, and/or a skill): the 10 AXI principles, where each artifact kind lives, and the build -> validate -> use -> refine loop. Loaded when a task needs a capability that does not exist yet. |
| `browse` | Drive the captain's real Windows Chrome for authenticated web tasks via the `hermes-browse` wrapper (the `chrome-devtools-axi` CLI over the CDP proxy); curl-vs-browser routing; automatic proxy warm-up; verify-each-step discipline; stop points. Searches go through the native `web_search` tool (keyless `web-ddgs` backend), not Chrome. |
| `web-login` | Zero-exposure credential/OTP entry into a browser form - the secret is read from `pass` internally, never through a tool parameter. Owns the entire login surface. |
| `pass-access` | Safe `pass` store access - find / ls / inspect / otp / doctor - metadata only, the secret never reaches stdout. |
| `operate-desktop` | Guide (no CLI) for operating the Windows desktop through the raw `cua-driver` MCP tools with an observe -> act -> verify loop. On `wsl` the native `computer_use` wrapper cannot run (no X11 client lib), so these MCP tools are the working surface. When the agent learns an app it saves an `operate-<app>` skill of its own in the writable `~/.hermes/skills/`. |
| `recover-blocked-page` | Recover a 403/429/paywall/WAF page via the archive ladder (Wayback -> archive.today -> reader -> API pivot -> browser), with provenance. Ships the `recover-page` wrapper. |
| `delegated-task` | The operating contract as a checklist - scope pre-flight, the irreversible-action gate, secret hygiene, outcome-report format. |

The set is the shared **base capability set**: every domain-expert profile sees it
read-only through `skills.external_dirs` (see "Orchestrator + domain-expert fleet
(wsl)"), and its `SOUL.md`/CLIs define the AXI shape new artifacts follow.

Skill discovery needs **no** trust/enable step: Hermes scans
`~/.hermes/skills/` recursively and any dir with a `SKILL.md` registers as a
"local" skill (`hermes skills list`, source `local`). `hermes skills trust` is
only for repo-local project skills (`./.hermes/skills` in a git checkout).

Native toolsets stay enabled: Hermes's built-in `browser_*` tools remain as a
fallback behind `browse`. Native `computer_use` also stays enabled, but on the
`wsl` host it cannot actually run (it needs an X11 client library absent on
NixOS-WSL), so `operate-desktop` drives the raw `cua-driver` MCP tools directly
and the wrapper is only a no-op fallback (captain decisions, 2026-09-09).

`pass-access`'s `pass-axi` CLI is packaged by `hermes-skills.nix`
(`pkgs.writeShellApplication`, on PATH) and reads the captain's real store at
`~/.password-store`. It is metadata-only by construction - there is no
`show`/`get`/`cat`; `inspect` and `otp` decrypt only through the
`~/.hermes/bin` helpers plus the `pass-otp` extension, and `doctor` prints a
GPG/env/`.gpg-id`/secret-key/decrypt-probe pass-fail matrix. Those helpers
(`pass-to`, `pass-inspect`, `pass-env`) are vendored byte-for-byte from the
private clone's `scripts/` into `modules/dev/hermes-bin/` and materialized into
`~/.hermes/bin/` by `modules/dev/hermes-home.nix` - so `pass-axi inspect`/`otp`
and `hermes-web-login` work with no clone present. The `web-login`
(`hermes-web-login`) and `browse` (`hermes-browse`) CLIs are packaged the same
way. `hermes-browse` is a thin launcher: it points `chrome-devtools-axi` at the
CDP proxy, does the cold-start warm-up (`POST :3335/show`, poll
`:3333/json/version`), and retries once on a lost target - `chrome-devtools-axi`
itself is resolved from PATH (npm global, pinned by
`modules/dev/agent-cli-tools.nix`), never installed by the wrapper. Standalone
web search is the native `web_search` tool: `modules/dev/hermes-agent.nix`
installs `ddgs` into the Hermes venv and enables the keyless `web-ddgs` backend
(`web-brave-free` is bundled but needs an API key, so it stays disabled).
`recover-blocked-page` ships its `recover-page` wrapper too (a thin output
reshaper over the byte-identical, vendored Hermes-core `recover_page.py`), so
every skill in the set now has its CLI - there are no remaining follow-up
wrappers.

The alps full brain (`hosts/hermes`) is unaffected - `modules/dev/joy-brain.nix`
still symlinks that clone's entire skill tree, and the wsl host does not import
it.

### SOUL: the orchestrator role + the domain-expert template (wsl)

The curated wsl instance does not run the private brain's persona. Its
default-profile `SOUL.md` is tracked in this repo at `modules/dev/hermes-soul.md`
and re-pinned to `~/.hermes/SOUL.md` on every activation (rendered through the
`hermesGuardrails.*` tunables - see "Fleet guardrails" below). It is the captain's
**orchestrator**: intake a task, classify its domain, delegate to an existing
domain-expert profile through the kanban board, own the design/intake decisions,
and **never execute the domain work itself**. When no existing expert fits, it
does not create one on its own initiative: it proposes one to three candidate
profiles (name, domain, scope) - sized broadly for a whole capability domain,
not a task-specific sliver - with a recommendation, waits for the captain's
choice, and only then creates the agreed expert. An existing broad expert that
plausibly covers a task is delegated to, never displaced by a narrow one. It also expects
experts to *build* capability - it can dispatch an
"author an AXI" card when a task needs a tool the fleet does not have. The full
brain (alps) is unaffected - it keeps joy-brain's own `SOUL.md`.

The repo also tracks the **domain-expert SOUL template** at
`modules/dev/hermes-expert-soul.md`, materialized to
`~/.hermes/templates/domain-expert-SOUL.md` (rendered the same way).
`hermes-expert-new` stamps it onto each new expert (substituting name / domain /
scope), so the delegated-worker contract lives in one reviewable file.

### Orchestrator + domain-expert fleet (wsl)

The default profile is the orchestrator; each domain expert is a separate Hermes
profile (`~/.hermes/profiles/<name>/`), created at runtime once the captain has
agreed on the proposed domain and scope. Nothing about this
needs new orchestration code - it is built on Hermes primitives (captain
decisions 2026-09-09, `data/hermes-orchestrator-design/report.md`):

- **The board** is `hermes kanban` (SQLite, `~/.hermes/kanban.db`). The
  orchestrator creates cards with a named `assignee`; the dispatcher promotes
  dependency-satisfied cards and spawns `hermes -p <assignee>` workers.
- **Kanban enablement is declarative.** `modules/dev/hermes-home.nix`
  deep-merges an orchestrator override into `~/.hermes/config.yaml` on every
  activation: both `toolsets` and `platform_toolsets.cli` name `kanban` (the
  engine's two-key gate - otherwise the kanban tools stay hidden), the CLI
toolset list is restricted to `kanban, terminal, file, skills, memory, web`
(so the orchestrator keeps only what it needs to classify, provision, and route),
`kanban.auto_decompose: false` (routing stays with the orchestrator), and
`kanban.max_in_progress_per_profile: 1` (decision #8 - one worker per expert
profile, so two workers never write one memory).
- **The gateway unit is the dispatcher's host.**
  `modules/dev/hermes-gateway.nix` declares a `hermes-gateway` systemd `--user`
  service (`hermes gateway run --external-supervisor`). The kanban dispatcher
  runs inside the gateway (`kanban.dispatch_in_gateway` defaults true), so
  without the unit ready cards never spawn workers. It is a plain user service
  like `browser-proxy-windows`; `hermes` recognizes it as its own unit.
- **`hermes-expert-new` provisions an expert deterministically.**
  `modules/dev/hermes-expert-new.nix` packages the repo-tracked helper
  (`modules/dev/hermes-expert-new`, usage in its `--help`): it runs
  `hermes profile create <name> --clone --no-alias --description ...`, then
  removes the cloned orchestrator `toolsets`/`platform_toolsets` gate, points
  `skills.external_dirs` at the shared `~/.hermes/skills`, empties the cloned
  local skills dir, clears the cloned orchestrator memory, disables the
  credential skills unless `--with-credentials` is passed (decision #6), stamps
  `SOUL.md` from the template, and copies + enables the repo base plugins
  (`pass-enforcement` + `guardrails`; `--clone` does not copy plugins). It
  refuses a bad name or an existing profile; `--force` recreates one (wipes its
  memory and learned skills). `--sync-plugins <name>|--all` is the idempotent
  fix path that copies + enables the base plugins on an expert profile created
  before a plugin existed.
- **Built artifacts are the expert's own runtime state, not Nix state.**
  Experts are self-contained: a CLI/plugin/skill an expert builds lives in that
expert's own writable area (its profile's `skills/` and `plugins/`, or a
  writable PATH dir such as `~/.local/bin` for a tool) and is **not** shared
  through any fleet-wide registry or catalog. The shared Nix base skills stay
  read-only symlinks. A rebuilt host (or a deleted profile) loses runtime-created
  experts, their memory, and their learned skills; the base set survives.

### Fleet guardrails (wsl)

The captain's rules after the 2026-09-10 live incident (an expert ground for ~44
minutes driving the captain's live Lightroom UI - 5,016 log lines, 25 window
raises, 16 patch rounds - with no interim report) are enforced across the fleet
by `modules/dev/hermes-guardrails.nix`. A prose-only first pass then failed a
second time, when the dispatcher reclaimed an orphaned card and the same expert
treated the orchestrator-authored card as authorization, so rule 1 is now
structural:

1. **Live-app control is default-deny, and only the CAPTAIN authorizes it.**
   The default is read-only verification from a snapshot (a copy of the catalog
   / state) or an off-screen capture. Raise / `bring_to_front` / focus / click /
   type / key / scroll / drag is **structurally blocked** by the `guardrails`
   plugin unless the current task carries an explicit, unexpired **captain**
   grant: `hermes-live-app-authorize grant --task <id>`.
   **An orchestrator-authored card is never authorization** - not a body naming
   the app and the action, and not the expert's own judgment. The block covers
   the cua-driver MCP tools, the native `computer_use` action set, the
   `browser_*` toolset, and the mutating `hermes-browse` / `chrome-devtools-axi`
   subcommands; read-only capture stays open. Carried structurally by the
   plugin and in prose by `hermes-soul.md`, the expert SOUL template, and the
   `operate-desktop` / `browse` / `delegated-task` skills.
2. **UI work is serialized fleet-wide.** A visible/focused desktop is one
   shared resource. `hermes-desktop-lock` (packaged by the module) is a
   TTL-based advisory lock at `$HERMES_HOME/run/desktop.lock`, shared by every
   expert profile because they all run as the same unix user. A live-app card
   acquires it before driving the desktop, renews it each heartbeat, and
   releases it when done - including on failure. A dead holder's lock expires
   and is reclaimed.
3. **Bounded execution, heartbeat, loop detection.** The orchestrator puts
   `max_runtime_seconds` on every card; the `guardrails` Hermes plugin
   (below) injects the fleet default into any `kanban_create` that omits it, so
   a card can never be dispatched unbounded. The dispatcher's hard stop
   (SIGTERM/SIGKILL + `timed_out` event) is the backstop. Experts must post a
   `kanban_heartbeat`/`kanban_comment` at the heartbeat interval, and hard-stop
   and report after `retry_bound` identical retries without measurable progress.

Every tunable lives in the `hermesGuardrails.*` home-manager options
(`modules/dev/hermes-guardrails.nix`; defaults `run_budget_seconds` 1800,
`heartbeat_seconds` 300, `retry_bound` 3, `desktop_lock_ttl_seconds` 1800,
`liveAppGrantTtlSeconds` 7200). The module renders the SOULs and shared skills
through those values, writes `~/.hermes/guardrails.yaml`, and packages three
CLIs:

- `hermes-guardrails show|values|budget-seconds|heartbeat-seconds|retry-bound|lock-path|live-app-auth-dir`
  prints the effective tunables (the SOULs and skills tell agents to read the
  values from here instead of hardcoding them).
- `hermes-desktop-lock status|acquire|renew|release|run` is the fleet-wide
  live-desktop lock.
- `hermes-live-app-authorize grant|revoke|list|check|show` is the **captain-only**
  per-task live-app grant the plugin verifies. Grants live at
  `$HERMES_HOME/live-app-authorization/<task>.grant`, are time-bounded, and can
  be scoped with `--surfaces desktop,browser`. Agents must never run it or write
  that directory by any other means.

`nix build .#nixosConfigurations.wsl.config.system.build.toplevel` builds the
whole wired stack; the alps full brain is unaffected (it does not import this
module).

### Plugins: `pass-enforcement` and `guardrails` (wsl)

`modules/dev/hermes-plugins.nix` vendors native Hermes plugins under
`modules/dev/hermes-plugins/<name>/` and materializes them into
`~/.hermes/plugins/`. Two ship today, both `pre_tool_call` hooks.

**`pass-enforcement`** structurally blocks the secret-dumping `pass` forms -
`pass show <path>` and a bare `pass <path>` (which `pass` treats as show),
including the `-c`/`-q` variants and forms reached through a pipe, `sudo`/env
prefix, or `bash -c` - in the `terminal` toolset. This is defense-in-depth for
the `pass-access` / `web-login` design: even outside the sanctioned `pass-axi`
and `hermes-web-login` paths, the operating agent cannot dump a stored secret
to stdout / the transcript. The block message points the agent at
`pass-axi inspect <path>` (metadata) or `hermes-web-login <path>` (into a form).
It is deliberately precise - `pass-axi`/`pass-to`/`pass-env`,
`pass otp|ls|find|grep|insert|edit|git|init`, `hermes-web-login`, `recover-page`
and unrelated commands that merely contain "pass" all still run.

**`guardrails`** is a `pre_tool_call` hook with two jobs. First, it enforces
**live-app default-deny**: the cua-driver MCP tools (allowlist of read-only
captures), the native `computer_use` action set (open `capture` / `list_*` /
`wait`, everything else denied), the `browser_*` toolset, and the mutating
`hermes-browse` / `chrome-devtools-axi` subcommands are blocked unless the
current task (`HERMES_KANBAN_TASK`) has an unexpired captain grant at
`$HERMES_HOME/live-app-authorization/<task>.grant`. An orchestrator-authored
card is deliberately not authorization; the block message tells the expert to
`kanban_block` and route the decision to the captain. Second, it is the
mechanical half of the run-budget rule: it injects the fleet default
`max_runtime_seconds` into a `kanban_create` that did not set a usable positive
value (an explicit value always wins). Hermes has no board-level default for the
dispatcher's hard-stop cap, so this is what makes "no unbounded card" true even
when the orchestrator forgets the field.

Both plugins must be present in the profile that executes the tool call, so
`hermes-expert-new` copies them into every new expert and
`hermes-expert-new --sync-plugins <name>|--all` adds them to an existing one
(the live incident left `photo-book-curator` without `guardrails`).

Unlike skills, plugins are opt-in: the activation also runs
`hermes plugins enable <name> --no-allow-tool-override` for each (idempotent,
warn-not-die). `modules/dev/hermes-home.nix` creates `~/.hermes/plugins` as a
real directory, so this repo's plugins are symlinked straight in. Validate a
plugin dir with `hermes plugins doctor modules/dev/hermes-plugins/<name>`.
The alps full brain does not import this module.

### What is deliberately NOT vendored

No private joy-brain content is committed to this repo. On the `wsl` host the
curated Hermes home is fully self-contained and imports no clone at all - the
config is synthesized by `modules/dev/hermes-home.nix`, the `~/.hermes/bin`
pass helpers and the `SOUL.md` are vendored here, and the skills/plugins are
the repo-tracked sets described above. On the alps full brain,
`modules/dev/joy-brain.nix` still clones the private
`ssh://git@alps:2222/babbarc/joy-brain.git` at activation into
`~/.local/share/joy-brain` (pin: commit
`c05472776a387aca23893afe0044816258a7f93c`, the `joyBrainRev` constant) and
materializes the full `~/.hermes` from it - same posture as `~/.firstmate` in
`modules/dev/firstmate.nix`. Its private content is never copied into this
repo:

- `memory/` (personal memory) and `memories/`
- `contacts/` (private contact database)
- `profiles/` (named profiles)
- its `plugins/` (e.g. `approval-gates`) - the wsl path does not carry them
- its `bin/` and `scripts/` - the `pass-*` helpers are vendored byte-for-byte
  under `modules/dev/hermes-bin/` (see the pass-access note above), and the
  `cdp-*.py` browser helpers are **not** used on wsl: the vendored `hermes-browse`
  drives `chrome-devtools-axi` over the CDP proxy instead
- its `config.yaml` and `SOUL.md` - the wsl path synthesizes its own config
  (`modules/dev/hermes-home.nix`) and pins the repo-tracked
  `modules/dev/hermes-soul.md`
- its `skills/` tree - the wsl path runs the repo-vendored set instead (see
  "Skills: a purpose-built set" above)

### MCP servers

On the `wsl` host the `config.yaml` seed declares no MCP servers. The one the
instance genuinely uses - the Cua desktop driver - is registered at activation
by `modules/dev/hermes-agent.nix` (`hermesAgent.cuaDriver`, wsl-only), which
merges the `mcp_servers.cua-driver` entry into the seeded file.

On the alps full brain the MCP servers come from the clone's own
`config.yaml`. joy-brain declares none since it dropped the qmd search
sidecar, and nothing in this repo runs a qmd server. Declaring MCP servers in
Nix (the upstream module's `mcpServers` option) is also out of scope; the
browser/`chrome-devtools-axi` path is the CDP proxy, not an MCP server.

## Deploying to a new machine

`setup.sh` (install) builds, activates, and applies chezmoi;
`setup.sh update` (see "Updating a machine") keeps them current. Everything
below is per-machine or out-of-band - it is not in the flake and `setup.sh`
cannot do it for you:

1. **Per-machine env** - `~/.config/dotfiles/env`. `setup.sh` writes it,
   prompting only the keys the role needs (`env.example` documents them
   all). On `wsl` it auto-detects `DOTFILES_WINDOWS_USER` over WSL interop.
2. **agenix identity** - on `laptop`/`server`, generate the passphrase-less
   `~/.ssh/id_agenix` keypair once and add its `.pub` to `secrets.nix`
   (see "Secrets"). `wsl` uses the NixOS host key and needs nothing here.
3. **SSH access to the private Gitea on `alps`** (`ssh://git@alps:2222`) -
   `hermes` (alps) only: `modules/dev/joy-brain.nix` clones
   `babbarc/joy-brain.git` from it at activation. Add this machine's key to
   that Gitea account and confirm `ssh -p 2222 git@alps` works. The `wsl`
   host needs nothing here - its Hermes home is repo-owned.
4. **GPG + `pass`** - import the captain's GPG private key
   (`gpg --import`) and clone the `pass` store to `~/.password-store`
   (`setup.sh` prompts for its remote URL). Needed by `pass-git-sync` and,
   on `wsl`, the `pass-access` / `web-login` Hermes skills.
5. **`gh auth login`** - GitHub CLI auth for `gh` / `gh-axi`. Git identity
   is nix-managed: `setup.sh` prompts for your name and email
   (`DOTFILES_USERNAME`/`DOTFILES_USER_EMAIL`) and records them in
   `~/.config/dotfiles/env`, and `modules/dev/git.nix`'s activation applies
   them (`git config --global user.name`/`user.email`) on every
   install/switch. `gh auth setup-git` (run automatically by `gh auth
   login`, or standalone) installs its credential helper into that same
   `~/.config/git/config` file - independent of, and unaffected by, the
   identity activation.
6. **Hermes provider auth** (`wsl` only) - after the first rebuild, give
   the Hermes agent its model-provider credentials (`hermes` config / the
   provider's own login); the engine installs declaratively but ships no
   keys. The default-profile credentials are inherited by every expert the
   orchestrator creates (its config and `.env` are what `--clone` copies).
   The `hermes-gateway` user unit starts with the session and hosts the
   kanban dispatcher; check it with `systemctl --user status hermes-gateway`.
7. **Windows side** (`wsl` only, run from Windows, not WSL):
   - a working Windows **Chrome** install for the CDP proxy
     (`browser-proxy-windows` drives the captain's real Chrome);
   - `cua-driver-bootstrap.ps1` once from Windows PowerShell to install
     the Cua desktop driver (per-user, no admin) - see "Hermes desktop
     control (Cua driver)".
8. **System build tools** (`laptop`/`server` only) - run
   `sudo pacman -S --needed base-devel python cmake`
   (`pacman -Q gcc python cmake` checks for them). These hosts get no C
   compiler, python3 or cmake from nix (`devToolchains.owner = "system"`),
   and Neovim needs the compiler to build its tree-sitter parsers.

## Validating changes

Pure evaluation is the extent of what an agent session here can itself
verify, and what any change should be re-checked against before merging:

```sh
nix build .#homeConfigurations.laptop.activationPackage --no-link
nix build .#homeConfigurations.server.activationPackage --no-link
nix build .#homeConfigurations.hermes.activationPackage --no-link
nix build .#nixosConfigurations.wsl.config.system.build.toplevel --no-link
nix flake check .
```

Flakes only see git-tracked files, so `git add` (even just `-N` to
stage-track a new file) before running any of the above, or evaluation
fails with "not tracked by Git" on anything newly created.

## Repo layout

```
flake.nix, flake.lock   flake definition: inputs, per-host outputs
hosts/                  per-host entry points (laptop, server, wsl)
modules/                shared home-manager modules (dev tooling, gpg-agent,
                         desktop apps, etc.)
containers/systemd/     vendored infra config (browser-proxy-firstmate),
                         permanently nix-owned - not a personal dotfile
secrets.nix             agenix secret -> public-key mapping
*.age                   agenix-encrypted secret files (committed, encrypted)
gpg-keys/               public GPG key material imported on activation
env.example             template for the per-machine ~/.config/dotfiles/env
setup.sh                install + update entry point (see "Bootstrap" and
                         "Updating a machine" above)
cua-driver-bootstrap.ps1   Windows-side one-time setup for the Hermes Cua desktop driver
patches/                local patches applied to inputs, if any
```

See `AGENTS.md` for build/validate commands, architecture notes, and
sharp-edge details behind each of the above (agenix identity, chezmoi
split, session-secret/SSH-agent wiring, and more).
