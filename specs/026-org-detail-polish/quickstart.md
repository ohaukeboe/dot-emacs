# Quickstart: Org Detail Polish

Validation scenarios. Paths under `$S` are the session scratchpad
(`…/scratchpad/025/`), where the render harness of feature 025 lives.

## Prerequisites

- `render.el` and the weston headless command from feature 025.
- A sample `$S/render-026.org` with: a bulleted list of 3 links; a paragraph
  with a link and `~KanApnes~`; a 3-line colon block with one empty `:` line
  and one line longer than the column; a colon block in a list item; a heading
  tagged `:ATTACH:`, one `:ARCHIVE:hw:`, one `:hw:fest:`; two list items
  starting with `<<qr-scanner>>` and `<<react-qr-scanner>>`; a source block
  and a table.

## Scenarios

1. **Links (US1)**: render with the look on. Expect underlines to start at
   the first letter; links not bold. Batch: the space after the bullet has a
   `:align-to` display and no `org-link` face.
2. **Colon blocks (US2)**: expect no colons, one unbroken grey bar per block
   (wrapped and empty rows included), text in default colour and larger than
   before; inline code orange without a box; source block and table as in
   feature 025.
3. **Tags (US3)**: expect a paperclip, an archive icon followed by "hw", and
   "hw · fest", all grey. `C-c C-q` and `org-match-sparse-tree` with
   `hw` work as before.
4. **Targets (US4)**: expect two grey arrows. Render again with point moved
   onto the first target: it shows `<<qr-scanner>>`. Batch: set point inside,
   run `post-command-hook`, check the display is gone; move out, check it is
   back.
5. **Raw view**: render with `(my/org-document-look-mode -1)`; compare with a
   render made before the change (SC-007).
6. **Narrow column**: render with `olivetti-body-width` 60; the long colon
   line wraps with the bar on both rows.

## Gates

```bash
cd workstation/emacs && emacs -batch -l config-test.el -f ert-run-tests-batch-and-exit
nix fmt
nix flake check
nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'
```

Open time (SC-008) and exports (SC-009): rerun `$S/extra3.el` and
`$S/smoke3.el` from feature 025.
