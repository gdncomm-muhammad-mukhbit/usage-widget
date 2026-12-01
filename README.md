# Usage Widget

A small always-on-top widget that sits next to the macOS Dock and shows the Claude 5-hour and
weekly usage limits, with when each one resets.

<p>
  <img src="docs/widget.png" alt="Usage widget next to the Dock showing the 5-hour and weekly limits" width="380">
</p>

- Liquid Glass background (`NSGlassEffectView`, macOS 26 or later).
- Same height as the Dock, worked out from the space the Dock reserves on screen.
- Bars turn green under 50%, orange from 50% to 80%, red above 80%.
- Drag it anywhere. Let go near the bottom and it drops onto the Dock line; near a screen edge and
  it snaps to that edge.
- On the Dock line it fills the space up to the Dock, keeping the edge away from the Dock fixed.
  When the Dock grows into that space, it shrinks in steps (animated):

  | Width | Shows |
  |---|---|
  | 210 and up | Name, bar, percentage, reset time |
  | 146 to 209 | Name, bar, percentage |
  | 110 to 145 | Name, bar |
  | Below 110 | Square icon: outer ring 5-hour, inner ring weekly |

- Click a shrunk widget to see the full version. It shrinks back once the pointer leaves.
- Right-click → **Quit Usage Widget**.

Reading the Dock's edges needs the **Accessibility** permission. Without it, the widget stays at
its standard 240pt width.

There are two parts:

| Part | What it does |
|---|---|
| **Mod** (`mod/`) | A Claude Code plugin. Writes the limits to `~/.claude/usage-widget/usage.json` when a session starts and whenever a limit moves by a whole point. |
| **Widget** (`UsageWidget.swift`) | Reads that file every 15 seconds and shows it. |

The numbers only update while a Claude Code session is running, since the mod gets them from the
session.

## Layout

```
UsageWidget.swift   The widget (AppKit window + SwiftUI view)
install.sh          Builds the app into ~/Applications/UsageWidget.app and opens it
mod/                The usage-probe Claude Code plugin
.claude-plugin/     Marketplace file, so the mod can be installed from this folder
docs/               Screenshot used in this README
```

## Setup

### Widget

Needs the Xcode command line tools (`swiftc`).

```bash
./install.sh
```

On first launch macOS asks for the Accessibility permission. Turn on **UsageWidget** in System
Settings → Privacy & Security → Accessibility.

Each rebuild is ad-hoc signed, so macOS treats it as a new app and the permission stops working.
After running `install.sh` again, remove UsageWidget from the Accessibility list with **−**, add
`~/Applications/UsageWidget.app` again with **+** (or drag it in from Finder), and turn it on.

To start it at login, add `~/Applications/UsageWidget.app` to System Settings → General →
Login Items.

### Mod

```bash
claude plugin marketplace add ~/claude-apps/usage-widget
```

```bash
claude plugin install usage-probe@usage-widget --scope user
```

The mod is read straight from `mod/`, so after editing it run `/reload-plugins` in a session.

## Tuning

Constants at the top of `UsageWidget.swift`:

| Constant | Default | What it changes |
|---|---|---|
| `widgetWidth` | 240 | Standard width (off the Dock line, or without Accessibility) |
| `dockBottomGap` | 5 | Gap below the widget, and from a screen edge when snapped |
| `dockTopGap` | 1 | Gap above the widget, inside the Dock's space |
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
