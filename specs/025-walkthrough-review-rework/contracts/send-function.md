# Contract: `magit-review-send-function`, revised

Replaces [016's contract](../../016-review-threads/contracts/send-function.md).

```elisp
(funcall magit-review-send-function TEXT SUBMIT &optional THREAD)
```

| THREAD   | Delivers to                          | Returns                    |
|----------|--------------------------------------|----------------------------|
| omitted  | the main instance, as always         | its terminal buffer        |
| `new`    | a new fork of the main conversation  | the thread's id, a string  |
| a string | the thread with that id, resumed     | the thread's current id    |
|          | if it is not running                 |                            |

## Obligations of the glue

- A thread is displayed in the main instance's side-window slot and selected
  only when SUBMIT is nil.
- A string id that cannot be resumed: fork a new thread, deliver there, tell
  the user with a message, and return the new id.
- Signal an error and deliver nothing when there is no main instance or the
  fork does not start. magit-review marks nothing and stores no id then.
- The main instance is never a thread.
- Called with two arguments it behaves as before; `beads-agent-send-function`
  keeps calling it that way.

## Obligations of magit-review

- THREAD is passed only by `magit-review-comment-send` (`@ d`), and always
  unless `--main` is on: the item's stored id, else `new`. With `--main` it
  calls with two arguments.
- The returned id is stored on the item (finding: `thread` in its file;
  comment: `:thread`).
- TEXT of a threaded direct comment ends with the closing line that names the
  item key and the `set_review_outcome` tool. The line's text comes from
  `magit-review-thread-footer-function` (item key → string), set by the glue;
  nil means no line.
- Hand-offs from the hand-off buffer never pass THREAD.
