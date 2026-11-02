# Scratchpad

A native macOS notes app that turns a Mac trackpad into a handwriting surface.

[![CI](https://github.com/abj101/Scratchpad/actions/workflows/ci.yml/badge.svg)](https://github.com/abj101/Scratchpad/actions/workflows/ci.yml)

![Demo placeholder: a recording is coming soon](docs/images/demo.gif)

## Features

- Draw with relative cursor movement or map the trackpad directly to the canvas.
- Combine rich text, sketches, and drawing zones in a document or infinite canvas.
- Use a focused writing panel and convert handwriting to text with Scribe.
- Edit equations with experimental handwriting recognition and MathLive.
- Autosave local notes, search the library, and summon a note with a global shortcut.

## Download

Check [GitHub Releases](https://github.com/abj101/Scratchpad/releases) for a `Scratchpad.zip` attachment.
Unzip it and move `Scratchpad.app` to Applications. The app is ad hoc signed and is not notarized:
on first launch, right-click the app and choose **Open**, or run:

```sh
xattr -dr com.apple.quarantine /Applications/Scratchpad.app
```

To package a release locally, run `scripts/release.sh` and attach `build/release/Scratchpad.zip` to a GitHub Release.

## Build from source

Requirements: macOS 14 or later, Xcode 26 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
A compatible multitouch trackpad is needed for absolute-position drawing. Xcode 26 support has not been verified locally.

```sh
xcodegen generate
xcodebuild -project Scratchpad.xcodeproj -scheme Scratchpad -derivedDataPath build build
open build/Build/Products/Debug/Scratchpad.app
```

## Architecture

```text
Trackpad / mouse / keyboard
           ↓
Input sources → coordinate mapping → stroke processing
                                         ↓
                            Canvas / document editor
                                         ↓
                              Model → .scratch package
```

| Area | Responsibility | Start here |
| --- | --- | --- |
| App shell | Windows, commands, note lifecycle, global shortcut | [Scratchpad](Sources/Scratchpad/) |
| Input | Trackpad input and coordinate mapping | [InputModes.swift](Sources/CanvasKit/InputModes.swift), [TabletInputSource.swift](Sources/CanvasKit/TabletInputSource.swift) |
| Editing | Ink, selection, text, and document layout | [CanvasView.swift](Sources/CanvasKit/CanvasView.swift), [DocumentLayout.swift](Sources/CanvasKit/DocumentLayout.swift) |
| Data | Note model, file packages, and autosave | [Model.swift](Sources/CanvasKit/Model.swift), [Persistence.swift](Sources/CanvasKit/Persistence.swift) |
| Recognition | Handwriting, glyph classification, and decoding | [HandwritingRecognizer.swift](Sources/CanvasKit/HandwritingRecognizer.swift), [MathLineDecoder.swift](Sources/CanvasKit/MathLineDecoder.swift) |
| Validation | Unit, integration, and fixture tests | [CanvasKitTests](Tests/CanvasKitTests/) |

## Math recognition

A 64-class PyTorch glyph model runs locally via Core ML, using raster, pen-path, and geometry inputs.
The [model manifest](Sources/CanvasKit/Resources/MathGlyphs-manifest.json) records **94.34% glyph-class accuracy** on a validation split and **82.09% resolved-label accuracy on 134 local tuning captures**. These are isolated-symbol measurements, not equation accuracy.

```text
Strokes → segmentation → image / pen-path / geometry → Core ML classifier
        → geometry + language context → equation structure → MathLive
```

The training data combines MathWriting, CROHME, HWRT, and synthetic glyphs. See the [training guide](scripts/glyphs/TRAINING-v2.md) for details.

## Testing

```sh
swift test
```

CanvasKit tests cover input, layout, persistence, recognition, and equation editing, including fixture-driven cases. The suite runs headless: any required windows are transparent and offscreen, so none appear on screen.

## Limitations

- Scribe handwriting recognition requires the macOS 27 PencilKit recognizer.
- Math recognition is experimental and can misread ambiguous handwriting.
- Notes are local; there is no account or collaboration service.
- The app is not notarized, and some trackpad modes require compatible hardware.

## Acknowledgments

MathLive, KaTeX fonts, Relief SingleLine, and Hershey glyph data are bundled with their [licenses and notices](Sources/CanvasKit/Resources/). Scratchpad itself is available under the [MIT License](LICENSE).
