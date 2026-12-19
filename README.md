# Spickzettel

**A cheat sheet for your ZMK keymap, one shortcut away on your Mac.**

Learning a split keyboard? Brackets, plus, pipe and backslash all live on some layer you keep forgetting.
Spickzettel (German for *cheat sheet*) sits in the menu bar and answers one question fast:
**which keys do I press to type this character?**

![Searching for “bracket”](screenshots/search.png)

- **Search by character or by name**: `(`, `bracket`, `pipe`, `undo`, `arrow`. English and German names both work.
- **Step-by-step answers**: *Hold Sym (right thumb, middle) + J*, including which hand, finger and row.
- **Translated with your macOS keyboard layout**: `&kp LS(N8)` shows up as `(` on a German Mac and as `*` on a US one. Dead keys (`^ ´ ~`) are marked.
- **Reads your keymap straight from GitHub** (or a local file) and stays up to date after every push.
- **Draws your keyboard's real shape**, taken from ZMK's own physical layouts.
- **Help keys on the keyboard itself**: put `F13`–`F20` on a layer, and holding that layer plus the key opens the cheat sheet right on that layer.
- Understands home-row mods (hold-taps), mod-morphs, macros, locale headers like `keys_de.h`, `#define` macros and `#ifdef`.

> [!IMPORTANT]
> **Compatibility so far:** I've only verified Spickzettel on real hardware with my own keyboard, a
> [Silakka54](https://github.com/maxfornacon/silakka54-zmk-config) (Lily58 shield) on a Mac with a German layout.
> Other keyboards *should* work: the shapes below are rendered from ZMK's default keymaps, but none of them
> has been tested on a real board.
>
> **I'd love your feedback!** Whether it works with your keyboard or not, please
> [open an issue](https://github.com/maxfornacon/spickzettel/issues) with your keyboard, a link to your
> zmk-config repository and a screenshot. That helps the most.

## Keyboards

Spickzettel finds your keyboard's physical layout on its own, so any ZMK keyboard gets the right shape and
sensible descriptions ("left thumb, innermost", "right hand · pinky (outer) · home row").

| Corne | Sofle | Glove80 |
|:---:|:---:|:---:|
| ![Corne](screenshots/keyboards/corne.png) | ![Sofle](screenshots/keyboards/sofle.png) | ![Glove80](screenshots/keyboards/glove80.png) |
| **Kyria** | **Sweep (cradio)** | **BT60 (60% ANSI)** |
| ![Kyria](screenshots/keyboards/kyria.png) | ![Sweep](screenshots/keyboards/cradio.png) | ![BT60](screenshots/keyboards/bt60.png) |

<sub>Rendered from the default keymaps in the ZMK repository with a US layout.</sub>

## Install

You need macOS 14 or later and Swift 6 (Xcode 16, or the Command Line Tools: `xcode-select --install`).

```bash
git clone https://github.com/maxfornacon/spickzettel.git
cd spickzettel
./build.sh --install
```

This builds `Spickzettel.app`, copies it to `~/Applications` and starts it. There are no prebuilt
downloads yet, so building it yourself is the way to go. Run `./build.sh` without `--install` to only build
`build/Spickzettel.app`.

## Setup

On first launch Spickzettel asks where your keymap is:

![Keymap source window](screenshots/setup.png)

- **GitHub repository**: `owner/zmk-config` or any github.com link. Spickzettel picks the `.keymap` (or lets
  you choose if there are several), checks for changes when you open it (at most every 10 minutes) and once an
  hour, and keeps a copy for offline use. Public repositories only.
- **Local file**: any `.keymap` on your Mac, read again every time you open the cheat sheet.
- **Example**: my Silakka54 keymap, to try things out.

You can change it later via the menu (right-click the menu bar icon → *Change Keymap Source …*), or with a
link: `open "spickzettel://setup?repo=owner/zmk-config"`.

## Using it

| How | What |
|---|---|
| **⌥⌘K** | Open or close the cheat sheet (change it in the menu) |
| Menu bar | Click the keyboard icon; right-click for the menu |
| Help keys | Hold a layer + its `F13`–`F20` key: shows exactly that layer, press again to close |
| Raycast | Add a Quicklink to `spickzettel://search?q={Query}`, or give the app a hotkey |
| URL scheme | `spickzettel://search?q=pipe`, `spickzettel://layer?q=nav`, `spickzettel://toggle`, `spickzettel://reload`, `spickzettel://setup` |

Inside the cheat sheet: type to search, **↑↓** to move through results, **⇥** or **⌘1–9** to switch layers,
**⏎** to copy the character, **esc** to close.
Blue is the key you're looking for, orange is the layer key to hold, purple means hold Shift.

![Nav layer](screenshots/layer.png)

### Help keys

macOS doesn't use `F13`–`F20`, so Spickzettel listens for them. Put one on a layer in your keymap, for
example on a key that's unused on your symbol layer:

```c
sym_layer {
    bindings = <
        &kp F18  &kp EXCL  &kp AT  …
    >;
};
```

After flashing, *hold Sym + that key* opens the cheat sheet on the Sym layer. Spickzettel picks up new help
keys from the keymap automatically; no settings needed.

## How it works

1. **Keymap**: a small devicetree parser reads layers, bindings and custom behaviors, expands `#define`s
   (also function-like macros and headers included with `#include "…"`) and applies `#if`/`#ifdef`.
2. **Characters**: ZMK key codes are HID usages, the physical key. Spickzettel asks macOS what your current
   keyboard layout types for that key (with Shift/Option), so it shows what really appears on screen.
   Switch layouts and it follows.
3. **Shape**: the physical layout is looked up in this order:
   - your own repository (custom shields and boards),
   - ZMK modules listed in your `west.yml`,
   - ZMK itself, at the revision from your `west.yml`, for the shields/boards in your `build.yaml`,
   - the way the bindings are aligned in your keymap text,
   - a guess based on the number of keys.

   Key positions that have no function on any layer are hidden (my Silakka54 uses the Lily58 shield and leaves
   four of its keys empty). The result is cached for a week; *Reload Keymap* looks it up again.
4. **Layers**: only Base and the layers you reach by *holding* keys are shown. Mode layers switched with `&to`
   (e.g. a Windows mode) can be shown via the menu.

## Limitations

- ZMK only (no QMK yet) and only public GitHub repositories.
- Keymaps built entirely from macro frameworks such as `ZMK_LAYER(…)` from
  [zmk-helpers](https://github.com/urob/zmk-helpers) can't be read yet.
- Combos and conditional layers aren't shown.
- Not notarized: you build it yourself (see above).

## Language

The app is in English and German and follows your macOS language. To pick one explicitly:

```bash
defaults write io.github.maxfornacon.spickzettel AppleLanguages '("de")'
```

## Development

```bash
swift build
.build/debug/Spickzettel --dump owner/zmk-config bracket undo          # what the app understood
.build/debug/Spickzettel --render path/to/x.keymap out.png --query "("  # render the cheat sheet to a PNG
python3 Scripts/localization-keys.py --check                           # every text translated?
```

`--dump` and `--render` accept a `.keymap` path, `owner/repo`, a GitHub link or `example`.
`--input-source com.apple.keylayout.US` translates with another keyboard layout.

The sources are small and plain Swift: `ZMKParser.swift` (devicetree), `Keymap.swift` (what each key does),
`Layout.swift` (hands, fingers and rows from key positions), `Sources.swift` (GitHub, layout lookup),
`Views.swift` (the cheat sheet).

## License

[MIT](LICENSE). The bundled Lily58 physical layout (`Resources/example-layout.dtsi`) comes from
[ZMK](https://github.com/zmkfirmware/zmk) and is MIT licensed as well.
