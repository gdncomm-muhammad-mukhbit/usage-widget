# Usage Widget

A small always-on-top widget that sits next to the macOS Dock and shows the Claude 5-hour and
weekly usage limits, with when each one resets.

<p>
  <img src="docs/widget.png" alt="Usage widget next to the Dock showing the 5-hour and weekly limits" width="427">
</p>

- Liquid Glass background (`NSGlassEffectView`, macOS 26 or later).
- Same height as the Dock, worked out from the space the Dock reserves on screen.
- Bars turn green under 50%, orange from 50% to 80%, red above 80%.
- Drag it anywhere. Let go near the bottom and it drops onto the Dock line; near a screen edge and
  it snaps to that edge.
- On the Dock line it fills the space up to the Dock, keeping the edge away from the Dock fixed.
  When the Dock grows into that space, it shrinks in steps (animated):

  | Width | Shows | Looks like |
  |---|---|---|
  | 210 and up | Name, bar, percentage, reset time | <img src="docs/step-full.png" alt="Full widget with name, bar, percentage and reset time" width="248"> |
  | 146 to 209 | Name, bar, percentage | <img src="docs/step-no-time.png" alt="Widget without the reset time" width="188"> |
  | 110 to 145 | Name, bar | <img src="docs/step-no-percent.png" alt="Widget with only names and bars" width="138"> |
  | Below 110 | Square icon: outer ring 5-hour, inner ring weekly | <img src="docs/step-icon.png" alt="Square icon with two rings" width="59"> |

- Click a shrunk widget to see the full version. It shrinks back once the pointer leaves.
- When an app goes full screen and the Dock hides, the widget tucks into the nearest screen edge
  as a thin tab:

  | State | Shows | Looks like |
  |---|---|---|
  | Tucked | One strip, filled to the 5-hour level | <img src="docs/tab-tucked.png" alt="Thin tab with one strip" width="15"> |
  | Hover | 5-hour and weekly bars, labeled 5 and W | <img src="docs/tab-peek.png" alt="Wider tab with two labeled bars" width="22"> |
  | Click | The full widget, until the pointer leaves | |

  It goes back next to the Dock when you leave full screen.
- Right-click → **Theme** to pick a look. The choice is kept after a restart:

  | Theme | Looks like |
  |---|---|
  | Glass (default) | <img src="docs/theme-glass.png" alt="Widget on plain Liquid Glass" width="248"> |
  | Dark Glass | <img src="docs/theme-darkGlass.png" alt="Widget on darkened Liquid Glass" width="248"> |
  | Pearl | <img src="docs/theme-pearl.png" alt="Widget on a satin white surface with dark text" width="248"> |
  | Frosted | <img src="docs/theme-frosted.png" alt="Widget on frosted white glass with dark text" width="248"> |

- Right-click → **Quit Usage Widget** to quit.
- If the Dock moves to another display, the widget stays where it is at its standard size, and
  fills up to the Dock again when the Dock comes back.

Reading the Dock's edges needs the **Accessibility** permission. Without it, the widget stays at
its standard 240pt width.

There are two parts:

| Part | What it does |
|---|---|
| **Mod** (`mod/`) | A Claude Code plugin. Writes the limits to `~/.claude/usage-widget/usage.json` when a session starts and whenever a limit moves by a whole point. |
| **Widget** (`UsageWidget.swift`) | Reads that file every 15 seconds and shows it. |

The widget also runs `claude -p /usage` every 5 minutes and writes what it reports to the same
file. That command asks the server for the account's limits without using the model (no tokens),
so usage from claude.ai chat shows up too, not only Claude Code. It skips the check while the
screen is locked, and runs it right away when the Mac wakes or the screen unlocks. It reads the
command's plain-text output, so a Claude Code update that changes that wording can stop it; the
widget then keeps the last numbers it had.

## Layout

```
UsageWidget.swift   The widget (AppKit window + SwiftUI view)
install.sh          Builds the app into ~/Applications/UsageWidget.app and opens it
mod/                The usage-probe Claude Code plugin
.claude-plugin/     Marketplace file, so the mod can be installed from this folder
docs/               Screenshot used in this README
```

## Install

Needs:

- macOS 26 or later (for the Liquid Glass background)
- the Xcode command line tools: `xcode-select --install`
- Claude Code signed in with a claude.ai subscription account (tested with a Team plan). The
  limits come from that account. The widget looks for `claude` in `~/.local/bin`,
  `/opt/homebrew/bin` and `/usr/local/bin`.
- read access to this repository, and a git login for github.com on your Mac (an SSH key, or
  `gh auth login` then `gh auth setup-git`), since the repository is private

### 1. Widget

```bash
git clone https://github.com/gdncomm-muhammad-mukhbit/usage-widget.git ~/claude-apps/usage-widget
```

```bash
~/claude-apps/usage-widget/install.sh
```

This builds the app into `~/Applications/UsageWidget.app` and opens it. You build it on your own
Mac, so macOS doesn't block it as a downloaded app.

On first launch macOS asks for the Accessibility permission. Turn on **UsageWidget** in System
Settings → Privacy & Security → Accessibility.

To start it at login, add `~/Applications/UsageWidget.app` to System Settings → General →
Login Items.

### 2. Mod

In a terminal:

```bash
claude plugin install usage-probe --marketplace gdncomm-muhammad-mukhbit/usage-widget
```

If it asks, answer `y` to add the marketplace and pick the user scope. In the Claude desktop app
instead:
click **+** next to the prompt box → **Plugins** → **Add marketplace** with
`gdncomm-muhammad-mukhbit/usage-widget`, then **Add plugin**.

The widget fills in once a Claude Code session starts. Sessions already open need
`/reload-plugins` or a restart.

## Updating

Widget:

```bash
git -C ~/claude-apps/usage-widget pull
```

```bash
~/claude-apps/usage-widget/install.sh
```

Each build is ad-hoc signed, so macOS treats it as a new app and the Accessibility permission
stops working. Remove UsageWidget from the Accessibility list with **−**, add
`~/Applications/UsageWidget.app` again with **+** (or drag it in from Finder), and turn it on.

Mod:

```bash
claude plugin update usage-probe@usage-widget
```

## Developing the mod

To run the mod straight from this folder instead of an installed copy:

```bash
claude plugin marketplace add ~/claude-apps/usage-widget
```

```bash
claude plugin install usage-probe@usage-widget --scope user
```

It is then read from `mod/`, so after editing it run `/reload-plugins` in a session.

## Tuning

Constants at the top of `UsageWidget.swift`:

| Constant | Default | What it changes |
|---|---|---|
| `widgetWidth` | 240 | Standard width (off the Dock line, or without Accessibility) |
| `dockBottomGap` | 6 | Gap below the widget |
| `dockTopGap` | 2 | Gap above the widget, inside the Dock's space |
| `edgeGap` | 5 | Gap from a screen edge when snapped |
| `glassTint` | 0.45 | Strength of the dark layer in the Dark Glass theme (0 to 1) |
| `dockSideGap` | 8 | Gap kept from the Dock's side (about 5pt on screen) |
| `snapDistance` | 40 | How close to the bottom or an edge it has to be to snap |
| `minBar` | 40 | Shortest bar before the next item is hidden; sets the step widths |

The two gaps were measured against the Dock at icon size 39. Another Dock size may need different
values.

## Snapshot

Renders the widget to a PNG without opening a window (no glass background). The last argument is
an optional width, to check each step:

```bash
~/Applications/UsageWidget.app/Contents/MacOS/UsageWidget --snapshot out.png ~/.claude/usage-widget/usage.json 240
```

To see the real glass widget at a fixed width (no Dock fitting, no dragging), quit the widget and
run it with `--demo`. The step screenshots above were taken this way, at 240, 180, 130 and 51:

```bash
~/Applications/UsageWidget.app/Contents/MacOS/UsageWidget --demo 180
```

`--demo tucked`, `--demo peek` and `--demo out` show the full-screen tab states the same way.

Add `--theme glass`, `darkGlass`, `pearl` or `frosted` to `--demo` or `--snapshot` to show a theme
without changing the saved one:

```bash
~/Applications/UsageWidget.app/Contents/MacOS/UsageWidget --demo 240 --theme pearl
```

`--parse-usage` reads `/usage` output on stdin and prints the JSON the widget would write, to check
the parser:

```bash
claude -p /usage < /dev/null | ~/Applications/UsageWidget.app/Contents/MacOS/UsageWidget --parse-usage
```
