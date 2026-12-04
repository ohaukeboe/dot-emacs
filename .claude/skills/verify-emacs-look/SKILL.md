---
name: verify-emacs-look
description: See an Emacs display change working before calling it done — render an Org (or other) file headlessly with the config.org sections that drive the look, then Read the PNG. Use after editing faces, org-modern, olivetti, mixed-pitch, the Org document look, visual-wrap or anything else that changes how buffers look, or when asked to screenshot or visually check Emacs.
---

# Verify the Emacs look visually

ERT (`workstation/emacs/config-test.el`) and `nix flake check` only prove
the config parses and holds its pins. Look at it too: render a sample file
in a real GUI frame on a headless Wayland compositor, and Read the image.

## Render

```bash
bash .claude/skills/verify-emacs-look/render.sh FILE OUT.png [ELISP]
```

- Write `OUT.png` to the scratchpad, then `Read` it. The script prints
  the path, and any `render: <section>: <error>` lines from loading the
  config. `OUT.png.log` holds `*Messages*`.
- `ELISP` runs in the file's buffer before the capture, e.g.
  `'(my/org-document-look-mode -1)'` for the raw view, or
  `'(progn (setq-default olivetti-body-width 60) (my/org-document-look-mode -1) (my/org-document-look-mode 1))'`
  for a narrow column.
- `RENDER_SECTIONS` picks the config.org headings whose elisp blocks are
  evaluated (comma-separated; default
  `Theme,Olivetti,Org,Org-modern,SVG tag,Document look`). Add the heading
  of whatever you changed. The working tree's config.org is read, so no
  rebuild is needed for config edits.
- Emacs and its packages come from the home generation
  (`nix build` of `homeConfigurations."oskar@x86_64-linux".activationPackage`).
  A newly added package needs that build to include it first. `EMACS=`
  overrides the binary.
- Frame: 110×30 columns, `RobotoMono Nerd Font-12`, point at the end.

## Samples

`samples/document.org` (title, headings with numbers, wrapped prose,
nested list, TODO with tag, table with hline and an empty cell, DONE) and
`samples/lists.org` (three list levels and a numbered item, all
wrapping). Render a sample with the change on and off and compare.

## What to check

- Headings and the title start at the left edge of the olivetti column.
- Table bars line up in every row; hlines meet them without a stub.
- Wrapped list lines start under the item's text, at every level.
- Side margins are there (olivetti), prose is sans and larger, tables and
  code stay monospace.

## Gotchas

- The script renders a copy of FILE in its temp dir: a read-only file
  (the sandbox makes `.claude/` read-only) hangs Emacs until the 40 s
  timeout.
- weston, not cage: cage needs Xwayland, which cannot use `/tmp/.X11-unix`
  in the sandbox.
- The script makes a short `/tmp/er.XXXX` runtime dir: a long path breaks
  the 108-byte Unix socket limit.
- No D-Bus or real fonts beyond what Nix provides; `font-exists-p` and
  `my/nextcloud-dir-expand` are stubbed in `render.el`.
- A section that errors is logged and skipped, so read the `render:`
  lines before trusting the image.
