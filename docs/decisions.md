# Decisions

Short notes on choices that aren't obvious from the code.

## Auth and re

## Install

- **No installer script for Linux distros.** The dependencies are a few stable packages; a
  copy-paste block in the docs shows exactly what gets installed and needs no per-distro
  code. `sbx` checks for what it needs at runtime and says what's missing.
- **Windows gets a quick start script** (`windows/`), because it targets people new to
  WSL and Linux.

## Windows quick start

- **Own distro named `sbx`.** WSL is installed with `--no-distribution`, so there's no
  default Ubuntu. Ubuntu is only installed under that name, and existing distros are left
  alone.
- **No auto-start after a restart.** If WSL needs a restart, the script says so and the
  user runs it again. An autostart entry can show up at an unexpected login and looks
  like malware to antivirus software.
- **Linux user without password or sudo.** The login is locked, not empty. A WSL password
  wouldn't protect anything: the Windows user can always run `wsl -u root`, and `sudo`
  doesn't work inside the sandbox. Without sudo, programs running outside the sandbox
  can't become root through a guessed password.
- **Interop is turned off if the sandbox can start Windows programs.** The script tests
  this with `whoami.exe`. The distro exists only for sbx, so losing `code .` there is
  acceptable.
- **Re-running the script updates everything.** Each step checks what's already done.
- **Shipped as a release zip.** Pushing a `v*` tag runs the isolation suite, and only if it
  passes, CI publishes a GitHub release with `sbx-windows-<tag>.zip` and `SHA256SUMS`.
  The zip holds the quick start scripts and the tested `sbx` side by side, so the script
  installs that copy instead of whatever is on `main`. Tags with a `-` are prereleases.

## Claude Code login

- **One login per project, no shared host login.** The session lives in `.sbx-home` and
  refreshes itself, so it's one browser login per project, once. Sharing the host login
  would make `~/.claude.json` writable from inside, and the host's `claude` runs the MCP
  servers listed there outside the sandbox.
- **No partial copy of the host config.** Binding only the token file still shows the
  login screen. Skipping it means copying fields or setting undocumented flags, which can
  break with any update.
- **No sandbox home shared between projects.** One login would cover all projects, but a
  project could plant an MCP server that runs in every other project's sandbox.
- **API keys stay opt-in.** `SBX_ENV="ANTHROPIC_API_KEY"` avoids the login, but it's
  billed per token and every sandbox sees the same key.

## Warp login

- **API key instead of a keyring.** Warp keeps its login in the Secret Service keyring over
  D-Bus. sbx has neither, so `SBX_ENV="WARP_API_KEY"` is the supported login.
- **No keyring inside the sandbox for now.** A private keyring per project would work, but:
  - It adds no protection. It has to unlock without a password, and any process on its D-Bus
    can read every secret, so it's no stronger than a file in `.sbx-home`.
  - It needs a D-Bus daemon and a keyring service on every run, against the "no daemon" design.
    Which keyring is installed differs by distro and WSL, and some may try to open a window.
  - Online, the sandbox shares the host network namespace. An abstract unix socket for its
    D-Bus would be reachable from the host and other sandboxes, so other projects could read
    the login. It would need a path socket and a test for that.
  - Only Warp needs it today. `gh` and Codex fall back to files, Claude Code and pi use files.
- **Never the host keyring or session bus.** It would expose every stored secret, and
  `systemd --user` on that bus can start programs outside the sandbox.
