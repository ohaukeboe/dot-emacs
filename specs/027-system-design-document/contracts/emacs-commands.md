# Contract: Emacs side (`design-doc.el`)

## Mode

`design-doc-mode`, a buffer-local minor mode, turned on from `org-mode-hook`
in a buffer with `#+DESIGN_DOC:` among its first keywords. It:

- gives OPEN, DECIDED and MOOT their faces and draws `remark` blocks so they
  stand out (accent bar, the user's remark face), in the document look;
- passes the theme's colours to PlantUML and Graphviz (research R3) for
  blocks of this buffer, through buffer-local Babel defaults, so a block
  the user executes by hand is themed like one the tool rendered;
- updates the index block and `AFFECTS` before each save;
- on open, queues a re-render of blocks whose stamp has other theme colours
  (`design-doc-rerender-on-theme-change`).

Turning it off restores the buffer's look. It changes no text except the
index block and `AFFECTS`.

## Commands

Keys are bound under one prefix in `design-doc-mode-map`, chosen in tasks
against the keys `config.org` already uses.

| Command                | Does                                                |
|------------------------|-----------------------------------------------------|
| `design-doc-remark`    | Inserts a `remark` block after the element at point |
|                        | (after the heading's drawer on a heading) and puts  |
|                        | point in it                                         |
| `design-doc-decide`    | In a decision: reads an option (completion over its |
|                        | options, the recommended one first) and a reason,   |
|                        | inserts a `Decide:` remark under the heading        |
| `design-doc-send`      | Saves, then sends the refine prompt. Refuses when   |
|                        | the file holds no remark                            |
| `design-doc-specify`   | On a proposed feature: sends the specify prompt.    |
|                        | With `C-u`, or elsewhere once confirmed: sends the  |
|                        | whole-design prompt                                 |
| `design-doc-next-open` | Moves to the next OPEN decision, wrapping           |
| `design-doc-render`    | Renders every diagram anew, ignoring stamps         |
| `design-doc-check`     | Runs the checks and lists the errors in the echo    |
|                        | area or a buffer; what the tool runs, for the user  |

## Prompts sent

Through `design-doc-send-function` (one argument, the prompt), set in
`config.org` to `claude-review-paste`. Paths are relative to the project
root when the file is in the project.

```text
Use the design-document skill: process the 3 remarks in
docs/design/reading-collector/design.org.
```

```text
Use the design-document skill: write a specification for
docs/design/reading-collector/design.org#f2.
```

```text
Use the design-document skill: write a specification for the whole design in
docs/design/reading-collector/design.org.
```

## Entry points for the configuration

- `(design-doc-open PATH &optional SHOW)`: the tool's body. Returns
  `(ok . SUMMARY)`, `(unsaved . PATH)` or `(errors . LINES)`.
- `(design-doc-validate)`: the checks without rendering, on the current
  buffer; returns the error lines.
- `(design-doc-batch-run)`: the body of `design-doc-run`, for batch Emacs;
  reads the path from the command line.
- `design-doc-drawn-languages` and `design-doc-drawn-header-args`: what
  Emacs executes and with which header arguments. Constants rather than
  options, so a file or a directory-local variable cannot widen them.
- `design-doc-max-table-width` (90), `design-doc-fold-lines` (40): options.

The package requires Org only. It names no agent and does not require
claude-code-ide, claude-review or magit-review.
