# Contract: MCP tools

Registered in `config.org` with `claude-code-ide-make-tool`.

## `set_review_outcome` (new)

Record what a discussion about one review item concluded.

| Arg           | Type   | Required | Meaning                                  |
|---------------|--------|----------|------------------------------------------|
| `item`        | string | yes      | The item key from the prompt             |
| `outcome`     | string | yes      | One paragraph, at most 600 characters    |
| `design_note` | string | no       | Id of an issue holding a longer design   |

Returns `Recorded on <heading of the item>`, or one line of error:

```text
item: no review item finding:016-review-threads.json:f3
outcome: 742 characters, at most 600; put the rest in a design note
```

Effects: replaces the item's outcome and, when given, its design note.
Changes no mark. Redraws open walkthrough and Magit buffers. Calls
`magit-review-set-outcome`, which resolves the key in the session's project.

## `open_walkthrough` (extended)

Also accepts a draft of kind `plan`. Its description gains "or review plan".
A plan replaces an open plan of the same branch only after the user confirms
in Emacs; a refusal returns `Not opened: the user kept the current plan`.

## Closing line of a threaded direct comment

Set by the glue as `magit-review-thread-footer-function`:

```text
Review item: `<key>`. When we agree on a conclusion, record it with set_review_outcome.
```

Only a comment sent from a walkthrough buffer gets this line.
