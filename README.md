# askpass

Don't miss a sudo waiting in a background tab: herdr flags the tab and opens
the password prompt there.

Every `sudo` — yours, a script, a coding agent without a terminal — asks in a
split above the pane that ran it, marked with herdr's red cross and alert.
Nothing modal: switch around, look, then type. The same in herdr-app (a split
below); elsewhere a tmux popup.

![askpass in herdr: the prompt split above the pane that ran sudo](docs/screenshot.png)

It shows why (Claude's description of the call), the whole call, who ran sudo,
host, directory and the command. An empty answer, Ctrl+C or 5 minutes cancels.

## Install

```sh
herdr plugin install hiqsol/askpass
herdr plugin action invoke hiqsol.askpass.setup   # or restart herdr
```

Then put the shims first on PATH (they survive updates):

```sh
export PATH="$HOME/.local/state/herdr/plugins/hiqsol.askpass/bin:$PATH"
```

Without herdr (herdr-app, tmux): `git clone` this repo and put its `bin` first
on PATH. In herdr-app, a machine you reach over SSH needs askpass too; its prompt
opens beside the pane, not below.
Claude Code (sudo wrapper first on its PATH, plus the why and call lines):

```sh
claude plugin marketplace add hiqsol/askpass
claude plugin install askpass@askpass
```

The why and call lines need `jq`; without it the prompt shows the rest.

## Security and how it works

**askpass is a `sudo` wrapper, so it sees your password.** Its `sudo` goes
first on your PATH and runs your system's real sudo (the first setuid-root one
on PATH) with `-A`, which makes sudo ask askpass for the password.
`/usr/bin/sudo` bypasses it; to stop using it, take it off your PATH.

Your password:

- is typed into the prompt pane with echo off;
- goes from there to sudo through a pipe in a private temp directory (mode 700);
- never appears in a command line, an environment variable, a log or a file,
  and is never sent anywhere: askpass makes no network calls.

What it shows is honest: the command sudo will run, the whole call it is part
of, who ran it and why. Terminal control codes are stripped, so that text
can't disguise itself as a different prompt.

What it can't do is protect you from a malicious program already running as
your user: such a program could draw a fake prompt of its own. askpass helps
you see what you're approving; it isn't a sandbox.

Check it yourself: about 520 lines of POSIX `sh` in `bin/`, `lib/` and
`claude/`. To run only code you have read, pin a commit: `--ref <commit>` for
herdr, `hiqsol/askpass#<commit>` for Claude (a tag works too, but a tag can be
moved). Read the diff before you move the pin.
