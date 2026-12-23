# Scratchpad

**Handwriting for the Mac, on the trackpad you already have.** Write with your finger and Scratchpad turns it into typed text and real equations. No tablet or stylus needed.

[![CI](https://github.com/abj101/Scratchpad/actions/workflows/ci.yml/badge.svg)](https://github.com/abj101/Scratchpad/actions/workflows/ci.yml)
[![Latest release](https://img.shields.io/github/v/release/abj101/Scratchpad)](https://github.com/abj101/Scratchpad/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<img src="docs/screenshot.png" alt="A Scratchpad note with typed text above a hand-drawn graph with handwritten labels" width="600">

## Handwriting

- **The trackpad is your paper.** In writing mode the whole trackpad becomes the writing area, and a panel shows your letters enlarged as you write.
- **Letters become text.** Each letter is recognized as you finish it. If one is misread, tap the right reading from the suggestions.
- **Math becomes equations.** Write fractions, exponents, subscripts, roots, sums, and integrals, and get an equation you can edit (experimental).
- **You can keep it as ink.** Sketch and write anywhere in a note, find your handwriting with <kbd>⌘</kbd><kbd>F</kbd>, and convert it to text later.
- **It stays on your Mac.** Recognition runs on the device. No account, no network calls.

Around the handwriting is a small notes app: rich text, scrolling documents or an infinite canvas, and a shortcut that brings your note up over any app.

## Install

1. Download **[Scratchpad.zip](https://github.com/abj101/Scratchpad/releases/latest/download/Scratchpad.zip)** and unzip it.
2. Move `Scratchpad.app` to your Applications folder and open it.
3. macOS blocks the first launch because the app is not notarized by Apple. Open **System Settings > Privacy & Security**, scroll down, and click **Open Anyway**. You only do this once.

If you prefer the terminal, this replaces step 3:

```sh
xattr -dr com.apple.quarantine /Applications/Scratchpad.app
```

Scratchpad runs on macOS 14 or later, on Apple silicon and Intel. Recognizing handwriting needs **macOS 27**; on earlier versions your writing stays as ink.

## Start writing

1. Click the writing button in the tool bar or press <kbd>4</kbd> (<kbd>Fn</kbd><kbd>4</kbd> while you are typing).
2. Write one letter at a time with your finger, as large as the trackpad. Pause briefly and it is typed for you.
3. Swipe with two fingers: right for a space, left to delete, up for a new line, down to switch between text and math.
4. Press <kbd>Esc</kbd> when you are done.

| Key | Action |
| --- | --- |
| <kbd>4</kbd> | Writing mode |
| <kbd>⌃</kbd><kbd>M</kbd> | Switch writing between text and math |
| Hold <kbd>Space</kbd> | Draw with the pen as you move on the trackpad |
| <kbd>1</kbd> <kbd>2</kbd> <kbd>3</kbd> | Select, Pen, Eraser |
| <kbd>⌃</kbd><kbd>⌘</kbd><kbd>T</kbd> | Convert selected handwriting to text |
| <kbd>⌘</kbd><kbd>'</kbd> | Show or hide Scratchpad from any app; hold to keep it in front |

While you are typing, hold <kbd>Fn</kbd> or <kbd>⌥</kbd> with the tool keys, or on its own to draw. You can set up left-handed writing, swipes, the pen key, and the shortcut in Settings (<kbd>⌘</kbd><kbd>,</kbd>).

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
