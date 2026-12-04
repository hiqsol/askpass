# askpass

Don't miss a sudo waiting in a background tab: herdr flags the tab and opens
the password prompt there.

Every `sudo` — yours, a script, a coding agent without a terminal — asks in a
split above the pane that ran it, marked with herdr's red cross and alert.
Nothing modal: switch around, look, then type. Outside herdr: a tmux popup.

![askpass in herdr: the prompt split above the pane that ran sudo](docs/screenshot.png)

It shows why (Claude's description of the call), the whole call, who ran sudo,
host, directory and the command. An empty answer, Ctrl+C or 5 minutes cancels.

## Install

```sh
herdr plugin install hiqsol/askpass --ref v0.1.0
herdr plugin action invoke hiqsol.askpass.setup   # or restart herdr
```

Then put the shims first on PATH (they survive updates):

```sh
export PATH="$HOME/.local/state/herdr/plugins/hiqsol.askpass/bin:$PATH"
```

tmux-only hosts: `git clone` this repo and put its `bin` first on PATH.
Claude Code (sudo wrapper on its PATH, plus the why and call lines):

```sh
claude plugin marketplace add hiqsol/askpass
claude plugin install askpass@askpass
```

## Security

The password never appears in argv, env, logs or files; it goes through a
private FIFO. Text from the caller is shown with control characters stripped,
so it can't redraw the prompt. But this is a prompt, not a sandbox: an agent
running as your user could fake one. It's a sudo wrapper that sees your
password, so read the ~300 lines of `sh` and pin a tag.

## Test

`tests/run.sh` runs against a fake herdr. MIT license.
