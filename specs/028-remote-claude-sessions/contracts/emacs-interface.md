# Contract: Emacs interface (`claude-remote.el`)

Names are final for the user-facing commands and the two mapping functions;
helpers may change in implementation.

## Mode

- `claude-remote-mode` (global minor mode, on in `config.org`): every Claude
  instance starts in a Rex tab, and attaching to a Rex session takes its
  instances up. Off: claude-code-ide behaves as upstream, with the ghostel
  backend.

## Commands

| Command                   | Does                                               |
|---------------------------|----------------------------------------------------|
| `claude-code-ide` and the | Unchanged for the user. In a directory under a     |
| `C-c o c` family          | TRAMP prefix the instance starts on that machine   |
| `claude-remote-resume`    | Take up the instances of the current project's Rex |
|                           | session. Runs by itself on attach                  |
| `claude-remote-release`   | Release the instance at point, or one read from    |
|                           | the minibuffer: it runs on, this Emacs lets go     |
| `claude-remote-restart`   | End Claude in the instance's tab and start it      |
|                           | again with `--resume` of the same conversation     |
| `claude-remote-list`      | Show the instances of a machine: name, project,    |
|                           | owner, state                                       |

Messages the user can meet:

- Take-up of a held instance: `Claude "<name>" is held by Emacs on <host>.
  Take it over? (y or n)`, once per take-up, not once per instance when several
  have the same owner.
- Take-over not possible: `Claude "<name>" is held by Emacs on <host>. Run M-x
  claude-remote-release there, or close that Emacs.`
- A channel not restored: `Claude "<name>": the <IDE connection | Emacs tools |
  Emacs server> cannot be restored (port <n> is in use). M-x
  claude-remote-restart continues the conversation in a new process.`
- In the former owner, in the instance buffer's header line: `Taken over by
  <host>`.

## Functions

```elisp
(defun claude-remote-to-emacs (session path)
  "Return PATH, as Claude of SESSION names it, as this Emacs reaches it.
A relative PATH, and any PATH of a local instance, is returned unchanged.")

(defun claude-remote-to-claude (session string)
  "Return STRING with the TRAMP prefix of SESSION's machine removed.
STRING may be a file name or any text that contains file names.")

(defun claude-remote-host-file (session-or-directory file)
  "Return FILE of the instance's machine as this Emacs reaches it.
FILE may begin with ~, which is that machine's home.")

(defun claude-remote-call (session-id function &rest args)
  "Call FUNCTION with ARGS for the instance SESSION-ID.
Each string in ARGS that is an absolute file name is mapped with
`claude-remote-to-emacs'.  Signal an error when this Emacs does not own
the instance.  For `emacsclient --eval' from the instance's machine.")

(defun claude-remote-resume (&optional rex-session)
  "Take up the instances of REX-SESSION, by default the current project's.
Return the sessions taken up.")
```

## Path mapping rule

Applied in the dispatch of the IDE server and of the tools server, for a
session with a prefix. Research R7 gives the reasons.

**Requests from Claude** (tool arguments). An argument's string value is
mapped with `claude-remote-to-emacs` when the argument's name

- is one of `path`, `file`, `uri`, `directory`, `cwd`, or
- ends in `Path`, `_path`, `File`, `_file`, `Dir`, `_dir`, or
- belongs to a tool argument declared with `:path t`.

A value `file://<path>` is mapped inside its scheme. Arrays of strings under
such a name are mapped element by element. Nothing else is touched.

**Answers and notifications to Claude.** Every string, at any depth, goes
through `claude-remote-to-claude`.

**Guarantee tested by the suite**: for each IDE tool and notification of the
pinned claude-code-ide and for each tool registered in `config.org`, a round
trip with a fake prefix yields paths under the prefix in Emacs and no prefix in
anything sent to Claude. A tool whose path argument the rule misses fails the
suite by name.

## Ownership rules

- A request for an instance this Emacs does not own is answered with an error,
  never served (FR-015, FR-016).
- Release, detach of the Rex session and Emacs exit all end ownership the same
  way: forwards and listeners closed, server file removed, record `owner` set
  to null. The lockfile, token and proxy stay, so Claude keeps its connection
  to the proxy (research R17). On exit this is bounded by rexel's exit timeout; what
  could not be written is cleaned by the next Emacs that finds the tunnels
  gone.
- Killing an instance's buffer ends the instance, as today; releasing does
  not.
