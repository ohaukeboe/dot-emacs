# ADR 0013: A design document's code runs in the sandbox; Emacs only draws

**Status:** Accepted (2026-12-05). Extends ADR 0012; leaves ADR 0004
unchanged.

A design document (`docs/design/<slug>/design.org`) may compute: a source
block in any Babel language marked `:eval yes`, and table formulas, Lisp ones
included. That code runs in one place only: `design-doc-run <path>`, a batch
Emacs the agent starts with its shell tool inside the Claude Code sandbox. It
executes the marked blocks, recalculates the tables, checks the LaTeX
fragments with tectonic and saves the file. It refuses to run where it can
create a file in `$HOME`, the test `agent-sandbox-probe` uses.

The user's Emacs, through the `open_design_doc` MCP tool, executes only the
drawn languages, `mermaid`, `plantuml`, `dot` and `html`, because they need
a browser the sandbox cannot start (ADR 0012) or the theme's colours. Their
header arguments are limited to `:file` (under `img/`), `:width`,
`:height`, `:exports`, `:results`, `:eval`, `:fold` and Mermaid's
`:theme`, by constants rather than options. The tool reads the file with
local variables off, recalculates no table and evaluates nothing else.

The line is drawn by process, not by inspecting code. Lisp cannot be confined
inside the running Emacs, and a language allowlist cannot say what a Python
block will touch. The sandbox can: what a block may do there is bounded by
ADR 0004, the project directory and the temp directory. The header-argument
limit keeps the line for the drawn languages: `:var`, `:dir` and `:cmdline`
would evaluate Lisp or pick an executable in the user's Emacs.

This implements FR-036 to FR-038 of
`specs/027-system-design-document/spec.md`; research R6 there has the
detail.

We rejected three alternatives:

- **An allowlist of languages and no Lisp formulas**, run in Emacs. Too
  narrow for what a design document computes, and still code with the user's
  access.
- **Everything in the user's Emacs.** Agent-written code with full access,
  against ADR 0004.
- **Emacs starting its own bubblewrap.** A second sandbox policy to keep equal
  to the first.

## Consequences

- A document that computes needs `design-doc-run` before `open_design_doc`;
  a marked block without a result is an error that says so.
- The four drawn languages run with the user's access, from a fixed command
  line. PlantUML's `!include`, `!import` and remote themes, and Graphviz's
  `image` and `imagepath` attributes, could read a local file into a picture;
  the tool refuses them in a block's source.
- An `html` block runs script in headless Chromium with the network, as it
  does when executed by hand.
- When the user presses `C-c C-c` on a block or recalculates a table in their
  own Emacs, it runs with their access, as in any Org file. The document's
  default `:eval no` makes that a deliberate act for code blocks.

## Amendment (2026-12-29): the sandbox is the agent box

The agent box (ADR 0016) replaced the Claude Code sandbox. `design-doc-run` runs
in it and still refuses to run where it can create a file in `$HOME`. So it also
refuses in a session without a box, such as Claude in a Rex tab today. A block
can now also write the state directories of the box and reach the network. The
line between the agent's side and the user's Emacs does not change.
