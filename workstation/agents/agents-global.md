# Core Directives

## Environment

- NixOS with flakes. If a program is missing, run it through `nix-shell -p <package> --run '<command>'` rather than installing it or giving up.
- Never `git commit`, `git push`, amend, or force-push without an explicit instruction. Stage the changes, summarize them, then wait.
- Stage and commit in separate Bash calls. First `git add` exactly the files for the commit. Then run `git commit -m ...` alone: no `-a`, no pathspecs, no `git add` chained in. The user reviews the staged diff at the commit prompt, so the commit must contain exactly what is staged. A hook denies commits that break this.
- A commit gate decides each `git commit`. It may prompt, refuse, or open the commit in the user's Emacs for review, where the user can edit the message. A denial saying "The user reviewed and committed this in Emacs as <sha>" means the commit is done: report the sha and do not run `git commit` again. "The user did not commit" means nothing was committed: ask before trying again.
- In a worktree Claude Code created for you (`.claude/worktrees/<name>` on branch `worktree-<name>`), or in your worktree as an agent of an agent-workspace crew (`.agent-shell/worktrees/<role>-<name>`), the gate may let a commit through without asking. That is permission to commit your own work there, not to merge or push it.
- When merging a `worktree-<name>` branch into the active branch, always fast-forward: `git merge --ff-only worktree-<name>`. Never create a merge commit. If the fast-forward fails, rebase the worktree branch onto the active branch inside the worktree first (`git rebase <active-branch>`), then merge with `--ff-only` again.
- When you are told to merge a branch into the main checkout and you work in a worktree, run `git -C <main-checkout> merge --ff-only <branch>`. The main checkout is read-only in the box of a session that started in a linked worktree. So first run `test -w <main-checkout>`; if it fails, ask the user for `agent-box grant <main-checkout>`. If the fast-forward fails, rebase the branch in its worktree, run the tests again, then merge again.
- Clean up your own worktrees yourself; do not ask the user to. Run `git worktree remove .claude/worktrees/<name>`, then `git branch -d worktree-<name>`.

## Code navigation

- For anything about Nix packages, options or versions use the `mcp-nixos` server rather than recalling it — training data lags nixpkgs by months.

## Web access

- Read a URL with the `WebFetch` tool, or through the `web-fetch` agent when `WebFetch` is not a direct tool (code mode). In Pi, use `fetch_content`, and `web_search` to search. Do not fetch pages with `curl` or `wget` in the shell: the `"WebFetch"` allow rule does not cover them.

## Failure handling

- Do not retry a failed approach unchanged. Say what failed, then change the approach.

## Tables in Markdown and Org files

- Always align table columns: pad cells so every pipe lines up in plain text.
- Keep each table row at most 90 characters wide, the `olivetti-body-width` the user reads these files at. If a table would be wider, shorten cell text, split the table, or use a list instead.

## Org files

Whenever you write or edit an Org file:

- Write each paragraph, list item and comment as one line. The user wraps lines with `visual-line-mode`, so never hard-wrap or fill them. Leave paragraphs you do not change as they are.
- Keep `#+TITLE:` at the top and put every other in-buffer setting before the first heading (`#+PROPERTY:`, `#+TODO:`, `#+STARTUP:`, `#+DATE:`, and the like) inside one `:SETTINGS:` drawer right below it, so they fold away. Org reads keywords inside a drawer. A file-level `:PROPERTIES:` drawer is no substitute: Org ignores it unless it is the very first element of the file, above `#+TITLE:`.
- List terms and their definitions as an Org description list (`- term :: description`), one item per term, not as bold terms run together in a paragraph.
