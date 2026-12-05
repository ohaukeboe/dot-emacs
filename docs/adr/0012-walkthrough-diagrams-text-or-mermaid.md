# ADR 0012: A walkthrough diagram is a text block or rendered Mermaid

**Status:** Accepted (2026-12-04). Amends ADR 0011. Amended 2026-12-05: the
renderer is pele.el, not `mmdc`; see the end.

A diagram in a step's explanation is one of two fenced blocks. A fenced `text`
block is shown as it is and may be at most 90 columns wide, as ADR 0011 said.
A fenced `mermaid` block is rendered by Emacs to an SVG image with `mmdc`
when the walkthrough is installed, and the buffer shows the image in place of
the block's source.

We added Mermaid because boxes drawn in text break down on branching graphs
and on sequences: the agent miscounts columns, and edges that cross cannot be
drawn at all. An image does not wrap, so a Mermaid block needs no width limit.
The text block stays for a flow simple enough to be a line of a few boxes.

We rejected three alternatives:

- **Text only.** That is ADR 0011 as it stood, and the reason for this ADR.
- **Rendering in the agent** before it opens the walkthrough. The agent's
  sandbox cannot start a browser, and the image would not follow the user's
  theme.
- **`ob-mermaid`.** It renders Org Babel blocks, and a walkthrough buffer is a
  Magit buffer.

## Consequences

- Installing a walkthrough starts a browser for each new diagram, about 2 s
  each. A diagram that does not render fails validation with Mermaid's first
  error line, so the agent fixes it.
- Images are cached under the git directory, in `walkthroughs/diagrams/`,
  keyed by the diagram's source and the theme's colours. Opening a walkthrough
  again renders nothing; a changed theme renders anew, in the background.
- A terminal frame, or a machine without `mmdc`, shows the block's source.
  Without `mmdc` the install does not fail.
- A review comment on a Mermaid diagram is about the whole diagram, not a line
  of it.
- The diagram's source is written by an agent, so Chromium's own sandbox stays
  on. `walkthrough-mermaid-browser-args` turns it off only where it cannot
  start.
- Labels are rendered as SVG text, not HTML, because the SVG library of Emacs
  leaves HTML labels blank. HTML in a label is therefore shown as text.

## Amendment (2026-12-05): pele.el renders the diagrams

The diagrams are now rendered by [pele.el](https://github.com/LuciusChen/pele.el),
which runs the Pele engine (Obsidian's Mermaid renderer) in a native Emacs
module built by `workstation/emacs/pele.nix`. It starts no browser, so a
render takes milliseconds instead of about 2 s, and the browser-sandbox
consequence above no longer applies. Org's `mermaid` blocks use the same
renderer, so both kinds of diagram look alike. Pele's layout differs slightly
from Mermaid.js, and icons and HTML in labels are drawn as text. Without
pele.el or its module the block's source is shown, as without `mmdc` before;
mermaid-cli is no longer installed.
