# AudioAgent

`AudioAgent` is a native macOS app focused on local audio recording and recordings management.

The current product scope is intentionally narrow and native-first:

- record audio
- import local audio files
- search the recordings list
- rename recordings
- delete recordings
- preview recordings
- reveal files in Finder

This repository no longer treats PHP, browser-served localhost pages, or merge/split audiobook tooling as part of the active runtime path.

## Architecture

The app is built from three main pieces:

1. `M4BToolApp.swift`
   - native macOS host
   - recording
   - import
   - preview
   - Finder integration
   - JavaScript bridge handlers
2. `web/`
   - embedded local UI resources loaded by `WKWebView`
   - HTML, CSS, and JavaScript only
3. Packaging scripts
   - `make-app.sh`
   - `make-dmg.sh`

There is no local HTTP server in the current app runtime.

## Build

### Build the app

```bash
./make-app.sh
```

Artifacts:

- `build/AudioAgent.app`
- `build/AudioAgent.zip`

### Build the DMG

```bash
./make-dmg.sh
```

Artifact:

- `build/AudioAgent.dmg`

## Run

### Use a built artifact

- open `AudioAgent.app`
- or unpack `AudioAgent.zip` and open the app
- or mount `AudioAgent.dmg` and drag the app into `Applications`

### Build from source

The current source workflow is app-first:

```bash
./make-app.sh
```

## Current UI Scope

The app opens directly into a recordings list.

Available actions:

- `Record Now`
- `Import`
- `Search`
- `Rename`
- `Delete`
- `Preview`
- `Reveal in Finder`

## Internationalization

The UI supports English and Chinese, with English as the default language. Switch in Settings > Display > Language. Translation strings are in `web/assets/js/i18n.js`.

Removed from the active product scope:

- Google login
- projects
- documents
- merge
- split
- PHP web runtime
- standalone browser workflow

## Repository Layout

```text
M4BToolApp.swift      Native app source
web/                  Embedded UI resources
web/assets/js/i18n.js Translation dictionaries (en/zh)
make-app.sh           App packaging
make-dmg.sh           DMG packaging
build/                Generated artifacts
```

## Notes for Contributors

- edit `web/` for UI changes
- edit `M4BToolApp.swift` for native integrations
- rebuild the app after Swift changes
- rebuild the DMG only when release artifacts need refreshing
