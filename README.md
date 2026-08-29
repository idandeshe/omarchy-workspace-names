# omarchy-workspace-names

Name and colour your Hyprland workspaces, and see the current one in the
Omarchy bar.

![preview](preview.png)

Hyprland can rename a workspace at runtime **without changing its id**, so
`SUPER+1..9`, `SUPER+SHIFT+N` and workspace cycling all keep working exactly as
before — only the displayed name changes. Hyprland forgets those names on
restart, so this plugin keeps a small JSON store and reconciles Hyprland
against it.

## Install

```bash
omarchy plugin add https://github.com/idandeshe/omarchy-workspace-names --enable
omarchy restart shell
```

Or place it by hand:

```bash
git clone https://github.com/idandeshe/omarchy-workspace-names \
  ~/.config/omarchy/plugins/idan.workspace-names
omarchy-shell shell rescanPlugins
omarchy plugin enable idan.workspace-names
omarchy restart shell
```

The widget lands in the bar's left section. It works anywhere, but it reads
best **at the end of the left cluster**, next to the workspace pips it
captions — it is a label for them, and sitting apart breaks that association.
Move it with `omarchy bar move idan.workspace-names --section left`, or edit
`bar.layout` in `~/.config/omarchy/shell.json` directly.

## Requirements

- Omarchy with the Quickshell-based shell (`omarchy-shell`)
- Hyprland with the Lua dispatch API — verify with:

  ```bash
  hyprctl dispatch 'hl.dsp.workspace.rename({ workspace = "1", name = "1" })'
  ```

  It should print `ok`. Tested on Hyprland 0.56.2.

## Usage

- The bar shows the focused workspace's name, or a dimmed tag glyph when it has
  none. **Click it** to open the editor.
- **Enter** saves a row, **Esc** cancels it, an empty field clears the name.
- **Click a row's swatch** to open a palette of the active theme's colours. The
  hollow chip clears the colour back to the default.
- A workspace with a colour gets a tinted pill behind its label in the bar.

## Colours

Per-workspace colours fall back to a widget-level `color`, and then to the
theme accent. Set the fallback in `~/.config/omarchy/shell.json`:

```json
{ "id": "idan.workspace-names", "color": "#e0af68" }
```

The palette offered in the editor is read from the active theme's `colors.toml`
(`accent`, `red`, `orange`, `yellow`, `green`, `cyan`, `blue`, `magenta`,
deduplicated), because the shell's `Color` singleton keeps only a handful of
roles and discards the rest of the palette while parsing.

Stored colours are absolute hex, so they **stay put across a theme switch**
rather than following it — a name/colour pairing is your decision, not the
theme's.

The pill's corners follow `Style.cornerRadius`, which mirrors Hyprland's
`decoration:rounding`, so it is square on a desktop with rounding at `0`.

## Store

`~/.config/omarchy/workspace-names.json`

```json
{
  "version": 2,
  "names":  { "1": "Comms",   "2": "Code" },
  "colors": { "1": "#9ece6a", "2": "#7aa2f7" }
}
```

Hand edits apply live — the file is watched. Version 1 files (`names` only, no
`colors` key) still load unchanged. Names are trimmed to 24 characters with
control characters stripped; colours must be a plain 6-digit hex or they are
dropped.

## How it works

Each entry is pushed into Hyprland with:

```bash
hyprctl dispatch 'hl.dsp.workspace.rename({ workspace = "3", name = "Workshop" })'
```

`rename` only reaches workspaces that currently exist, so the plugin reconciles
on every change to the workspace set — a name declared for an empty slot is
applied the moment that slot is first opened. A workspace with no entry is
renamed back to its own id, which is Hyprland's default.

Special workspaces (scratchpad) and ids outside 1–10 are left alone. Colours
are display-only and never reach Hyprland, which has no notion of a workspace
colour.

## Commands

```bash
omarchy-shell shell summon idan.workspace-names '{}'   # open the editor
omarchy-shell shell hide idan.workspace-names
omarchy plugin disable idan.workspace-names
```

## Uninstall

```bash
omarchy plugin remove idan.workspace-names
rm ~/.config/omarchy/workspace-names.json
omarchy restart shell
```

Workspace names revert to plain numbers on the next Hyprland restart, or
immediately if you rename them back by hand.

## Note for hacking on it

Saving a file under `~/.config/omarchy/plugins/` hot-reloads plugin code, but
`Panel.qml` is loaded through a `Loader` whose resolved component Qt caches —
edits to it need a full `omarchy restart shell`.

## License

MIT
