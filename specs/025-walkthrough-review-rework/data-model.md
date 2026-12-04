# Data Model: Walkthrough Review Rework

Changes to what 006, 009 and 016 defined. File format details:
[contracts/walkthrough-file.md](contracts/walkthrough-file.md).

## Item key

A string naming one review item, given to threads and used by plans.

| Item           | Key                                  | Lives                    |
|----------------|--------------------------------------|--------------------------|
| Finding        | `finding:<file base name>:<id>`      | walkthrough file         |
| Review comment | `comment:<n>`                        | memory, `:id` on plist   |

`<n>` is a counter for the Emacs session. A key that resolves to nothing is
an error the tool reports to its caller.

Parsing: a file base name can contain colons (`:audit:<area>.json`), an id
cannot. So a finding key is the prefix `finding:`, then the base name up to
the last colon, then the id.

## Finding (changed)

| Key           | Type   | Set by                | Meaning                       |
|---------------|--------|-----------------------|-------------------------------|
| `state`       | string | `a` `x` `u`, send     | Unchanged values. No longer   |
|               |        |                       | set by a reply                |
| `reply`       | string | `@ c`                 | Unchanged, but does not mark  |
| `outcome`     | string | tool, `e`             | One paragraph, at most one    |
| `design_note` | string | tool                  | Issue id                      |
| `thread`      | string | `@ d`                 | Conversation id of its thread |

State transitions:

- unmarked → accepted (`a`) → sent (hand-off)
- unmarked → dismissed (`x`); any → unmarked (`u`)
- sent → accepted (`a`), which also sets `follow_up`
- `@ c`, `@ d`, a new outcome or a design note change no state

## Review comment (changed)

New plist keys: `:id` (integer), `:outcome`, `:design-note`. `:thread`
changes from a buffer to a conversation id. All in memory.

## Thread (changed)

- Identity: a conversation id (string).
- One per item: the finding's `thread` key or the comment's `:thread`. A
  finding's survives an Emacs restart; a comment's lasts the session.
- The glue maps id → live claude-code-ide session, in memory. No entry means
  closed: the next delivery resumes it.
- Shown in the main instance's side-window slot.

## Hand-off draft

In memory, one per hand-off buffer.

| Field          | Type                      | Note                              |
|----------------|---------------------------|-----------------------------------|
| `repo`         | directory                 |                                   |
| `entries`      | list of (item . included) | Pending comments, accepted        |
|                |                           | findings (included), discussed    |
|                |                           | unmarked findings (excluded)      |
| `route`        | symbol                    | `overview` `implement` `spec`, or |
|                |                           | `go` from a plan buffer           |
| `instructions` | string                    | From the route until edited       |

Rules: at least one entry included to send. An included unmarked finding is
accepted on send. Entries are re-read when the buffer is refreshed (`g`) and
before sending; an item that is gone is dropped with a message.

## Route

`magit-review-route` (session value, defcustom default `overview`) and
`magit-review-route-instructions`, an alist from route to text.

## Plan

A walkthrough file of kind `plan`.

| Field            | Type            | Note                                  |
|------------------|-----------------|---------------------------------------|
| `head`           | commit          | Where the plan was written            |
| `branch`         | string          |                                       |
| `state`          | string or null  | `sent` after "go"                     |
| `steps[].items`  | list of keys    | At least one                          |
| `steps[].touches`| list of paths   | May be empty ("no change")            |
| `steps[].state`  | string or null  | `approved`, `dropped`                 |

Rules: no `files`, no `findings`. Every key of the hand-off it answers is in
some step. "Go" needs at least one approved step.

## Step (changed)

Optional `kind`: `design`. A design step is first, has `files: []` and at
least one diagram. Required in a branch walkthrough with four or more other
steps.

## Diagram

A fenced block in an explanation.

| Language  | Limit                | Shown as                          |
|-----------|----------------------|-----------------------------------|
| `text`    | 90 columns           | Text                              |
| `mermaid` | Must render          | Image, or source (terminal, miss) |

Rendered image: `walkthroughs/diagrams/<sha256(source + theme)>.svg`. Not
tracked by git (it is under the git directory).
