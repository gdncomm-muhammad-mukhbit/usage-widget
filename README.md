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
- Right-click → **Quit Usage Widget**.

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
| `widgetWidth` | 240 | Widget width |
| `dockBottomGap` | 5 | Gap below the widget, and from a screen edge when snapped |
| `dockTopGap` | 1 | Gap above the widget, inside the Dock's space |
| `snapDistance` | 40 | How close to the bottom or an edge it has to be to snap |

The two gaps were measured against the Dock at icon size 39. Another Dock size may need different
values.

## Snapshot

Renders the widget to a PNG without opening a window (no glass background):

```bash
~/Applications/UsageWidget.app/Contents/MacOS/UsageWidget --snapshot out.png ~/.claude/usage-widget/usage.json
```
