# Contract: Hand-off Buffer

`magit-review-send` (`@ s`) pops this buffer. With a prefix argument it sends
at once with the session's route.

## Layout

```text
Review hand-off · <repo name> · <included> of <total> items → main instance

How    (•) Overview first   ( ) Implement now   ( ) Spec first

Items
 [x] MEDIUM   Killed thread buffers stay in the table    magit-review.el:603   ⊙ outcome
 [x] comment  Step 4 · "Each send holds only …"          explanation           ⊙ outcome
 [ ] HIGH     Thread forks while the main instance …     magit-review.el:688   discussed, unmarked

Instructions
<editable text>
```

From a plan buffer the "How" line reads `Go: implement the approved steps`
and has no choice.

## Keys

| Key       | Where        | Action                                            |
|-----------|--------------|---------------------------------------------------|
| `C-c C-c` | anywhere     | Send, mark sent, bury the buffer                  |
| `C-c C-k` | anywhere     | Cancel; nothing changes                           |
| `C-c C-p` | anywhere     | Show the full prompt in a read-only buffer        |
| `SPC`     | item line    | Include or exclude                                |
| `RET`     | item line    | Visit the item                                    |
| `k`       | item line    | Discard a comment (asks); not for findings        |
| `m`       | outside text | Next route; replaces unedited instructions, asks  |
|           |              | before replacing edited ones                      |
| `g`       | outside text | Re-read the items                                 |

## Rules

- Nothing is sent before `C-c C-c`.
- The prompt is `magit-review-format` of the included items, in list order,
  with the instructions as its opening text.
- It goes to the main instance: `magit-review-send-function` is called with
  two arguments.
- Excluded items keep their state. Included ones are marked sent after the
  send function returns.
- Sending with nothing included signals a `user-error`.
- With nothing pending, `@ s` signals a `user-error` and opens no buffer.
- An item with an outcome is formatted with it:

```text
Agreed outcome (from a discussion that is not in this conversation):
> <outcome>
Design note: <id> (read it with `bd show <id>`)
```

## The `@` menu

```text
Options
 -m d asks the main instance   (--main)
Comment            Review                 Walkthrough        Project
 c Thing at point   s Hand off (C-u: now)  w …                t …
 d Ask, send now    p Paste, don't submit  W …                T …
 e Edit outcome     l List                 P Plan             a …
                    k Discard                                 A …
                    m Main instance
```

`-t` and `-n` are removed. `@ d` goes to the item's thread by default; `-m`
sends it to the main instance instead and is read only by `d`.
