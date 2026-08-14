# Analysis Mode Split Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Split analysis configuration into `IMA`, `API`, and `model/provider` modes so AudioAgent can support task-style speech APIs such as Volcengine without overloading the existing model settings.

**Architecture:** Keep the current native-first analysis trigger flow, but expand the persisted config schema and UI to describe three analysis modes explicitly. Route runtime analysis requests through the selected mode while leaving the new `API` path as a structured placeholder for the later real Volcengine integration.

**Tech Stack:** Swift, WKWebView bridge, UserDefaults, vanilla JavaScript, HTML, CSS

---

### Task 1: Expand the persisted analysis schema

**Files:**
- Modify: `/Users/wangdafeng/m4b-tool/M4BToolApp.swift`

**Step 1: Add analysis mode/config types**

- Add a new enum for `api` mode and extend the config with API-specific fields such as api type, base URL, API key, resource ID, language, and switches.

**Step 2: Update serialization payloads**

- Include the new mode and API fields in `analysisConfigPayload()` and `saveAnalysisConfig(from:)`.

**Step 3: Update defaults**

- Set sensible defaults so old configs migrate cleanly without crashes.

### Task 2: Update the settings UI

**Files:**
- Modify: `/Users/wangdafeng/m4b-tool/web/index.html`
- Modify: `/Users/wangdafeng/m4b-tool/web/assets/css/style.css`

**Step 1: Add the new mode structure**

- Replace the old two-mode language with a three-mode layout: `IMA`, `API`, `模型`.

**Step 2: Add API-specific fields**

- Add masked API key input plus supporting API settings.

**Step 3: Add conditional sections**

- Style sections so only the selected mode’s settings are shown.

### Task 3: Update front-end state and rendering

**Files:**
- Modify: `/Users/wangdafeng/m4b-tool/web/assets/js/app.js`

**Step 1: Normalize the new config shape**

- Expand default config and normalization helpers.

**Step 2: Render conditional settings**

- Populate all fields, update summary chips, and toggle settings visibility based on the selected mode.

**Step 3: Update action menus**

- Add `API 分析` to the list actions and keep the default analysis action aligned with the configured target.

### Task 4: Route runtime analysis by mode

**Files:**
- Modify: `/Users/wangdafeng/m4b-tool/M4BToolApp.swift`
- Modify: `/Users/wangdafeng/m4b-tool/web/assets/js/app.js`

**Step 1: Expand trigger routing**

- Support explicit `api` analysis target routing from the web layer to the native layer.

**Step 2: Add API placeholder handling**

- Return structured placeholder records/messages for API mode, ready for later Volcengine submit/query integration.

**Step 3: Keep existing IMA flow stable**

- Preserve current local IMA launching behavior.

### Task 5: Validate and hand off

**Files:**
- Modify: `/Users/wangdafeng/m4b-tool/web/index.html`
- Modify: `/Users/wangdafeng/m4b-tool/web/assets/css/style.css`
- Modify: `/Users/wangdafeng/m4b-tool/web/assets/js/app.js`
- Modify: `/Users/wangdafeng/m4b-tool/M4BToolApp.swift`

**Step 1: Check diagnostics**

- Run diagnostics on edited files and fix introduced issues.

**Step 2: Smoke-check behavior**

- Verify settings load/save, mode switching, and analysis menu rendering.

**Step 3: Summarize the remaining gap**

- Document that real Volcengine HTTP submit/query is still a follow-up step on top of the new `API` mode.
