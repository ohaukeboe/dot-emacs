# Contract: Walkthrough File, additions

Version stays 1. Everything in
[006](../../006-review-walkthrough/contracts/walkthrough-file.md) and
[009](../../009-project-tour-audit/contracts/walkthrough-file.md) still holds.

## Design step and Mermaid (drafts the agent writes)

````json
{
  "version": 1,
  "title": "Send review hand-offs to forked threads",
  "branch": "016-review-threads",
  "base": "a1b2c3d…", "head": "b61e2ee…",
  "steps": [
    {
      "kind": "design",
      "title": "Design",
      "explanation": "```mermaid\nflowchart LR\n  M[@ menu] --> S[send] --> P[partition]\n```\n\n**Decisions**\n\n- **Fork, not subagent.** A thread must know the main conversation. Rejected: fresh instance.\n",
      "files": []
    },
    {"title": "Remember the thread of each item", "explanation": "…", "files": ["…"]}
  ]
}
````

## Plan draft

```json
{
  "version": 1,
  "kind": "plan",
  "title": "Plan for 4 review items",
  "branch": "016-review-threads",
  "commit": "b61e2ee…",
  "steps": [
    {
      "title": "Weak table for finding threads",
      "explanation": "Markdown: what will change and how.",
      "items": ["finding:016-review-threads.json:f3"],
      "touches": ["workstation/emacs/packages/magit-review.el"]
    },
    {
      "title": "No change: one send per thread",
      "explanation": "Why nothing is done.",
      "items": ["comment:7"],
      "touches": []
    }
  ]
}
```

Installed at `walkthroughs/:plan:<branch>.json`, `/` written `%2F`.

## Keys Emacs writes (never in a draft)

| Where   | Key           | Values                                  |
|---------|---------------|-----------------------------------------|
| finding | `outcome`     | string                                  |
| finding | `design_note` | string                                  |
| finding | `thread`      | conversation id                         |
| plan    | `state`       | `sent`                                  |
| step    | `state`       | `approved`, `dropped` (plan steps only) |

## New validation messages

```text
steps[2].kind: a design step must be the first step
steps[0].files: a design step owns no files
steps[0].explanation: a design step needs a diagram (a fenced block)
steps: a walkthrough of 4 or more steps needs a design step first
steps[1].explanation: mermaid diagram does not render: Parse error on line 3
steps[0].items: a plan step needs at least one item
steps[0].files: a plan step has touches, not files
steps[1].findings: a plan has no findings
steps: no step covers item comment:7
steps[0].outcome: set by Emacs, not allowed in a draft
```

As before, all errors are reported at once and nothing is installed.
