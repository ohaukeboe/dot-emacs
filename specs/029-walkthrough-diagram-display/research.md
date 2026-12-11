# Research: Walkthrough diagrams stay rendered

## R1: Why the image goes away

- **Finding**: In the open walkthrough `mottak.json`, the two diagrams already fontified (`fontified` = t) had lost their `display` property. The diagram not yet fontified kept it. All three SVG files were in the cache. When the image was put back with `walkthrough--show-diagram` and then `font-lock-flush` and `font-lock-ensure` ran on the block, the image went away again.
- **Cause**: `font-lock-unfontify-region` removes every property in `font-lock-extra-managed-props`. In the walkthrough buffer that variable is not buffer-local, and its global value is `(display)`. Customize reports the global value as `rogue`: code set it outside Customize.
- **Source of the global value**: `svg-tag-mode-on` (`svg-tag-mode.el`, line 283) runs `(add-to-list 'font-lock-extra-managed-props 'display)`. In a buffer with no local value, `add-to-list` changes the global value. The config enables svg-tag-mode in Org buffers (`workstation/emacs/config.org`, section "SVG tag").
- **Not the cause**: `my/org-document-look--keywords` (`config.org`, line 4154) uses `setq-local`. markdown-mode sets the variable through `font-lock-defaults`, which is buffer-local. The walkthrough renders Markdown in a temporary buffer.

## R2: Where to fix it

- **Decision**: In `walkthrough-mode`, set `font-lock-extra-managed-props` buffer-local to its current value without `display`.
- **Rationale**: The walkthrough buffer owns its `display` properties: font-lock never puts `display` there, so font-lock must never clear it. The fix holds whatever any other package does to the global value. It changes no other buffer (FR-007). It is one line.
- **Alternatives considered**:
  - *Fix the leak in svg-tag-mode* (an `:around` advice or `setq-local` before `svg-tag-mode-on`). It fixes the root of the global value, but it changes every buffer that has `display` properties not made by font-lock, which FR-007 forbids in this feature. The walkthrough would still break on the next package that leaks the same way. Recommended as a separate beads issue.
  - *Overlays instead of a `display` text property.* Font-lock does not touch overlays, but the toggle, the comment code and `walkthrough--show-rendered` all read the text property. A larger change for the same result.
  - *Re-apply images after each fontification* (a jit-lock function). More code, and the image would flicker (SC-003).
  - *Turn font-lock off in the buffer.* Magit uses `font-lock-face`, which needs font-lock. Rejected.

## R3: How to test it

- **Decision**: One ERT test in `walkthrough-test.el`. It binds the global `font-lock-extra-managed-props` to `'(display)`, opens a walkthrough with a Mermaid block through the stub renderer, makes `display-graphic-p` return t (as the tests near line 2959 do), runs `font-lock-ensure` on the buffer, and checks that the block still has an `image` display.
- **Rationale**: It fails without the fix and passes with it (SC-004). It needs no real renderer, so it belongs in `test-walkthrough`, not in `test-walkthrough-mermaid`.
