;; -*- lexical-binding: t; -*-
;;; magit-review.el --- Review comments in Magit, handed off to a coding agent

;; Package-Requires: ((emacs "30.1") (magit "4.0") (transient "0.7"))

;;; Commentary:

;; A hunk.dev-style review loop.  `magit-review-comment' attaches a review
;; comment to the thing at point in a Magit buffer: a hunk, hunk region or
;; file; one commit or stash, or every one a region selects; a revision
;; buffer's headers or commit message (its commit, with a region of the
;; message quoted); a stash buffer as a whole or any of its rows (its
;; stash); the staged, unstaged or untracked changes; or any other
;; section, such as a branch, a tag or the upstream's commit list; or, in
;; a walkthrough, a step or a passage of its explanation.
;; `magit-review-send' lists every pending comment of the repository,
;; together with the findings the user accepted in the repository's
;; walkthroughs, in a hand-off buffer.  There the user leaves items out,
;; picks a route (`magit-review-route': an overview first, implement now
;; or a specification first) and edits the instructions the prompt opens
;; with; `C-c C-c' hands the included items to the coding agent as one
;; prompt and marks them sent.  With a prefix argument it hands them all
;; off at once.
;; `magit-review-comment-send' hands one comment off on its own at once (a
;; direct comment), leaving the others pending; on a walkthrough finding it
;; sends that finding alone, with what the user typed, and neither marks
;; it nor keeps the text as its reply.  A comment or a finding can hold an
;; outcome, one paragraph saying what a discussion about it agreed, and
;; the id of a design note: `magit-review-set-outcome' records them by
;; item key, `magit-review-edit-outcome' edits them, and a hand-off
;; carries them.  Comments live in memory,
;; per repository toplevel, so a comment made in a worktree goes to that
;; worktree's agent.  A comment on commits carries no patch and no message
;; body: it names each commit by short id and subject, and the agent reads
;; the commit itself.
;;
;; `magit-review-decorate' draws the comments in status, diff, revision,
;; log, refs and stash buffers, unsent ones highlighted and sent ones
;; dimmed: a hunk comment below its last commented line, with a count on
;; each file heading; a comment on one commit or stash below every line
;; that shows it, and one on several once, below the last of them in the
;; buffer; any other below every heading it is on.  Commits are matched by
;; their full ids, so a comment on a commit that is later rewritten is
;; drawn nowhere but stays pending.
;;
;; The agent is plugged in through `magit-review-send-function'; this file
;; names no agent package.  `magit-review-items' and `magit-review-format'
;; let the configuration show the review to the agent another way, such as
;; an MCP tool.  Loading this file changes nothing: the configuration binds
;; the `magit-review' menu and adds `magit-review-decorate' to
;; `magit-refresh-buffer-hook', e.g.
;;
;;   (setopt magit-review-send-function #'my-agent-paste)
;;   (add-hook 'magit-refresh-buffer-hook #'magit-review-decorate)
;;   (keymap-set magit-mode-map "@" #'magit-review)
;;
;; A direct comment (`magit-review-comment-send') goes to a thread: a
;; separate agent conversation about that one item, named to
;; `magit-review-send-function' by its third argument.  The function
;; returns the thread's id, which is kept with the item, so the next direct
;; comment on the same thing goes back to the same thread.  The prompt
;; then ends with what `magit-review-thread-footer-function' returns for
;; the item's key.  The menu's option `-m' (d asks the main instance)
;; sends direct comments to the main conversation instead.  It is read by
;; `magit-review-comment-send' only: a hand-off of the pending items always
;; goes to the main conversation.  It keeps its value for the rest of the
;; session once the menu is left, and `C-x C-s' in the menu saves it as the
;; default.
;;
;; A hand-off on the `overview' route is answered by a plan, a walkthrough
;; that shows what the agent means to change.  Its prompt names each item's
;; key under the item's heading, for the plan to name the items by.  The
;; keys of the items such a hand-off sent are remembered per repository
;; (`magit-review-overview-item-keys'), so the configuration can have the
;; plan checked against them.  In a plan's buffer `magit-review-send' hands
;; off "go" instead: the plan's approved steps and the pending comments on
;; them, on the fixed route `go'.
;;
;; walkthrough.el is used when it is available, through a soft `require':
;; for the label of a committed range, patch excerpts, comments on steps,
;; replies to findings, the accepted findings handed off with the
;; comments, and the discussed but unmarked findings the hand-off buffer
;; offers.  `magit-review-walkthrough-comments' is meant for
;; `walkthrough-comments-function', so a walkthrough draws the comments on
;; its steps.
;;
;; Magit internals this file relies on, to recheck when bumping Magit
;; (Magit has renamed buffer-local variables without aliases before):
;; `magit-buffer-revision-oid', the full id of a revision buffer's commit;
;; `magit-buffer-revision', a stash buffer's stash as `stash@{N}'; the
;; hunk section slots `from-range', `to-range', `content' and `combined';
;; `magit-diff-type', `magit-diff-hunk-line',
;; `magit-diff-use-hunk-region-p', `magit-diff-hunk-region-beginning' and
;; `magit-diff-hunk-region-patch'; `magit-region-sections',
;; `magit-root-section' and the section types and values: `commit' valued
;; by an id, abbreviated in logs and status lists, or in a stash buffer by
;; `stash@{N}' and its `^2' and `^3'; `stash' valued `stash@{N}', or nil
;; as a stash buffer's root; a revision buffer's `headers' and
;; `commit-message', whose commit ids are `commit' children; `staged',
;; `unstaged' and `untracked'; and, in a log showing patches, hunks inside
;; their commit's section.  walkthrough.el's label reads
;; `magit-buffer-diff-range' and `magit-buffer-diff-range-oids'.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'subr-x)
(require 'magit)
(require 'transient)

(declare-function walkthrough-diff-label "walkthrough" ())
(declare-function walkthrough-patch-excerpt "walkthrough" (hunk &optional range side))
(declare-function walkthrough-finding-at-point-p "walkthrough" ())
(declare-function walkthrough-reply "walkthrough" (id text))
(declare-function walkthrough-set-outcome "walkthrough" (file id outcome &optional note))
(declare-function walkthrough-finding-thread "walkthrough" (file id))
(declare-function walkthrough-set-thread "walkthrough" (file id thread))
(declare-function walkthrough-edit-outcome "walkthrough" (id outcome))
(declare-function walkthrough--finding-for-command "walkthrough" ())
(declare-function walkthrough-accepted-findings "walkthrough" (repo &optional include-sent))
(declare-function walkthrough-finding-item "walkthrough" (file id))
(declare-function walkthrough-discussed-findings "walkthrough" (repo))
(declare-function walkthrough-accept-id "walkthrough" (file id))
(declare-function walkthrough-open "walkthrough" (file))
(declare-function walkthrough-plan-buffer-p "walkthrough" ())
(declare-function walkthrough-plan-approved-steps "walkthrough" (repo))
(declare-function walkthrough-mark-sent "walkthrough" (items))
(declare-function walkthrough-comment-target "walkthrough" ())
(declare-function walkthrough-redraw-comments "walkthrough" ())
(declare-function walkthrough--installed "walkthrough" ())
(declare-function gfm-view-mode "markdown-mode")

(defgroup magit-review nil
  "Review comments in Magit, handed off to a coding agent."
  :group 'magit-extensions)

(defcustom magit-review-send-function nil
  "Function that hands a review prompt to the repository's coding agent.
Called as (TEXT SUBMIT &optional THREAD) from the buffer the hand-off
was made in: a Magit buffer of the repository, or its hand-off buffer,
whose `default-directory' is the repository.  Deliver TEXT to the
agent's input as one paste, so a newline in it does not submit half of
it, and press return only when SUBMIT is non-nil.

THREAD says where TEXT goes and what the function returns:

  omitted   to the main conversation, as always; return the buffer
            that received TEXT.
  `new'     to a new thread, forked from the main conversation; return
            the thread's id, a string.
  a string  to the thread with that id, which this function returned
            before, resumed if it is not running; return the thread's
            current id.

Show a thread where the main conversation is shown, and select it only
when SUBMIT is nil.  When a string id cannot be resumed, fork a new
thread, deliver there, tell the user with a message and return the new
id.  The main conversation is never a thread.

THREAD is passed only by `magit-review-comment-send', and always unless
the `--main' option of `magit-review' is on: the item's stored id, else
`new'.  The id returned is stored with the item.  The hand-off of the
pending items always calls the function with two arguments.
`current-prefix-arg' is nil during the call, since a hand-off's prefix
argument means something else.

Signal an error and deliver nothing when TEXT cannot be delivered, such
as `user-error' when there is no agent or a thread does not start:
nothing is marked sent and no id is stored then.  Nil means no agent is
configured."
  :type '(choice (const :tag "No agent" nil) function))

(defcustom magit-review-thread-footer-function nil
  "Function that returns the closing line of a threaded direct comment.
Called with the item's key (see `magit-review-item-key') when
`magit-review-comment-send' sends a comment or a finding to a thread.
The string it returns is appended to the prompt after an empty line; it
tells the thread what it is about and how to record what was agreed.
Nil, or a nil or empty result, adds nothing.  A direct comment that goes
to the main conversation gets no such line."
  :type '(choice (const :tag "No closing line" nil) function))

(defcustom magit-review-show-main-function nil
  "Function that shows the agent's main conversation, or nil.
Called with no arguments by `magit-review-show-main', the `m' of the
`magit-review' menu, to bring the main conversation back where a thread
is shown in its place.  The menu offers `m' only when this is set."
  :type '(choice (const :tag "Not offered" nil) function))

(defcustom magit-review-route 'overview
  "How the agent is asked to treat a review hand-off.
`overview' asks it to say first what it will change, `implement' to make
the changes at once and `spec' to write a specification first.  The
text each route opens the prompt with is in
`magit-review-route-instructions'.  `m' in the hand-off buffer moves to
the next route for the rest of the session."
  :type '(choice (const overview) (const implement) (const spec)))

(defcustom magit-review-route-instructions
  '((overview
     . "Do not change anything yet.  Reply with one line per item below, saying what you will change for it, and then wait until I say \"go\".  Where an item has an agreed outcome, follow it.")
    (implement
     . "Implement the items below.  Where an item has an agreed outcome, follow it.")
    (spec
     . "Write the items below into a specification first, then implement from that specification.  Where an item has an agreed outcome, follow it.")
    (go
     . "Go: implement the approved plan steps below.  Where an item has an agreed outcome, follow it."))
  "The instructions each route opens a review prompt with.
An alist from a route to its text: the routes of `magit-review-route',
and `go', which approves a plan made for an earlier hand-off.  The
hand-off buffer shows the text of its route for editing, and a hand-off
made at once uses it as it is.  A route without text leaves the prompt
with the opening sentence of `magit-review-format'."
  :type '(alist :key-type symbol :value-type string))

(defcustom magit-review-design-note-hint nil
  "Text that follows a design note's id in a review prompt, or nil.
It tells the agent how to read the note, which the prompt names by its
id only.  Each \"<id>\" in it stands for the note's id.  This file names
no issue tracker, so the default says nothing."
  :type '(choice (const :tag "Nothing" nil) string))

(defconst magit-review-outcome-max 600
  "The most characters an outcome may have.
An outcome is one paragraph; a longer design goes into a design note.")

(defface magit-review-comment
  '((t :inherit font-lock-warning-face))
  "Face for unsent review comments shown in Magit buffers.")

(defface magit-review-sent
  '((t :inherit shadow))
  "Face for review comments already handed off to the agent.")

(defface magit-review-outcome
  '((t :inherit success))
  "Face for the outcome shown below a review comment.")

;;; Comments

(defvar magit-review-comments nil
  "Review comments on what Magit shows, newest first.
Each comment is a plist with :repo, :target, :text, :sent and :id, an
integer no other comment of this Emacs session has (see
`magit-review-item-key').  A comment may also hold :outcome, one
paragraph saying what was agreed about it, :design-note, the id of
the note that records a design decision made about it, and :thread, the
id of the thread it was sent to as a direct comment (a string that
`magit-review-send-function' returned).  The other keys
depend on :target, the kind of thing the comment is on (see
`magit-review-comment' for what each kind covers):

 `diff'     :file, :where (the diff's label), :new and :old, (START . END)
            line ranges or nil, and :patch.
 `commits'  :commits, a list of plists with the full commit :id, the
            :abbrev git showed and the :subject, plus for a stash its
            :stash name at comment time; and :quote, the part of a
            commit message quoted, or nil.
 `group'    :group, the section type `staged', `unstaged' or `untracked'.
 `section'  the section's :type, its :value when that is a string, and
            its :heading line as shown.
 `step'     :where, the walkthrough's diff label, and :step, what
            `walkthrough-comment-target' returned.")

(defvar magit-review--last-id 0
  "The :id of the review comment created last in this Emacs session.")

(defun magit-review--step-comment-p (comment)
  "Return non-nil when COMMENT is on a walkthrough step or passage."
  (eq (plist-get comment :target) 'step))

(defun magit-review--step-target ()
  "Return the walkthrough step or passage at point, or nil.
See `walkthrough-comment-target'."
  (and (derived-mode-p 'walkthrough-mode) (walkthrough-comment-target)))

(defun magit-review--region-end ()
  "Return the end of the active region, before a line it only touches.
A region ending at the start of a line does not cover that line, so the
end is then the end of the line before."
  (let ((end (region-end)))
    (if (and (> end (region-beginning))
             (save-excursion (goto-char end) (bolp)))
        (1- end)
      end)))

(defun magit-review--range (section from)
  "Return the (START . END) lines of hunk SECTION on the old side if FROM.
Uses the active region when there is one, else the whole hunk.  Returns
nil when the region has no lines on that side (only additions for the
old side, only removals for the new side)."
  (if (magit-diff-use-hunk-region-p)
      (let ((beg (magit-diff-hunk-region-beginning))
            (end (magit-review--region-end)))
        (when (save-excursion
                (goto-char beg)
                (re-search-forward (if from "^[- ]" "^[+ ]") end t))
          (cons (save-excursion
                  (goto-char beg)
                  (magit-diff-hunk-line section from))
                (save-excursion
                  (goto-char end)
                  (magit-diff-hunk-line section from)))))
    ;; A range is (START LENGTH); LENGTH defaults to 1 and is 0 when
    ;; that side has no lines (new/deleted file, pure removal/addition).
    (when-let* ((range (slot-value section (if from 'from-range 'to-range)))
                (length (or (cadr range) 1))
                ((> length 0)))
      (cons (car range) (+ (car range) length -1)))))

(defvar magit-review--labels nil
  "Diff labels of commits by commit, cached during one drawing pass.")

(defun magit-review--commit-label (rev)
  "Return the label of the diff of commit REV against its first parent.
It names both by their full ids, as `walkthrough-diff-label' names a
range, so a comment on a commit's hunk is the same comment in its
revision buffer, in a log showing patches and in a walkthrough of that
one commit.  A root commit, with no parent, is named by its id alone."
  (or (and magit-review--labels (gethash rev magit-review--labels))
      (let ((label
             (pcase (split-string (or (magit-git-string "rev-list" "--max-count=1"
                                                        "--parents" rev "--")
                                      ""))
               (`(,commit ,parent . ,_) (format "diff of %s..%s" parent commit))
               (`(,commit) (format "diff of %s" commit)))))
        (when magit-review--labels
          (puthash rev label magit-review--labels))
        label)))

(defun magit-review--log-commit-value (section)
  "Return the value of the commit section whose patch in a log has SECTION.
That is the commit's id as the log shows it, abbreviated."
  (when (derived-mode-p 'magit-log-mode)
    (while (and section (not (eq (oref section type) 'commit)))
      (setq section (oref section parent)))
    (and section (oref section value))))

(defun magit-review--revision-id ()
  "Return the full id of a revision buffer's commit, or nil elsewhere."
  (and (derived-mode-p 'magit-revision-mode) magit-buffer-revision-oid))

(defun magit-review--where (section)
  "Describe which diff SECTION belongs to.
One commit's diff, in its revision buffer or in a log showing patches,
is named by the commit and its first parent (`magit-review--commit-label').
Another committed range is named by its commit ids, as
`walkthrough-diff-label' does, so a comment made in a walkthrough is the
same comment in `magit-diff' of the same commits.  Magit renamed
`magit-buffer-range' to `magit-buffer-diff-range' without an alias;
reading the old name made every range diff plain \"diff\"."
  (pcase (magit-diff-type section)
    ('unstaged "unstaged changes")
    ('staged "staged changes")
    ('untracked "untracked file")
    (_ (cond ((when-let* ((commit (or (magit-review--log-commit-value section)
                                      (magit-review--revision-id))))
                (magit-review--commit-label commit)))
             ((and (require 'walkthrough nil t) (walkthrough-diff-label)))
             ((bound-and-true-p magit-buffer-revision-oid)
              (format "diff of %s" magit-buffer-revision-oid))
             ("diff")))))

(defconst magit-review--stash-name-re "\\`stash@{[0-9]+}\\'"
  "Regexp matching a stash's `stash@{N}' name, which Magit uses as value.")

(defconst magit-review--groups
  '((staged . "All staged changes")
    (unstaged . "All unstaged changes")
    (untracked . "All untracked files"))
  "The status buffer's groups of changes, by section type, with headings.")

(defun magit-review--commit-entry (rev &optional stash)
  "Return commit REV as a commit entry of a `commits' comment.
The entry is a plist with the full commit :id, the :abbrev git shows and
the :subject.  If STASH, it is a stash, and the entry also has :stash,
REV's `stash@{N}' name if it is one; the subject is then the stash's
message."
  (pcase-let ((`(,id ,abbrev ,subject)
               (split-string (or (magit-rev-format "%H%x00%h%x00%s" rev)
                                 (user-error "No commit %s" rev))
                             "\0")))
    (append (list :id id :abbrev abbrev :subject subject)
            (and stash
                 (list :stash (and (string-match-p magit-review--stash-name-re rev)
                                   rev))))))

(defun magit-review--section-commit-entry (section)
  "Return the commit entry of commit or stash SECTION.
In a stash buffer every one is the stash it shows: its root and the rows
of the stash's own, staged (`stash@{N}^2') and untracked (`stash@{N}^3')
commits."
  (if (derived-mode-p 'magit-stash-mode)
      (magit-review--commit-entry magit-buffer-revision t)
    (magit-review--commit-entry (substring-no-properties (oref section value))
                                (magit-section-match 'stash section))))

(defun magit-review--in-message-p (&optional pos)
  "Return non-nil when POS, or point, is in a revision's commit message."
  (magit-section-match '[* commit-message] (magit-section-at pos)))

(defun magit-review--quote ()
  "Return the active region if it lies in a revision's commit message."
  (when-let* (((use-region-p))
              ((magit-review--in-message-p (region-beginning)))
              ((magit-review--in-message-p (magit-review--region-end))))
    (buffer-substring-no-properties (region-beginning) (region-end))))

(defun magit-review--target ()
  "Return what a review comment at point is on, as comment keys.
These are :target and the keys that depend on it, as in
`magit-review-comments', for the things `magit-review-comment' lists.
What the section types alone do not say: a revision buffer's headers and
message, even the commit ids the message mentions, are on its commit,
but a parent row of its headers is on the parent; only commits and
stashes widen to every one a region selects; a stash buffer's root is
its stash, and any other root is refused."
  (let ((section (magit-current-section))
        (revision (magit-review--revision-id)))
    (magit-review--refuse-root section)
    (cond
     ((when-let* ((step (magit-review--step-target)))
        (list :target 'step :where (walkthrough-diff-label) :step step)))
     ((and revision (magit-review--in-message-p))
      (append (list :target 'commits
                    :commits (list (magit-review--commit-entry revision)))
              (when-let* ((quote (magit-review--quote)))
                (list :quote quote))))
     ((and revision
           (magit-section-match '[* headers] section)
           (not (magit-section-match 'commit section)))
      (list :target 'commits
            :commits (list (magit-review--commit-entry revision))))
     ;; A stash buffer's root is a `stash' section too.
     ((when-let* ((sections (or (magit-region-sections '(commit stash) t)
                                (and (magit-section-match '(commit stash) section)
                                     (list section)))))
        (list :target 'commits
              ;; A region over a stash buffer's rows is on its stash once.
              :commits (seq-uniq (mapcar #'magit-review--section-commit-entry
                                         sections)))))
     ((magit-section-match (mapcar #'car magit-review--groups) section)
      (list :target 'group :group (oref section type)))
     ((magit-section-match '(hunk file) section)
      (let ((hunk (and (magit-section-match 'hunk section) section)))
        (list :target 'diff
              :file (magit-file-at-point)
              :where (magit-review--where section)
              :new (and hunk (magit-review--range hunk nil))
              :old (and hunk (magit-review--range hunk t))
              ;; A region is sent as it is; a whole hunk
              ;; is capped, a new file's being all of it.
              :patch (and hunk
                          (if (magit-diff-use-hunk-region-p)
                              (magit-diff-hunk-region-patch hunk)
                            (let ((patch (buffer-substring-no-properties
                                          (oref hunk start) (oref hunk end))))
                              (if (require 'walkthrough nil t)
                                  (walkthrough-patch-excerpt patch)
                                patch)))))))
     (t
      (let ((value (oref section value)))
        (list :target 'section
              :type (oref section type)
              :value (and (stringp value) (substring-no-properties value))
              :heading (magit-review--heading-line section)))))))

(defun magit-review--heading-line (section)
  "Return SECTION's heading line as shown, with runs of spaces collapsed.
A section's heading is its first line; a commit's in a graph also owns
the graph-only lines below it."
  (string-clean-whitespace
   (buffer-substring-no-properties
    (oref section start)
    (save-excursion (goto-char (oref section start)) (line-end-position)))))

(defun magit-review--refuse-root (section)
  "Refuse to comment on SECTION when it is the buffer as a whole.
A stash buffer as a whole is the stash it shows, which takes a comment,
and so does a walkthrough's step or passage at point."
  (when (and (eq section magit-root-section)
             (not (derived-mode-p 'magit-stash-mode))
             (not (magit-review--step-target)))
    (user-error "Nothing to comment on here; move to a commit, file, hunk or other item")))

(defun magit-review--read ()
  "Read a review comment for the thing at point."
  (magit-review--refuse-root (magit-current-section))
  (list (read-string "Review comment: ")))

(defun magit-review--add (text)
  "Record review comment TEXT on the thing at point and return it."
  (when (string-empty-p text)
    (user-error "Empty comment"))
  (let ((comment (append (list :repo (magit-toplevel))
                         (magit-review--target)
                         (list :text text :sent nil
                               :id (cl-incf magit-review--last-id)))))
    (push comment magit-review-comments)
    (deactivate-mark)
    comment))

(defun magit-review--on-finding-p ()
  "Return non-nil when point is on a walkthrough finding."
  (and (derived-mode-p 'walkthrough-mode) (walkthrough-finding-at-point-p)))

(defun magit-review-comment (&optional text)
  "Attach review comment TEXT to the thing at point.
That is a hunk, hunk region or file; a commit or stash, or all the ones
the region selects; a revision buffer's commit, from its headers or its
message, a region of which is quoted; a stash buffer's stash, from
anywhere in it; a group of changes; or any other section; or, in a
walkthrough, a step or a passage of its explanation.
Interactively on a walkthrough finding, TEXT is nil and this replies to
the finding instead (`walkthrough-reply').  The reply is kept with the
finding and marks nothing: the finding is handed off when it is
accepted."
  (interactive (if (magit-review--on-finding-p)
                   (list nil)
                 (magit-review--read)))
  (if (null text)
      (call-interactively #'walkthrough-reply)
    (magit-review--add text)
    (magit-review--redecorate (magit-toplevel))
    (message "%d pending review comment(s)"
             (length (magit-review--pending (magit-toplevel))))))

(defun magit-review-comment-send (text &optional no-submit)
  "Hand review comment TEXT on the thing at point to the agent at once.
Other pending comments and accepted findings stay pending.  With prefix
argument NO-SUBMIT, only paste it and show the agent's buffer.
The comment goes to a thread of its own: the one an earlier direct
comment on the same thing started, else a new one, whose id is then
kept with the comment.  With the `--main' option of `magit-review' it
goes to the main conversation instead and no thread is kept.
Interactively on a walkthrough finding, TEXT is nil and this reads a
message about the finding instead and hands off that finding alone with
it, to the finding's thread in the same way.  The message is not kept
as the finding's reply, and the finding's mark stays as it is: asking
about a finding does not accept it."
  (interactive
   (if (magit-review--on-finding-p)
       (list nil current-prefix-arg)
     (append (magit-review--read) (list current-prefix-arg))))
  (if (null text)
      (magit-review--send-finding no-submit)
    (let ((comment (magit-review--add text)))
      (magit-review--hand-off
       (list comment)
       (if (magit-review--step-comment-p comment)
           "Here is a comment on a walkthrough step: a question or a request.  It names "
         "Here is a review comment: a question or a request.  It names ")
       no-submit
       ;; It goes to the thread of its target, unless the main instance
       ;; is asked.
       (and (magit-review--thread-mode)
            (or (magit-review--target-thread comment) 'new))))))

(defun magit-review--send-finding (no-submit)
  "Read a message about the finding at point and hand it off alone at once.
The message is what the user asks or wants about the finding.  It goes
out as the finding's reply in this one prompt, in place of a reply the
finding has, and is not stored.  The finding is not marked: neither
accepted before the hand-off nor sent after it.  If NO-SUBMIT, only
paste the prompt and show the agent's buffer."
  (let* ((id (walkthrough--finding-for-command))
         (file (magit-buffer-value))
         (message (string-trim (read-string "About this finding: "))))
    (when (string-empty-p message)
      (user-error "Empty message"))
    (let ((item (plist-put (copy-sequence
                            (or (walkthrough-finding-item file id)
                                (user-error "No finding %s in %s" id file)))
                           :reply message)))
      (magit-review--hand-off
       (list item)
       "Here is a review finding with my reply: a question or a request.  It names "
       no-submit
       ;; It goes to the finding's thread, unless the main instance is
       ;; asked.
       (and (magit-review--thread-mode)
            (or (walkthrough-finding-thread file id) 'new))
       t))))

(defun magit-review--pending (repo &optional include-sent)
  "Return REPO's review comments, oldest first.
Sent comments are left out unless INCLUDE-SENT."
  (reverse (seq-filter (lambda (c)
                         (and (equal (plist-get c :repo) repo)
                              (or include-sent (not (plist-get c :sent)))))
                       magit-review-comments)))

;;; Handing off

(defun magit-review-items (repo &optional include-sent)
  "Return REPO's pending review comments and accepted findings.
The comments come oldest first, as plists (see `magit-review-comments').
The findings come from the repository's walkthroughs, shaped like
comments with :kind `finding'.  Sent ones are left out unless
INCLUDE-SENT."
  (append (magit-review--pending repo include-sent)
          (and (require 'walkthrough nil t)
               (walkthrough-accepted-findings repo include-sent))))

(defun magit-review--finding-p (item)
  "Return non-nil when hand-off ITEM is a walkthrough finding."
  (eq (plist-get item :kind) 'finding))

(defun magit-review--plan-step-p (item)
  "Return non-nil when hand-off ITEM is an approved step of a plan."
  (eq (plist-get item :kind) 'plan-step))

(defun magit-review--walkthrough-item-p (item)
  "Return non-nil when hand-off ITEM lives in a walkthrough's file.
That is a finding or a plan step, which the walkthrough marks sent."
  (or (magit-review--finding-p item) (magit-review--plan-step-p item)))

(defun magit-review-item-key (item)
  "Return the string that names review ITEM outside this Emacs.
A comment's key is \"comment:N\", with N its :id.  A finding's is
\"finding:NAME:ID\", with NAME the name of its walkthrough file without
the directory and ID its id in that file.
`magit-review--resolve-key' finds the item again.  A plan step's key is
\"plan-step:NAME:N\", with N its number; it only tells the entries of a
hand-off buffer apart and resolves to nothing."
  (cond ((magit-review--finding-p item)
         (format "finding:%s:%s"
                 (file-name-nondirectory (plist-get item :walkthrough))
                 (plist-get item :id)))
        ((magit-review--plan-step-p item)
         (format "plan-step:%s:%d"
                 (file-name-nondirectory (plist-get item :walkthrough))
                 (plist-get item :id)))
        (t (format "comment:%d" (plist-get item :id)))))

(defvar magit-review-last-overview-items nil
  "The item keys of each repository's last overview hand-off.
An alist from a repository's toplevel to the keys (see
`magit-review-item-key') of the items its last hand-off on the
`overview' route sent.  The plan that answers such a hand-off must
cover them.  Kept in memory, so it is empty after a restart.")

(defun magit-review--repo-name (repo)
  "Return REPO, a repository's toplevel, as a directory name in full.
That is how `magit-review-last-overview-items' names a repository."
  (file-name-as-directory (expand-file-name repo)))

(defun magit-review-overview-item-keys (repo)
  "Return the item keys of REPO's last overview hand-off, or nil.
REPO is the repository's toplevel.  The plan that answers the hand-off
arrives later, in a call of its own, so whoever installs it asks here
for the keys it must cover.  With nil nothing is known, as after a
restart or before any overview hand-off."
  (alist-get (magit-review--repo-name repo) magit-review-last-overview-items
             nil nil #'equal))

(defun magit-review--record-overview (repo items)
  "Remember ITEMS as what REPO's last overview hand-off sent."
  (setf (alist-get (magit-review--repo-name repo) magit-review-last-overview-items
                   nil nil #'equal)
        (mapcar #'magit-review-item-key items)))

(defun magit-review--resolve-key (repo key)
  "Return the review item of REPO that KEY names, or nil.
KEY is as `magit-review-item-key' returns it.  A comment key gives the
comment's plist, unless the comment was discarded.  A finding key gives
(finding FILE ID), with FILE the installed walkthrough of REPO that has
the key's file name.  The file name may hold colons and the id cannot,
so the id is what follows the last colon."
  (cond
   ((string-match "\\`comment:\\([0-9]+\\)\\'" key)
    (let ((id (string-to-number (match-string 1 key))))
      (seq-find (lambda (comment)
                  (and (equal (plist-get comment :repo) repo)
                       (eql (plist-get comment :id) id)))
                magit-review-comments)))
   ((string-match "\\`finding:\\(.+\\):\\([^:]+\\)\\'" key)
    (let* ((name (match-string 1 key))
           (id (match-string 2 key))
           (default-directory (file-name-as-directory repo))
           (file (and (require 'walkthrough nil t)
                      (seq-find (lambda (file)
                                  (equal (file-name-nondirectory file) name))
                                (walkthrough--installed)))))
      (and file (list 'finding file id))))))

(defun magit-review--put-outcome (comment outcome note)
  "Set the outcome of review COMMENT to OUTCOME and its design note to NOTE.
A nil NOTE leaves the design note as it is.  An empty OUTCOME removes
the outcome, and with it the design note."
  (if (string-empty-p outcome)
      (progn (plist-put comment :outcome nil)
             (plist-put comment :design-note nil))
    (plist-put comment :outcome outcome)
    (when note
      (plist-put comment :design-note note))))

(defun magit-review-set-outcome (repo key outcome &optional note)
  "Record OUTCOME as what was agreed about the review item KEY names in REPO.
KEY is as `magit-review-item-key' returns it.  OUTCOME is one paragraph
of at most `magit-review-outcome-max' characters.  NOTE, when given, is
the id of the design note that holds a longer design and replaces the
item's; without NOTE the item keeps the note it has.  An empty OUTCOME
removes the outcome and the design note.  No item is marked: a comment
stays pending or sent, and a finding keeps its state.  The repository's
Magit and walkthrough buffers are redrawn.

Return \"Recorded on HEADING\", with HEADING the item's heading in a review
prompt.  Signal an error whose message is one line naming the argument
at fault: \"item: no review item KEY\" when KEY names nothing, and
\"outcome: N characters, at most 600; put the rest in a design note\" when
OUTCOME is too long.  Meant for the configuration's tool through which
an agent reports what a discussion concluded."
  (let ((outcome (string-trim outcome))
        (note (and note (not (string-blank-p note)) (string-trim note)))
        (found (magit-review--resolve-key repo key)))
    (unless found
      (user-error "item: no review item %s" key))
    (when (> (length outcome) magit-review-outcome-max)
      (user-error "outcome: %d characters, at most %d; put the rest in a design note"
                  (length outcome) magit-review-outcome-max))
    (format "Recorded on %s"
            (magit-review--heading
             (pcase found
               (`(finding ,file ,id)
                (let ((item (or (walkthrough-finding-item file id)
                                (user-error "item: no review item %s" key))))
                  ;; The walkthrough refreshes its own buffers.
                  (walkthrough-set-outcome file id outcome note)
                  item))
               (comment
                (magit-review--put-outcome comment outcome note)
                (magit-review--redecorate repo)
                comment))))))

(defun magit-review--outcome-block (item)
  "Return what review ITEM's discussion agreed, as lines of a prompt, or nil.
That is the item's outcome, quoted, under a line saying where it comes
from, and then its design note's id, followed by
`magit-review-design-note-hint'.  An item without an outcome gives nil."
  (when-let* ((outcome (plist-get item :outcome)))
    (concat
     "Agreed outcome (from a discussion that is not in this conversation):\n"
     (mapconcat (lambda (line) (string-trim-right (concat "> " line)))
                (split-string (string-trim outcome) "\n")
                "\n")
     "\n"
     (when-let* ((note (plist-get item :design-note)))
       (concat "Design note: " note
               (when magit-review-design-note-hint
                 (concat " " (string-replace "<id>" note
                                             magit-review-design-note-hint)))
               "\n")))))

(defun magit-review-format (items &optional intro keys)
  "Format ITEMS as a Markdown review prompt.
ITEMS are review comments and findings, as `magit-review-items' returns
them.  Each is headed by what it is on: a diff comment by its file, line
ranges and diff, followed by its patch; a comment on commits by their
short ids and subjects, and a stash's name and message, followed by a
quoted part of the message; a group by its name; another section by its
type, value and heading.  Accepted walkthrough findings are headed by
their severity and title, followed by the user's reply; one handed off
before is headed as a follow-up.  An approved plan step is headed
\"Plan step:\" and its title, followed by the keys of the items it
answers, the paths it touches and its explanation.  An item with an
outcome closes with
it, quoted, and with the id of its design note
\(`magit-review--outcome-block').  A comment on a walkthrough's step or
passage is headed by the step, its files and the diff, and quotes the
passage; the prompt then closes by saying how to treat such comments.
INTRO that ends in a newline is the prompt's whole opening, such as the
instructions of a hand-off buffer.  Any other INTRO starts the prompt's
opening sentence, which goes on to say what each item names.  With KEYS
non-nil, the line below each heading names the item's key (see
`magit-review-item-key'), for an answer that must name the items."
  (concat
   (if (and intro (string-suffix-p "\n" intro))
       (concat intro "\n")
     (concat
      (or intro
          (if (seq-some #'magit-review--finding-p items)
              "Please address my review comments and the review findings I accepted.  Each one names "
            "Please address my review comments.  Each one names "))
      "what it is on: a file with its new/old line range and the diff or commit it "
      "refers to, one or more commits, "
      (if (seq-some #'magit-review--step-comment-p items)
          "a walkthrough step, "
        "")
      "or another item Magit shows.\n\n"))
   (mapconcat
    (lambda (item)
      (let ((patch (plist-get item :patch)))
        (concat
         (format "## %s%s\n%s\n%s%s\n"
                 (magit-review--heading item)
                 (if (plist-get item :sent) " [already sent]" "")
                 (if keys
                     (format "Item key: `%s`\n" (magit-review-item-key item))
                   "")
                 (if-let* ((preface (if (magit-review--plan-step-p item)
                                        (magit-review--plan-step-preface item)
                                      (magit-review--commits-and-quote item))))
                     (concat preface "\n\n")
                   "")
                 (concat (plist-get item :text)
                         (when-let* ((reply (plist-get item :reply)))
                           (format "\n\nMy reply: %s" reply))))
         (when patch
           (format "\n```diff\n%s%s```\n" patch
                   (if (string-suffix-p "\n" patch) "" "\n")))
         (when-let* ((agreed (magit-review--outcome-block item)))
           (concat "\n" agreed)))))
    items "\n")
   (when (seq-some #'magit-review--step-comment-p items)
     (concat "\nA comment on a walkthrough step quotes the passage of the"
             " step's explanation it answers, or quotes nothing when it is"
             " about the step as a whole.  Answer or act on these comments"
             " here in the conversation; do not rewrite or re-issue the"
             " walkthrough.\n"))))

(defun magit-review--commit-line (entry)
  "Describe commit ENTRY of a `commits' comment in one line."
  (concat (plist-get entry :abbrev)
          (when-let* ((name (plist-get entry :stash)))
            (format " (%s)" name))
          " " (plist-get entry :subject)))

(defun magit-review--plan-step-preface (item)
  "Return what plan step ITEM answers and touches, as two lines of a prompt.
They go between its heading and its explanation."
  (format "Items: %s\nTouches: %s"
          (string-join (plist-get item :items) ", ")
          (if-let* ((touches (plist-get item :touches)))
              (string-join touches ", ")
            "nothing")))

(defun magit-review--commits-and-quote (item)
  "Return hand-off ITEM's list of commits and its quote, or nil.
The list is there only when it is on several commits, and the quote,
the part of a commit message or of a walkthrough step's explanation it
quotes, only when it has one.  They go
between its heading and its text."
  (let ((commits (plist-get item :commits))
        (quote (or (plist-get item :quote)
                   (plist-get (plist-get item :step) :quote))))
    (when (or (cdr commits) quote)
      (string-join
       (delq nil
             (list (when (cdr commits)
                     (mapconcat (lambda (entry)
                                  (concat "- " (magit-review--commit-line entry)))
                                commits "\n"))
                   (when quote
                     (mapconcat (lambda (line) (string-trim-right (concat "> " line)))
                                (split-string (string-trim-right quote "\n+") "\n")
                                "\n"))))
       "\n\n"))))

(defun magit-review--step-number (step)
  "Return (NUMBER . COUNT) of STEP as its walkthrough's headings show them.
STEP is what `walkthrough-comment-target' returned.  Its :number and
:count leave out a step that the headings do not count, and for such a
step the value is nil.  A target from before it carried those two is
numbered by its :step and :steps."
  (cond ((not (plist-member step :number))
         (cons (plist-get step :step) (plist-get step :steps)))
        ((plist-get step :number)
         (cons (plist-get step :number) (plist-get step :count)))))

(defun magit-review--heading (item)
  "Return the prompt heading of hand-off ITEM: what it is on."
  (cl-flet ((lines (label range)
              (if range
                  (format " %s L%d-%d" label (car range) (cdr range))
                "")))
    (pcase (plist-get item :target)
      ('commits
       (let* ((commits (plist-get item :commits))
              (stashes (seq-every-p (lambda (entry) (plist-member entry :stash))
                                    commits)))
         (cond ((cdr commits) (if stashes "Stashes" "Commits"))
               (t (concat (if stashes "Stash " "Commit ")
                          (magit-review--commit-line (car commits)))))))
      ('group (alist-get (plist-get item :group) magit-review--groups))
      ('step
       (let* ((step (plist-get item :step))
              (files (plist-get step :files))
              (title (plist-get step :title)))
         (format "%s (%s%s)"
                 (pcase (magit-review--step-number step)
                   (`(,number . ,count)
                    (format "Step %d/%d: %s" number count title))
                   ;; A design step that is only titled "Design" is not
                   ;; named twice.
                   ((guard (string-equal-ignore-case (string-trim title) "Design"))
                    "Design")
                   (_ (format "Design: %s" title)))
                 (if files (format "files %s; " (string-join files ", ")) "")
                 (plist-get item :where))))
      ('section
       (format "%s%s, shown as \"%s\""
               (plist-get item :type)
               (if-let* ((value (plist-get item :value))) (concat " " value) "")
               (plist-get item :heading)))
      ((guard (magit-review--plan-step-p item))
       (format "Plan step: %s" (plist-get item :title)))
      (_
       (format "%s%s%s%s (%s)"
               (if (magit-review--finding-p item)
                   (format "%s [%s%s] %s: "
                           (if (plist-get item :follow-up)
                               "Follow-up on finding"
                             "Finding")
                           (plist-get item :severity)
                           ;; An audit's finding is a defect or a smell.
                           (if-let* ((type (plist-get item :type)))
                               (concat ", " type)
                             "")
                           (plist-get item :title))
                 "")
               (or (plist-get item :file) "no file")
               (lines "new" (plist-get item :new))
               (lines "old" (plist-get item :old))
               (plist-get item :where))))))

(defun magit-review--route-instructions (&optional route)
  "Return the instructions of ROUTE, or of the current route, or nil."
  (alist-get (or route magit-review-route) magit-review-route-instructions))

(defun magit-review--instructions-intro (instructions)
  "Return INSTRUCTIONS as the INTRO of `magit-review-format', or nil.
That is INSTRUCTIONS without the blank space around them and ending in
a newline, so that they are the prompt's whole opening.  Blank or nil
INSTRUCTIONS give nil, which leaves the prompt its own opening sentence."
  (let ((text (string-trim (or instructions ""))))
    (unless (string-empty-p text)
      (concat text "\n"))))

(defun magit-review--check-agent ()
  "Signal a `user-error' when no agent is configured."
  (unless magit-review-send-function
    (user-error "No agent is configured; set `magit-review-send-function'")))

(defun magit-review--hand-off-pending (repo no-submit)
  "Hand all of REPO's pending comments and accepted findings off at once.
The prompt opens with the instructions of the current route.  If
NO-SUBMIT, only paste it and show the agent's buffer.  On the
`overview' route the prompt names each item's key, and the keys are
remembered for the plan that answers them."
  (let ((items (or (magit-review-items repo)
                   (user-error "No pending review comments or accepted findings"))))
    (magit-review--hand-off
     items
     (magit-review--instructions-intro (magit-review--route-instructions))
     no-submit nil nil (eq magit-review-route 'overview))
    (when (eq magit-review-route 'overview)
      (magit-review--record-overview repo items))))

(defun magit-review--plan-label ()
  "Return the label of the plan the current buffer shows, or nil.
That is the label the review comments on the plan's steps carry."
  (and (require 'walkthrough nil t)
       (fboundp 'walkthrough-plan-buffer-p)
       (walkthrough-plan-buffer-p)
       (walkthrough-diff-label)))

(defun magit-review--plan-items (repo plan)
  "Return what a \"go\" for the plan labelled PLAN hands off in REPO.
Those are the plan's approved steps, in its order, and then the pending
review comments on its steps, oldest first."
  (append (seq-filter (lambda (step) (equal (plist-get step :where) plan))
                      (walkthrough-plan-approved-steps repo))
          (seq-filter (lambda (comment)
                        (and (magit-review--step-comment-p comment)
                             (equal (plist-get comment :where) plan)))
                      (magit-review--pending repo))))

(defun magit-review--check-approved (items)
  "Signal a `user-error' unless ITEMS hold an approved plan step.
A \"go\" is about steps; comments alone are not one."
  (unless (seq-some #'magit-review--plan-step-p items)
    (user-error "No approved plan step; approve the steps to implement first")))

(defun magit-review--go (repo plan)
  "Hand the \"go\" for the plan labelled PLAN in REPO to the agent at once.
The prompt opens with the instructions of the `go' route."
  (let ((items (magit-review--plan-items repo plan)))
    (magit-review--check-approved items)
    (magit-review--hand-off
     items
     (magit-review--instructions-intro (magit-review--route-instructions 'go))
     nil)))

(defun magit-review-send (&optional now)
  "Show this repository's review hand-off in a buffer before it is sent.
The hand-off buffer (`magit-review-handoff-mode') lists the pending
review comments and accepted findings, the route and the instructions;
nothing is sent before `C-c C-c' there.  With prefix argument NOW, hand
all pending items to the agent at once instead, with the instructions of
the current route, and mark them sent.

In the buffer of a plan this hands off \"go\" instead: the items are the
plan's approved steps and the pending comments on its steps, and the
route is fixed to `go'.  Without an approved step it signals a
`user-error'."
  (interactive "P")
  (let ((repo (or (magit-toplevel) (user-error "Not in a Git repository")))
        (plan (magit-review--plan-label)))
    (magit-review--check-agent)
    (cond ((and plan now) (magit-review--go repo plan))
          (plan (magit-review--handoff-open repo plan))
          (now (magit-review--hand-off-pending repo nil))
          (t (magit-review--handoff-open repo)))))

(defun magit-review--comment-target (comment)
  "Return what COMMENT is on.
That is its plist without the keys that say something else about it:
:text, :sent, :thread, :id, :outcome and :design-note."
  (cl-loop for (key value) on comment by #'cddr
           unless (memq key '(:text :sent :thread :id :outcome :design-note))
           append (list key value)))

(defun magit-review--set-thread (item thread)
  "Remember THREAD, an id string, as the thread of hand-off ITEM.
A comment keeps it as its :thread, for this Emacs session.  A finding's
is written to its walkthrough's file, and only when it changed, so its
buffers are not redrawn for nothing."
  (if (magit-review--finding-p item)
      (let ((file (plist-get item :walkthrough))
            (id (plist-get item :id)))
        (unless (equal (walkthrough-finding-thread file id) thread)
          (walkthrough-set-thread file id thread)))
    (plist-put item :thread thread)))

(defun magit-review--target-thread (comment)
  "Return the thread id of the latest other comment on COMMENT's target.
Relies on `magit-review-comments' being newest first, so the first match
is the latest."
  (let ((target (magit-review--comment-target comment)))
    (seq-some (lambda (c)
                (and (not (eq c comment))
                     (equal (magit-review--comment-target c) target)
                     (stringp (plist-get c :thread))
                     (plist-get c :thread)))
              magit-review-comments)))

(defun magit-review--thread-footer (item)
  "Return the closing line of a threaded direct comment about ITEM, or nil.
It comes from `magit-review-thread-footer-function'."
  (when-let* ((magit-review-thread-footer-function)
              (footer (funcall magit-review-thread-footer-function
                               (magit-review-item-key item))))
    (and (stringp footer) (not (string-blank-p footer)) footer)))

(defun magit-review--hand-off (items intro no-submit &optional thread keep keys)
  "Hand ITEMS, review comments and findings, to the agent as one prompt.
Open the prompt with INTRO (see `magit-review-format') and mark the
items sent once it is delivered, unless KEEP is non-nil: then they keep
their state, as a finding the user only asks about does.  THREAD is the
third argument for `magit-review-send-function': `new' or the id of a
thread it returned before.  Without THREAD the prompt goes to the main
conversation, and the function is called with two arguments.  With it,
the prompt ends with the closing line for the first item (see
`magit-review-thread-footer-function'), and the id the function returns
becomes the thread of each item.  If NO-SUBMIT, only paste the prompt;
the main conversation's buffer is then shown here, a thread by the
function itself.  With KEYS non-nil the prompt names each item's key, as
a hand-off does that a plan answers."
  (magit-review--check-agent)
  (let* ((repo (magit-toplevel))
         (prompt (magit-review-format items intro keys))
         (footer (and thread (magit-review--thread-footer (car items))))
         (args (list (if footer (concat prompt "\n" footer) prompt)
                     (not no-submit)))
         result)
    (unwind-protect
        (progn
          ;; The prefix argument means something else to the hand-off
          ;; than "ask which instance".
          (setq result (let ((current-prefix-arg nil))
                         ;; Without a thread, exactly the two arguments of old.
                         (apply magit-review-send-function
                                (if thread (append args (list thread)) args))))
          (unless keep
            ;; Comments live in memory; findings and plan steps in their
            ;; walkthrough's file.
            (dolist (comment (seq-remove #'magit-review--walkthrough-item-p items))
              (plist-put comment :sent t))
            (when-let* ((theirs (seq-filter #'magit-review--walkthrough-item-p items)))
              (walkthrough-mark-sent theirs)))
          (when (and thread (stringp result))
            (dolist (item items)
              (magit-review--set-thread item result))))
      (magit-review--redecorate repo))
    (when (and no-submit (bufferp result))
      (if-let* ((window (get-buffer-window result t)))
          (select-window window)
        (pop-to-buffer result)))
    (message "%s %d review item(s)"
             (if no-submit "Pasted" "Sent") (length items))))

(defun magit-review-paste ()
  "Paste the review prompt into the agent's input without submitting it.
The prompt holds all pending review comments and accepted findings and
opens with the instructions of the current route, as `magit-review-send'
with a prefix argument sends it; in the agent's input it can still be
edited.  The items are marked sent."
  (interactive)
  (magit-review--hand-off-pending
   (or (magit-toplevel) (user-error "Not in a Git repository"))
   t))

(defun magit-review--show-text (name text)
  "Show TEXT, a review prompt, read-only in the buffer called NAME."
  (with-current-buffer (get-buffer-create name)
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert text))
    (if (fboundp 'gfm-view-mode) (gfm-view-mode) (view-mode))
    (goto-char (point-min))
    (display-buffer (current-buffer))))

(defun magit-review-list (&optional include-sent)
  "Show this repository's pending review comments and accepted findings.
With prefix argument INCLUDE-SENT, show sent ones too."
  (interactive "P")
  (let* ((repo (or (magit-toplevel) (user-error "Not in a Git repository")))
         (items (or (magit-review-items repo include-sent)
                    (user-error "No review comments"))))
    (magit-review--show-text "*magit-review*" (magit-review-format items))))

(defun magit-review-discard (&optional keep-sent)
  "Discard this repository's review comments, pending and sent.
Sent comments are history once handed off, and would otherwise stay
drawn in the Magit buffers.  With prefix argument KEEP-SENT, discard
only the pending ones."
  (interactive "P")
  (let* ((repo (or (magit-toplevel) (user-error "Not in a Git repository")))
         (doomed (magit-review--pending repo (not keep-sent))))
    (unless doomed
      (user-error "No review comments to discard"))
    (when (y-or-n-p (format "Discard %d review comment(s)? " (length doomed)))
      (setq magit-review-comments
            (cl-set-difference magit-review-comments doomed :test #'eq))
      (magit-review--redecorate repo))))

;;; The hand-off buffer

(cl-defstruct (magit-review--draft (:constructor magit-review--make-draft)
                                   (:copier nil))
  "A review hand-off being put together in a hand-off buffer.
REPO is the repository's toplevel.  ENTRIES is a list of (ITEM .
INCLUDED) in hand-off order.  ROUTE is the route the buffer shows as
chosen.  INSTRUCTIONS is the text that route last put into the buffer,
by which edited instructions are told from untouched ones.  PLAN is nil,
or the label of the plan whose \"go\" this is; ROUTE is then `go'."
  repo entries route instructions plan)

(defvar-local magit-review--draft nil
  "The hand-off draft of the current hand-off buffer.")

(defvar-local magit-review--instructions-start nil
  "Marker at the start of the current hand-off buffer's instructions.")

(defconst magit-review--routes
  '((overview . "Overview first")
    (implement . "Implement now")
    (spec . "Spec first"))
  "The routes a hand-off buffer offers, with their labels.
They are in the order `magit-review-handoff-next-route' goes through.")

(defvar-keymap magit-review-handoff-mode-map
  :doc "Keymap of hand-off buffers, in force everywhere in them.
The other keys are bound by text property on the text above the
instructions (`magit-review-handoff-head-map' and
`magit-review-handoff-item-map'), so that typing in the instructions
inserts text.  For the same reason this keymap has an empty parent:
without one, `define-derived-mode' would make `special-mode-map' its
parent, which turns the self-inserting keys off."
  :parent (make-sparse-keymap)
  "C-c C-c" #'magit-review-handoff-send
  "C-c C-k" #'magit-review-handoff-cancel
  "C-c C-p" #'magit-review-handoff-prompt)

(defvar-keymap magit-review-handoff-head-map
  :doc "Keymap on the text of a hand-off buffer above its instructions."
  :parent special-mode-map
  "m" #'magit-review-handoff-next-route
  "g" #'magit-review-handoff-refresh)

(defvar-keymap magit-review-handoff-item-map
  :doc "Keymap on the item lines of a hand-off buffer."
  :parent magit-review-handoff-head-map
  "SPC" #'magit-review-handoff-toggle
  "RET" #'magit-review-handoff-visit
  "k" #'magit-review-handoff-discard)

(define-derived-mode magit-review-handoff-mode special-mode "Review-Handoff"
  "Major mode of the buffer a review hand-off is checked in before it is sent.
The buffer lists the items, each included or excluded, shows the route
and ends in the instructions the prompt opens with, which are the only
text that can be edited.  Nothing is sent before
\\[magit-review-handoff-send].

\\{magit-review-handoff-mode-map}
On the text above the instructions:
\\{magit-review-handoff-item-map}"
  ;; `special-mode' makes the whole buffer read-only.  Here only the text
  ;; above the instructions is, by text property.
  (setq buffer-read-only nil)
  (setq-local truncate-lines t))

(defun magit-review--entries (repo &optional old plan)
  "Return REPO's hand-off entries, each (ITEM . INCLUDED).
The items are those of `magit-review-items', included, and then the
repository's discussed but unmarked findings
(`walkthrough-discussed-findings'), excluded.  With PLAN, the label of
a plan, they are the items of its \"go\" instead
(`magit-review--plan-items'), all included.  An item that is also in
the entries OLD keeps the inclusion it has there."
  (let ((was (mapcar (lambda (entry)
                       (cons (magit-review-item-key (car entry)) (cdr entry)))
                     old)))
    (mapcar (lambda (item)
              (let ((before (assoc (magit-review-item-key item) was)))
                (cons item (if before
                               (cdr before)
                             (not (plist-get item :discussed))))))
            (if plan
                (magit-review--plan-items repo plan)
              (append (magit-review-items repo)
                      (and (require 'walkthrough nil t)
                           (walkthrough-discussed-findings repo)))))))

(defun magit-review--first-line (text)
  "Return the first line of TEXT."
  (car (split-string text "\n")))

(defun magit-review--entry-title (item)
  "Return the title of hand-off ITEM for its line in a hand-off buffer.
A finding's or a plan step's is its title and a comment's is its first
line.  A comment on a walkthrough step names the step, by the number
its heading shows or as \"Design\", and then quotes the start of its
passage or, when it is on the step as a whole, gives its first line."
  (cond
   ((magit-review--walkthrough-item-p item) (plist-get item :title))
   ((magit-review--step-comment-p item)
    (let* ((step (plist-get item :step))
           (quote (plist-get step :quote)))
      (format "%s · %s"
              (pcase (magit-review--step-number step)
                (`(,number . ,_) (format "Step %d" number))
                (_ "Design"))
              (if quote
                  (format "\"%s\""
                          (truncate-string-to-width
                           (magit-review--first-line (string-trim quote))
                           30 nil nil "…"))
                (magit-review--first-line (plist-get item :text))))))
   (t (magit-review--first-line (plist-get item :text)))))

(defun magit-review--entry-place (item)
  "Return where hand-off ITEM is, for its line in a hand-off buffer.
That is a file and its first commented line, the first of its commits,
its group of changes, its section, or the part of a walkthrough step.
A plan step's place is the first path it touches."
  (pcase (plist-get item :target)
    ((guard (magit-review--plan-step-p item))
     (let ((touches (plist-get item :touches)))
       (cond ((null touches) "no change")
             ((cdr touches) (format "%s +%d" (file-name-nondirectory (car touches))
                                    (length (cdr touches))))
             (t (file-name-nondirectory (car touches))))))
    ('commits
     (let ((commits (plist-get item :commits)))
       (concat (plist-get (car commits) :abbrev)
               (if (cdr commits) (format " +%d" (length (cdr commits))) ""))))
    ('group (symbol-name (plist-get item :group)))
    ('step (if (plist-get (plist-get item :step) :quote) "explanation" "step"))
    ('section
     (concat (symbol-name (plist-get item :type))
             (if-let* ((value (plist-get item :value))) (concat " " value) "")))
    (_
     (if-let* ((file (plist-get item :file)))
         (concat (file-name-nondirectory file)
                 (if-let* ((range (or (plist-get item :new) (plist-get item :old))))
                     (format ":%d" (car range))
                   ""))
       "no file"))))

(defun magit-review--entry-line (entry)
  "Return the line of ENTRY, an (ITEM . INCLUDED), in a hand-off buffer.
It shows whether the item is included, its severity, \"step\" for a plan
step or \"comment\", its title and its place, then a mark when the item has an outcome and a
note when it is a discussed, unmarked finding.  The line carries ENTRY
as its `magit-review-entry' property and the item keys as its keymap."
  (pcase-let* ((`(,item . ,included) entry)
               (line (string-join
                      (delq nil
                            (list
                             (format " [%s] %-8s %s"
                                     (if included "x" " ")
                                     (cond ((magit-review--finding-p item)
                                            (upcase (plist-get item :severity)))
                                           ((magit-review--plan-step-p item) "step")
                                           (t "comment"))
                                     (truncate-string-to-width
                                      (magit-review--entry-title item)
                                      44 nil ?\s "…"))
                             (truncate-string-to-width
                              (magit-review--entry-place item) 22 nil ?\s "…")
                             (and (plist-get item :outcome) "⊙ outcome")
                             (and (plist-get item :discussed)
                                  "discussed, unmarked")))
                      "  ")))
    (propertize (concat (string-trim-right line) "\n")
                'magit-review-entry entry
                'keymap magit-review-handoff-item-map
                'face (if included 'default 'shadow))))

(defun magit-review--handoff-header (draft)
  "Return the header line of the hand-off buffer of DRAFT.
It names the repository, counts the included items and says where the
hand-off goes."
  (let ((entries (magit-review--draft-entries draft)))
    ;; A header line is a mode line construct, in which % is special.
    (string-replace
     "%" "%%"
     (format "Review hand-off · %s · %d of %d items → main instance"
             (file-name-nondirectory
              (directory-file-name (magit-review--draft-repo draft)))
             (seq-count #'cdr entries)
             (length entries)))))

(defun magit-review--plan-moved (draft)
  "Return the abbreviated `HEAD' when DRAFT's plan was written elsewhere.
That is when DRAFT is the \"go\" of a plan whose commit is no longer
`HEAD'.  Otherwise return nil."
  (when-let* (((magit-review--draft-plan draft))
              (step (seq-find #'magit-review--plan-step-p
                              (mapcar #'car (magit-review--draft-entries draft))))
              (commit (plist-get step :commit)))
    (let* ((default-directory (magit-review--draft-repo draft))
           (now (magit-rev-parse "HEAD")))
      (and now
           (not (equal now commit))
           (magit-rev-abbrev now)))))

(defun magit-review--handoff-head (draft)
  "Return the text of DRAFT's hand-off buffer above its instructions.
That is the route line, the item lines and the heading of the
instructions.  The \"go\" of a plan has one route, so its line offers
no choice, and a line below it warns when the repository is no longer
at the plan's commit.  All of it is read-only and carries the buffer's
keys; its last character keeps both from spreading to the instructions
typed after it."
  (let* ((heading (lambda (text) (propertize text 'face 'magit-section-heading)))
         (head
          (concat
           (propertize
            (concat (funcall heading "How") "    "
                    (if (magit-review--draft-plan draft)
                        "Go: implement the approved steps"
                      (mapconcat
                       (pcase-lambda (`(,route . ,label))
                         (format "(%s) %s"
                                 (if (eq route (magit-review--draft-route draft))
                                     "•"
                                   " ")
                                 label))
                       magit-review--routes "   "))
                    "\n\n"
                    (if-let* ((now (magit-review--plan-moved draft)))
                        (concat
                         (propertize
                          (format "The repository has moved since this plan was written (HEAD is now %s)."
                                  now)
                          'face 'warning)
                         "\n\n")
                      "")
                    (funcall heading "Items") "\n")
            'keymap magit-review-handoff-head-map)
           (mapconcat #'magit-review--entry-line
                      (magit-review--draft-entries draft) "")
           (propertize (concat "\n" (funcall heading "Instructions") "\n")
                       'keymap magit-review-handoff-head-map))))
    (add-text-properties 0 (length head)
                         '(read-only t front-sticky (read-only)) head)
    (put-text-property (1- (length head)) (length head) 'rear-nonsticky t head)
    head))

(defun magit-review--handoff-instructions ()
  "Return the instructions of the current hand-off buffer as they stand."
  (buffer-substring-no-properties magit-review--instructions-start (point-max)))

(defun magit-review--handoff-render (&optional instructions)
  "Draw the current hand-off buffer from its draft.
The text above the instructions is drawn again.  The instructions stay
as they are, unless INSTRUCTIONS is a string, which then replaces them.
Point stays on its line above the instructions, or where it is in them."
  (let* ((draft magit-review--draft)
         (start magit-review--instructions-start)
         (old-start (marker-position start))
         (offset (- (point) start))
         (line (line-number-at-pos)))
    (let ((inhibit-read-only t)
          ;; Drawing is not something to undo.
          (buffer-undo-list t))
      (delete-region (point-min) start)
      (goto-char (point-min))
      (insert (magit-review--handoff-head draft))
      (set-marker start (point))
      (when instructions
        (delete-region start (point-max))
        (insert instructions)))
    ;; What was recorded for the instructions no longer fits them.
    (when (or instructions (/= old-start start))
      (setq buffer-undo-list nil))
    (setq header-line-format (magit-review--handoff-header draft))
    (if (>= offset 0)
        (goto-char (min (point-max) (+ start offset)))
      (goto-char (point-min))
      (forward-line (1- line))
      (when (>= (point) start)
        (goto-char (point-min))))))

(defun magit-review--handoff-open (repo &optional plan)
  "Pop to REPO's hand-off buffer, made anew or brought up to date.
A buffer that is already there keeps its instructions and each item's
inclusion.  Signal a `user-error', and make no buffer, when REPO has
nothing to hand off.  With PLAN, the label of a plan, the buffer is the
plan's \"go\": its items are those of `magit-review--plan-items', its
route is `go', and without an approved step it is not made.  A buffer
that is there for another hand-off is made anew."
  (let* ((name (format "*magit-review-handoff: %s*"
                       (file-name-nondirectory (directory-file-name repo))))
         (existing (get-buffer name))
         (draft (and existing (buffer-local-value 'magit-review--draft existing)))
         ;; Two repositories may share a directory name, and one
         ;; repository has both its review and the "go" of its plan.
         (draft (and draft
                     (equal (magit-review--draft-repo draft) repo)
                     (equal (magit-review--draft-plan draft) plan)
                     draft))
         (entries (magit-review--entries
                   repo (and draft (magit-review--draft-entries draft)) plan))
         (route (if plan 'go magit-review-route))
         (buffer (progn
                   (if plan
                       (magit-review--check-approved (mapcar #'car entries))
                     (unless entries
                       (user-error "No pending review comments or accepted findings")))
                   (get-buffer-create name))))
    (with-current-buffer buffer
      (if draft
          (progn
            (setf (magit-review--draft-entries draft) entries)
            (magit-review--handoff-render))
        (let ((text (or (magit-review--route-instructions route) ""))
              (inhibit-read-only t))
          (erase-buffer)
          (magit-review-handoff-mode)
          (setq default-directory repo)
          (setq magit-review--draft
                (magit-review--make-draft :repo repo :entries entries
                                          :route route
                                          :instructions text
                                          :plan plan))
          (setq magit-review--instructions-start (copy-marker (point-min)))
          (magit-review--handoff-render text)
          ;; The first item line.
          (goto-char (or (text-property-not-all (point-min) (point-max)
                                                'magit-review-entry nil)
                         (point-min))))))
    (pop-to-buffer buffer)))

(defun magit-review--handoff-quit (buffer)
  "Kill hand-off BUFFER and give its window back."
  (when-let* ((window (get-buffer-window buffer)))
    (quit-restore-window window 'kill))
  (when (buffer-live-p buffer)
    (kill-buffer buffer)))

(defun magit-review--handoff-entry ()
  "Return the entry of the item line at point, an (ITEM . INCLUDED)."
  (or (get-text-property (line-beginning-position) 'magit-review-entry)
      (user-error "No review item on this line")))

(defun magit-review--handoff-reread ()
  "Read the current hand-off buffer's items again and draw them.
Each item keeps its inclusion.  Return how many items are gone since
they were last read: discarded, handed off or unmarked meanwhile."
  (let* ((draft magit-review--draft)
         (old (magit-review--draft-entries draft))
         (new (magit-review--entries (magit-review--draft-repo draft) old
                                     (magit-review--draft-plan draft)))
         (keys (mapcar (lambda (entry) (magit-review-item-key (car entry))) new)))
    (setf (magit-review--draft-entries draft) new)
    (magit-review--handoff-render)
    (seq-count (lambda (entry)
                 (not (member (magit-review-item-key (car entry)) keys)))
               old)))

(defun magit-review--handoff-included ()
  "Return the included items of the current hand-off buffer, in list order.
Signal a `user-error' when no item is included, or when the buffer is a
plan's \"go\" and no approved step is."
  (let ((items (or (mapcar #'car (seq-filter #'cdr (magit-review--draft-entries
                                                    magit-review--draft)))
                   (user-error
                    "No item is included; include one with SPC or cancel with C-c C-k"))))
    (when (magit-review--draft-plan magit-review--draft)
      (magit-review--check-approved items))
    items))

(defun magit-review--handoff-intro ()
  "Return the current hand-off buffer's instructions as a prompt's INTRO."
  (magit-review--instructions-intro (magit-review--handoff-instructions)))

(defun magit-review-handoff-toggle ()
  "Include the item on the current line in the hand-off, or exclude it."
  (interactive)
  (let ((entry (magit-review--handoff-entry)))
    (setcdr entry (not (cdr entry)))
    (magit-review--handoff-render)))

(defun magit-review-handoff-refresh ()
  "Read the items of the hand-off again, keeping each one's inclusion."
  (interactive)
  (let ((gone (magit-review--handoff-reread)))
    (when (> gone 0)
      (message "Dropped %d review item(s) that are no longer pending" gone))))

(defun magit-review-handoff-next-route ()
  "Move the hand-off to the next route, for the rest of the session.
Instructions that were not edited are replaced by the new route's.
Edited ones are replaced only after asking; they stay when the answer
is no, and the route changes all the same.  The \"go\" of a plan has one
route, so there this signals a `user-error'."
  (interactive)
  (when (magit-review--draft-plan magit-review--draft)
    (user-error "The \"go\" of a plan has no other route"))
  (let* ((draft magit-review--draft)
         (routes (mapcar #'car magit-review--routes))
         (next (or (cadr (memq (magit-review--draft-route draft) routes))
                   (car routes)))
         (text (or (magit-review--route-instructions next) ""))
         (edited (not (equal (string-trim (magit-review--handoff-instructions))
                             (string-trim (magit-review--draft-instructions draft)))))
         (replace (or (not edited)
                      (y-or-n-p (format "Replace the edited instructions with those of \"%s\"? "
                                        (alist-get next magit-review--routes))))))
    (setq magit-review-route next)
    (setf (magit-review--draft-route draft) next)
    (when replace
      (setf (magit-review--draft-instructions draft) text))
    (magit-review--handoff-render (and replace text))))

(defun magit-review-handoff-discard ()
  "Discard the review comment on the current line, after asking.
A finding is not discarded: it is dismissed or unmarked in its
walkthrough.  Nor is a plan step: it is dropped or unmarked in its
plan."
  (interactive)
  (let ((item (car (magit-review--handoff-entry))))
    (when (magit-review--finding-p item)
      (user-error "A finding is not discarded; dismiss or unmark it in its walkthrough"))
    (when (magit-review--plan-step-p item)
      (user-error "A plan step is not discarded; drop or unmark it in its plan"))
    (when (y-or-n-p "Discard this review comment? ")
      (setq magit-review-comments (delq item magit-review-comments))
      (magit-review--redecorate (magit-review--draft-repo magit-review--draft))
      (magit-review--handoff-reread))))

(defun magit-review--goto-finding (id)
  "Move point to finding ID in the current walkthrough buffer, if it is drawn."
  (let ((pos (point-min))
        found)
    (while (and (not found) (< pos (point-max)))
      (if (member id (get-char-property pos 'walkthrough-finding))
          (setq found pos)
        (setq pos (next-single-char-property-change pos 'walkthrough-finding))))
    (when found
      (goto-char found))))

(defun magit-review-handoff-visit ()
  "Visit the item on the current line.
A finding is shown in its walkthrough and a plan step in its plan; a
comment on a file or a hunk at
its file and first commented line; a comment on commits at the first of
them; any other in the repository's status buffer."
  (interactive)
  (let* ((item (car (magit-review--handoff-entry)))
         (repo (magit-review--draft-repo magit-review--draft))
         (default-directory repo)
         (file (and (plist-get item :file)
                    (expand-file-name (plist-get item :file) repo))))
    (cond
     ((magit-review--finding-p item)
      (with-current-buffer (walkthrough-open (plist-get item :walkthrough))
        (magit-review--goto-finding (plist-get item :id))))
     ((magit-review--plan-step-p item)
      (walkthrough-open (plist-get item :walkthrough)))
     ((and file (file-exists-p file))
      (find-file-other-window file)
      (when-let* ((range (or (plist-get item :new) (plist-get item :old))))
        (goto-char (point-min))
        (forward-line (1- (car range)))))
     ((plist-get item :commits)
      (magit-show-commit (plist-get (car (plist-get item :commits)) :id)))
     (t (magit-status-setup-buffer repo)))))

(defun magit-review-handoff-prompt ()
  "Show the whole prompt the hand-off would send, in a read-only buffer."
  (interactive)
  (magit-review--show-text
   "*magit-review-prompt*"
   (magit-review-format (magit-review--handoff-included)
                        (magit-review--handoff-intro)
                        (eq (magit-review--draft-route magit-review--draft)
                            'overview))))

(defun magit-review-handoff-send ()
  "Hand the included items to the agent and mark them sent.
The prompt opens with the instructions and goes to the agent's main
conversation.  The items are read again first, so one that was
discarded or handed off meanwhile is dropped, and sending with nothing
included is refused.  An included finding that was discussed but not
marked is accepted.  Excluded items keep their state.  On the
`overview' route the prompt names the key of each item sent, and the
keys are remembered for the plan that answers them
\(`magit-review-overview-item-keys').  The buffer is killed once the
prompt is delivered."
  (interactive)
  (let* ((buffer (current-buffer))
         (draft magit-review--draft)
         (gone (magit-review--handoff-reread))
         (items (magit-review--handoff-included))
         (intro (magit-review--handoff-intro)))
    (dolist (item items)
      (when (plist-get item :discussed)
        (walkthrough-accept-id (plist-get item :walkthrough)
                               (plist-get item :id))))
    (magit-review--hand-off items intro nil nil nil
                            (eq (magit-review--draft-route draft) 'overview))
    (when (eq (magit-review--draft-route draft) 'overview)
      (magit-review--record-overview (magit-review--draft-repo draft) items))
    (magit-review--handoff-quit buffer)
    (when (> gone 0)
      (message "Sent %d review item(s); dropped %d that were no longer pending"
               (length items) gone))))

(defun magit-review-handoff-cancel ()
  "Give the hand-off up: nothing is sent and no item changes."
  (interactive)
  (magit-review--handoff-quit (current-buffer))
  (message "Hand-off cancelled"))

;;; Drawing

(defun magit-review--hunk-lines (hunk)
  "Return an alist mapping (SIDE . LINE) to line starts in HUNK.
SIDE is `new' or `old'; context lines are listed under both."
  (let ((new (car (oref hunk to-range)))
        (old (car (oref hunk from-range)))
        lines)
    (save-excursion
      (goto-char (oref hunk content))
      (while (< (point) (oref hunk end))
        (let ((char (char-after)))
          (unless (eq char ?-)
            (push (cons (cons 'new new) (point)) lines)
            (cl-incf new))
          (unless (eq char ?+)
            (push (cons (cons 'old old) (point)) lines)
            (cl-incf old)))
        (forward-line)))
    lines))

(defun magit-review--annotate (pos comments &optional prefix)
  "Show PREFIX and then COMMENTS below the line containing POS.
A comment that was sent to a thread says so after its text, and one with
an outcome gets a second line that shows it."
  (let* ((eol (save-excursion (goto-char pos) (line-end-position)))
         (overlay (make-overlay eol eol)))
    (overlay-put overlay 'magit-review t)
    (overlay-put
     overlay 'after-string
     (concat
      prefix
      (mapconcat
       (lambda (c)
         (let ((sent (plist-get c :sent)))
           (concat
            (propertize (format "\n    ▶ %s%s%s" (plist-get c :text)
                                (if sent " (sent)" "")
                                (if (plist-get c :thread) " · thread" ""))
                        'face (if sent 'magit-review-sent
                                'magit-review-comment))
            (when-let* ((outcome (plist-get c :outcome)))
              ;; One paragraph, kept on the one line.
              (propertize (concat "\n    ⊙ "
                                  (replace-regexp-in-string
                                   "[ \t]*\n[ \t]*" " " (string-trim outcome)))
                          'face 'magit-review-outcome)))))
       comments "")))))

(defconst magit-review--modes
  '(magit-status-mode magit-diff-mode magit-log-mode magit-refs-mode
                      magit-stashes-mode)
  "Modes of the Magit buffers review comments are drawn in.
Revision and stash buffers derive from `magit-diff-mode'.")

(defun magit-review--decorate-diff (section comments)
  "Draw the diff COMMENTS on file or hunk SECTION.
A file heading gets a comment count and the file comments; hunk
comments appear below their last commented line."
  (let* ((hunk (and (magit-section-match 'hunk section) section))
         (file (oref (if hunk (oref section parent) section) value))
         (mine (seq-filter (lambda (c) (equal (plist-get c :file) file)) comments))
         ;; Only now, as a log's labels need git.
         (where (and mine (magit-review--where section)))
         (mine (seq-filter (lambda (c) (equal (plist-get c :where) where)) mine)))
    (cond
     ((null mine))
     ((null hunk)
      (magit-review--annotate
       (oref section start)
       (seq-remove (lambda (c)
                     (or (plist-get c :new) (plist-get c :old)))
                   mine)
       (propertize (format "  [%d review comment%s]"
                           (length mine)
                           (if (cdr mine) "s" ""))
                   'face 'magit-review-comment)))
     ((not (oref hunk combined))
      (let ((lines (magit-review--hunk-lines hunk))
            anchored)
        (dolist (c mine)
          (when-let* ((anchor (if-let* ((new (plist-get c :new)))
                                  (cons 'new (cdr new))
                                (and (plist-get c :old)
                                     (cons 'old (cdr (plist-get c :old))))))
                      (pos (alist-get anchor lines nil nil #'equal)))
            (push c (alist-get pos anchored))))
        (pcase-dolist (`(,pos . ,cs) anchored)
          (magit-review--annotate pos (nreverse cs))))))))

(defun magit-review--stash-ids ()
  "Return an alist mapping each stash's `stash@{N}' name to its commit id."
  (mapcar (lambda (line)
            (let ((fields (split-string line "\0")))
              (cons (car fields) (cadr fields))))
          (magit-list-stashes "%gd%x00%H")))

(defun magit-review--section-commit-id (section stashes)
  "Return the commit id, maybe abbreviated, that SECTION's line shows, or nil.
SECTION is a commit or stash section, or a revision buffer's headers.
A `stash@{N}' value is looked up in STASHES, from
`magit-review--stash-ids'.  A commit id mentioned in a commit message
shows nothing: comments made there are on the revision's commit."
  (let ((value (oref section value)))
    (cond ((eq (oref section type) 'headers)
           (magit-review--revision-id))
          ((not (stringp value)) nil)
          ((magit-section-match '[commit commit-message] section) nil)
          ((string-match-p "\\`[[:xdigit:]]\\{4,\\}\\'" value) value)
          ((string-match-p magit-review--stash-name-re value)
           (cdr (assoc value stashes))))))

(defun magit-review--covers-p (comment id)
  "Return non-nil when COMMENT is on the commit ID, which may be abbreviated."
  (seq-some (lambda (entry) (string-prefix-p id (plist-get entry :id)))
            (plist-get comment :commits)))

(defun magit-review-decorate ()
  "Show this repository's review comments in the current Magit buffer.
File headings get a comment count; hunk comments appear below the last
commented line, file comments below the file heading.  A comment on one
commit or stash appears below every line that shows it; one on several,
once, below the last of them in the buffer.  Meant for
`magit-refresh-buffer-hook'."
  (remove-overlays (point-min) (point-max) 'magit-review t)
  (when-let* (((derived-mode-p magit-review--modes))
              (repo (magit-toplevel))
              (comments (magit-review--pending repo t)))
    (let ((diff (seq-filter (lambda (c) (eq (plist-get c :target) 'diff)) comments))
          (commits (seq-filter (lambda (c) (eq (plist-get c :target) 'commits))
                               comments))
          ;; Comments drawn below every heading they are on.
          (others (seq-filter (lambda (c) (memq (plist-get c :target) '(group section)))
                              comments))
          (stashes nil)
          ;; Comment -> the starts of the lines it is drawn below.
          (below (make-hash-table :test #'eq))
          (magit-review--labels (make-hash-table :test #'equal)))
      ;; Magit values stash lines `stash@{N}'; one git call maps them.
      (when (seq-some (lambda (c)
                        (seq-some (lambda (entry) (plist-member entry :stash))
                                  (plist-get c :commits)))
                      commits)
        (setq stashes (magit-review--stash-ids)))
      (save-excursion
        (magit-map-sections
         (lambda (section)
           (pcase (oref section type)
             ((or 'file 'hunk)
              (when diff
                (magit-review--decorate-diff section diff)))
             ((or 'commit 'stash 'headers)
              (when-let* ((commits)
                          (id (magit-review--section-commit-id section stashes))
                          (start (oref section start)))
                (dolist (c commits)
                  (when (magit-review--covers-p c id)
                    ;; Sections come in buffer order, so the last one
                    ;; seen of several commits is the last in the buffer.
                    (if (cdr (plist-get c :commits))
                        (puthash c (list start) below)
                      (push start (gethash c below)))))))
             (type
              (dolist (c others)
                (when (if (eq (plist-get c :target) 'group)
                          (eq (plist-get c :group) type)
                        (and (eq (plist-get c :type) type)
                             (not (eq section magit-root-section))
                             (or (null (plist-get c :value))
                                 (equal (plist-get c :value) (oref section value)))))
                  (push (oref section start) (gethash c below))))))))
        (let (lines)
          (dolist (c comments)
            (dolist (start (gethash c below))
              (push c (alist-get start lines))))
          (pcase-dolist (`(,start . ,cs) lines)
            (magit-review--annotate start (nreverse cs))))))))

(defun magit-review--redecorate (repo)
  "Redraw review comments in every Magit buffer of REPO.
A walkthrough buffer also redraws those on its steps and passages."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (and (derived-mode-p magit-review--modes)
                 (equal (magit-toplevel) repo))
        (magit-review-decorate)
        (when (derived-mode-p 'walkthrough-mode)
          (walkthrough-redraw-comments))))))

(defun magit-review-walkthrough-comments (label)
  "Return this repository's comments on walkthrough steps of diff LABEL.
Pending and sent, oldest first, each its :text, :sent and :outcome
followed by its target's keys.  Meant for `walkthrough-comments-function'."
  (mapcan (lambda (c)
            (when (and (magit-review--step-comment-p c)
                       (equal (plist-get c :where) label))
              (list (append (list :text (plist-get c :text)
                                  :sent (plist-get c :sent)
                                  :outcome (plist-get c :outcome))
                            (plist-get c :step)))))
          (magit-review--pending (magit-toplevel) t)))

;;; Editing an outcome

(defun magit-review--outcome-comments (repo)
  "Return REPO's review comments that have an outcome.
Those on the thing at point come first, then the others, oldest first."
  (let* ((comments (seq-filter (lambda (c) (plist-get c :outcome))
                               (magit-review--pending repo t)))
         (target (and (derived-mode-p 'magit-mode)
                      (ignore-errors (magit-review--target))))
         (here (and target (append (list :repo repo) target)))
         (at-point (lambda (c) (equal (magit-review--comment-target c) here))))
    (append (seq-filter at-point comments)
            (seq-remove at-point comments))))

(defun magit-review-edit-outcome ()
  "Edit the outcome of a review comment, or of the finding at point.
On a walkthrough finding this edits that finding's outcome
\(`walkthrough-edit-outcome').  Anywhere else it offers the repository's
review comments that have an outcome, the one on the thing at point
first, and reads the chosen one's outcome with its text as the initial
text.  An empty text removes the outcome and the design note."
  (interactive)
  (if (magit-review--on-finding-p)
      (call-interactively #'walkthrough-edit-outcome)
    (let* ((repo (or (magit-toplevel) (user-error "Not in a Git repository")))
           (choices (mapcar (lambda (c)
                              (cons (format "%s  %s"
                                            (magit-review-item-key c)
                                            (magit-review--entry-title c))
                                    c))
                            (or (magit-review--outcome-comments repo)
                                (user-error "No review comment has an outcome"))))
           (comment (cdr (assoc (completing-read "Edit the outcome of: "
                                                 (mapcar #'car choices)
                                                 nil t nil nil (caar choices))
                                choices)))
           (outcome (string-trim
                     (read-string "Outcome (empty removes it): "
                                  (plist-get comment :outcome)))))
      (magit-review--put-outcome comment outcome nil)
      (magit-review--redecorate repo)
      (message (if (string-empty-p outcome) "Outcome removed" "Outcome recorded")))))

;;; The menu

(defun magit-review--thread-mode ()
  "Return `item' when direct comments go to a thread, else nil.
A thread per item is the default; the `--main' option of the `@' menu
turns it off.  Values of the removed options `--thread' and
`--new-thread' that were saved before are ignored."
  (and (not (member "--main" (transient-args 'magit-review))) 'item))

(defun magit-review-show-main ()
  "Show the agent's main conversation where a thread is shown in its place.
This calls `magit-review-show-main-function'."
  (interactive)
  (unless magit-review-show-main-function
    (user-error "No way to show the main instance is configured; \
set `magit-review-show-main-function'"))
  (funcall magit-review-show-main-function))

(transient-define-prefix magit-review ()
  "Comment on what Magit shows and hand the review to the agent.
The direct comment of `d' goes to a thread about the thing at point;
the option `-m' (d asks the main instance) sends it to the main
conversation instead.  `s' and `p' always go to the main conversation.
The option keeps its value for the session once the menu is left;
`C-x C-s' in the menu saves it as the default."
  :remember-value '(exit quit)
  ["Options"
   ("-m" "d asks the main instance" "--main")]
  [["Comment"
    ("c" "Thing at point" magit-review-comment)
    ("d" "Ask, send now" magit-review-comment-send)
    ("e" "Edit outcome" magit-review-edit-outcome)]
   ["Review"
    ("s" "Hand off (C-u: now)" magit-review-send)
    ("p" "Paste, don't submit" magit-review-paste)
    ("l" "List" magit-review-list)
    ("k" "Discard (C-u: keep sent)" magit-review-discard)
    ("m" "Main instance" magit-review-show-main
     :if (lambda () magit-review-show-main-function))]
   ["Walkthrough"
    ("w" "Open (C-u: pick)" walkthrough-open-current)
    ("W" "Ask for one (C-u: base)" walkthrough-request)
    ("P" "Plan" walkthrough-open-plan)]
   ["Project"
    ("t" "Tour (C-u: pick)" walkthrough-open-tour)
    ("T" "Ask for a tour (C-u: area)" walkthrough-request-tour)
    ("a" "Audit (C-u: pick)" walkthrough-open-audit)
    ("A" "Ask for an audit (C-u: area)" walkthrough-request-audit)]])

(provide 'magit-review)
;;; magit-review.el ends here
