---
name: agent-screen
description: Open, see and control graphical apps (GUI apps, browsers, Electron, games, emulators) on your own private screen with `agent-screen`. Use when you need to run a windowed program, take a screenshot of one, or click and type in it, and whenever a program fails with "cannot open display", "Missing X server or $DISPLAY", "no display" or "failed to connect to Wayland". Also covers using the person's real desktop when they ask for it.
---

# agent-screen

Your session has no display on purpose, so that nothing you open lands on the
person's desktop. `agent-screen` gives the session a private 1440x900 one. It
starts on first use (under a second), and no setup is needed.

```sh
agent-screen run chromium --user-data-dir="$(mktemp -d)" http://localhost:3000   # opens, keeps running
agent-screen windows                 # pid, app, title, x y width height
agent-screen shot /tmp/screen.png    # then read the PNG to see it
agent-screen click 720 450           # also: click X Y right, click X Y left 2, move X Y
agent-screen scroll 720 450 down 5
agent-screen type "hello"
agent-screen key ctrl+a              # key names as in xkb: Return, Escape, Tab, Delete, Left, F5
agent-screen exec CMD                # foreground, with output and exit code
agent-screen down                    # close the screen and every app on it
```

- Work in a loop: act, wait for the app, `shot`, read the PNG. Coordinates are
  the screenshot's pixels. Windows tile, so positions change when one opens or closes.
- Start apps with `run`, not by exporting display variables.
- Give browsers a fresh `--user-data-dir`. With the person's own profile, the
  window can open in their running browser instead.
- Run `agent-screen down` when you finish. An unused screen closes by itself after 30 minutes,
  with its apps.
- Apps on one screen share 4 GB of memory. One that disappears may have hit that.
- No window after `run`? Start the same command with `exec` to see its output
  and exit code. `run` also prints where the output goes.
- It uses the NVIDIA card on the charger and AMD on battery. To choose, run
  `AGENT_SCREEN_GPU=nvidia agent-screen up` (or `amd`) before opening anything.
- "no agent session in the environment": put `AGENT_SCREEN=some-name` before every command.
- "Operation not permitted" means your sandbox blocks the screen's socket.
  Ask to run the command outside the sandbox.

Programs that need no window, such as headless Playwright, don't need this.

## The person's real desktop

Only when they ask, such as "open it for me" or "look at my screen". A
screenshot shows everything they have open, so take one per request and prefer
letting them pick the area:

```sh
agent-screen real xdg-open report.html
agent-screen real grim /tmp/desktop.png                                       # every monitor
agent-screen real sh -c 'grim -g "$(slurp)" /tmp/area.png'                    # they drag a box
agent-screen real hyprctl clients -j                                          # their open windows
```

They can watch your screen with `agent-screen view`.
