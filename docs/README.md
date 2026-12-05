This folder is for testing html/js code.  
Preview:  https://html.ferro.pro/

# index.htm
1. **Added `Github` & `Local` tabs in [index.htm](file:///data/scripts/docs/index.htm)**:
   - Replaced the automatic `fetchLocalFiles()`-first fallback with explicit **Github** (online mode, default) and **Local** tabs.
   - Persists the selected tab in `localStorage` (`docs_mode`) and URL hash (`#github` / `#local`), and also accepts `?tab=local` / `?mode=local`.
   - **Github** tab fetches the live repository tree from GitHub API (`fetchGitHubTree()`).
   - **Local** tab fetches `./cache/files.json` with `cache: 'no-store'` (plus a **↻ Refresh** button and an optional **📂 Pick Folder** button using `window.showDirectoryPicker` when supported by the browser).
   - **Latest Updated Local Files**: Displays a **Latest Updated Local Files** section at the top of the **Local** tab sorted newest-first by `mtimeMs` (up to 10 items, excluding `index.htm`), and displays each file's modified timestamp in the directory tree below.
2. **Added modification timestamps in [generate-files-json.js](file:///data/scripts/docs/cache/generate-files-json.js) and regenerated [files.json](file:///data/scripts/docs/cache/files.json)**:
   - Each file entry now includes `mtime` and `mtimeMs`, and the root includes `generatedAt`.
   - Regenerated [files.json](file:///data/scripts/docs/cache/files.json) so newly added local files such as [qr-code.html](file:///data/scripts/docs/vue3/qr-code.html) appear immediately.
3. **Live manifest refresh in [server.js](file:///data/scripts/docs/server.js)**:
   - Strips query strings (fixing cache-busted requests like `/cache/files.json?t=...`), prevents path traversal outside the docs directory, and regenerates [files.json](file:///data/scripts/docs/cache/files.json) dynamically on every request to `/cache/files.json` or `/api/files`.

### Verification
- Verified inline JS syntax in [index.htm](file:///data/scripts/docs/index.htm) via `node`.
- Regenerated [files.json](file:///data/scripts/docs/cache/files.json) via `node /data/scripts/docs/cache/generate-files-json.js` and confirmed `vue3/qr-code.html` is included with `mtime`/`mtimeMs`.
- Verified [server.js](file:///data/scripts/docs/server.js) serves `/cache/files.json?t=123` with HTTP `200`, `generatedAt`, and `vue3/qr-code.html`.
- Verified Caddy on port `8102` in container `301` serves the updated `index.htm` tabs and `cache/files.json`.

> [!NOTE]
> If you open the page via `node /data/scripts/docs/server.js` (port `8003`), `./cache/files.json` is regenerated on every refresh. If you view it via Caddy's static `file_server` on port `8102`, re-run `node /data/scripts/docs/cache/generate-files-json.js` after adding new files (or use **📂 Pick Folder** in a Chromium secure context) unless Caddy proxies `/cache/files.json` to `server.js`.