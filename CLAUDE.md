# CLAUDE.md

This file provides guidance for working in this repository.

## Project Overview

This repository now targets a native macOS recordings-only app named `AudioAgent`.

The current product scope is intentionally small:

- record audio
- import local audio files
- search the recordings list
- rename recordings
- delete recordings
- preview recordings
- reveal files in Finder

The following legacy areas are no longer part of the active runtime model:

- PHP CLI
- PHP web server
- merge / split flows
- Google login
- projects
- documents

## Current Entry Points

- Native app source: `M4BToolApp.swift`
- Embedded UI: `web/index.html`
- Embedded assets: `web/assets/`
- App build script: `make-app.sh`
- DMG build script: `make-dmg.sh`

## Build Commands

### Build the app

```bash
./make-app.sh
```

Output:

- `build/AudioAgent.app`
- `build/AudioAgent.zip`

### Build the DMG

```bash
./make-dmg.sh
```

Output:

- `build/AudioAgent.dmg`

## Architecture

### High-Level Structure

```text
M4BToolApp.swift      Native macOS host app
web/index.html        Embedded UI shell
web/assets/           Embedded CSS and JavaScript
make-app.sh           App packaging
make-dmg.sh           DMG packaging
build/                Generated app artifacts
```

### Runtime Model

- `M4BToolApp.swift` creates the macOS window and hosts a `WKWebView`
- The app loads `web/index.html` directly from bundled app resources
- JavaScript talks to Swift through `WKScriptMessageHandler`
- File listing, rename, delete, preview, Finder reveal, import, and recording are handled natively

There is no local HTTP server in the current runtime path.

## Development Workflow

- Edit `web/` files for UI changes
- Edit `M4BToolApp.swift` for native integrations and bridge handlers
- Rebuild with `./make-app.sh` after Swift changes
- Rebuild the DMG with `./make-dmg.sh` when release artifacts need updating

## Important Notes

### Dependencies

- macOS is required for building and running the app
- Swift tooling is required for local builds
- `ffmpeg` should be available if recording-related workflows or audio probing need it

### What To Avoid Reintroducing

Do not reintroduce these legacy concepts unless explicitly requested:

- PHP runtime
- Composer-based app startup
- browser-served localhost UI
- login layers
- projects/documents navigation
- merge/split task orchestration

## Review Guidance

When reviewing changes, optimize for:

- consistency with the recordings-only product scope
- native-first architecture
- minimal runtime dependencies
- clean packaging with no obsolete legacy assets
