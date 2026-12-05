# Contract: the `open_design_doc` MCP tool

Registered in `config.org` with `claude-code-ide-make-tool`, beside
`open_walkthrough`. It calls `design-doc-open` in `design-doc.el`.

## Arguments

| Name   | Type    | Meaning                                      |
|--------|---------|----------------------------------------------|
| `path` | string  | Absolute path of the `design.org` file       |
| `show` | boolean | Optional, default true: display the document |

## What it does, in order

1. Refuses a path that is not a file named `*.org` under the session's
   project directory.
2. If a buffer visits the file and is modified: returns the unsaved-changes
   line and does nothing else. Otherwise visits or reverts it, with
   file-local variables off.
3. Checks every rule of [document-format.md](document-format.md) that needs
   no rendering. On any error: returns the errors; nothing is rendered or
   written.
4. Writes `AFFECTS` properties and the index block.
5. Renders each `mermaid`, `plantuml` and `dot` block whose stamp differs
   or whose image is missing, and executes `html` blocks that have no
   result. Collects errors B4.
6. Saves the file when it changed. The agent must read it again before its
   next edit.
7. On errors from step 5: returns them. Images that rendered stay. An
   `html` page is started, but what it shows is not checked.
8. Otherwise, with `show`, displays the buffer in a window that is not the
   Claude side window, at the top on first open and unmoved afterwards. In
   a terminal frame the diagrams show as links; nothing signals.

It never deletes a file and never writes outside the document's directory
and the stamp cache. It executes no code block, recalculates no table and
evaluates no formula: that is `design-doc-run`'s work, in the sandbox
(research R6). A code block marked `:eval yes` without a result is error
B6, which tells the agent to run that command first.

## Results

| Result                                        | Meaning                  |
|-----------------------------------------------|--------------------------|
| `Opened <path>: N diagrams, N open decisions, | Valid and on screen      |
| N remarks`                                    |                          |
| `Checked <path>: …` (same counts)             | Valid, `show` was false  |
| `Not checked: <path> has unsaved changes in   | Ask the user to save;    |
| Emacs`                                        | do not retry at once     |
| One error per line, `<place>: <problem>`      | Fix the file, call again |

`<place>` is a heading's `CUSTOM_ID`, a block's name, or `line N`. Examples:

```text
d2: OPEN decision has one option; it needs at least two
overview: assumes d1=A but D1 chose B
flow-ingest: mmdc: Parse error on line 3: ...
storage: table row is 104 columns wide (limit 90)
line 212: header argument :cmdline is not allowed on a plantuml block
volume: :eval yes but no result; run design-doc-run first
```

If the tool does not exist, Emacs is not connected: the skill has the agent
say so and give the path.

## The companion command: `design-doc-run`

```text
design-doc-run <path-to-design.org>
```

Run by the agent with its shell tool, before `open_design_doc`, whenever the
document has a code block marked `:eval yes`, a table formula or a LaTeX
fragment. A batch Emacs that loads `design-doc.el` and:

1. exits 2 with one line when it is not inside the Claude Code sandbox;
2. executes every block with `:eval yes` whose language is not a drawn one,
   in document order, with the document's directory as working directory,
   loading `ob-<language>` for each; a language Emacs has no support for
   is an error line;
3. recalculates every table;
4. compiles the LaTeX fragments (research R9);
5. saves the file when it changed.

Output: `Ran N blocks, N tables, N fragments` and exit 0, or one error per
line in the tool's format and exit 1. What a block may do is bounded by the
sandbox and by nothing else.
