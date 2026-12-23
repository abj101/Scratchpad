# Contributing

Bug reports, fixes, and small focused features are all welcome.

## Make a change

1. [Fork the repository](https://github.com/abj101/Scratchpad/fork) and clone your fork. For anything larger than a bug fix, open an issue first so we can agree on the approach.
2. Install Xcode 27 and XcodeGen (`brew install xcodegen`).
3. Create a branch and make your change. `scripts/run.sh` builds and launches the app.
4. Add or update a test in `Tests/CanvasKitTests` when you change behavior, and run `swift test`.
5. Commit in the [Conventional Commits](https://www.conventionalcommits.org/) style, such as `fix: keep the cursor inside the writing panel`.
6. Push and open a pull request with one focused change. CI runs the tests and a release build.

`Scratchpad.xcodeproj` is generated. Change [`project.yml`](project.yml) instead, then run `xcodegen generate`.

## Where things are

The app shell is in `Sources/Scratchpad`. Everything else is in `Sources/CanvasKit`, a Swift package that can be tested without the app.

| To change... | Look at |
| --- | --- |
| Windows, menus, library, settings | [`Sources/Scratchpad/`](Sources/Scratchpad/) |
| The global shortcut | [`Summon.swift`](Sources/Scratchpad/Summon.swift) |
| How trackpad input becomes ink | [`InputModes.swift`](Sources/CanvasKit/InputModes.swift), [`TabletInputSource.swift`](Sources/CanvasKit/TabletInputSource.swift) |
| The writing area and its gestures | `Writing*.swift` |
| Drawing, selection, text editing | [`CanvasView.swift`](Sources/CanvasKit/CanvasView.swift), [`TextBlockView.swift`](Sources/CanvasKit/TextBlockView.swift) |
| The note format and saving | [`Model.swift`](Sources/CanvasKit/Model.swift), [`Persistence.swift`](Sources/CanvasKit/Persistence.swift) |
| Handwriting to text | [`HandwritingRecognizer.swift`](Sources/CanvasKit/HandwritingRecognizer.swift), `Scribe*.swift` |
| Math recognition | `Math*.swift`, [`SymbolResolver.swift`](Sources/CanvasKit/SymbolResolver.swift) |
| Training the math model (optional, Python) | [`scripts/glyphs/TRAINING-v2.md`](scripts/glyphs/TRAINING-v2.md) |

Math recognition splits strokes into symbols, classifies each one with a small Core ML model, picks the likeliest reading with a language model, and then works out fractions and scripts:

`MathStrokeSegmenter` → `MathGlyphClassifier` → `SymbolResolver` → `MathLineDecoder` → `MathStructure` → `MathLiveEditor`

## Guidelines

- Put code in `Sources/CanvasKit` where you can. Keep `Sources/Scratchpad` to app-level glue.
- Prefer Apple frameworks. The app has no third-party Swift packages.
- Do not commit build output, datasets, checkpoints, or personal notes.
- Read the dataset licenses in [`DATA.md`](scripts/glyphs/DATA.md) before sharing new model weights.

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).

## Releasing (maintainers)

1. Raise `CFBundleShortVersionString` and `CFBundleVersion` in `project.yml`, commit, and push to `main`.
2. Run `scripts/release.sh`, then unzip the result and check that it opens.
3. Publish it, replacing `X.Y` with the version:

   ```sh
   gh release create vX.Y build/release/Scratchpad.zip --target main --generate-notes
   ```
