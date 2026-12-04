---
name: review-plan
description: Answer a review hand-off that asks for an overview or a plan by writing a plan of the changes and opening it in the user's Emacs, without changing anything; and implement the approved plan steps when a hand-off says "go". Use when a review prompt says "Do not change anything yet", asks for an overview or a plan of the items below, or says "Go" and lists plan steps.
---

# Review plan

A review hand-off lists the user's review comments and the findings they
accepted. On the overview route the user wants to see what you would change
before you change it. You answer with a **plan**: one step per planned change,
each naming the review items it answers and the files it will touch. The user
reads it in Emacs, approves or drops each step, and then sends "go" for the
approved ones.

This skill has two halves. Which one applies depends on the prompt:

- It asks for an overview or a plan, or says not to change anything yet:
  write the plan (sections 1 and 2), then stop.
- It says "Go" and lists plan steps: implement them (section 3).

## 1. Write the plan

Edit nothing in this half. Don't stage, commit or push, and don't run the
project's tests or install dependencies.

1. Read every item of the hand-off and note its key. The prompt gives it on
   the line under the item's heading, as `Item key: ` followed by the key in
   backticks, such as `comment:7` or `finding:016-review-threads.json:f3`.
   Copy the keys exactly and never invent one.
2. Read the code the items touch, and enough around it to know what each
   change involves.
3. Where an item has an agreed outcome, follow it. Don't plan something else
   for that item.
4. Group the work into steps. Each step is **one planned change**:
   - One change that answers several items is one step that lists them all.
   - An item you will not act on gets a step of its own, titled
     `No change: <why, in a few words>`, with `"touches": []`.
   - Every item key must be in some step's `items`. Emacs checks this.
5. Resolve the commit and the branch: `git rev-parse HEAD` and
   `git branch --show-current`. If `HEAD` is detached, ask the user which
   branch the plan is for.

Write the draft to `$TMPDIR/plan-<branch with / replaced by ->.json`:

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

- `commit` is the full id of `HEAD`.
- `explanation` is Markdown, usually 30–100 words: what will change, how, and
  what you chose not to do. The user approves the step from this text alone.
- `touches` lists paths relative to the repository's top level. Name the
  files you expect to edit or create, not the ones you only read.
- A plan step has no `files` and no `findings`. Don't add `state`, `id` or
  `repo`; Emacs sets them.

## 2. Open it and stop

Call the `open_walkthrough` MCP tool with `path` set to the draft's absolute
path.

- `Opened <file>` means the plan is installed and on screen.
- `Not opened: the user kept the current plan` means an earlier plan of this
  branch is still open and the user chose to keep it. Don't call the tool
  again. Say so and stop.
- Otherwise the result is one error per line, such as
  `steps: no step covers item comment:7` or
  `steps[0].items: a plan step needs at least one item`. Fix the draft and
  call the tool again. Nothing was installed.

If the tool doesn't exist, Emacs is not connected. Say so and give the draft's
path.

### Stop

Then **stop**. Say in a few lines that the plan is open in Emacs, how many
steps it has, and which items you plan no change for. Mention that on a step
heading `a` approves the step and `x` drops it, that `A` approves every step
left unmarked, that `@ c` comments on a step, and that `@ s` sends "go" for
the approved steps. Change nothing until that "go" arrives.

## 3. On "go"

The "go" prompt lists the approved steps, each headed `Plan step: <title>`
with its items and the files it touches. It may also list the user's comments
on those steps, headed `Step N/M: <title> (plan at <commit>)`.

1. Before your first edit, note the plan's commit: the one a comment's
   heading names, or else `git rev-parse HEAD`. You need it at the end.
2. Implement the listed steps, and **only** those. A step that is not listed
   was dropped or left unmarked: don't implement it, even if it looks easy.
3. Apply the user's comments on the steps. A comment overrides the step's
   explanation where the two disagree. If a comment asks a question rather
   than for a change, answer it in the conversation.
4. Where a step's item has an agreed outcome, follow it.
5. Don't commit or push unless the user asked for it.
6. When the steps are done, run the `walkthrough` skill with the plan's
   commit as `BASE`, so the user can read the result. That skill reviews
   committed changes only. If you did not commit, say that the changes are
   uncommitted and ask whether to commit them before the walkthrough.

Report in a few lines: which steps you implemented, which comments you
applied, and anything you could not do.
