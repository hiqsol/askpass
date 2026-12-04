# askpass

A sudo password prompt that shows up where sudo asks, and tells you about it.

Any `sudo` in any tab — yours, a script in a background tab, a coding agent
with no terminal — asks for the password in a small split that opens above the
pane that ran it. That split is marked blocked: herdr puts its red cross on
the pane, tab and workspace and sends its attention alert, so you know which
tab wants you. You can go there, see what's going on, and type the password;
nothing modal locks you out of other tabs meanwhile.

```text
╭─ sudo ─────────────────────────────────────────────╮
│ why:  Install the build dependencies               │
│ who:  claude on laptop in ~/prj/app                │
│                                                    │
│ sudo apt install -y libssl-dev pkg-config          │
│                                                    │
│ Password for sol: ▏                                │
╰────────────────────────────────────────────────────╯
```

- **why**: the description Claude Code gave the command (with the Claude Code
  plugin below)
- **who**: the program that ran sudo (or the script, or your shell), host and
  directory
- the full command, then the prompt

Outside herdr it uses a tmux popup. An empty answer, Ctrl+C, closing the split
or 5 minutes without an answer cancels; the split always goes away.

## How

`bin/sudo` is a wrapper that runs the real (setuid) sudo with `-A` whenever
`bin/askpass` has somewhere to show the prompt (herdr or tmux), and plain sudo
otherwise. sudo then runs `bin/askpass`, which opens the plugin's `prompt`
pane as a split by `$HERDR_PANE_ID`, marks it blocked with `herdr pane
report-agent`, and waits on a FIFO for the password.

A sudo run as `/usr/bin/sudo` bypasses the wrapper and asks on its terminal
as usual.

## Install

herdr ≥ 0.9.0:

```sh
herdr plugin install hiqsol/askpass
herdr plugin action invoke hiqsol.askpass.setup   # or restart the herdr server
```

The `setup` action (also run on every herdr server start) writes `sudo` and
`askpass` shims to the plugin's state directory, which stays put across
updates. Put it first on your PATH:

```sh
# sh, bash, zsh
export PATH="$HOME/.local/state/herdr/plugins/hiqsol.askpass/bin:$PATH"
```

```fish
fish_add_path -m ~/.local/state/herdr/plugins/hiqsol.askpass/bin
```

On a host with tmux and no herdr, clone it and put its `bin` first instead:

```sh
git clone https://github.com/hiqsol/askpass ~/.local/share/askpass
export PATH="$HOME/.local/share/askpass/bin:$PATH"
```

`SUDO_ASKPASS` is set by the wrapper; leave it unset. If you set it to an
askpass of your own, the wrapper uses it only where there's no terminal.

### Claude Code

```sh
claude plugin marketplace add hiqsol/askpass
claude plugin install askpass@askpass
```

It puts `bin/sudo` on the PATH of Claude's Bash tool (so Claude gets the
prompt even where your shell PATH doesn't have it) and adds two hooks: one
keeps the description of each Bash call that uses sudo for the prompt's "why"
line, the other tells Claude at session start that sudo works here without a
tty and that sudo calls need a description.

## Test

```sh
tests/run.sh    # against a fake herdr: no terminal, no real sudo
```

## License

MIT
