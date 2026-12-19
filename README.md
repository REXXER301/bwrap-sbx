# bwrap-sbx

Minimal bubblewrap sandbox rooted at your project directory. Built for AI coding agents
(Claude Code, Codex, Warp, pi), but works for pretty much anything. Supports Linux and Windows over WSL2.

```bash
cd ~/projects/foo
sbx -- claude          # the agent can write to foo and nowhere else
```
Besides foo, the host's `/usr` and `/etc` are mounted read-only, so the host's programs,
libraries and certificates work inside without installing anything. Your home directory,
other drives and host processes are not visible. The network is shared unless you pass
`--offline`.

> [!WARNING]
> **Not a security guarantee.** sbx reduces the risk of agents
> and untrusted code, but it is **not** a full VM. See [threat model](#threat-model).

Minimal overhead with one bash script: no daemon, image or root.

## What it does

`sbx` starts a command in fresh Linux namespaces (user, mount, pid, network, ipc, uts) with
an empty root filesystem, then adds exactly these mounts. Anything not listed, such as
`/home`, `/root`, `/mnt` (e.g. Windows drives on WSL), `/media` or `/opt`, does not exist inside:

| Path inside | What it is |
|---|---|
| project dir (real host path) | host folder, **read-write**, the only writable host path |
| `/usr`, `/etc` | host folders, read-only (not copies: readable files in them can be read) |
| `/run/systemd/resolve`, resolv.conf target | host DNS config, read-only, online mode only |
| `/`, `/tmp`, `/run`, `/var`, `/dev/shm` | new empty tmpfs, discarded on exit |
| `/dev` | new tmpfs with only `null`, `zero`, `full`, `random`, `urandom`, `tty`, a private `pts` |
| `/proc` | new procfs: only the sandbox's own processes. Host-wide kernel info such as `/proc/cpuinfo` stays readable. |
| `/bin`, `/lib`, `/lib64`, `/sbin` | symlinks into `/usr` |
| `$HOME` | `project/.sbx-home`, part of the project (sbx puts a `.gitignore` in it, so git skips it) |
| GPU devices | `/dev/nvidia*`, `/dev/dri`, `/dev/dxg` (WSL), only with `--gpu` |
| extra host folders | only with `--ro PATH`, read-only, at their real path |
| `~/.claude.json`, `~/.claude/.credentials.json` | host files, **read-write**, only with `--share-auth` |
| `/opt/claude/bin/claude` | host binary, read-only, only with `--host-claude` |

- **The environment is cleared.** Only `TERM`, `LANG`, `COLORTERM` and what sbx sets itself
  get through. API keys too must be passed explicitly: `SBX_ENV="ANTHROPIC_API_KEY HF_TOKEN"`.
- **No git identity or GitHub login.** `~/.gitconfig`, SSH keys and `gh` tokens stay
  outside, on purpose: an agent shouldn't get access to your whole GitHub account. Commits inside need
  an author (the default agent instructions say to reuse the last commit's), and you push
  from the host.
- **No telemetry by default.** Telemetry, error reporting and feedback prompts are off for
  Claude Code, Codex, Warp, pi and common tools (`DO_NOT_TRACK=1`). Auto-updates stay on.
  `SBX_TELEMETRY=1` allows telemetry. Details: [docs/agents.md](docs/agents.md#telemetry-off-by-default).
- **Network:** by default the sandbox shares the host network. `--offline` removes the
  network entirely, apart from one bridged local model endpoint (llama.cpp on
  `127.0.0.1:8001`).
- **Host abstract unix sockets blocked:** on Linux 6.12+ sbx uses Landlock so that code
  inside can't connect to the host's abstract unix sockets, such as an X11 display, even
  though it shares the network.
- **Published ports:** `--offline --publish 8188` lets connections *in* to one port, while
  code inside still can't open connections out.
- **Real paths:** the project keeps its host path, so a `.venv` made inside still works
  outside.

Check it yourself: `sbx -- cat /proc/self/mountinfo` lists every mount.

## Install

Requirements: `bubblewrap`, plus `socat` for `--offline`/`--publish`, plus `nodejs`/`npm`
for pi and Codex. `perl` (almost always installed) and Linux 6.12+ let sbx block the host's
abstract unix sockets; see [threat model](#what-this-does-not-protect-against). The script is bash but works from any shell. The interactive shell inside
follows your login shell (fish, zsh, bash), or set `SBX_SHELL`.

```bash
install -Dm755 sbx ~/.local/bin/sbx
```

Platform guides with verification steps:

- **Linux edition** (developed on CachyOS/Arch): [docs/cachyos.md](docs/cachyos.md)
- **WSL2** (Ubuntu 24.04, Arch): [docs/wsl2.md](docs/wsl2.md)
- **Windows quick start:** download `sbx-windows-<version>.zip` from the
  [latest release](https://github.com/REXXER301/bwrap-sbx/releases/latest) and run
  `quickstart.cmd`. See [windows/README.md](windows/README.md)

The same script runs on both. It detects WSL and adds `/dev/dxg` for the GPU and the DNS
symlink fix where needed.

## Usage

```bash
sbx                                  # interactive shell, prompt shows (sbx)
sbx -- CMD ARGS...                   # run anything
sbx --help
```

| Option | Effect |
|---|---|
| `--offline` | No network namespace; llama.cpp still reachable at `127.0.0.1:$port` |
| `--port N` | Local model port (default `8001`) |
| `--gpu` | Expose `/dev/nvidia*`, `/dev/dri`, `/dev/dxg` (WSL) |
| `--ro PATH` | Share a host folder read-only at its real path (repeatable) |
| `--publish [ADDR:]PORT` | With `--offline`: make one sandbox port reachable from outside |
| `--allow CIDR` | Only these clients may connect to published ports |
| `--no-userns` | Code inside can't create nested namespaces (not for claude/codex) |
| `--share-auth` | Claude Code: bind the host login files read-write (see below) |
| `--host-claude` | Claude Code: use the host binary read-only, install nothing |

## Coding agents

The first run installs the agent into the project's `.sbx-home`, writes a minimal config,
and launches it. Later runs just launch it. Delete `.sbx-home` to start over.

```bash
sbx -- pi                            # local model via llama.cpp, config auto-detected
sbx --offline -- pi                  # same, no internet at all
sbx -- claude                        # Claude Code, its own bash sandbox enabled
sbx -- claude --dangerously-skip-permissions
sbx -- codex login --device-auth     # once per project
sbx -- codex
SBX_ENV="WARP_API_KEY" sbx -- warp   # Warp Agent CLI, logged in with an API key
```

- Logins are **per project**, because `$HOME` is per project.
- Claude Code and Codex nest their own bubblewrap sandbox inside sbx. This works because
  sbx mounts an unmasked `/proc`.
- `~/.config/sbx/AGENTS.md` on the host, if present, is copied into each new project as the
  agents' user-level `CLAUDE.md` / `AGENTS.md`. Otherwise a one-line default is written.

Details, generated configs, telemetry and disk use: [docs/agents.md](docs/agents.md).

## Other software (e.g. ComfyUI)

sbx should work for pretty much anything. For software that runs code you do not trust, install online
and then run using the offline flag, with only the web UI published:

```bash
sbx --offline --gpu --no-userns --ro ~/models --publish 8188 -- .venv/bin/python main.py
```

Full walkthrough, including LAN exposure: [docs/wsl2.md § 6](docs/wsl2.md#6-web-uis-with-untrusted-code-eg-comfyui).

## Threat model

There are two different cases, with different settings:

| | Coding agents | Untrusted software (ComfyUI custom nodes, random repos) |
|---|---|---|
| Code | trusted, from the vendor | potentially hostile |
| Risk | unpredictable *actions*: `rm -rf`, editing the wrong files, prompt-injected commands | deliberate escape, data theft, persistence |
| Network | needed (API), so online | `--offline`, with only `--publish` for the UI |
| Nested userns | needed for the agent's own sandbox | `--no-userns` |
| Typical run | `sbx -- claude` | `sbx --offline --no-userns --publish 8188 -- …` |

For agents, sbx limits the potential damage to the project directory. For hostile code, it reduces the risk, but read the next section.

### What this does not protect against

- **Anything you run without `sbx`.** Only processes started through `sbx` (and their
  children) are sandboxed. Everything else runs with your full user rights, **including
  files created inside the sandbox**:
  - **Programs and scripts written in the project.** If you run `./build/app`, `python main.py`
    or `npm start` from a normal terminal, they are not sandboxed. Run them as
    `sbx -- ./build/app` instead.
  - **Files that other tools run automatically.** For example, git hooks in `.git/hooks` and
    settings in `.git/config` (`core.fsmonitor` runs a program on every `git status`),
    `.envrc` (direnv), `.vscode/tasks.json` / `settings.json`, `Makefile` and `package.json`
    scripts, a `.venv`'s `activate` script, and agent config such as the project's
    `.claude/settings.json` (hooks) and `.mcp.json`. Code inside the sandbox can write these, and
    they run outside the next time you use git, your editor or a shell in that folder. Review
    them before working on the project outside sbx, or open it in your editor's restricted
    mode (VS Code: Workspace Trust).
  - **On WSL:** Windows programs (`.exe`, `.bat`, `.ps1`, …) can't start inside sbx, but if
    you open one that sbx wrote from a normal WSL shell or from Explorer, it runs as a normal
    Windows program. The WSL distro itself can also read and write all of `C:`. See
    [docs/wsl2.md § What runs where](docs/wsl2.md#what-runs-where).
- **The project directory itself.** `rm -rf .` inside deletes your work. Use git, or
  snapshots.
- **Kernel and GPU-driver exploits.** This is a namespace boundary, not a VM. A kernel
  LPE, a user-namespace bug or a GPU-driver bug escapes it. `--gpu` exposes a large driver
  attack surface.
- **Anything over the network when online.** The online mode shares the host network: the
  internet, your LAN, and every service on the host's `127.0.0.1` (databases, dev servers,
  an unauthenticated Ollama). Only `--offline` has a hard network boundary.
- **Abstract unix sockets on older kernels.** Abstract unix sockets belong to the network
  namespace, so online the sandbox could reach the host's, even though it can't see their
  files. On an X11 desktop, and for X11 apps under Wayland (XWayland), that can mean
  recording keystrokes or typing into other windows, if the X server lets the user in by uid
  (`xhost` lists `SI:localuser:…`). Where Linux 6.12+ (Landlock ABI 6) and `perl` are
  available, sbx blocks these connections: processes inside can only reach abstract sockets
  created inside the sandbox. Otherwise sbx notes it once per project. It also refuses to
  run online if the D-Bus session bus listens on an abstract socket (`@/tmp/dbus-…` in
  `ss -xl`), since that bus can start programs outside the sandbox. `--offline` is never
  affected: it has its own network namespace.
- **Terminal input injection.** The sandbox shares your terminal. Where the kernel allows
  `TIOCSTI`, a program can push text into the terminal's input as if you had typed it, and
  your shell runs it outside the sandbox after `sbx` exits. sbx notes it once per project
  when this is possible. Check with `sysctl dev.tty.legacy_tiocsti`:
  - `0`: blocked, nothing to do.
  - `1`: allowed. Turn it off with
    `echo 'dev.tty.legacy_tiocsti = 0' | sudo tee /etc/sysctl.d/99-tiocsti.conf` and
    `sudo sysctl --system`.
  - No such key: a kernel older than 6.2, which always allows it. Start sbx in a new
    terminal with `exec sbx -- …`. That replaces the shell, so nothing is left to run the
    text, and the window closes when sbx exits.

  bwrap's `--new-session` would block it too, but it also detaches the terminal, which
  breaks Ctrl-Z and Ctrl-C for many programs, so sbx leaves it out.
- **JavaScript from web UIs.** A published UI's frontend runs in your browser, which is
  neither sandboxed nor offline. Malicious custom nodes can ship JS that sends out anything
  the page shows. Use a separate browser profile.
- **`--share-auth`.** It makes the host's `~/.claude.json` writable from inside. That file
  can define MCP servers, which later run *outside* the sandbox when you use `claude`
  normally. Only use it for agents you trust, never for untrusted software.
- **Reading system files in `/usr` and `/etc`.** The sandbox cannot change them, but it can
  read them as your own user would. Files only root can read, like `/etc/shadow`, stay
  unreadable. The ordinary system config in `/etc` (hostname, `/etc/fstab`, installed
  software) is visible, which is normally harmless. It only matters if a secret was put in a
  file everyone can read, e.g. an API key in `/etc/environment`. Move such secrets
  elsewhere or make the file root-only (`sudo chmod 600`).
- **Resource exhaustion.** There are no CPU or RAM limits. Wrap it in
  `systemd-run --user --scope -p MemoryMax=32G sbx -- …` if needed.

## Compared to alternatives

| Tool | Difference |
|---|---|
| **firejail** | setuid-root, profile-based, home directory visible by default; large policy surface. sbx is unprivileged and default-deny: home is invisible, only `$PWD` is writable. |
| **Anthropic sandbox runtime** (`srt`, used by Claude Code) | Sandboxes *each command* an agent runs, with a domain allowlist proxy. sbx sandboxes the *whole agent process* (including its config, MCP servers and login), and nests `srt`-style sandboxes inside. Use both. |
| **bubblejail / flatpak** | Desktop-app oriented, with persistent per-app profiles. sbx is per-directory and one command. |
| **Docker / Podman / devcontainers** | Separate userland image, overlay storage, ~1 s startup, the CUDA stack reproduced inside. sbx reuses the host `/usr` read-only, so the toolchain is already correct. |
| **VM / microVM** | Much stronger boundary (kernel exploits) at the cost of images, boot time and GPU passthrough. Use one for fully hostile code. |
| **This Project** | Significantly lower overhead than Docker, Podman and VM solutions: no image, no daemon, no root, while using the host's own tools. Easier than firejail profiles or a hand-written bwrap command, and very quick to set up and use: install one script, `cd` into a project, run `sbx`. The trade-off is a weaker isolation than a VM, and the host's `/usr` and `/etc` stay readable. |

## Status

Provided as-is. Issues and PRs are welcome, but there is no support commitment.

Developed with AI assistance, tested manually on CachyOS and WSL2 (Ubuntu 24.04) as well as with automated tests (see [tests](/tests)).

The tools sbx can download and run (Claude Code, Codex, Warp, pi) are third-party software
under their own licenses and terms.

## License

MIT, see [LICENSE](LICENSE).
