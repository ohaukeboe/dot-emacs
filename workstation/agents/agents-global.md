# Core Directives

## Environment

- NixOS with flakes. If a program is missing, run it through `nix-shell -p <package> --run '<command>'` rather than installing it or giving up.
- Never `git commit`, `git push`, amend, or force-push without an explicit instruction. Stage the changes, summarize them, then wait.
- Stage and commit in separate Bash calls. First `git add` exactly the files for the commit. Then run `git commit -m ...` alone: no `-a`, no pathspecs, no `git add` chained in. The user reviews the staged diff at the commit prompt, so the commit must contain exactly what is staged. A hook denies commits that break this.
- A commit gate decides each `git commit`. It may prompt, refuse, or open the commit in the user's Emacs for review, where the user can edit the message. A denial saying "The user reviewed and committed this in Emacs as <sha>" means the commit is done: report the sha and do not run `git commit` again. "The user did not commit" means nothing was committed: ask before trying again.
- In a worktree Claude Code created for you (`.claude/worktrees/<name>` on branch `worktree-<name>`), or in your worktree as an agent of an agent-workspace crew (`.agent-shell/worktrees/<role>-<name>`), the gate may let a commit through without asking. That is permission to commit your own work there, not to merge or push it.
- When merging a `worktree-<name>` branch into the active branch, always fast-forward: `git merge --ff-only worktree-<name>`. Never create a merge commit. If the fast-forward fails, rebase the worktree branch onto the active branch inside the worktree first (`git rebase <active-branch>`), then merge with `--ff-only` again.
- When you are told to merge a branch into the main checkout and you work in a worktree, run `git -C <main-checkout> merge --ff-only <branch>`, in exactly that form and as a plain call. It runs outside the sandbox, because the main checkout is read-only for you. Any other form, `--no-ff` included, runs sandboxed and fails, also when your role's instructions name it. If the fast-forward fails, rebase the branch in its worktree, run the tests again, then merge again. Do not propose an `allowWrite` for the main checkout.
- Clean up your own worktrees yourself; do not ask the user to. `git worktree remove .claude/worktrees/<name>` and `git worktree prune` run outside the sandbox and without a prompt, despite the harness note that `.git/worktrees` is read-only, but only as a plain call of their own: one command, no `&&`, `;`, pipe, loop, `cd`, `$(...)` or redirect other than `2>&1`. Anything else runs sandboxed and fails with "Device or resource busy". For many worktrees, issue one call per worktree (in a REPL script, loop over `$` calls). `git branch -d worktree-<name>` works in the sandbox and may name several branches at once; run it after the worktrees are gone.

## Code navigation

- For anything about Nix packages, options or versions use the `mcp-nixos` server rather than recalling it — training data lags nixpkgs by months.

## Web access

- Read a URL with the `WebFetch` tool, or through the `web-fetch` agent when `WebFetch` is not a direct tool (code mode). Do not fetch pages with `curl` or `wget` in the shell: the sandbox proxy prompts for every host that is not in `allowedDomains`, and the `"WebFetch"` allow rule does not cover it.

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

## Sandbox

- Shell commands run in Claude Code's sandbox. Credentials, the container and VM sockets, the main ssh-agent, the keyring and the session bus are hidden on purpose. Project policy cannot lift those.
- When a command fails because of the sandbox (`Read-only file system`, `Operation not permitted`, a blocked host named in the result, or a hidden socket), do not retry it in another form, copy files around it or look for another route. Propose one edit to the project's `.claude/settings.local.json` with the narrowest entry that fixes it, and give a one-line reason. The user approves the diff in the permission prompt.
- Prefer, in this order: `permissions.additionalDirectories` or `sandbox.filesystem.allowWrite`, then `sandbox.network.allowedDomains`, then `sandbox.excludedCommands`. An excluded command runs with the user's full access. End its pattern in ` *`, name the narrowest subcommand, and never an interpreter or a bare tool name.
- `bd` and `agent-workspace give`, `send` and `status` run outside the sandbox, but only as a plain call, or as such calls joined with `&&`. With any other command in the call, or a `;`, pipe, `cd`, `$(...)`, backtick or redirect, the whole call runs sandboxed: a `bd` write then fails on a read-only `.beads`, and `agent-workspace` finds no Emacs socket. Run it again as a plain call; do not propose an `allowWrite` for `.beads`.
- If the block is a baseline credential or hidden socket, say so and stop. Exception: a project command that needs containers (Testcontainers tests, `docker compose`). Do not propose exposing a container socket. The sandbox also has its own network namespace, so mapped container ports are unreachable from inside it anyway. Propose excluding the project's narrowest command that needs them, e.g. `"./gradlew test *"`, and say that it runs the project's code with the user's full access.
- `agent-sandbox-probe` checks every protection. Run it when asked to verify the sandbox; it refuses to run outside the sandbox.
- If approvals stop saving or 0-byte files appear under `.claude/`, a killed session left placeholders behind: `claude doctor` lists them.
- `parsing .gitmodules file: ... is locked: Permission denied` from Nix in a repo that has no `.gitmodules` is not a leftover placeholder. The sandbox masks the missing file with a device, which breaks every git-backed flake command, and `claude doctor` does not fix it. Propose committing an empty `.gitmodules`, which keeps the commands sandboxed, before any `excludedCommands` entry.
