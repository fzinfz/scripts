---
name: md-html-static-elements
overview: 将 md.html 中动态创建的 preview textarea、Copy/Reset 按钮及 hint 标签改为静态 HTML 元素，通过 d-none 类切换显示/隐藏。
todos:
  - id: add-static-html
    content: Add static textarea preview and Copy/Reset/hint elements in HTML with d-none
    status: completed
  - id: refactor-js-toggle
    content: "Refactor JS: replace dynamic create/remove with d-none class toggling"
    status: completed
    dependencies:
      - add-static-html
  - id: verify-lint
    content: Verify file with linter and fix any errors
    status: completed
    dependencies:
      - refactor-js-toggle
---

## Product Overview

Refactor `/data/scripts/docs/md.html` so that dynamically created HTML elements (preview textarea, Copy/Reset buttons, hint label) are written statically in the HTML markup and shown/hidden via Bootstrap's `d-none` CSS class, instead of being dynamically created and destroyed by JavaScript.

## Core Features

- **Static preview elements**: Both `<div id="preview">` (HTML rendered preview) and `<textarea id="preview_edit">` (edited markdown textarea) exist statically in HTML; JavaScript toggles `d-none` to switch between them.
- **Static toolbar buttons**: Copy button, hint label, and Reset button exist statically in the right-side toolbar div; JavaScript toggles `d-none` to show/hide them.
- **Simplified JavaScript**: Remove all `$('<element>')` dynamic creation, `.replaceAll()`, `.before()`, `.after()`, and `.remove()` calls; replace with `addClass('d-none')` / `removeClass('d-none')` toggles.
- **Preserved behavior**: Focus on `#columns_to_delete` shows textarea + buttons; Reset click hides textarea + buttons and restores div preview; Copy copies textarea content; column deletion still works.

## Tech Stack

- Existing HTML5 + Bootstrap 4 (alpha 6) + jQuery 3.2.1 + Showdown 1.8.5
- No new dependencies; uses Bootstrap's built-in `d-none` utility class for visibility toggling

## Implementation Approach

High-level strategy: **coexisting static DOM nodes with CSS visibility toggling**.

1. **Static HTML markup**: Add the textarea preview and the three toolbar elements (Copy button, hint label, Reset button) directly into the HTML with `d-none` class so they are hidden by default.
2. **JavaScript refactor**: Replace the three functions `switchToTextareaPreview()`, `addPreviewButtons()`, and `resetPreview()` with pure class-toggle logic. Remove `previewIsTextarea` state variable since visibility is now encoded in the DOM classes.
3. **Render function update**: `renderPreview()` will check which preview element is visible and update the correct one (HTML into div, markdown into textarea).
4. **Event binding cleanup**: Remove guard checks like `if ($('#btn_copy_preview').length) return;` since elements always exist. Bind click handlers once at startup instead of re-binding on dynamic insertion.

## Implementation Notes

- Use Bootstrap 4's `d-none` (not `hidden`) as it's the canonical Bootstrap 4 utility.
- The right-side toolbar div should use flexbox (`d-flex`) so that showing/hiding the Copy/Reset buttons does not shift the position of the `#columns_to_delete` input. The input remains the last flex child.
- Preserve all existing comments and code structure; only modify the preview-rendering and button-management sections.
- Keep `updatePreview()`, `parseColumnSpec()`, `deleteColumnsFromMarkdown()`, conversion functions, and event bindings untouched except for the `renderPreview()` call path.

## Directory Structure

```
/data/scripts/docs/md.html  # [MODIFY] Single-file refactor:
                             #   - Add static textarea + buttons in HTML
                             #   - Replace dynamic DOM creation with d-none toggles
                             #   - Update preview render logic
```