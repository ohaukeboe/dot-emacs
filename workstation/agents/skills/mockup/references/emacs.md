# Emacs

## Where the design system lives

Emacs has no component library. Its design system is the set of **faces**,
the fonts, and the packages that draw each part of the frame.

- **Theme**: the `load-theme` call in the configuration (`init.el`, or a
  literate `config.org`) names it. The colours are in the theme's source, in
  the package directory or the Nix store.
- **Face overrides**: `custom-set-faces`, `:custom-face` in `use-package`
  forms, and `set-face-attribute` calls. They win over the theme.
- **Fonts**: the `font` entry of `default-frame-alist`, and the `default`,
  `fixed-pitch` and `variable-pitch` faces.
- **The package that owns the target**: the mode line (`doom-modeline`,
  `mood-line`, a hand-written `mode-line-format`), completion (`vertico`,
  `corfu`, `marginalia`), menus (`transient`), Org and Magit buffers, and so
  on. Its options and its faces are the components.

When a tool that evaluates Emacs Lisp in the user's running Emacs is
available, ask Emacs for the real values instead of reading the theme:
`(face-attribute 'mode-line :background nil t)`, `(face-all-attributes
'default)`, `(frame-char-width)`, `(frame-char-height)`. The live values
include every override.

Check whether the user runs Emacs as a graphical frame or in a terminal. A
terminal has no images, no child frames, one font and one font size.

## What the platform cannot do

A buffer is lines of text in a grid of character cells. Design in rows and
columns of cells, not in pixels.

- **Faces can set**: foreground, background, weight, slant, underline (also
  wavy and coloured), overline, strike-through, a box of 1 or 2 pixels around
  the text, inverse video, height and family.
- **Faces cannot set**: rounded corners, shadows, gradients, opacity of one
  element, padding or margins. Space around text is made with space
  characters, `:align-to` display properties or the box's line width.
- **Layout** is the tiling of the frame into rectangular windows. Each window
  shows one buffer and can have a header line, a tab line, a mode line,
  fringes and margins. The frame can have a tab bar, and has the minibuffer
  and echo area at the bottom. Nothing overlaps, with one exception: child
  frames (`posframe`, `corfu`), which are plain rectangles with an optional
  border.
- **Columns** inside a buffer are aligned text. They hold only with a
  fixed-pitch font, or with pixel-wise `:align-to`. Tables, `tabulated-list`
  and `vtable` are the ready-made forms.
- **Images and icons**: inline images and SVG work in a graphical frame, one
  per piece of text. Rounded tags and pills are possible only as SVG images
  (`svg-lib`, `svg-tag-mode`). Icons are glyphs from an icon font
  (`nerd-icons`), one or two cells wide.
- **Motion**: almost none. No transitions. Feedback is a face change or a
  brief pulse.
- **Interaction** is by keyboard first. Show the key for each action where
  the real UI would (a transient menu, a hint line, `which-key`). The mouse
  can click buttons and highlight on hover with `mouse-face`, and nothing
  more.
- **Text scale**: heights other than the default break the cell grid for
  that line. Use them for headings the way Org does, not for layout.

Use only packages that the configuration already installs. An option that
needs a new package says so in its note.

## Drawing it

Draw an Emacs frame as a block with the `default` face's background and
foreground and the user's font, with `line-height` and character width set to
the real cell size. Use `white-space: pre` and `ch` units, so that everything
snaps to cells.

Make one CSS class for each face, named after the face (`.mode-line`,
`.font-lock-keyword-face`, `.vertico-current`), with only the properties a
face can have. Build windows, mode lines, the minibuffer and child frames as
plain rectangles. Show the cursor and the region when they matter to the
design.

Show the surroundings that the target lives in: a mode line mockup sits under
a window with buffer text, a completion mockup sits in the minibuffer under a
frame.
