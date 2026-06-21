# Native Recordings-Only Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Convert AudioAgent into a native macOS recordings-only app with search and import, while removing split/merge, PHP/Web backend dependencies, Google login, projects, documents, and tabbed navigation.

**Architecture:** Keep the existing native recording engines in Swift, replace the web-driven shell with a native recordings list UI, and move file scanning/persistence into Swift services. Use the current `web/` and PHP code only as migration reference; once the native recordings flow is complete, delete the old web/PHP path and simplify packaging to a pure native build.

**Tech Stack:** Swift, AppKit, AVFoundation, ScreenCaptureKit, QuickLook, Foundation JSON persistence, shell-based build via `swiftc`

---

## Pre-Flight Notes

- There is no dedicated Swift test target in this repository today.
- For this iteration, use:
  - compile smoke checks via `./make-app.sh`
  - focused grep checks to verify removed legacy surfaces
  - manual verification of the app flow
- Do not add new product features beyond:
  - recordings list
  - record now
  - import
  - search
  - rename
  - delete
  - preview
  - reveal in Finder
- Do not preserve legacy login, projects, documents, merge, split, or tabbed navigation in the new native UI.

### Task 1: Capture The Current Legacy Surface Area

**Files:**
- Modify: `web/index.html`
- Modify: `web/assets/js/app.js`
- Modify: `web/api.php`
- Modify: `M4BToolApp.swift`

**Step 1: Record the current removal targets**

Run:

```bash
grep -nE 'login-overlay|projects-tab|documents-tab|quick-merge-tab|google-login-button' web/index.html
grep -nE 'GOOGLE_CLIENT_ID|initAuth|showLoginOverlay|showAuthenticatedContent|projects|documents|quick-merge' web/assets/js/app.js | head -n 80
grep -nE 'merge|split|persist_|upload_paths|list_output|status|task_info|reorder' web/api.php | head -n 120
grep -nE 'WKWebView|startServer|prepareEnvironment|resourcePath.*web' M4BToolApp.swift
```

Expected: Hits confirm all legacy surfaces still exist.

**Step 2: Save a working branch checkpoint**

Run:

```bash
git status --short
git add -A
git commit -m "chore: checkpoint before native recordings-only migration"
```

Expected: Clean checkpoint commit exists before destructive cleanup begins.

**Step 3: Commit**

```bash
git status --short
```

Expected: Clean working tree.

### Task 2: Remove Legacy Product Surfaces From The Web Shell First

**Files:**
- Modify: `web/index.html`
- Modify: `web/assets/js/app.js`

**Step 1: Remove the login gate from the HTML**

Edit `web/index.html` so it no longer contains:

```html
<div id="login-overlay" class="login-overlay">
```

Also remove:

```html
<div id="google-login-button"></div>
```

Expected result: HTML opens directly into app content without a login overlay.

**Step 2: Collapse navigation to a single recordings view**

Edit `web/index.html` so it no longer contains tab buttons or sections for:

- `projects-tab`
- `documents-tab`
- `quick-merge-tab` as a tabbed concept

Replace the top-level shell with one recordings page that still includes:

- `Record Now`
- `Import`
- global `Search`
- recordings file list

Expected result: the web shell becomes a single-page recordings list instead of a tabbed app.

**Step 3: Remove login, projects, and documents state from JS**

Delete from `web/assets/js/app.js`:

- `GOOGLE_CLIENT_ID`
- `initAuth()`
- `showLoginOverlay()`
- `showAuthenticatedContent()`
- Google sign-in handling
- `state.user`
- `state.projects`
- `state.documents`

Replace the initial state with the minimum needed:

```javascript
const state = {
  recordings: {
    directories: JSON.parse(localStorage.getItem('recording_directories') || '[]'),
    files: [],
    selectedFiles: [],
    currentPage: 0,
    editingFileIndex: null,
    highlightPath: null
  },
  isRecording: false,
  currentQuery: ''
};
```

Expected result: JS state no longer models auth, projects, or documents.

**Step 4: Remove merge flow from the web shell**

Delete or disable:

- `startQuickMerge()`
- `pollQuickMergeStatus()`
- `showQuickMergeResult()`
- merge result area rendering
- merge button state handling

Expected result: the web shell becomes recordings-management-only.

**Step 5: Smoke-check legacy UI references**

Run:

```bash
grep -nE 'login-overlay|google-login-button|projects-tab|documents-tab|btn-quick-merge|quick-merge-result-area' web/index.html web/assets/js/app.js
```

Expected: No matches, or only intentional comments marked for deletion in later tasks.

**Step 6: Commit**

```bash
git add web/index.html web/assets/js/app.js
git commit -m "refactor: collapse legacy web shell to recordings-only"
```

### Task 3: Remove Merge/Split And Related PHP Task Plumbing

**Files:**
- Modify: `web/api.php`
- Modify: `bin/m4b-tool.php`
- Modify: `src/library/Command/SplitCommand.php`
- Modify: `src/library/Command/MergeCommand.php`

**Step 1: Remove legacy API actions from `web/api.php`**

Delete the handlers for:

- `upload_paths`
- `upload`
- `task_info`
- `reorder`
- `merge`
- `status`
- `download`
- `list_output`
- `summarize`
- `persist_save`
- `persist_load`

Keep only the file-management routes that still matter during transition:

- `list_directory`
- `rename_file`
- `delete_recordings`
- `view_doc` if preview still depends on it during transition

Expected result: `web/api.php` no longer knows about merge/split/tasks/auth state.

**Step 2: Remove CLI command registration**

Edit `bin/m4b-tool.php` so the commands list no longer registers:

```php
new Command\SplitCommand(),
new Command\MergeCommand(),
```

Expected result: the CLI stops exposing split/merge even before PHP is fully removed.

**Step 3: Mark PHP command implementations for deletion**

If the code still compiles without them, delete:

- `src/library/Command/SplitCommand.php`
- `src/library/Command/MergeCommand.php`

If deletion must wait because of unresolved references, replace the classes with temporary stubs that throw a removal message:

```php
throw new RuntimeException('Split has been removed from AudioAgent.');
```

Expected result: no active product path remains for split/merge.

**Step 4: Verify removal**

Run:

```bash
grep -RInE 'action=merge|action=status|action=list_output|SplitCommand|MergeCommand|\\bsplit\\b|\\bmerge\\b' web bin src/library/Command | head -n 100
```

Expected: No active entrypoints remain except intentional migration notes.

**Step 5: Commit**

```bash
git add web/api.php bin/m4b-tool.php src/library/Command
git commit -m "refactor: remove split merge command path"
```

### Task 4: Introduce Native Domain Models And Services

**Files:**
- Create: `Native/Models/Recording.swift`
- Create: `Native/Models/AppConfig.swift`
- Create: `Native/Services/LibraryService.swift`
- Create: `Native/Services/PersistenceService.swift`
- Modify: `make-app.sh`

**Step 1: Create the `Recording` model**

Add `Native/Models/Recording.swift`:

```swift
import Foundation

struct Recording: Codable, Identifiable, Equatable {
    enum SourceType: String, Codable {
        case standard
        case meeting
        case imported
        case iphone
        case unknown
    }

    let id: String
    var name: String
    var filePath: String
    var createdAt: Date
    var modifiedAt: Date
    var duration: TimeInterval?
    var sourceType: SourceType
}
```

**Step 2: Create the `AppConfig` model**

Add `Native/Models/AppConfig.swift`:

```swift
import Foundation

struct AppConfig: Codable {
    var recordingDirectories: [String]
    var lastSearchQuery: String

    static let `default` = AppConfig(recordingDirectories: [], lastSearchQuery: "")
}
```

**Step 3: Create `PersistenceService`**

Add `Native/Services/PersistenceService.swift` to read and write:

- `config.json`
- `recordings-cache.json` if needed for UI speed

Start with methods:

```swift
final class PersistenceService {
    func loadConfig() -> AppConfig
    func saveConfig(_ config: AppConfig) throws
}
```

**Step 4: Create `LibraryService`**

Add `Native/Services/LibraryService.swift` with methods:

```swift
final class LibraryService {
    func scanRecordings(in directories: [String]) -> [Recording]
    func importFiles(urls: [URL], into directory: String) throws -> [Recording]
    func renameRecording(at path: String, to newName: String) throws -> Recording
    func deleteRecordings(at paths: [String]) throws
}
```

Initial implementation should support:

- audio file extension filtering
- modification timestamps
- file size reads
- stable sorting by latest first

**Step 5: Update `make-app.sh` to compile new Swift files**

Extend the `swiftc` invocation from:

```bash
swiftc -o "$MACOS/$APP_NAME" \
    ...
    M4BToolApp.swift
```

To include:

```bash
    Native/Models/Recording.swift \
    Native/Models/AppConfig.swift \
    Native/Services/PersistenceService.swift \
    Native/Services/LibraryService.swift \
    M4BToolApp.swift
```

**Step 6: Run compile smoke check**

Run:

```bash
./make-app.sh
```

Expected: Build completes successfully and produces `build/AudioAgent.app`.

**Step 7: Commit**

```bash
git add Native make-app.sh
git commit -m "feat: add native recordings models and services"
```

### Task 5: Replace The Web Root With A Native Recordings Window

**Files:**
- Modify: `M4BToolApp.swift`
- Modify: `Native/Services/LibraryService.swift`
- Modify: `Native/Services/PersistenceService.swift`

**Step 1: Stop booting the PHP server**

Delete or bypass:

- `serverProcess`
- `prepareEnvironment()`
- `startServer(withPHP:webDir:)`
- `webView.load(URLRequest(...localhost...))`

Expected result: app launch no longer depends on PHP or a local HTTP server.

**Step 2: Replace `WKWebView` as the main content**

Introduce native AppKit UI components in `M4BToolApp.swift`:

- `NSSearchField`
- `NSButton` for `Record Now`
- `NSButton` for `Import`
- `NSTableView` or `NSCollectionView` for recordings

Target layout:

```swift
searchField
recordButton importButton
recordingsTableView
```

Expected result: the main window is a native recordings list.

**Step 3: Wire native list loading**

At app launch:

- load config from `PersistenceService`
- seed `recordDir` into `recordingDirectories` if missing
- scan via `LibraryService`
- render the results

Expected result: app opens straight into the recordings list without login or tabs.

**Step 4: Add search filtering**

Search should filter in memory by file name:

```swift
filtered = allRecordings.filter { $0.name.localizedCaseInsensitiveContains(query) }
```

Expected result: search is instant and local.

**Step 5: Reconnect recording completion**

Update `handleRecordingFinished(path:)` so it:

- rescans the library
- refreshes the native list
- preserves highlight or selection if practical

Expected result: newly recorded files appear immediately in the native list.

**Step 6: Run compile smoke check**

Run:

```bash
./make-app.sh
```

Expected: Build succeeds with the new native root window.

**Step 7: Manual test**

Run:

```bash
open build/AudioAgent.app
```

Expected:

- app launches directly into the recordings list
- no login prompt
- no tabs
- no embedded web page

**Step 8: Commit**

```bash
git add M4BToolApp.swift Native
git commit -m "feat: replace web shell with native recordings window"
```

### Task 6: Rebuild The Core Recordings Actions Natively

**Files:**
- Modify: `M4BToolApp.swift`
- Modify: `Native/Services/LibraryService.swift`

**Step 1: Implement import action**

Re-use the existing `NSOpenPanel` path, but bind it directly to `LibraryService.importFiles`.

Expected result: imported audio files are copied into the default recordings directory and show up in the native list.

**Step 2: Implement rename action**

Add a selected-row action or contextual menu that prompts for a new name and calls:

```swift
libraryService.renameRecording(at: selected.filePath, to: newName)
```

Expected result: rename updates both file system state and the table view.

**Step 3: Implement delete action**

Add a destructive action with confirmation and call:

```swift
try libraryService.deleteRecordings(at: selectedPaths)
```

Expected result: deleted items disappear immediately from the native list.

**Step 4: Implement preview and Finder actions**

Keep or refactor the existing native helpers:

- `previewFile(path:)`
- `openInFinder(path:)`

Expected result: preview and Reveal in Finder work without any web bridge.

**Step 5: Add keyboard and toolbar polish**

Minimum expected shortcuts:

- `Cmd+F` focuses search
- `Space` previews selected file
- `Delete` deletes selected file after confirmation

**Step 6: Manual verification**

Verify:

- import works
- rename works
- delete works
- preview works
- Finder reveal works
- search filters the list correctly

**Step 7: Commit**

```bash
git add M4BToolApp.swift Native
git commit -m "feat: add native recordings management actions"
```

### Task 7: Remove Legacy Web/PHP Packaging And Runtime Dependencies

**Files:**
- Modify: `make-app.sh`
- Modify: `README.md`
- Modify: `README_CN.md`
- Modify: `.gitignore`
- Delete: `web/api.php`
- Delete: `web/index.html`
- Delete: `web/assets/js/app.js`
- Delete: `composer.json`
- Delete: `composer.lock`
- Delete: `bin/m4b-tool.php`
- Delete: `aagents-tool.sh`
- Delete: `m4b-tool.sh`
- Delete: `src/library/`

**Step 1: Stop packaging legacy web resources**

Remove from `make-app.sh`:

- `rsync` copy of `web/`
- copy of shell wrapper scripts
- PHP/web runtime assumptions in output text

Expected result: build only packages native assets that are still used.

**Step 2: Delete obsolete runtime files**

Delete only after Task 5 and Task 6 are verified:

- `web/`
- PHP CLI entrypoints
- composer files
- m4b PHP source tree

If some files are still needed for release tooling, shrink the deletion set and document the remaining dependency explicitly in the commit message.

**Step 3: Update docs**

Remove product references to:

- split
- merge
- Google login
- projects
- documents
- web UI
- PHP dependency

Rewrite the README to describe:

- native macOS recordings list
- import
- search
- record now
- rename/delete/preview

**Step 4: Verify repository cleanup**

Run:

```bash
grep -RInE 'split|merge|Google Login|projects|documents|api.php|m4b-tool.php|composer install' README.md README_CN.md make-app.sh M4BToolApp.swift web src bin 2>/dev/null | head -n 200
```

Expected: only intentional historical references remain, if any.

**Step 5: Commit**

```bash
git add -A
git commit -m "refactor: remove legacy web php runtime"
```

### Task 8: Final Verification And Release Readiness

**Files:**
- Modify: `make-dmg.sh`
- Modify: release scripts only if still needed

**Step 1: Build the app**

Run:

```bash
./make-app.sh
```

Expected: successful app bundle and zip artifact.

**Step 2: Build the DMG**

Run:

```bash
./make-dmg.sh
```

Expected: successful DMG artifact.

**Step 3: Final manual QA checklist**

Verify manually:

- launch app
- app opens directly to recordings list
- standard recording works
- meeting recording works if system permissions allow
- import works
- search works
- rename works
- delete works
- preview works
- Finder reveal works
- app quits cleanly

**Step 4: Final grep audit**

Run:

```bash
grep -RInE 'login|google|project|document|split|merge' M4BToolApp.swift Native README.md README_CN.md make-app.sh | head -n 200
```

Expected: only valid remaining strings appear, with no user-facing legacy surfaces.

**Step 5: Commit**

```bash
git add -A
git commit -m "release: ship native recordings-only app"
```

## Handoff Notes

- Prefer small commits after each task.
- If a task reveals an unexpected dependency on `web/` or PHP, stop and reduce scope rather than rebuilding legacy behavior.
- Keep the product surface intentionally small for this iteration.
- Do not re-introduce projects, documents, authentication, or merge/split in the native code.

