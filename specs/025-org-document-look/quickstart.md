# Quickstart: validate the Org document look

## Prerequisites

- Build and switch the home configuration (or start a fresh `emacs -Q -l`
  from the built config):
  `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`
- A sample file `sample.org` in a scratch directory with: `#+title:`,
  headings at levels 1–3, a TODO, a WAIT, a DONE heading, a tag, a
  `:PROPERTIES:` and a `:LOGBOOK:` drawer, a `:UNNUMBERED: t` heading, a
  table, a `#+begin_src emacs-lisp` block, inline `=verbatim=` and
  `~code~`, a LaTeX fragment, a timestamp and a `[2/3]` cookie.

## Steps

1. **ERT**: `cd workstation/emacs && emacs -batch -l config-test.el -f
   ert-run-tests-batch-and-exit`. All pass.
2. **Look (US1, SC-001–003)**: open `sample.org`. Compare with option C of the
   mockup (https://claude.ai/artifact/AbyR7THJkWpghpuQdLTJ9U). No stars, no
   `#+title:`, no `:PROPERTIES:`/`:END:`, no `#+begin_src`/`#+end_src`
   visible; headings one colour; numbers `1`, `1.1`, `1.1.1`; the
   UNNUMBERED heading has none.
3. **Blocks and keywords (R6)**: begin line shows only `emacs-lisp`; end line
   empty; `C-c C-c` in the block still runs it.
4. **Alignment (US2, SC-004)**: edit a table cell, `C-c C-c`: columns align.
   Scroll `workstation/emacs/config.org`: every table and block aligned.
5. **Labels (US3)**: `C-c C-t` cycles a heading; the label changes at once.
6. **Drawers (US4)**: drawers open folded to one dim line; `TAB` on one
   expands it, again collapses it. `C-c C-x p` sets a property while
   collapsed.
7. **Raw view (US5, SC-007)**: with two Org buffers open, `C-c t v` in one:
   it shows raw Org; the other does not change. `C-c t v` again restores it.
8. **Export (SC-006)**: before the change, export `sample.org` to HTML
   (`C-c C-e h h`) and LaTeX (`C-c C-e l l`); keep the files. After it,
   export again; `cmp` each pair: identical.
9. **Load time (SC-005)**: before and after, run
   `(benchmark-run 1 (find-file "workstation/emacs/config.org"))` in a fresh
   frame (kill the buffer between runs, three runs each, take the median).
   After ≤ 1.2 × before.
10. **Terminal (FR-015)**: `emacsclient -t sample.org`: readable, no errors in
    `*Messages*`.
11. **Present**: `M-x org-present` and back: works, numbers scale.
