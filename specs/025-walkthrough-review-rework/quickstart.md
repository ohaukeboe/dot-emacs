# Quickstart: validating Walkthrough Review Rework

## Automated

```bash
nix build .#test-walkthrough -L          # batch suite, then display tests in a terminal frame
nix build .#test-magit-review -L         # hand-off buffer, routes, outcomes, thread ids
nix build .#test-claude-review -L        # thread glue: real claude-code-ide, fake CLI
nix build .#test-walkthrough-mermaid -L  # real mmdc render, errors, cache
nix flake check
nix build '.#homeConfigurations."oskar@x86_64-linux".activationPackage'
```

What each proves (research R13):

| Suite                      | Proves                                               |
|----------------------------|------------------------------------------------------|
| `test-walkthrough`, batch  | A reply never marks; outcome, design note and thread |
|                            | keys; plan and design-step validation; step marks;   |
|                            | `wrap-prefix` on diff lines; diagrams with a stub    |
| `test-walkthrough`,        | 120-column centred body, and window width when       |
| display                    | narrower; wrapped line starts with `↪`; `n`/`p` do   |
|                            | not scroll to a visible target; `N`/`P` put the step |
|                            | at the top; diagram source in a terminal frame       |
| `test-magit-review`        | `@ s` sends nothing before `C-c C-c`; excluded items |
|                            | stay pending; edited instructions and outcome block  |
|                            | in the prompt; `C-u @ s`; thread ids stored per item |
| `test-claude-review`       | A fork shares the main slot and gets its own id; a   |
|                            | live thread is reused; a killed one is resumed by    |
|                            | id; a lost one is replaced; `C-c m` shows main       |
| `test-walkthrough-mermaid` | `mmdc` yields a loadable SVG; a syntax error is      |
|                            | reported; a cached diagram is not rendered again     |

Contracts: [send-function](contracts/send-function.md),
[handoff-buffer](contracts/handoff-buffer.md),
[mcp-tools](contracts/mcp-tools.md),
[walkthrough-file](contracts/walkthrough-file.md).

## Verify first

1. **By the agent**: the `mmdc` checks of task T002 (without `--no-sandbox`,
   source on stdin, SVG support in Emacs).
2. **By the user** (needs credentials): fork a conversation with
   `claude --resume <id> --fork-session --session-id $(uuidgen)`, say one
   thing, exit, then `claude --resume <that uuid>`. The message is there, and
   `~/.claude/sessions/<pid>.json` shows the same id.

## Manual

Only what no test can cover: what a real Claude does, and how two things
look. Setup: a branch with at least six changed files, one Claude instance
with one exchanged message.

**A real thread records outcomes**

1. `@ W` for a walkthrough. `@ d` on an unmarked finding and ask a question
   (no option needed: a thread is the default). The Claude window shows the thread; the finding stays unmarked.
2. Agree on something in the thread. Without being asked again, it calls
   `set_review_outcome`, and the finding shows `⊙ Outcome …`.
3. Tell it "this goes the spec route". The finding shows a design note id,
   and `bd show <id>` has the design.
4. `C-c m`: the main instance is back and has no new turn.

**A real plan**

5. Accept two findings, `@ s`, "Overview first", `C-c C-c`. A plan opens that
   covers both; `git status` and `git log` are unchanged, and Claude has
   stopped.
6. `a` on one step, `x` on the other, `@ c` on the approved one, `@ s`,
   `C-c C-c`. Only the approved step is implemented, the comment is followed,
   nothing is committed, and a walkthrough of the result opens.

**A real Design step**

7. The walkthrough of step 1 or 6 opens on "Design": one diagram that shows
   the flow of the change, and decisions that each name what was rejected.
   Steps with branching flows have Mermaid diagrams; trivial ones have text.

**Looks**

8. A wrapped code line: the dim `↪` and the indent read as a continuation,
   and the added or removed background is unbroken, also on the highlighted
   hunk.
9. A rendered diagram: readable in the current theme, not wider than the
   body, and `TAB` swaps it with its source.
