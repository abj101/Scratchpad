# Scratchpad

A native macOS notes app that lets you write by hand on your Mac's trackpad.

[![CI](https://github.com/abj101/Scratchpad/actions/workflows/ci.yml/badge.svg)](https://github.com/abj101/Scratchpad/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/abj101/Scratchpad)](https://github.com/abj101/Scratchpad/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<img src="docs/screenshot.png" alt="A Scratchpad note with typed text above a hand-drawn graph of projectile motion" width="600">

- **Handwriting to text.** Write letters on the trackpad and they become typed text.
- **Handwritten math.** Write an equation and get an editable one (experimental).
- **Ink and text together.** Draw anywhere in a scrolling document or on an infinite canvas.
- **Always one shortcut away.** Press <kbd>⌘</kbd><kbd>'</kbd> to bring your note up over any app.
- **Private.** Recognition runs on your Mac and notes are plain local files. No account, no network calls.

## Install

1. Download **[Scratchpad.zip](https://github.com/abj101/Scratchpad/releases/latest/download/Scratchpad.zip)** and unzip it.
2. Move `Scratchpad.app` to your Applications folder and open it.
3. macOS blocks the first launch because the app is not notarized by Apple. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**. You only do this once.

If you prefer the terminal, this replaces step 3:

```sh
xattr -dr com.apple.quarantine /Applications/Scratchpad.app
```

Scratchpad runs on macOS 14 or later, on Apple silicon and Intel. Turning handwriting into text or equations needs **macOS 27**; on earlier versions your writing stays as ink.

## Use

| Key | Action |
| --- | --- |
| <kbd>1</kbd> <kbd>2</kbd> <kbd>3</kbd> | Select, Pen, Eraser |
| Hold <kbd>Space</kbd> | Draw with the pen as you move on the trackpad |
| <kbd>4</kbd> | Writing mode: the trackpad becomes the writing area |
| <kbd>⌃</kbd><kbd>M</kbd> | Switch writing between text and math |
| <kbd>Esc</kbd> | Leave writing mode |
| <kbd>⌘</kbd><kbd>'</kbd> | Show or hide Scratchpad from any app; hold to keep it in front |

While you are typing, hold <kbd>Fn</kbd> or <kbd>⌥</kbd> with these keys, or on its own to draw.

In writing mode, swipe with two fingers: right for a space, left to delete, up for a new line, down to switch text and math. You can change the pen key, swipes, and shortcut in Settings (<kbd>⌘</kbd><kbd>,</kbd>).

Notes are saved automatically in `~/Library/Application Support/Scratchpad/Notes`.

## Build from source

You need Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/abj101/Scratchpad.git
cd Scratchpad
scripts/run.sh    # build and launch the app
swift test        # run the tests
```

To work in Xcode, run `xcodegen generate` and open `Scratchpad.xcodeproj`.

## Contributing

Anyone can change Scratchpad: fork the repository, make your change, and open a pull request. [CONTRIBUTING.md](CONTRIBUTING.md) covers the steps and shows where things are in the code. Found a bug? [Open an issue](https://github.com/abj101/Scratchpad/issues/new).

## License

The source code is under the [MIT License](LICENSE). Bundled third-party files keep their own licenses, listed in [`Sources/CanvasKit/Resources/`](Sources/CanvasKit/Resources/).

**The math model is for non-commercial use only.** `MathGlyphs.mlmodelc` and `MathLM.json` were trained on datasets with non-commercial terms and are not covered by the MIT License. For commercial use, retrain them on data you may use; see [DATA.md](scripts/glyphs/DATA.md).
