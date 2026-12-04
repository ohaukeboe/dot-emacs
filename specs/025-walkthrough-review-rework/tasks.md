# Tasks: Walkthrough Review Rework

**Input**: Design documents from `/specs/025-walkthrough-review-rework/`

**Prerequisites**: plan.md, spec.md, research.md, data-model.md,
contracts/handoff-buffer.md, contracts/send-function.md, contracts/mcp-tools.md,
contracts/walkthrough-file.md, quickstart.md

**Tests**: ERT tests are included and written first. This follows the repo's
practice for `workstation/emacs/packages/*.el` (see
`specs/016-review-threads/tasks.md`). The glue in `config.org` and the skills
that stay in `config.org` (tool registration, `use-package` wiring) and the
skills have no suite and are verified with `quickstart.md`. The review-thread
glue moves into a package with its own suite (T024–T026).

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: US1 = hand-off buffer, US2 = marks and outcomes, US3 = threads in
  the Claude window, US4 = plan, US5 = design step and diagrams, US6 = reading

## Path Conventions

- Review package: `workstation/emacs/packages/magit-review.el`, suite
  `magit-review-test.el` beside it, run with `nix build .#test-magit-review -L`
- Walkthrough package: `workstation/emacs/packages/walkthrough.el`, suite
  `walkthrough-test.el` beside it, run with `nix build .#test-walkthrough -L`
- Thread glue: `workstation/emacs/packages/claude-review.el` (new in T024), suite
  `claude-review-test.el`, run with `nix build .#test-claude-review -L`
- Display tests (need a real window): `walkthrough-display-test.el`, run in a
  terminal frame by `tests/walkthrough.nix` (T005)
- Wiring and prose: `workstation/emacs/config.org`. Edit the `.org`, never
  generated `.el`.
- Skills: `workstation/agents/skills/<name>/SKILL.md`
- The two packages must not `require` each other at load; use the existing
  pattern (`(require 'walkthrough nil t)`, function variables, `declare-function`).
- Neither package may name Claude, a skill or `bd`. Such text is set from
  `config.org`.
- The flake sees only git-tracked files: `git add` new files before `nix build`.

---

## Phase 1: Setup (verify what research could not)

- [ ] T001 Verify the CLI behaviour research R2 relies on, by hand in a shell outside the agent sandbox (ask the user to run it if the sandbox blocks it). (a) `claude --help` lists `--session-id`. (b) `claude --resume <main-id> --fork-session --session-id <new uuid>` starts, and `~/.claude/sessions/<pid>.json` then has `sessionId` equal to that uuid; read only `*.json` there. (c) After exiting it, `claude --resume <that uuid>` shows the earlier message and keeps the same `sessionId`. Record the three results as a "Verified 2026-…" note under "Verify first" in `specs/025-walkthrough-review-rework/research.md`. If (a) or (b) fails, T028 uses the fallback (read the id from `sessions/<pid>.json` after the fork connects). If (c) fails on the id, T028's re-read after each delivery is what keeps ids right; if the history is missing, stop and revisit R2.
- [X] T002 [P] Verify the Mermaid renderer (research R8), all from the agent's shell. Already seen on 2026-12-04: `mmdc -p <config> -i t.mmd -o t.svg -b transparent` renders in 2.2 s inside the agent sandbox with the puppeteer config `{"args":["--no-sandbox","--user-data-dir=<tmp>/profile"]}` and `XDG_CONFIG_HOME`/`XDG_CACHE_HOME` pointed at a temp directory. Now check: (a) whether `--user-data-dir` alone, without `--no-sandbox`, also renders there; (b) `emacs -batch --eval "(princ (image-type-available-p 'svg))"` prints `t`; (c) the same render with the source on stdin (`-i -`). Record the three results in a "Verified" note under "Verify first" in `specs/025-walkthrough-review-rework/research.md`. T045 and T050 use them: Chromium's own sandbox stays on by default, because the diagram source is written by an agent.

---

## Phase 2: Foundational

Item keys, the string that names one review item to a thread and to a plan
(data-model.md "Item key"), block US2, US3 and US4. The display test harness
blocks the display tests of US5 and US6.

### Tests (write first, must fail)

- [X] T003 Add ERT tests in `workstation/emacs/packages/magit-review-test.el`: every comment created by `magit-review--add` gets a distinct integer `:id`; `magit-review-item-key` returns `comment:<n>` for a comment and `finding:<file base name>:<id>` for a finding item (from its `:walkthrough` and `:id`); the base name may itself contain colons (`:audit:workstation%2Fagents.json`), so a finding key is parsed by cutting the `finding:` prefix and splitting at the last colon, and a test covers such a name; `magit-review--resolve-key` returns the comment plist for a comment key, `(finding FILE ID)` for a finding key whose file is among the repository's installed walkthroughs, and nil for an unknown key or a discarded comment.

### Implementation

- [X] T004 In `workstation/emacs/packages/magit-review.el`, add a session counter and set `:id` in `magit-review--add`; add `magit-review-item-key` and `magit-review--resolve-key` (REPO KEY) as tested in T003. Add `:id`, `:outcome` and `:design-note` to the keys `magit-review--comment-target` leaves out, so they never count as part of a comment's target. Document the new keys in the `magit-review-comments` docstring.
- [X] T005 Add a display test harness, so tests that need a real window and redisplay run automatically (research R13). Create `workstation/emacs/packages/walkthrough-display-test.el` with one smoke test (a walkthrough buffer shown in the selected window has `window-body-width` above 120 in the harness's terminal). In `tests/walkthrough.nix`, after the batch suite, run it in a terminal frame under a pseudo-terminal: add `util-linux` (for `script`) and `epkgs.olivetti`, set the size with `stty rows 50 cols 160`, and start `emacs -nw -Q -L . -l walkthrough-display-test.el --eval` of a form that runs `ert-run-tests-batch` on the display tests, writes the report to a file and calls `kill-emacs` with 0 or 1; `cat` the report and fail the build on 1. Tests in this file call `(redisplay t)` before they read window state. `git add` the new file. If a terminal frame cannot start in the Nix build sandbox, say so in the file header of `tests/walkthrough.nix`, keep the file's tests runnable with `just` or a documented command outside the sandbox, and tell the user.

**Checkpoint**: Both suites pass; nothing behaves differently.

---

## Phase 3: User Story 1 — Review the hand-off before it is sent (P1) 🎯 MVP

**Goal**: `@ s` opens a buffer listing the items, a route and editable
instructions; nothing is sent before `C-c C-c`.

**Independent test**: `nix build .#test-magit-review -L` (T006) and
`nix build .#test-walkthrough -L` (T007). Nothing manual.

### Tests (write first, must fail)

- [X] T006 [US1] Add ERT tests in `workstation/emacs/packages/magit-review-test.el` for the hand-off draft, with a two-argument stub send function (contracts/handoff-buffer.md):
  - `magit-review-send` with pending items pops a buffer in `magit-review-handoff-mode` and does not call the stub; with nothing pending it signals `user-error` and creates no buffer.
  - The buffer lists every pending comment and accepted finding, included, each with kind or severity, title or first line, and place.
  - `SPC` on an item line excludes it; `C-c C-c` then calls the stub once with a TEXT that holds only the included items, in list order, and marks only those sent; the excluded item is still pending.
  - `C-c C-k` calls nothing and changes no state.
  - `C-c C-c` with every item excluded signals `user-error`.
  - TEXT starts with the buffer's instructions, also after they were edited.
  - `m` cycles `magit-review-route` through `overview`, `implement`, `spec` and replaces unedited instructions with that route's entry of `magit-review-route-instructions`.
  - With a prefix argument, `magit-review-send` calls the stub at once, with the instructions of the current route, and opens no buffer.
  - The stub is always called with exactly two arguments, also when `--thread` is set.
  - A discarded comment is gone from the list after `g`.
- [X] T007 [P] [US1] Add ERT tests in `workstation/emacs/packages/walkthrough-test.el` for `walkthrough-discussed-findings` (REPO): it returns, as hand-off items shaped like `walkthrough-accepted-findings`' and with `:discussed t`, the findings whose `state` is null and that have a `thread` or an `outcome` key; accepted, dismissed and sent findings and unmarked ones without either key are left out.

### Implementation

- [X] T008 [US1] In `workstation/emacs/packages/walkthrough.el`, add `walkthrough-discussed-findings` as tested in T007, reusing `walkthrough--hand-off-item`, and add `walkthrough-accept-id` (FILE ID) that sets a finding accepted without point, for the hand-off buffer.
- [X] T009 [US1] In `workstation/emacs/packages/magit-review.el`, add the route: defcustom `magit-review-route` of type `(choice (const overview) (const implement) (const spec))`, default `overview`, and defcustom `magit-review-route-instructions`, an alist from `overview`, `implement`, `spec` and `go` to instruction text. The defaults name no agent or skill: overview = reply with one line per item saying what you will change and wait for "go"; implement = implement the items; spec = write the items into a specification first, then implement from it; go = implement the approved plan steps. Each default says to follow an item's agreed outcome where it has one.
- [X] T010 [US1] In `workstation/emacs/packages/magit-review.el`, add `magit-review-handoff-mode` (derived from `special-mode`) and the draft (data-model.md "Hand-off draft": `repo`, `entries` as (item . included), `route`, `instructions`). Render the layout of contracts/handoff-buffer.md: header line with repo name and "<included> of <total> items → main instance", the "How" line, the item lines, and the instructions as the only editable region (everything else `read-only`, keys through a text-property keymap so typing in the instructions is not shadowed). Bind `C-c C-c`, `C-c C-k`, `C-c C-p`, `SPC`, `RET`, `k`, `m`, `g` exactly as the contract's key table says, including "asks before replacing edited ones" for `m`. Entries: `magit-review-items` included, then `walkthrough-discussed-findings` (when walkthrough is loaded) excluded and labelled "discussed, unmarked". An item with `:outcome` shows "⊙ outcome" at the line end.
- [X] T011 [US1] In `workstation/emacs/packages/magit-review.el`, make `magit-review-send` open the hand-off buffer, or with a prefix argument send at once. `C-c C-c` re-reads the entries, drops vanished items with a message, refuses an empty selection, accepts each included discussed finding with `walkthrough-accept-id`, then calls `magit-review--hand-off` with the included items, the instructions as INTRO and no thread. Change `magit-review-format` so a given INTRO replaces the whole opening sentence when it ends in a newline (the instructions), and keeps today's behaviour otherwise. `C-c C-p` shows that prompt in a read-only buffer. Make `magit-review-paste` paste the same prompt for all pending items with the current route.
- [X] T012 [US1] In `workstation/emacs/packages/magit-review.el`, make `magit-review--hand-off` never pass a thread for hand-offs from `magit-review-send` and `magit-review-paste`, remove the `-n` infix and the `hand-off` thread mode, relabel `-t` "Separate thread for d" (T028 later replaces it with `-m`, once threads live in the Claude window), and relabel `s` "Hand off (C-u: now)" (contracts/handoff-buffer.md "The @ menu"). A saved `--new-thread` value must be ignored without error. Update or delete the 016 tests in `magit-review-test.el` that cover `--new-thread` and threaded `@ s`/`@ p`.
- [X] T013 [US1] In `workstation/emacs/config.org`, in the magit-review `use-package` form, set `magit-review-route-instructions` to texts that name the user's skills: implement = "Implement the items below with /implement."; spec = "Write the items below into a spec with /to-spec, then implement it with /implement-spec."; overview and go as in T009 for now (T037 points them at the `review-plan` skill). Rewrite the prose above the form: `@ s` opens the hand-off buffer, its keys, the routes, `C-u @ s`, and that `-n` is gone.
- [X] T014 [P] [US1] Update `GLOSSARY.md` in this story's change (constitution IV), keeping the file's style and adding an _Avoid_ line where a near-synonym exists: **Review hand-off** (reviewed in the hand-off buffer first, carries a route, always goes to the main conversation; discussed but unmarked findings are offered); new **Hand-off buffer** and **Route**.

**Checkpoint**: `@ s` shows what will be sent and how; the user can cut items and edit the instructions. MVP.

---

## Phase 4: User Story 2 — Decide on a finding separately from discussing it (P1)

**Goal**: A reply or a question never changes a mark. An item holds an outcome
and an optional design note, shown with it and handed off with it.

**Independent test**: Both batch suites (T015, T016). Manual: quickstart steps
2–3, once US3 is done; before that, set an outcome with
`M-: (magit-review-set-outcome …)`.

### Tests (write first, must fail)

- [X] T015 [US2] Add ERT tests in `workstation/emacs/packages/walkthrough-test.el` (data-model.md "Finding (changed)"):
  - `walkthrough-reply` on an unmarked, a dismissed and a sent finding stores the reply and leaves `state` and `follow_up` as they were. Change the existing tests that expect a reply to accept.
  - `walkthrough-accept` on a sent finding sets `state` "accepted" and `follow_up` true; `walkthrough-dismiss` and `walkthrough-unmark` on a sent finding still signal `user-error`.
  - `walkthrough-set-outcome` (FILE ID OUTCOME &optional NOTE) writes `outcome` and, when given, `design_note`, changes no `state`, and works on findings in every state; an empty OUTCOME removes `outcome`.
  - The finding block shows a line "⊙ Outcome  <text>" and, with a note, "⊙ Design  <id>", after the body and before the reply.
  - `walkthrough--hand-off-item` carries `:outcome` and `:design-note`.
  - `outcome`, `design_note` and `thread` are known keys (not shown as "key: value" extra text), and a draft that contains any of them on a finding fails validation with `steps[N].findings[M].outcome: set by Emacs, not allowed in a draft` (same for the other two).
- [X] T016 [P] [US2] Add ERT tests in `workstation/emacs/packages/magit-review-test.el`:
  - `magit-review-set-outcome` (REPO KEY OUTCOME &optional NOTE) sets `:outcome`/`:design-note` on a comment found by key, calls `walkthrough-set-outcome` for a finding key (stub it), returns "Recorded on <heading of the item>", and signals an error with the text `item: no review item <key>` for an unknown key and `outcome: <n> characters, at most 600; put the rest in a design note` for a longer OUTCOME (contracts/mcp-tools.md).
  - `magit-review-format` of an item with `:outcome` appends the block of contracts/handoff-buffer.md verbatim: "Agreed outcome (from a discussion that is not in this conversation):", the outcome quoted with "> ", and with a note a line `Design note: <id>` followed by the text of `magit-review-design-note-hint` when that is non-nil.
  - `magit-review-comment-send` on a finding (stub `walkthrough-finding-at-point-p`) hands off the finding with the typed text as the comment text of the prompt, does not call `walkthrough-reply`, and leaves the finding's state alone.
  - `magit-review-edit-outcome` on a walkthrough finding calls `walkthrough-edit-outcome`; elsewhere it offers the repository's comments that have an outcome (the one on the thing at point first), reads the outcome prefilled, stores the new text, and removes `:outcome` and `:design-note` when the text is empty.

### Implementation

- [X] T017 [US2] In `workstation/emacs/packages/walkthrough.el`: remove the state and follow-up changes from `walkthrough-reply` and fix its docstring; allow `walkthrough-accept` on a sent finding, setting `follow_up`; add `outcome`, `design_note`, `thread` to `walkthrough--known-keys`; reject those three keys in `walkthrough--validate-schema`; add `walkthrough-set-outcome`; draw the outcome and design lines in `walkthrough--finding-block` with a new face `walkthrough-outcome` (inherit `success`); add `:outcome`/`:design-note` to `walkthrough--hand-off-item`. Add command `walkthrough-edit-outcome`, bound to `e` in `walkthrough-finding-map`: reads the outcome prefilled, empty removes it.
- [X] T018 [US2] In `workstation/emacs/packages/magit-review.el`: add `magit-review-set-outcome` and defcustom `magit-review-design-note-hint` (string or nil, default nil) as tested in T016; add the outcome block to `magit-review-format`; show a comment's outcome in `magit-review--annotate` and in `walkthrough--comment-line`'s caller data (pass `:outcome` through `magit-review-walkthrough-comments`) as a second line "⊙ <outcome>"; redecorate after an outcome is set. Change `magit-review--send-finding` so `@ d` on a finding reads a message (not prefilled with the reply), does not store it as the reply and does not mark the finding; the hand-off item gets the message as `:reply` for this one prompt only. Update the docstrings of `magit-review-comment` and `magit-review-comment-send`. Add the command `magit-review-edit-outcome` as tested (FR-015 for comments) and the menu entry `("e" "Edit outcome" magit-review-edit-outcome)` under "Comment".
- [X] T019 [US2] In `workstation/emacs/packages/walkthrough.el`, show a comment's outcome under its line in `walkthrough-redraw-comments` (second line, same indent, face `walkthrough-outcome`), reading `:outcome` from the comment plists it is given.
- [X] T020 [US2] In `workstation/emacs/config.org`, register the MCP tool `set_review_outcome` beside `magit_review_comments`, exactly as contracts/mcp-tools.md: args `item` (string), `outcome` (string), `design_note` (string, optional); it resolves the repository from `(claude-code-ide-mcp-server-get-session-context)` as the neighbouring tool does, calls `magit-review-set-outcome`, and returns its result or the error's message as one line. Set `magit-review-design-note-hint` to the string "(read it with `bd show <id>`)". Add a paragraph to the prose.
- [X] T021 [P] [US2] Update `GLOSSARY.md` in this story's change (constitution IV), keeping the file's style and adding an _Avoid_ line where a near-synonym exists: **Reply** (no longer accepts the finding; the text of `@ d` is not a reply), **Finding** (a sent one can be accepted again), **Follow-up** (made by accepting a sent finding, not by replying); new **Outcome** and **Design note**.

**Checkpoint**: Asking never accepts. An outcome set by hand or by tool is shown and reaches the hand-off prompt.

---

## Phase 5: User Story 3 — Talk about the thing at point inside the Claude window (P2)

**Goal**: `@ d` opens the item's thread in the Claude window that is already
there; the thread is found again by id after it was closed.

**Independent test**: `nix build .#test-claude-review -L` (T025, T026) and the
batch suites (T022, T023). Manual: quickstart steps 1 and 4.

### Tests (write first, must fail)

- [X] T022 [US3] Add ERT tests in `workstation/emacs/packages/magit-review-test.el` with a three-argument stub send function that records its arguments and returns the string `"thread-1"` for THREAD `new` and its THREAD argument (or a replacement the test sets) for a string (contracts/send-function.md), with the default options (no `--main`; a thread is the default for `@ d`, spec Clarifications):
  - `@ d` on a hunk with no thread passes `new` and stores `"thread-1"` as the comment's `:thread`.
  - A second `@ d` on the same target passes `"thread-1"`.
  - When the stub returns a different id for a string THREAD, that id replaces the stored one.
  - `@ d` on a finding passes the finding's stored `thread` (stub `walkthrough-finding-thread`) or `new`, and stores the returned id with `walkthrough-set-thread` (stub).
  - TEXT ends with the string `magit-review-thread-footer-function` returns for the item's key; with the variable nil, TEXT has no extra line; with `--main`, no footer and exactly two arguments, and no thread id is stored.
  - When the stub signals an error, no id is stored and nothing is marked sent.
  - `magit-review--thread-mode` returns `item` for `()`, `("--thread")` and `("--new-thread")` (saved values of the old options are ignored) and nil for `("--main")`.
  - Existing `@ d` tests that use a two-argument stub now set `--main`, or move to the three-argument stub.
  - Replace the 016 tests that expect buffers as threads and `magit-review--finding-threads`.
- [X] T023 [P] [US3] Add ERT tests in `workstation/emacs/packages/walkthrough-test.el`: `walkthrough-set-thread` (FILE ID THREAD) writes the `thread` key and changes nothing else; `walkthrough-finding-thread` (FILE ID) reads it; a finding with a `thread` shows "· thread" in its heading line; the value survives `walkthrough-mark-sent`.
- [X] T024 [US3] Move the review glue out of `workstation/emacs/config.org` into a package, with no change in behaviour, so it can be tested (research R13). Create `workstation/emacs/packages/claude-review.el` holding what is now `my/claude-review-thread-timeout`, `my/claude-review-threads`, `my/claude-review-argv-limit`, `my/claude-code-ide-paste`, `my/claude-code-ide--paste-into`, `my/claude-review--thread-p`, `my/claude-review--main-session`, `my/claude-review--conversation-id`, `my/claude-review--fork`, `my/claude-review--label` and `my/claude-review--wait-ready`, renamed to the `claude-review-` prefix (`claude-review-paste` for the entry point). In `config.org`, load it with a `use-package claude-review` form, point `magit-review-send-function`, `walkthrough-request-function` and `beads-agent-send-function` (and any other caller of `my/claude-code-ide-paste`; grep for it) at `claude-review-paste`, keep the prose and the list of claude-code-ide internals, and delete the moved code. `git add` the new file. Build the home configuration to prove the config still evaluates.
- [X] T025 [US3] Add the suite `workstation/emacs/packages/claude-review-test.el` and its derivation `tests/claude-review.nix`, exposed as `packages.test-claude-review` in `flake.nix` with the same comment style as its neighbours (what it guards, the command, why it is a package and not a check). The Emacs closure holds claude-code-ide built from the `claude-code-ide-src` flake input the way `workstation/home.nix` builds it (pass the input in through `callPackage`), its dependencies, and `epkgs.eat`. The fixture: `claude-code-ide-terminal-backend` `eat`, `claude-code-ide-cli-path` pointing at a fake CLI, a shell script that appends its arguments to `$HOME/argv.log`, writes `$HOME/.claude/sessions/$$.json` with a `sessionId` taken from `--session-id` (or from `--resume` when there is no `--fork-session`, or a fixed id otherwise), and then sleeps. Since the fake never connects to the MCP server, the tests stub `claude-code-ide-mcp-session-cli-pid` to the terminal process's pid and `claude-code-ide-mcp-session-client` to non-nil. First tests, for the code as moved (must pass before T029): `claude-review-paste` with two arguments pastes into the main instance's buffer; with `new` it starts a second instance whose logged arguments contain `--resume <main id> --fork-session`; the main instance is never a thread. If `claude-code-ide--start-session` cannot run under `emacs -batch` with `eat` in the Nix build sandbox, fall back to stubbing `claude-code-ide--start-session` itself (record `claude-code-ide-cli-extra-flags` and the slot function at call time, return a fake session) and write in the derivation's header that the real start is not exercised.
- [X] T026 [US3] Add failing tests in `workstation/emacs/packages/claude-review-test.el` for the new behaviour (contracts/send-function.md, research R1/R2): a fork's session has the main session's `claude-code-ide-mcp-session-window-slot`, and its logged arguments contain `--session-id <uuid>`; `claude-review-paste` with `new` returns that uuid as a string; with a string id of a live thread it pastes into that thread's buffer and starts nothing; after the thread's buffer is killed, the same id starts an instance whose arguments contain `--resume <id>` and no `--fork-session`, in the main slot; when the fake CLI is told to exit at once for that id (an environment variable the fixture sets), a new fork is started, the returned id differs, and a message says the thread is gone; when the sessions file reports another `sessionId` after a delivery, that one is returned; `claude-review-show-main` makes the main instance's buffer the one displayed for its slot; `claude-review-instances-to-show` (the moved `my/claude-code-ide--instances-to-show`, if it is moved; else test through a predicate `claude-review-thread-p`) leaves threads out; `claude-review-thread-footer` returns the closing line of contracts/mcp-tools.md with the key filled in, without the `bd create` sentence when `default-directory`'s repository has no `.beads/`. Also: delivering to a live thread whose buffer is not displayed makes it the buffer displayed for the main slot (spec US3 scenario 3); with no Claude window open at all, a delivery to a thread opens the side window in the main instance's slot showing the thread (spec edge case).

### Implementation

- [X] T027 [US3] In `workstation/emacs/packages/walkthrough.el`, add `walkthrough-set-thread`, `walkthrough-finding-thread` and the heading mark as tested in T023; put `:thread` on `walkthrough--hand-off-item`.
- [X] T028 [US3] In `workstation/emacs/packages/magit-review.el`, switch thread links from buffers to id strings: delete `magit-review--finding-threads`, `magit-review--live-thread` and the multi-group `magit-review--partition`; replace the `-t` infix with `("-m" "d asks the main instance" "--main")` and make `magit-review--thread-mode` return `item` unless `--main` is set (research R11); `magit-review-comment-send` passes the item's id or `new` unless `--main` is on, and stores the returned id (comment: `:thread`; finding: `walkthrough-set-thread`). Keep `magit-review--target-thread`, now returning the id of the latest comment on the same target. Add defcustom `magit-review-thread-footer-function` (function of the item key, or nil) and append its result to a threaded direct comment's prompt. Mark a comment that has a thread with "· thread" in its annotation. Rewrite the `magit-review-send-function` docstring to contracts/send-function.md.
- [X] T029 [US3] In `workstation/emacs/packages/claude-review.el`, rework the thread code to contracts/send-function.md and research R1/R2, until the T026 tests pass:
  - `claude-review--fork`: bind `claude-code-ide--assign-window-slot` (with `cl-letf`) to return the main session's `claude-code-ide-mcp-session-window-slot`, so the thread replaces the main instance in its side window; add `--session-id <uuid>` to the fork flags when T001 (a) and (b) passed, else wait for the connection and read the id from `~/.claude/sessions/<cli-pid>.json`; return the id string.
  - A hash table from conversation id to session. `claude-review-paste` with a string THREAD: paste into the live session of that id, or start an instance with `--resume <id>` (no fork) in the main slot, named as the thread was, wait with `claude-review--wait-ready`, then paste. If the resume fails or the buffer dies within the wait, fork a new thread, `message` "Thread <id> is gone; started a new one", and return the new id.
  - After every delivery to a connected thread, re-read its id with `claude-review--conversation-id` and return the current one, updating the table.
  - Every delivery to a thread displays the thread's buffer with `claude-code-ide--display-buffer-in-side-window` (it has the main slot, so it replaces whatever that window shows, or opens the window when none is open). Do not select the window unless SUBMIT is nil.
  - Two-argument calls behave exactly as before.
- [X] T030 [US3] In `workstation/emacs/packages/claude-review.el`, add `claude-review-show-main`, which displays the main instance's buffer with `claude-code-ide--display-buffer-in-side-window` (same slot, so it swaps back), and a buffer-local minor mode `claude-review-thread-mode` turned on in each thread buffer that binds `C-c m` to it and shows "thread N/M" in the mode line, N being the thread's number among the project's live threads. In `workstation/emacs/config.org`, make `my/claude-code-ide--instances-to-show` skip threads (`claude-review-thread-p`), so the panel toggle never shows two buffers in one slot.
- [X] T031 [US3] In `workstation/emacs/packages/magit-review.el`, add defcustom `magit-review-show-main-function` (function or nil) and the menu entry `("m" "Main instance" …)` under "Review" that calls it, shown only when it is set; in `workstation/emacs/config.org` set it to `#'claude-review-show-main`.
- [X] T032 [US3] In `workstation/emacs/packages/claude-review.el`, add `claude-review-thread-footer` (item key → string): the closing line of contracts/mcp-tools.md verbatim with the key filled in, leaving out the `bd create` sentence when the repository has no `.beads/` directory. In `workstation/emacs/config.org`, set `magit-review-thread-footer-function` to it, rewrite the "review thread" prose in the Claude Code section and the magit-review section to the new behaviour (a thread is the default for `@ d`; `-m` asks the main instance), name the new package and `nix build .#test-claude-review -L` there, and extend the list of claude-code-ide internals the glue leans on (`claude-code-ide--assign-window-slot`, `claude-code-ide-mcp-session-window-slot`, `claude-code-ide--display-buffer-in-side-window`).
- [X] T033 [P] [US3] Update `GLOSSARY.md` in this story's change (constitution IV), keeping the file's style and adding an _Avoid_ line where a near-synonym exists: **Thread** (one per item, shown in the Claude side window in place of the main instance, identified by its conversation and reopened after it was closed; a finding's thread survives an Emacs restart, a comment's lasts the session; named `review-N: <label>`) and **Direct comment** (goes to the item's thread by default; the `@` menu's `-m` sends it to the main conversation instead).

**Checkpoint**: One Claude window; `@ d` returns to an item's thread even after it was killed or Emacs restarted (findings); the thread records outcomes itself.

---

## Phase 6: User Story 4 — See the plan before anything is changed (P2)

**Goal**: The overview route makes the agent open a plan; steps are approved
or dropped; "go" implements the approved ones.

**Independent test**: Both batch suites (T034, T035). Manual: quickstart steps
5–6.

### Tests (write first, must fail)

- [X] T034 [US4] Add ERT tests in `workstation/emacs/packages/walkthrough-test.el` (contracts/walkthrough-file.md "Plan draft", data-model.md "Plan"):
  - A valid plan draft installs at `walkthroughs/:plan:<branch>.json` with `/` written `%2F`, and opens with no diff.
  - Validation messages, exact: `steps[0].items: a plan step needs at least one item`; `steps[0].files: a plan step has touches, not files`; `steps[1].findings: a plan has no findings`; with `walkthrough-plan-expected-items` bound to a list, `steps: no step covers item comment:7` for each missing key; with it nil, no coverage error.
  - Each step shows its heading, a line naming its `items`, its explanation and a "Touches" line (or "Touches nothing"), and the intro says nothing is changed until "go".
  - `a`, `x`, `u` on a plan step set its `state` to "approved", "dropped", null in the file; `A` approves every step whose state is null; a step shows `[approved]` or `[dropped]`.
  - `walkthrough-plan-approved-steps` (REPO) returns the approved steps of the repository's unsent plan as hand-off items with `:kind plan-step`, `:title`, `:text` (explanation), `:items`, `:touches`; `walkthrough-mark-sent` on them sets the plan's `state` to "sent".
  - Installing a plan while an unsent plan of the same branch exists calls `yes-or-no-p`; on "no" the result is `(error "Not opened: the user kept the current plan")` and the file is unchanged.
  - `walkthrough-diff-label` in a plan buffer returns `plan at <abbreviated commit>`; a review comment made on a plan step carries that label, is drawn under the step, and `walkthrough-plan-step-comments` (REPO) returns the pending ones.
  - When `HEAD` is no longer the plan's commit, the intro shows the existing "The repository has moved since" warning.
- [X] T035 [P] [US4] Add ERT tests in `workstation/emacs/packages/magit-review-test.el`: sending from the hand-off buffer with route `overview` records the included items' keys per repository (`magit-review-last-overview-items`); `magit-review-send` called in a plan buffer (stub the predicate `walkthrough-plan-buffer-p`) opens the hand-off buffer with route `go`, no route choice, and entries = the approved plan steps plus the pending comments on that plan's steps; with no approved step it signals `user-error`; `magit-review-format` heads a plan step "Plan step: <title>" and lists its item keys. The plan's pending step comments are found by the label `plan at <abbreviated commit>`. When the plan's commit is not `HEAD`, the hand-off buffer shows a warning line above the items (spec edge case), and sending still works.

### Implementation

- [X] T036 [US4] In `workstation/emacs/packages/walkthrough.el`, add the `plan` kind: accept it in `walkthrough--kind`/`walkthrough--code-p` paths (one commit, base = head), validate it as tested in T034 (skip the diff-coverage and excerpt rules), install path with the branch, the confirm-before-replace rule, rendering of plan steps (no diff section), header line "Plan: <title>", step marks `a`/`x`/`u`/`A` through a `walkthrough-plan-step-map` active on plan step headings, `walkthrough-plan-approved-steps`, `walkthrough-plan-buffer-p`, defvar `walkthrough-plan-expected-items`, and sent-marking of the plan in `walkthrough-mark-sent`. A sent plan shows "Sent." in its intro and refuses marks. Add the command `walkthrough-open-plan`, which reopens the current branch's installed plan or signals `user-error` when there is none. Make `walkthrough-diff-label` return `plan at <abbreviated commit>` for a plan, so step comments are matched to it by the existing `walkthrough-comments-function` path, and add `walkthrough-plan-step-comments`. The moved-repository warning comes from the code-kind intro; keep it for plans.
- [X] T037 [US4] In `workstation/emacs/packages/magit-review.el`: record the included items' keys per repository in `magit-review-last-overview-items` on an overview send, and expose them through `magit-review-overview-item-keys` (REPO), which `config.org` reads when the plan is installed (T038; the plan arrives later, in a tool call, so a let-binding at send time cannot reach it); add the plan-buffer branch of `magit-review-send` and the plan-step heading in `magit-review--heading` as tested in T035; add `("P" "Plan" walkthrough-open-plan)` under "Walkthrough" in the menu.
- [X] T038 [US4] In `workstation/emacs/config.org`, in the `open_walkthrough` tool: bind `walkthrough-plan-expected-items` to `(magit-review-overview-item-keys repo)` around `walkthrough-install`, and change the description to "… walkthrough, project tour, project audit or review plan JSON file …" (contracts/mcp-tools.md). Set the `overview` instruction to "Do not change anything yet. Use the review-plan skill: write a plan for the items below, open it, and stop." and the `go` instruction to "Go. Use the review-plan skill: implement the approved plan steps below and nothing else, then open a walkthrough of the result."
- [X] T039 [P] [US4] Create `workstation/agents/skills/review-plan/SKILL.md` (front matter `name: review-plan`, a description that triggers on a hand-off asking for an overview or plan and on "go" for plan steps; not `disable-model-invocation`). Content: (1) On an overview hand-off, read the items and the code they touch, edit nothing, and write a plan draft to `$TMPDIR/plan-<branch with / replaced by ->.json` in the format of contracts/walkthrough-file.md "Plan draft" (copy the JSON example in), one step per planned change, every item key in some step's `items`, a "No change: …" step for items you will not act on, `touches` as repository paths, an item's agreed outcome followed where it has one. (2) Call `open_walkthrough`, fix validation errors and call again, then stop and say the plan is open: `a`/`x`/`A` mark steps, `@ c` comments, `@ s` sends "go". (3) On "go", implement only the listed steps, apply the comments on them, do not commit or push unless asked, then run the `walkthrough` skill with the plan's commit as BASE. Register the skill in `workstation/agents/skills.nix` the way `walkthrough` is registered, and `git add` the new file.
- [X] T040 [P] [US4] Update `GLOSSARY.md` in this story's change (constitution IV), keeping the file's style and adding an _Avoid_ line where a near-synonym exists: new **Plan**; **Walkthrough** names it as a fourth kind, one that shows no code.

**Checkpoint**: Overview route produces a plan the user approves per step before any edit.

---

## Phase 7: User Story 5 — Understand the design before reading the code (P3)

**Goal**: Larger walkthroughs open with a Design step; Mermaid diagrams are
rendered in the buffer.

**Independent test**: `nix build .#test-walkthrough -L` (T041, T042) and
`nix build .#test-walkthrough-mermaid -L` (T050). Manual: quickstart steps 7
and 9.

### Tests (write first, must fail)

- [X] T041 [US5] Add ERT tests in `workstation/emacs/packages/walkthrough-test.el`, with `walkthrough-render-diagram-function` bound to a stub that writes a minimal SVG and returns nil, or returns an error string (contracts/walkthrough-file.md "New validation messages"):
  - Design step validation, exact messages: `steps[2].kind: a design step must be the first step`; `steps[0].files: a design step owns no files`; `steps[0].explanation: a design step needs a diagram (a fenced block)`; `steps: a walkthrough of 4 or more steps needs a design step first` for a branch walkthrough with four or more non-design steps and none; three steps without one are valid; tours and audits never need one.
  - A design step is headed "Design" (no "Step N/M"), and the other steps are numbered from 1 with the count excluding it, in headings and in the header line.
  - A `mermaid` block whose stub render fails gives `steps[1].explanation: mermaid diagram does not render: <error>` and installs nothing; when `walkthrough-render-diagram-function` signals `file-missing` (no renderer), install succeeds.
  - Install renders each distinct mermaid source once into `walkthroughs/diagrams/<sha256>.svg`; a second install or open with the same source and theme key does not call the stub.
  - The 90-column rule still rejects a wide `text` block and does not apply to a `mermaid` block.
  - With `display-graphic-p` stubbed true and a cached file, the block's text carries a `display` image property; `walkthrough-toggle-diagram` on it removes and restores the property; with `display-graphic-p` false there is no `display` property.
  - `walkthrough-comment-target` on a rendered diagram returns the whole block's source as the passage.
- [X] T042 [US5] Add a test in `workstation/emacs/packages/walkthrough-display-test.el` (terminal harness, where `display-graphic-p` is really nil): a step with a `mermaid` block and a cached image shows the block's source, has no `display` property, and `walkthrough-toggle-diagram` there says there is no image to show instead of signalling.

### Implementation

- [X] T043 [US5] In `workstation/emacs/packages/walkthrough.el`, add the design step: `kind` on steps in the schema, the four validation rules of T041, heading and numbering in `walkthrough--insert-step` and `walkthrough--update-header-line`, and `n`/`N` stops unchanged.
- [X] T044 [P] [US5] Record the diagram decision as an ADR, because it contradicts ADR 0011 and constitution Principle IV requires superseding it in the same change (research R8). Number: list `docs/adr/` on every local and remote branch (`git for-each-ref --format='%(refname)' refs/heads refs/remotes`, then `git ls-tree --name-only <ref> docs/adr/` for each) and take the highest number plus one. Create `docs/adr/<NNNN>-walkthrough-diagrams-text-or-mermaid.md` in the style of `docs/adr/0011-tours-show-code-as-context-diffs.md`: status "Accepted (<date>). Amends ADR 0011."; the decision (a diagram in an explanation is a fenced `text` block of at most 90 columns, or a fenced `mermaid` block that Emacs renders to an SVG image with `mmdc` when the walkthrough is installed and shows in the buffer); why (text boxes break down on branching graphs and sequences, and an image does not wrap, so it needs no width limit); what was rejected (text only; rendering in the agent, whose sandbox cannot start a browser; `ob-mermaid`); consequences (a browser start of about 2 s per new diagram at install, a cache under the git directory keyed by source and theme, the source shown in a terminal frame or without `mmdc`, a comment is on the whole diagram, the diagram source is agent-written so Chromium's sandbox stays on). In `docs/adr/0011-tours-show-code-as-context-diffs.md`, add to the "Diagrams are fenced text blocks" consequence: "Amended by ADR <NNNN>: a diagram may also be a rendered Mermaid block." `git add` the new file.
- [X] T045 [US5] In `workstation/emacs/packages/walkthrough.el`, add Mermaid rendering (research R8): defcustom `walkthrough-mermaid-command` (default "mmdc"); `walkthrough-render-diagram-function`, default `walkthrough--mmdc-render` (SOURCE FILE), which runs `<command> -i - -o FILE -b transparent -c <temp config> -p <temp puppeteer config>` with the source on stdin, `XDG_CONFIG_HOME` and `XDG_CACHE_HOME` pointed at a temp directory for that process, and a puppeteer config whose `args` are `--user-data-dir=<temp dir>` plus the value of a new defcustom `walkthrough-mermaid-browser-args` (list of strings, default nil; do not add `--no-sandbox` by default, see T002), returns nil or the first error line, and signals `file-missing` when the command is not found; the config's `themeVariables` come from the faces `default` (background, text), `shadow` (lines), `magit-section-heading` (borders), and `theme` is `base`; cache key = sha256 of source plus those colour values; cache dir `walkthroughs/diagrams/` under the git common dir. Render during `walkthrough-install` validation; exempt `mermaid` blocks from `walkthrough-diagram-max-width`.
- [X] T046 [US5] In `workstation/emacs/packages/walkthrough.el`, display: after a step's explanation is inserted, put a `display` image (`create-image … 'svg`, `:max-width` the body width in pixels) on each `mermaid` block that has a cached file, when `display-graphic-p`; on a cache miss start `make-process` with the renderer and redraw that block when it exits; add `walkthrough-toggle-diagram`, bound to `TAB` through a keymap text property on the block; make `walkthrough--passage`/`walkthrough-comment-target` return the whole block for a position inside one.
- [X] T047 [P] [US5] Edit `workstation/agents/skills/walkthrough/SKILL.md`: in "Shape the steps", require a first step `{"kind": "design", "title": "Design", "files": [], …}` when the walkthrough has four or more other steps (allowed for fewer); its explanation is one flow diagram of the parts and data the change touches, then a "**Decisions**" list, each item "**<decision>.** <why>. Rejected: <alternatives>."; no reading guide, because the steps are in reading order. Add the diagram rule: a fenced `text` diagram only for a very simple flow such as a straight line of a few boxes, at most 90 columns; `mermaid` (flowchart, or sequenceDiagram for a sequence) as soon as there is branching, crossing edges, more than about five nodes or a sequence; add a diagram to any step that explains a flow or three or more interacting parts. Add the design step to the JSON example and the new validation messages to the error examples.
- [X] T048 [P] [US5] Edit `workstation/agents/skills/project-tour/SKILL.md` and `workstation/agents/skills/project-audit/SKILL.md`: replace the "Diagrams" guidance with the same text-versus-mermaid rule as T047, say that a `mermaid` block is rendered as an image in Emacs and commented on as a whole, and keep the tour's "first step needs a diagram" rule (either form satisfies it).
- [X] T049 [P] [US5] Update `GLOSSARY.md` in this story's change (constitution IV), keeping the file's style and adding an _Avoid_ line where a near-synonym exists: new **Design step**; **Step** mentions it; **Project tour** and the walkthrough entries say a diagram is text or rendered Mermaid.
- [X] T050 [US5] Add a real-render test (research R13): `tests/walkthrough-mermaid.nix`, exposed as `packages.test-walkthrough-mermaid` in `flake.nix`, with `mermaid-cli` in the closure. It runs `emacs -batch` on a new `workstation/emacs/packages/walkthrough-mermaid-test.el` that calls the real `walkthrough--mmdc-render` (with `walkthrough-mermaid-browser-args` set to `("--no-sandbox")`, since the build sandbox has no user namespaces for Chromium) and asserts: a three-node flowchart yields a file that starts with `<svg` and `(create-image file 'svg)` does not signal; a source with a syntax error returns a non-nil error string and leaves no file; a second render of the same source through the cache does not start the process (bind `walkthrough-mermaid-command` to a missing program for that call). `git add` the new files. If Chromium cannot start in the Nix build sandbox at all, do not keep a derivation that always fails: delete it, keep the test file with a header giving the command to run it outside the sandbox, and tell the user.

**Checkpoint**: A five-step walkthrough opens on a rendered design diagram and its decisions.

---

## Phase 8: User Story 6 — Read comfortably (P3)

**Goal**: 120-column centred body, marked and indented wrapped code, `n`/`p`
that do not jump.

**Independent test**: `nix build .#test-walkthrough -L`, batch and display runs
(T051). Manual: quickstart step 8.

### Tests (write first, must fail)

- [X] T051 [US6] Add tests:
  - In `workstation/emacs/packages/walkthrough-test.el` (batch): every hunk body line of a step's diff and of a code excerpt has a `wrap-prefix` text property whose string starts with "↪", has length = 1 + the line's indentation after the sign column + 4, carries the face `shadow` on the mark, and carries the line's own diff face (`magit-diff-added`, `magit-diff-removed` or `magit-diff-context`) so the background continues. Hunk headings and file headings have none. Finding blocks keep their existing bar prefix.
  - In `workstation/emacs/packages/walkthrough-display-test.el` (the terminal harness of T005, 160 columns by 50 rows), each after `(redisplay t)`: `walkthrough-next` to a target that `pos-visible-in-window-p` leaves `window-start` unchanged; to a target below the window, the target is visible afterwards and sits 3 lines below `window-start`; `walkthrough-next-step` puts the step heading on the first line of the window; the same for the previous commands. With olivetti on the load path, a walkthrough buffer has `olivetti-mode` on, `olivetti-body-width` 120, and `window-margins` that leave a text area of 120 columns; in a window split to 100 columns the text area is the window's width. A 150-column diff line occupies two screen lines (`count-screen-lines`), and the second starts with "↪" at the column the prefix says (read it with `buffer-substring` plus `current-column` after `vertical-motion 1`, or by the prefix property at the wrapped position).

### Implementation

- [X] T052 [US6] In `workstation/emacs/packages/walkthrough.el`, add `walkthrough--wrap-prefix-region` (BEG END), which walks the hunk body lines of the diff or excerpt just inserted and sets the `wrap-prefix` of T051; call it from `walkthrough--insert-step` after the diff section is inserted and before findings are drawn. Then open a real walkthrough with a long line and move the section highlight onto its hunk: if the prefix background visibly differs from the highlighted line, rebuild the prefixes of that hunk in an `:after` advice on `magit-diff-paint-hunk` that acts only in `walkthrough-mode` buffers (research R10 "Risk").
- [X] T053 [US6] In `workstation/emacs/packages/walkthrough.el`, add `walkthrough--goto` (POS): `goto-char`, and when the buffer is shown in the selected window and POS is not visible, `(recenter 3)`. Use it in `walkthrough-next` and `walkthrough-previous`; keep `walkthrough--goto-top` for `walkthrough-next-step` and `walkthrough-previous-step`. Fix the docstrings.
- [X] T054 [US6] In `workstation/emacs/packages/walkthrough.el`, add defcustom `walkthrough-body-width` (integer or nil, default 120) and, in `walkthrough-mode`, when it is non-nil and `(require 'olivetti nil t)` succeeds, set `olivetti-body-width` to it buffer-locally and turn on `olivetti-mode`; without olivetti the mode does nothing extra. In `workstation/emacs/config.org`, make sure olivetti is loadable when a walkthrough opens (`:commands olivetti-mode` on its `use-package` form if it is deferred) and add a sentence to the walkthrough prose.

**Checkpoint**: Reading changes visible in every walkthrough kind, including plans.

---

## Phase 9: Polish & Cross-Cutting

- [X] T055 [P] Add one note under the title of `specs/016-review-threads/spec.md`: "Superseded in part by `specs/025-walkthrough-review-rework`: threads being off by default, the "Separate thread" and "New thread each time" options, threaded `@ s`/`@ p`, and threads in their own side window."
- [X] T056 [P] Update the "Mention that in the buffer …" closing lines of `workstation/agents/skills/walkthrough/SKILL.md` and `workstation/agents/skills/project-audit/SKILL.md`: `@ d` asks about a finding in a thread without marking it, `a`/`x`/`u` mark, `@ s` opens the hand-off buffer.
- [X] T057 Run `nix fmt` and revert unrelated churn; `nix build .#test-walkthrough -L`; `nix build .#test-magit-review -L`; `nix build .#test-claude-review -L`; `nix build .#test-walkthrough-mermaid -L`; `nix flake check`; `nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'`. All must pass.
- [ ] T058 Walk through the "Manual" section of `specs/025-walkthrough-review-rework/quickstart.md` with the user in a live Emacs. Only the steps no test can cover are left there: what a real Claude does (records an outcome, files a design note, writes a plan and stops, implements only approved steps, writes a Design step) and how two things look (the wrapped-line mark, a rendered diagram). Fix what fails and note any step that could not be run.

---

## Dependencies & Execution Order

- **Setup (T001–T002)**: no dependencies. T001 gates T029 and needs the user (it uses their credentials); T002 gates T045 and T050 and the agent runs it.
- **Foundational (T003–T005)**: T003–T004 block US2, US3, US4; T005 blocks the display tests of US5 and US6.
- **US1 (P1)**: needs nothing else. Its "discussed, unmarked" rows and outcome
  marks stay empty until US2 and US3 write those keys.
- **US2 (P1)**: needs Foundational. Testable without US3 through the tool
  called from the main instance.
- **US3 (P2)**: needs Foundational; T032's footer names the tool of T020 (US2).
- **US4 (P2)**: needs US1 (hand-off buffer, routes) and Foundational.
- **US5 (P3)**, **US6 (P3)**: independent of everything else. The ADR task of
  US5 must land in the same change as the Mermaid rendering (constitution IV).
- **Polish**: after the stories it describes.

Within a story: tests first and failing, then walkthrough.el before
magit-review.el where the latter calls the former, then `config.org`.

Same-file tasks are sequential: almost everything touches
`walkthrough.el`, `magit-review.el` or `config.org`, so stories should be
done one at a time unless each runs in its own worktree.

### Parallel opportunities

- T001 and T002.
- Test pairs in different suites: T006 with T007, T015 with T016, T022 with
  T023, T034 with T035.
- T024–T026 (`claude-review.el`) with T027–T028 (the two older packages).
- Skill, glossary and doc edits against elisp work: T039, T047, T048, T055, T056, and the glossary tasks T014, T021, T033, T040, T049.
- US5 and US6 as whole stories in separate worktrees, since they touch
  different functions of `walkthrough.el`; expect a merge in that file.

## Implementation Strategy

1. **MVP**: Setup T001–T002 can wait; do Phase 2 and US1. `@ s` is then
   reviewable, which is the largest complaint.
2. **US2**, then **US3**: marks stop moving on their own, then threads move
   into the Claude window and start recording outcomes.
3. **US4**: plans, once the hand-off buffer has proven itself.
4. **US6** is small and independent; it can be done first as a warm-up
   without changing anything above.
5. **US5** last: it has the one external dependency (`mmdc`) and the largest
   rendering work.

Stop after any checkpoint: each leaves both suites green and the flow usable.
