# Contributing

Thanks for helping. Bug reports, fixes, and small focused features are all welcome.

## Setup

```sh
brew install xcodegen
scripts/run.sh   # build and launch the app
swift test       # run the CanvasKit tests
```

`Scratchpad.xcodeproj` is generated from [`project.yml`](project.yml) and is not checked in. Change `project.yml`, then run `xcodegen generate`.

## Making a change

1. Open an issue first for anything larger than a bug fix, so we can agree on the approach.
2. Keep pull requests small and focused on one change.
3. Add or update a test in `Tests/CanvasKitTests` when you change behavior.
4. Make sure `swift test` passes and the app builds. CI runs both on every pull request.
5. Write commit messages in the [Conventional Commits](https://www.conventionalcommits.org/) style used in the history, such as `fix: keep the cursor inside the writing panel`.

## Guidelines

- Most code belongs in `Sources/CanvasKit`, where it can be tested. Keep `Sources/Scratchpad` to app-level glue.
- Prefer Apple frameworks over new dependencies. The app has no third-party Swift packages; keep it that way unless there is a strong reason.
- Do not commit build output, datasets, trained checkpoints, or personal notes. `.gitignore` covers the usual paths.
- Retraining the math model is optional. See [`scripts/glyphs/TRAINING-v2.md`](scripts/glyphs/TRAINING-v2.md). Note the dataset licenses in [`scripts/glyphs/DATA.md`](scripts/glyphs/DATA.md) before sharing new weights.

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
