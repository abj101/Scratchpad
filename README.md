# Scratchpad

A native macOS notes app that turns your Mac trackpad into a handwriting surface.

[![CI](https://github.com/abj101/Scratchpad/actions/workflows/ci.yml/badge.svg)](https://github.com/abj101/Scratchpad/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

## What it does

- **Write with your trackpad.** Map the trackpad directly to the page like a drawing tablet, or draw with relative cursor movement.
- **Mix ink and text.** Combine rich text, sketches, and drawing zones in a scrolling document or an infinite canvas.
- **Turn handwriting into text.** A focused writing panel converts handwriting to typed text (Scribe).
- **Write equations.** Experimental on-device math recognition turns handwritten math into editable equations.
- **Stay local.** Notes autosave to plain files on your Mac. No account, no server, no network calls.
- **Summon anywhere.** A global shortcut brings a note up over any app.

## Install

Download `Scratchpad.zip` from [GitHub Releases](https://github.com/abj101/Scratchpad/releases), unzip it, and move `Scratchpad.app` to Applications.

The app is ad hoc signed and not notarized, so macOS blocks it the first time. Right-click the app and choose **Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Scratchpad.app
```

## Build from source

You need macOS 14 or later, a recent Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone https://github.com/abj101/Scratchpad.git
cd Scratchpad
scripts/run.sh          # generates the Xcode project, builds, and launches the app
```

Prefer Xcode? Run `xcodegen generate` and open `Scratchpad.xcodeproj`. The project file is generated from [`project.yml`](project.yml), so edit that file, not the `.xcodeproj`.

Run the tests:

```sh
swift test
```

The tests run headless. Any windows they need are transparent and offscreen.

## How it works

The app has two parts:

- **`Sources/Scratchpad`**: the app shell. Windows, menus, the note library, settings, and the global shortcut.
- **`Sources/CanvasKit`**: everything else, as a Swift package. Input, ink, text, layout, recognition, and saving. Tests live in `Tests/CanvasKitTests`.

### App flow

```mermaid
flowchart TD
    subgraph Shell["App shell (Sources/Scratchpad)"]
        App[ScratchpadApp] --> State[AppState<br/>note library, open note]
        Summon[Global shortcut<br/>Summon.swift] --> State
        State --> Session[NoteSession<br/>model + autosaver + canvas]
    end

    subgraph Input["Input (CanvasKit)"]
        Pad[Trackpad / mouse / keyboard] --> Mode{Input mode}
        Mode -->|absolute| Tablet[TabletInputSource<br/>trackpad = page]
        Mode -->|relative| Relative[RelativeInputSource<br/>cursor movement]
        Tablet --> Smooth[Smoothing<br/>OneEuroFilter, StrokeModeler]
        Relative --> Smooth
    end

    subgraph Editor["Editor (CanvasKit)"]
        Smooth --> Canvas[CanvasView<br/>ink, selection, text, layout]
        Canvas --> Model[CanvasModel<br/>strokes, text blocks, equations]
    end

    subgraph Recognition["Recognition, on device"]
        Model --> Index[HandwritingIndexer<br/>searchable handwriting]
        Canvas --> Scribe[Scribe<br/>handwriting to text]
        Canvas --> Math[Math pipeline<br/>handwriting to equations]
    end

    Session --> Canvas
    Model --> Save[NoteAutosaver] --> Disk[(.scratch note package<br/>on disk)]
    Index --> Save
```

1. **Input.** A trackpad touch arrives as an `NSTouch` or mouse event. The active input source (`InputModes.swift`) turns it into pen events: down, move, up.
2. **Ink.** `CanvasView` smooths the points into a stroke and adds it to `CanvasModel`.
3. **Recognition.** Handwriting is indexed in the background so notes are searchable. In the writing panel, Scribe converts handwriting to text. In math mode, the math pipeline below converts it to an equation.
4. **Saving.** Every change marks the note dirty. `NoteAutosaver` writes it to a `.scratch` package (`Persistence.swift`).

### Math recognition

```mermaid
flowchart LR
    Strokes[Strokes] --> Seg[Segment into glyphs<br/>MathStrokeSegmenter]
    Seg --> Feat[Image + pen path + geometry<br/>GlyphRaster]
    Feat --> CNN[Core ML classifier<br/>MathGlyphClassifier]
    CNN --> Resolve[Resolve ambiguous symbols<br/>SymbolResolver]
    Resolve --> Decode[Language-model decoding<br/>MathLineDecoder]
    Decode --> Layout[Fractions, scripts, structure<br/>MathStructure]
    Layout --> Editor[Editable equation<br/>MathLive]
```

A small 64-class model (trained in PyTorch, run with Core ML) classifies each glyph. On a validation split it gets **94.34% glyph accuracy**. These numbers measure single symbols, not whole equations; see the [model manifest](Sources/CanvasKit/Resources/MathGlyphs-manifest.json). A language model over math tokens then picks the most likely reading of the line.

Training the model is optional and separate from the app build. The Python tooling and the data setup are in [`scripts/glyphs/`](scripts/glyphs/) (start with [TRAINING-v2.md](scripts/glyphs/TRAINING-v2.md)).

### Where to start

| I want to change... | Look at |
| --- | --- |
| Windows, menus, library, settings | [`Sources/Scratchpad/`](Sources/Scratchpad/) |
| How trackpad input becomes ink | [`InputModes.swift`](Sources/CanvasKit/InputModes.swift), [`TabletInputSource.swift`](Sources/CanvasKit/TabletInputSource.swift) |
| Drawing, selection, text editing | [`CanvasView.swift`](Sources/CanvasKit/CanvasView.swift), [`TextBlockView.swift`](Sources/CanvasKit/TextBlockView.swift) |
| Document layout | [`DocumentLayout.swift`](Sources/CanvasKit/DocumentLayout.swift) |
| The note format and saving | [`Model.swift`](Sources/CanvasKit/Model.swift), [`Persistence.swift`](Sources/CanvasKit/Persistence.swift) |
| Handwriting to text | [`HandwritingRecognizer.swift`](Sources/CanvasKit/HandwritingRecognizer.swift), `Scribe*.swift` |
| Math recognition | `Math*.swift`, [`MathLiveEditor.swift`](Sources/CanvasKit/MathLiveEditor.swift) |

### Repository layout

```text
Sources/Scratchpad/    macOS app shell (SwiftUI + AppKit)
Sources/CanvasKit/     editor, input, recognition, persistence (Swift package)
Tests/CanvasKitTests/  unit and integration tests, plus fixtures
scripts/               run, release, and math-model training tools
Prototypes/            early standalone experiments
project.yml            XcodeGen project definition
```

## Contributing

Contributions are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). To report a security issue, see [SECURITY.md](SECURITY.md).

## Limitations

- Scribe handwriting-to-text needs the PencilKit recognizer in macOS 27 or later.
- Math recognition is experimental and can misread ambiguous handwriting.
- Notes are local only. There is no sync or collaboration.
- Absolute (tablet-style) drawing needs a multitouch trackpad.

## License

The Scratchpad source code is available under the [MIT License](LICENSE).

Bundled third-party files keep their own licenses: MathLive (MIT), KaTeX fonts (OFL), Relief SingleLine (OFL), and Hershey glyph data. Their notices are in [`Sources/CanvasKit/Resources/`](Sources/CanvasKit/Resources/).

**Math model weights.** `MathGlyphs.mlmodelc` and `MathLM.json` were trained on MathWriting (CC BY-NC-SA 4.0), CROHME 2019 (CC BY-NC-SA 3.0), and HWRT/HASYv2 (ODbL 1.0) data. Because of those dataset terms, treat the bundled weights as **non-commercial use only**. They are not covered by the MIT License. To use Scratchpad commercially, retrain the model on data you are allowed to use; see [`scripts/glyphs/DATA.md`](scripts/glyphs/DATA.md).
