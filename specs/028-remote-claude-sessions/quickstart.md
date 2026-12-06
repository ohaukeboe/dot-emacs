# Quickstart: Remote Claude Sessions

How to check the feature end to end. Machines: `laptop` (the UI Emacs) and
`desktop` (remote). A second laptop or desktop's own graphical Emacs stands in
as "the other Emacs". Formats and messages are in [contracts/](contracts/).

## Prerequisites

- Both machines are switched to a build with this feature
  (`sudo nixos-rebuild switch --flake .#<hostname>`).
- `ssh desktop true` returns without a prompt from the laptop.
- On desktop: `systemctl --user is-active rex` says `active`, and
  `emacsclient --eval t` answers (the host Emacs).
- A project on desktop, here `~/projects/x`, a git repository with the commit
  gate in `emacs` mode.

## Automated

```bash
nix build .#test-claude-remote -L     # mapping, record, relay, start, take-up
nix build .#test-claude-review -L     # unchanged glue still passes
nix build .#test-agent-commit-review -L   # the review in Emacs, unchanged
nix flake check    # includes agent-commit-gate: the owner path and fallback
```

Expected: all pass. `test-claude-remote` names every IDE tool, notification
and registered Emacs tool it mapped; a tool missing from that list is a
failure.

## 1 Local instances still work (SC-009, FR-002, FR-004)

1. On the laptop, with the network off, open a local project and press
   `C-c o c`.
2. Expected: the Claude side window opens as before. `C-c z` lists a tab named
   after the instance in the project's Rex session.
3. Ask Claude to open a file and to show a diff. Send a region. Run a Magit
   review hand-off.
4. Expected: all as before this feature.
5. Restart Emacs, press `M-z` in the project.
6. Expected: the instance is back in the side window with its conversation
   (story 3, scenario 1, locally).

## 2 Start on desktop from the laptop (US1)

1. On the laptop: `C-x C-f /ssh:desktop:~/projects/x/README.md`, then
   `C-c o c`.
2. Expected: a Claude instance in the side window. On desktop,
   `pgrep -a claude` shows the process, and
   `ls ~/.local/state/claude-rex/` shows one `.json`, `.server` and `.sh`.
3. Ask Claude: "open flake.nix and show me a one-line diff".
4. Expected: the buffer's file name begins with `/ssh:desktop:`; the diff
   applies to the desktop file.
5. Select a region and send it; ask Claude which file it is from.
6. Expected: Claude names `/home/.../projects/x/...` with no `/ssh:` in it.
7. Ask Claude to call an Emacs tool that takes a path (`open_design_doc` on a
   document of the project).
8. Expected: it opens on the laptop.

## 3 The laptop goes away (US2)

1. Give Claude a task of a few minutes that edits files and ends with a
   commit.
2. Suspend the laptop.
3. On desktop (`ssh` from elsewhere, or its own screen): the files change, the
   edits are formatted, and Claude's prompt shows the gate's question with "No
   Emacs holds this Claude instance for the commit review."
4. Expected: the question appears within 5 s of the commit attempt (SC-006);
   nothing hangs.

## 4 Take it up again (US3)

1. Wake the laptop. In the project press `M-z`.
2. Expected within 15 s (SC-004): the instance is in the side window; step 2.3
   works again in the same Claude, which was not restarted: its IDE proxy
   reconnected to this Emacs (research R17). No typed `/ide` or `/mcp` is
   needed.
3. From the other Emacs, open the same project and press `M-z`.
4. Expected: `Claude "..." is held by Emacs on laptop. Take it over?` Answer
   `y`. The instance works there. On the laptop its buffer shows `Taken over by
   <host>` and a request sent to it is refused.
   - If research V4 came out "no": instead the message that names the laptop
     and `M-x claude-remote-release`; run it on the laptop, then repeat step 3.
5. Start an instance at desktop's own Emacs, then take it up from the laptop.
6. Expected: as step 2 of scenario 2 (SC-005).

## 5 Commit review and editor in the owner (US4)

1. With the laptop owning the instance, let Claude commit.
2. Expected: the Magit commit review opens on the laptop. Edit the message and
   finish. On desktop, `git log -1` shows the edited message.
3. In the instance's tab, run `! git commit --amend`.
4. Expected: the message opens in the laptop's Emacs; the command returns when
   the buffer is finished.

## 6 Edge cases

| Do                                       | Expect                               |
|------------------------------------------|--------------------------------------|
| Turn the laptop's network off for 10 s   | No take-up needed; the instance      |
| and on again                             | answers as before (FR-019)           |
| On desktop, `nc -l <idePort>` while no   | Take-up reports the IDE connection   |
| Emacs owns the instance, then take up    | and offers `claude-remote-restart`   |
| `claude-remote-restart`                  | A new process, the same conversation |
| End Claude with `/exit` while released   | Next attach lists no instance; the   |
|                                          | three files are gone                 |
| In the instance, `cat` the `.server`     | Denied by the sandbox                |
| file through Claude's Bash tool          |                                      |
| Open the project as                      | Both take the instance up            |
| `/ssh:<user>@desktop:` on another Emacs  |                                      |

## Cleanup

`/exit` in each test instance. `ls ~/.local/state/claude-rex/` on both
machines is empty afterwards.
