# AudioAgent Embedded UI Notes

## Purpose

The `web/` directory is no longer a standalone web product.

It now contains the local HTML, CSS, and JavaScript resources that are bundled into `AudioAgent.app` and loaded directly by `WKWebView`.

Current UI scope:

- recordings list
- import
- search
- rename
- delete
- preview
- reveal in Finder
- recording status refresh

## Runtime Model

The embedded UI is loaded from local files inside the app bundle.

It no longer depends on:

- `php -S`
- `api.php`
- `start.sh`
- `update_api.php`
- browser-based access via `http://localhost`

Instead, file operations are handled by native Swift bridge handlers exposed from `M4BToolApp.swift`.

## Key Files

```text
web/
├── index.html
├── assets/
│   ├── css/
│   └── js/
└── README.md
```

## Developer Notes

- Edit `web/index.html` and `web/assets/` for UI changes
- Edit `M4BToolApp.swift` for native bridge and system integration changes
- Rebuild the app with `./make-app.sh` after Swift changes

## Removed Legacy Scope

The following legacy capabilities are no longer part of the product:

- merge
- split
- Google login
- projects
- documents
- PHP backend runtime
- standalone browser workflow
