;; -*- lexical-binding: t; -*-
;;; walkthrough.el --- Read an agent's walkthrough of a branch in Magit

;; Package-Requires: ((emacs "30.1") (magit "4.0"))

;;; Commentary:

;; A walkthrough is an agent's guided tour of the committed changes between
;; a base and a head commit: steps in reading order, each with an
;; explanation and the diffs it owns, and the agent's findings on them.
;; This file validates a draft walkthrough, installs it under the
;; repository's git directory and shows it in `walkthrough-mode', a mode
;; derived from `magit-diff-mode'.
;;
;; The file stores only the two commits, never a copy of the diff; each
;; step's diff is rebuilt with Magit from them (docs/adr/0007).  Because
;; the hunks are Magit's own sections, everything that works in a diff
;; buffer works here: RET visits the file, TAB folds, and review comments
;; made with the configuration's `@' are drawn as anywhere else.
;;
;; A project tour or project audit is a walkthrough of `kind' "tour" or
;; "audit" about the code at one commit instead of a change.  Its steps'
;; excerpts are rebuilt from that commit as hunks of context lines
;; (docs/adr/0011), so they too are Magit's own sections; an audit's
;; findings are marked and handed off like any other.
;;
;; A plan is a walkthrough of `kind' "plan": what the agent means to change
;; in answer to a review hand-off, written before anything is changed.  Its
;; steps name the review items they answer and the paths they will touch,
;; and show no code.  The user approves or drops each step in place;
;; `walkthrough-plan-approved-steps' returns the approved ones for
;; magit-review.el to hand off, and `walkthrough-mark-sent' then marks the
;; plan sent.
;;
;; A larger walkthrough opens with a design step, a step of `kind' "design"
;; that owns no files and holds a diagram of the change and the decisions
;; behind it.  A diagram in an explanation is a fenced `text' block, or a
;; fenced `mermaid' block that is rendered to an SVG image when the
;; walkthrough is installed and shown in place of its source on a graphical
;; frame (`walkthrough-render-diagram-function').
;;
;; Findings are marked accepted or dismissed in place, and the marks are
;; written back to the file, as is the user's reply to a finding
;; (`walkthrough-reply'), which marks nothing.  A finding can also hold
;; an outcome, one paragraph saying what a discussion about it agreed, and
;; the id of a design note (`walkthrough-set-outcome'); neither is a mark.
;; The id of the thread a finding is discussed in is kept with it as well
;; (`walkthrough-set-thread'), so the thread is found again later.
;; `walkthrough-accepted-findings' returns the accepted ones shaped like
;; review comments, for magit-review.el's hand-off to send;
;; `walkthrough-mark-sent' records that it did.  A sent finding that is
;; accepted again is handed off once more, as a follow-up.
;;
;; Review comments can also be about a step as a whole or a passage of its
;; explanation.  `walkthrough-comment-target' says which step or passage a
;; comment at point would be about; magit-review.el keeps such comments
;; with its other review comments and hands them back through
;; `walkthrough-comments-function', and this file draws them below the
;; passage or the step heading.  The agent is plugged in through
;; `walkthrough-request-function'.  This file names no agent package and
;; does not depend on magit-review.el.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'seq)
(require 'subr-x)
(require 'magit)

(defgroup walkthrough nil
  "Agent walkthroughs of a branch's changes, in Magit."
  :group 'magit-extensions)

(defcustom walkthrough-request-function nil
  "Function that sends a request to the repository's coding agent.
Called as (TEXT SUBMIT) with the slash command that starts a walkthrough
and SUBMIT t.  When nil, `walkthrough-request' says no agent is
configured."
  :type '(choice (const :tag "No agent" nil) function))

(defvar walkthrough-open-after-install t
  "Whether `walkthrough-install' shows the walkthrough it installed.")

(defvar walkthrough-plan-expected-items nil
  "The item keys a plan must cover, or nil when they are not known.
A list of strings, each naming one item of the review hand-off the plan
answers.  `walkthrough-validate' reports each key that no step of a plan
has among its items.  With nil that check is skipped.")

;;; The file

(defun walkthrough-directory ()
  "Return the walkthroughs directory of the current repository.
It lives in the common git directory, so every worktree of a repository
shares it, and it is never tracked."
  (let ((common (or (magit-git-string "rev-parse" "--path-format=absolute"
                                      "--git-common-dir")
                    (user-error "Not in a Git repository"))))
    (file-name-as-directory (expand-file-name "walkthroughs" common))))

(defun walkthrough--file-for-branch (branch)
  "Return the installed walkthrough file of BRANCH."
  (expand-file-name (concat (string-replace "/" "%2F" branch) ".json")
                    (walkthrough-directory)))

(defun walkthrough--file-for-code (kind area)
  "Return the installed file of the tour or audit of KIND covering AREA.
AREA nil is the whole project.  The name starts with a colon, which a
branch name cannot hold, so it never clashes with a branch's file."
  (expand-file-name (concat ":" kind
                            (and area (concat ":" (string-replace
                                                   "/" "%2F" (directory-file-name area))))
                            ".json")
                    (walkthrough-directory)))

(defun walkthrough--file-for-plan (branch)
  "Return the installed file of the plan of BRANCH.
Like a tour's or audit's, its name starts with a colon, so it never
clashes with the file of the branch's walkthrough."
  (expand-file-name (concat ":plan:" (string-replace "/" "%2F" branch) ".json")
                    (walkthrough-directory)))

(defun walkthrough--read (file)
  "Return the walkthrough in FILE as an alist; arrays are vectors."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8))
      (insert-file-contents file))
    (json-parse-buffer :object-type 'alist :array-type 'array
                       :null-object nil :false-object nil)))

(defun walkthrough--write (data file)
  "Write walkthrough DATA to FILE atomically.
The new contents go to a temporary file beside FILE first and are then
renamed over it, so a reader never sees half a walkthrough."
  (make-directory (file-name-directory file) t)
  (let ((temp (make-temp-file (expand-file-name ".walkthrough"
                                                (file-name-directory file))
                              nil ".json"))
        (coding-system-for-write 'utf-8))
    (with-temp-file temp
      ;; Not `json-serialize': it returns unibyte UTF-8, whose bytes the
      ;; pretty-printer would write back as octal escapes.
      (json-insert data)
      (json-pretty-print-buffer))
    (rename-file temp file t)))

(defun walkthrough--put (alist key value)
  "Return ALIST with KEY set to VALUE, or removed when VALUE is nil."
  (let ((rest (assq-delete-all key (copy-sequence alist))))
    (if value (cons (cons key value) rest) rest)))

;;; Parsing a diff

(defun walkthrough--parse-diff-region (beg end)
  "Parse the git diff between BEG and END in the current buffer.
Return one plist per file, in order: :file (the new path, or the old one
for a deleted file), :old, :beg, :end and :hunks.  Each hunk is a plist
with :header, :start and :length (the new side), :old-start,
:old-length, :beg and :end.  Positions are buffer positions."
  (let (files file hunks hunk)
    (cl-flet ((close-hunk (pos)
                (when hunk
                  (push (plist-put hunk :end pos) hunks)
                  (setq hunk nil)))
              (close-file (pos)
                (when file
                  (when (plist-get file :deleted)
                    (plist-put file :file (plist-get file :old)))
                  (plist-put file :hunks (nreverse hunks))
                  (push (plist-put file :end pos) files)
                  (setq file nil hunks nil))))
      (save-excursion
        (goto-char beg)
        (while (< (point) end)
          (let ((line (buffer-substring-no-properties
                       (point) (min end (line-end-position))))
                (pos (point)))
            (cond
             ((string-prefix-p "diff --git " line)
              (close-hunk pos)
              (close-file pos)
              (let ((paths (substring line (length "diff --git "))))
                (setq file (list :file (substring paths (/ (1+ (length paths)) 2))
                                 :old nil :deleted nil :beg pos :end nil
                                 :hunks nil))))
             ((null file))
             ((string-match
               "\\`@@ -\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)? \\+\\([0-9]+\\)\\(?:,\\([0-9]+\\)\\)? @@"
               line)
              (close-hunk pos)
              (cl-flet ((num (n default)
                          (if (match-string n line)
                              (string-to-number (match-string n line))
                            default)))
                (setq hunk (list :header (match-string 0 line)
                                 :old-start (num 1 nil) :old-length (num 2 1)
                                 :start (num 3 nil) :length (num 4 1)
                                 :beg pos :end nil))))
             ;; Lines of a hunk can look like file headers ("--- x" is a
             ;; removed "-- x"), so headers only count before the first hunk.
             ((or hunk hunks))
             ((string-match "\\`rename from \\(.*\\)" line)
              (plist-put file :old (match-string 1 line)))
             ((string-match "\\`rename to \\(.*\\)" line)
              (plist-put file :file (match-string 1 line)))
             ;; git ends these with a TAB when the path holds a space.
             ((string-match "\\`--- \\([^\t]*\\)" line)
              (unless (equal (match-string 1 line) "/dev/null")
                (plist-put file :old (match-string 1 line))))
             ((string-match "\\`\\+\\+\\+ \\([^\t]*\\)" line)
              (if (equal (match-string 1 line) "/dev/null")
                  (plist-put file :deleted t)
                (plist-put file :file (match-string 1 line))))))
          (forward-line 1))
        (close-hunk (min (point) end))
        (close-file (min (point) end))))
    (nreverse files)))

(defun walkthrough--parse-diff (base head args)
  "Parse `git diff ARGS BASE HEAD' into file plists.
See `walkthrough--parse-diff-region'; positions refer to a buffer that
no longer exists, but each hunk also carries its :text."
  (with-temp-buffer
    (magit-git-insert "diff" "-p" "--no-prefix" "--no-color" "--no-ext-diff"
                      args base head "--")
    (let ((files (walkthrough--parse-diff-region (point-min) (point-max))))
      (dolist (file files)
        (dolist (hunk (plist-get file :hunks))
          (plist-put hunk :text (buffer-substring-no-properties
                                 (plist-get hunk :beg) (plist-get hunk :end)))))
      files)))

(defun walkthrough--hunk-span (hunk)
  "Return the (START . END) new-side lines HUNK covers.
A hunk with no new-side lines covers the single position it starts at,
which is line 1 for one deleting the first lines of a file (+0,0)."
  (let ((start (max 1 (plist-get hunk :start))))
    (cons start (max start (+ start (plist-get hunk :length) -1)))))

(defun walkthrough--hunk-overlaps-p (hunk range)
  "Return non-nil when HUNK overlaps RANGE, a (START END) list."
  (pcase-let ((`(,start . ,end) (walkthrough--hunk-span hunk))
              (`(,from ,to) range))
    (and (<= start to) (>= end from))))

;;; Validation

(defun walkthrough--string-p (value)
  "Return non-nil when VALUE is a non-empty string."
  (and (stringp value) (not (string-empty-p (string-trim value)))))

(defun walkthrough--entry (entry)
  "Return ENTRY of a step's files as (FILE . RANGES).
RANGES is nil for a whole file.  Return nil when ENTRY is malformed;
ranges that are not arrays are left out, for the schema check to name."
  (cond ((walkthrough--string-p entry) (cons entry nil))
        ((and (listp entry) (walkthrough--string-p (alist-get 'file entry)))
         (let ((ranges (alist-get 'ranges entry)))
           (cons (alist-get 'file entry)
                 (and (vectorp ranges)
                      (mapcar (lambda (r) (append r nil))
                              (seq-filter #'vectorp ranges))))))))

(defun walkthrough--kind (data)
  "Return the kind of walkthrough DATA.
That is \"changes\", \"tour\", \"audit\" or \"plan\"."
  (or (alist-get 'kind data) "changes"))

(defun walkthrough--plan-p (data)
  "Return non-nil when DATA is a plan."
  (equal (walkthrough--kind data) "plan"))

(defun walkthrough--code-p (data)
  "Return non-nil when DATA is about the code at one commit, not a change.
That is a tour, an audit or a plan."
  (member (walkthrough--kind data) '("tour" "audit" "plan")))

(defun walkthrough--design-p (step)
  "Return non-nil when STEP is a design step.
A design step opens a walkthrough with a diagram of the change and the
decisions behind it.  It owns no files."
  (and (listp step) (equal (alist-get 'kind step) "design")))

(defun walkthrough--plan-step-errors (step)
  "Return what is wrong with plan STEP, each as \"KEY: PROBLEM\".
A plan step names the review items it answers and the paths it will
touch.  It owns no files and carries no findings, since nothing is
changed yet."
  (let ((items (alist-get 'items step))
        (touches (alist-get 'touches step))
        (findings (alist-get 'findings step)))
    (delq nil
          (list
           (cond ((not (and (vectorp items) (> (length items) 0)))
                  "items: a plan step needs at least one item")
                 ((not (seq-every-p #'walkthrough--string-p items))
                  "items: must be an array of item keys"))
           (when (assq 'files step)
             "files: a plan step has touches, not files")
           (unless (and (vectorp (or touches []))
                        (seq-every-p #'walkthrough--string-p touches))
             "touches: must be an array of paths")
           (when (and findings (not (equal findings [])))
             "findings: a plan has no findings")))))

(defun walkthrough--validate-schema (data)
  "Return the schema errors of walkthrough DATA.
A tour or audit names one commit instead of a branch, base and head; its
steps' files are optional and always line ranges, its excerpts.  A plan
names a branch and one commit, and its steps are checked by
`walkthrough--plan-step-errors' instead.  A step of kind \"design\" must
be the first step, own no files and hold a diagram, and a walkthrough of
changes with four or more other steps must open with one."
  (let ((code (walkthrough--code-p data))
        (plan (walkthrough--plan-p data))
        errors)
    (cl-flet ((err (fmt &rest args) (push (apply #'format fmt args) errors))
              (vec-p (v) (and (vectorp v) (> (length v) 0))))
      (unless (equal (alist-get 'version data) 1)
        (err "version: must be 1"))
      (unless (member (walkthrough--kind data) '("changes" "tour" "audit" "plan"))
        (err "kind: must be changes, tour, audit or plan"))
      (dolist (key (cond (plan '(title branch commit))
                         (code '(title commit))
                         (t '(title branch base head))))
        (unless (walkthrough--string-p (alist-get key data))
          (err "%s: must be a non-empty string" key)))
      (when code
        (when-let* ((area (alist-get 'area data)))
          (unless (walkthrough--string-p area)
            (err "area: must be a non-empty string")))
        (when-let* ((skipped (alist-get 'skipped data)))
          (unless (and (vectorp skipped) (seq-every-p #'walkthrough--string-p skipped))
            (err "skipped: must be an array of non-empty strings"))))
      (if (not (vec-p (alist-get 'steps data)))
          (err "steps: must be a non-empty array")
        (seq-do-indexed
         (lambda (step i)
           (if (not (listp step))
               (err "steps[%d]: must be an object" i)
             (dolist (key '(title explanation))
               (unless (walkthrough--string-p (alist-get key step))
                 (err "steps[%d].%s: must be a non-empty string" i key)))
             (if plan
                 (dolist (problem (walkthrough--plan-step-errors step))
                   (err "steps[%d].%s" i problem))
               (when (and (assq 'kind step) (not (walkthrough--design-p step)))
                 (err "steps[%d].kind: must be design" i))
               (when (walkthrough--design-p step)
                 (unless (= i 0)
                   (err "steps[%d].kind: a design step must be the first step" i))
                 (when (and (walkthrough--string-p (alist-get 'explanation step))
                            (not (walkthrough--fenced-blocks
                                  (alist-get 'explanation step))))
                   (err "steps[%d].explanation: a design step needs a diagram (a fenced block)"
                        i)))
               (cond
                ((and (walkthrough--design-p step)
                      (member (alist-get 'files step) '(nil []))))
                ((walkthrough--design-p step)
                 (err "steps[%d].files: a design step owns no files" i))
                ((and code (null (alist-get 'files step))))
                ((and code (not (vectorp (alist-get 'files step))))
                 (err "steps[%d].files: must be an array" i))
                ((not (or code (vec-p (alist-get 'files step))))
                 (err "steps[%d].files: must be a non-empty array" i))
                (t
                 (seq-do-indexed
                  (lambda (entry j)
                    (when (and code (stringp entry))
                      (err "steps[%d].files[%d]: must be {file, ranges} in a tour or audit" i j))
                    (if-let* ((parsed (walkthrough--entry entry)))
                        (when (and (listp entry) (not (vec-p (alist-get 'ranges entry))))
                          (err "steps[%d].files[%d].ranges: must be a non-empty array"
                               i j))
                      (err "steps[%d].files[%d]: must be a path or {file, ranges}" i j))
                    (when (and (listp entry) (vectorp (alist-get 'ranges entry)))
                      (seq-do-indexed
                       (lambda (range k)
                         (unless (and (vectorp range) (= (length range) 2)
                                      (natnump (aref range 0)) (natnump (aref range 1))
                                      (<= 1 (aref range 0) (aref range 1)))
                           (err "steps[%d].files[%d].ranges[%d]: %s must satisfy 1 <= start <= end"
                                i j k (if (vectorp range)
                                          (format "[%s]" (mapconcat (lambda (n) (format "%s" n))
                                                                    range ", "))
                                        range))))
                       (alist-get 'ranges entry))))
                  (alist-get 'files step))))
               (let ((owned (delq nil (mapcar (lambda (e) (car (walkthrough--entry e)))
                                              (alist-get 'files step))))
                     (findings (alist-get 'findings step)))
                 (if (not (vectorp (or findings [])))
                     (err "steps[%d].findings: must be an array" i)
                   (seq-do-indexed
                    (lambda (finding k)
                      (if (not (listp finding))
                          (err "steps[%d].findings[%d]: must be an object" i k)
                        (unless (member (alist-get 'severity finding) '("high" "medium" "low"))
                          (err "steps[%d].findings[%d].severity: must be one of high, medium, low"
                               i k))
                        (dolist (key '(title body))
                          (unless (walkthrough--string-p (alist-get key finding))
                            (err "steps[%d].findings[%d].%s: must be a non-empty string"
                                 i k key)))
                        ;; What a discussion agreed is the user's to record.
                        (dolist (key '(outcome design_note thread))
                          (when (assq key finding)
                            (err "steps[%d].findings[%d].%s: set by Emacs, not allowed in a draft"
                                 i k key)))
                        (when-let* ((anchor (alist-get 'anchor finding)))
                          (if (not (listp anchor))
                              (err "steps[%d].findings[%d].anchor: must be an object" i k)
                            (let ((file (alist-get 'file anchor))
                                  (line (alist-get 'line anchor))
                                  (end (alist-get 'end_line anchor)))
                              (cond ((not (walkthrough--string-p file))
                                     (err "steps[%d].findings[%d].anchor.file: must be a non-empty string"
                                          i k))
                                    ;; An audit shows an anchor's code on its own.
                                    ((and (not code) (not (member file owned)))
                                     (err "steps[%d].findings[%d].anchor.file: %s is not owned by this step"
                                          i k file)))
                              (unless (and (natnump line) (>= line 1))
                                (err "steps[%d].findings[%d].anchor.line: must be a positive integer"
                                     i k))
                              (when (and end (not (and (natnump line) (natnump end) (>= end line))))
                                (err "steps[%d].findings[%d].anchor.end_line: must be an integer >= line"
                                     i k))
                              (cond ((and code (alist-get 'side anchor))
                                     (err "steps[%d].findings[%d].anchor.side: not allowed in an audit"
                                          i k))
                                    ((not (member (alist-get 'side anchor) '(nil "new" "old")))
                                     (err "steps[%d].findings[%d].anchor.side: must be new or old"
                                          i k))))))))
                    findings))))))
         (alist-get 'steps data))
        ;; A plan's steps and a tour's or audit's never need a design step.
        (let ((steps (alist-get 'steps data)))
          (when (and (not code)
                     (not (walkthrough--design-p (aref steps 0)))
                     (>= (seq-count (lambda (step)
                                      (not (walkthrough--design-p step)))
                                    steps)
                         4))
            (err "steps: a walkthrough of 4 or more steps needs a design step first")))))
    (nreverse errors)))

(defun walkthrough--validate-commits (data)
  "Return the errors in DATA's base and head commits."
  (let ((base (alist-get 'base data))
        (head (alist-get 'head data))
        errors)
    (dolist (pair `((base . ,base) (head . ,head)))
      (unless (magit-git-success "cat-file" "-e" (concat (cdr pair) "^{commit}"))
        (push (format "%s: %s is not a commit" (car pair) (cdr pair)) errors)))
    (when (and (null errors)
               (not (magit-git-success "merge-base" "--is-ancestor" base head)))
      (push "base: is not an ancestor of head" errors))
    (nreverse errors)))

(defun walkthrough--validate-coverage (data)
  "Return the errors in how DATA's steps cover the diff.
Every hunk of `git diff -U3 BASE HEAD' must be owned by exactly one step,
and every file without hunks by exactly one whole-file entry."
  (let* ((diff (walkthrough--parse-diff (alist-get 'base data)
                                        (alist-get 'head data) '("-U3")))
         (whole (make-hash-table :test #'equal))
         (owners (make-hash-table :test #'eq))
         errors)
    (cl-flet ((err (fmt &rest args) (push (apply #'format fmt args) errors))
              (diff-file (name)
                (seq-find (lambda (f) (equal (plist-get f :file) name)) diff))
              (steps (idxs)
                (mapconcat (lambda (i) (format "steps[%d]" i))
                           (sort (delete-dups (copy-sequence idxs)) #'<) " and ")))
      ;; Whole-file owners first, so a range entry can name them.
      (seq-do-indexed
       (lambda (step i)
         (seq-doseq (entry (alist-get 'files step))
           (pcase (walkthrough--entry entry)
             (`(,file . nil) (push i (gethash file whole))))))
       (alist-get 'steps data))
      (seq-do-indexed
       (lambda (step i)
         (seq-do-indexed
          (lambda (entry j)
            (pcase-let ((`(,file . ,ranges) (walkthrough--entry entry)))
              (when file
                (if-let* ((changed (diff-file file)))
                    (let ((hunks (plist-get changed :hunks)))
                      (when ranges
                        (when-let* ((others (remq i (gethash file whole))))
                          (err "steps[%d].files[%d]: %s is owned by %s as a whole file"
                               i j file (steps others)))
                        (unless hunks
                          (err "steps[%d].files[%d]: %s has no hunks to split; own it whole"
                               i j file)))
                      (dolist (hunk hunks)
                        (when (or (null ranges)
                                  (seq-some (lambda (r)
                                              (walkthrough--hunk-overlaps-p hunk r))
                                            ranges))
                          (push i (gethash hunk owners)))))
                  (err "steps[%d].files[%d]: %s is not changed between base and head"
                       i j file)))))
          (alist-get 'files step)))
       (alist-get 'steps data))
      (dolist (file diff)
        (let ((name (plist-get file :file)))
          (if-let* ((hunks (plist-get file :hunks)))
              (dolist (hunk hunks)
                (let ((idxs (delete-dups (copy-sequence (gethash hunk owners)))))
                  (cond ((null idxs)
                         (err "hunk %s %s: owned by no step" name (plist-get hunk :header)))
                        ((cdr idxs)
                         (err "hunk %s %s: owned by %s" name (plist-get hunk :header)
                              (steps idxs))))))
            (let ((idxs (delete-dups (copy-sequence (gethash name whole)))))
              (cond ((null idxs) (err "file %s: owned by no step" name))
                    ((cdr idxs) (err "file %s: owned by %s" name (steps idxs)))))))))
    (nreverse errors)))

;;; Code at a commit (tours and audits)

(defconst walkthrough-diagram-max-width 90
  "Widest line a text diagram (a fenced block in an explanation) may have.
The buffer wraps long lines, which would scramble a wider diagram.  A
`mermaid' block is shown as an image, which does not wrap, so the limit
does not apply to it.")

(defconst walkthrough-excerpt-max-span 80
  "Most lines one range of a tour's or audit's excerpt may span.")

(defvar walkthrough--code-cache nil
  "Hash table from (COMMIT . FILE) to its lines, while one is bound.")

(defun walkthrough--code-lines (commit file)
  "Return the lines of FILE at COMMIT as a vector.
Return :binary for a file holding a NUL, and nil when FILE does not
exist at COMMIT.  Memoised in `walkthrough--code-cache' when it is bound."
  (let ((key (cons commit file)))
    (or (and walkthrough--code-cache (gethash key walkthrough--code-cache))
        (let ((value
               (with-temp-buffer
                 (let ((object (format "%s:%s" commit file)))
                   (when (magit-git-success "cat-file" "-e" object)
                     (magit-git-insert "show" object)
                     (goto-char (point-min))
                     (if (search-forward "\0" nil t)
                         :binary
                       (let ((lines (split-string (buffer-string) "\n")))
                         (when (equal (car (last lines)) "")
                           (setq lines (butlast lines)))
                         (vconcat lines))))))))
          (when walkthrough--code-cache
            (puthash key value walkthrough--code-cache))
          value))))

(defun walkthrough--fenced-blocks (text)
  "Return the fenced blocks of TEXT, in order, each as a plist.
:lang is the word after the opening fence, or the empty string.  :line
and :last are the numbers of the block's first and last line, fences
included, counted from 1.  :beg and :end are the offsets in TEXT of the
start of its opening fence and the end of its closing fence.  :lines
are the lines between the fences.  A block that is never closed ends
with TEXT."
  (let ((pos 0) (n 0) open found)
    (cl-flet ((close (last end)
                (pcase-let ((`(,lang ,line ,beg . ,lines) open))
                  (push (list :lang lang :line line :last last
                              :beg beg :end end :lines lines)
                        found))
                (setq open nil)))
      (dolist (line (split-string text "\n"))
        (cl-incf n)
        (cond ((not (string-match "\\`[ \t]*```[ \t]*\\([^ \t`]*\\)" line))
               (when open
                 (nconc open (list line))))
              (open (close n (+ pos (length line))))
              (t (setq open (list (match-string 1 line) n pos))))
        (setq pos (+ pos (length line) 1)))
      (when open
        (close n (length (string-trim-right text)))))
    (nreverse found)))

(defun walkthrough--mermaid-p (block)
  "Return non-nil when the fenced BLOCK is a Mermaid diagram."
  (equal (plist-get block :lang) "mermaid"))

(defun walkthrough--mermaid-blocks (text)
  "Return the fenced `mermaid' blocks of TEXT, in order.
Each is a plist as `walkthrough--fenced-blocks' returns it."
  (seq-filter #'walkthrough--mermaid-p (walkthrough--fenced-blocks text)))

(defun walkthrough--mermaid-source (block)
  "Return the Mermaid source of the fenced BLOCK, without its fences."
  (concat (string-join (plist-get block :lines) "\n") "\n"))

(defun walkthrough--fenced-lines (text)
  "Return (N . LINE) for each line inside a fenced text block of TEXT.
N counts the lines of TEXT from 1.  The lines of a `mermaid' block are
left out: it is shown as an image, so its width does not matter."
  (seq-mapcat (lambda (block)
                (unless (walkthrough--mermaid-p block)
                  (seq-map-indexed (lambda (line k)
                                     (cons (+ (plist-get block :line) k 1) line))
                                   (plist-get block :lines))))
              (walkthrough--fenced-blocks text)))

(defun walkthrough--validate-code (data)
  "Return the errors of tour or audit DATA against its commit.
Excerpts and anchors must name lines that exist there, an excerpt's
range is short, diagrams are narrow, a tour opens with a diagram and
has no findings, and an audit's defects are verified."
  (let* ((commit (alist-get 'commit data))
         (tour (equal (walkthrough--kind data) "tour"))
         errors)
    (cl-flet ((err (fmt &rest args) (push (apply #'format fmt args) errors)))
      (if (not (magit-git-success "cat-file" "-e" (concat commit "^{commit}")))
          (err "commit: %s is not a commit" commit)
        (let ((abbrev (magit-rev-abbrev commit)))
          (cl-flet ((lines (where file)
                      (pcase (walkthrough--code-lines commit file)
                        ('nil (err "%s: %s does not exist at %s" where file abbrev) nil)
                        (:binary (err "%s: %s is not a text file at %s" where file abbrev) nil)
                        (found found))))
            (seq-do-indexed
             (lambda (step i)
               (when (listp step)
                 (when (vectorp (alist-get 'files step))
                   (seq-do-indexed
                    (lambda (entry j)
                      ;; A bare path is reported by the schema check.
                      (when-let* (((listp entry))
                                  (file (alist-get 'file entry))
                                  ((walkthrough--string-p file))
                                  (text (lines (format "steps[%d].files[%d]" i j) file))
                                  (ranges (alist-get 'ranges entry))
                                  ((vectorp ranges)))
                        (seq-do-indexed
                         (lambda (range k)
                           (pcase (append range nil)
                             ((and `(,start ,end)
                                   (guard (and (natnump start) (natnump end)
                                               (<= 1 start end))))
                              (when (> end (length text))
                                (err "steps[%d].files[%d].ranges[%d]: [%d, %d] ends after line %d of %s"
                                     i j k start end (length text) file))
                              (when (> (- end start -1) walkthrough-excerpt-max-span)
                                (err "steps[%d].files[%d].ranges[%d]: [%d, %d] spans %d lines, at most %d"
                                     i j k start end (- end start -1)
                                     walkthrough-excerpt-max-span)))))
                         ranges)))
                    (alist-get 'files step)))
                 (when-let* ((explanation (alist-get 'explanation step))
                             ((stringp explanation)))
                   (pcase-dolist (`(,n . ,line) (walkthrough--fenced-lines explanation))
                     (when (> (string-width line) walkthrough-diagram-max-width)
                       (err "steps[%d].explanation line %d: diagram is %d columns wide, at most %d"
                            i n (string-width line) walkthrough-diagram-max-width)))
                   (when (and tour (= i 0)
                              (not (string-match-p "^[ \t]*```" explanation)))
                     (err "steps[0].explanation: a tour's first step needs a diagram (a fenced block)")))
                 (let ((findings (alist-get 'findings step)))
                   (when (vectorp findings)
                     (if tour
                         (unless (seq-empty-p findings)
                           (err "steps[%d].findings: a tour has no findings" i))
                       (seq-do-indexed
                        (lambda (finding k)
                          (when (listp finding)
                            (let ((type (alist-get 'type finding)))
                              (unless (member type '("defect" "smell"))
                                (err "steps[%d].findings[%d].type: must be defect or smell" i k))
                              (when (equal type "defect")
                                (unless (member (alist-get 'verdict finding)
                                                '("CONFIRMED" "PLAUSIBLE"))
                                  (err "steps[%d].findings[%d].verdict: a defect needs CONFIRMED or PLAUSIBLE"
                                       i k))
                                (unless (walkthrough--string-p
                                         (alist-get 'failure_scenario finding))
                                  (err "steps[%d].findings[%d].failure_scenario: a defect needs one"
                                       i k))))
                            (when-let* ((anchor (alist-get 'anchor finding))
                                        ((listp anchor))
                                        (file (alist-get 'file anchor))
                                        ((walkthrough--string-p file))
                                        (text (lines (format "steps[%d].findings[%d].anchor.file"
                                                             i k)
                                                     file))
                                        (last (seq-max (seq-filter #'natnump
                                                                   (list 0 (alist-get 'line anchor)
                                                                         (alist-get 'end_line anchor))))))
                              (when (> last (length text))
                                (err "steps[%d].findings[%d].anchor: line %d is after the end of %s (%d lines)"
                                     i k last file (length text))))))
                        findings))))))
             (alist-get 'steps data))))))
    (nreverse errors)))

(defun walkthrough--validate-plan (data)
  "Return the errors of plan DATA beyond its schema.
Its commit must exist.  When `walkthrough-plan-expected-items' is set,
each of those item keys must be among the items of some step.  A plan
shows no code, so there is no diff to cover and no excerpt to check."
  (let ((commit (alist-get 'commit data))
        (steps (alist-get 'steps data)))
    (append
     (and (walkthrough--string-p commit)
          (not (magit-git-success "cat-file" "-e" (concat commit "^{commit}")))
          (list (format "commit: %s is not a commit" commit)))
     (and (vectorp steps)
          (let ((covered (seq-mapcat
                          (lambda (step)
                            (and (listp step)
                                 (vectorp (alist-get 'items step))
                                 (append (alist-get 'items step) nil)))
                          steps)))
            (mapcar (lambda (key) (format "steps: no step covers item %s" key))
                    (seq-remove (lambda (key) (member key covered))
                                walkthrough-plan-expected-items)))))))

(defun walkthrough-validate (data)
  "Return the list of errors in walkthrough DATA, or nil when it is valid.
Each error reads \"WHERE: PROBLEM\".  A walkthrough of changes is checked
for coverage once the schema and the commits are sound, since it needs
both; a tour or audit is checked against its commit, and a plan against
its commit and the items it must cover."
  (let ((errors (walkthrough--validate-schema data)))
    (cond
     ((walkthrough--plan-p data)
      (append errors (walkthrough--validate-plan data)))
     ((walkthrough--code-p data)
      (let ((walkthrough--code-cache (make-hash-table :test #'equal)))
        (append errors
                (and (walkthrough--string-p (alist-get 'commit data))
                     (vectorp (alist-get 'steps data))
                     (walkthrough--validate-code data)))))
     (t
      (setq errors (append errors
                           (and (walkthrough--string-p (alist-get 'base data))
                                (walkthrough--string-p (alist-get 'head data))
                                (walkthrough--validate-commits data))))
      (or errors (walkthrough--validate-coverage data))))))

;; A tour's or audit's code is shown as a diff whose lines are all
;; context, so it is made of Magit's own file and hunk sections: RET
;; visits, TAB folds and review comments get the file's line numbers
;; (docs/adr/0011).

(defvar walkthrough-excerpt-context)

(defun walkthrough--code-hunk (commit file start end)
  "Return lines START..END of FILE at COMMIT as a hunk of context lines.
END is clipped to the end of the file."
  (let* ((lines (walkthrough--code-lines commit file))
         (end (min end (length lines)))
         (count (- end start -1)))
    (concat (format "@@ -%d,%d +%d,%d @@\n" start count start count)
            (mapconcat (lambda (line) (concat " " line "\n"))
                       (seq-subseq lines (1- start) end) ""))))

(defun walkthrough--code-ranges (step commit)
  "Return the code STEP shows at COMMIT, as an alist from files to ranges.
The ranges are STEP's excerpts plus, for each anchored finding, its lines
with `walkthrough-excerpt-context' lines around them.  Each is a (START
END) list, sorted, merged where they overlap or touch, and clipped to the
file.  Files come in the order STEP first names them."
  (let ((by-file (make-hash-table :test #'equal))
        order)
    (cl-flet ((add (file start end)
                (let ((lines (walkthrough--code-lines commit file)))
                  (when (and (vectorp lines) (<= (max 1 start) (min end (length lines))))
                    (unless (gethash file by-file)
                      (push file order))
                    (push (list (max 1 start) (min end (length lines)))
                          (gethash file by-file))))))
      (seq-doseq (entry (alist-get 'files step))
        (pcase-let ((`(,file . ,ranges) (walkthrough--entry entry)))
          (dolist (range ranges)
            (add file (car range) (cadr range)))))
      (seq-doseq (finding (alist-get 'findings step))
        (when-let* ((anchor (alist-get 'anchor finding))
                    (line (alist-get 'line anchor)))
          (add (alist-get 'file anchor)
               (- line walkthrough-excerpt-context)
               (+ (or (alist-get 'end_line anchor) line) walkthrough-excerpt-context)))))
    (mapcar (lambda (file)
              (let (merged)
                (dolist (range (sort (gethash file by-file) (lambda (a b) (< (car a) (car b)))))
                  (if (and merged (<= (car range) (1+ (cadr (car merged)))))
                      (setcar merged (list (caar merged) (max (cadr (car merged)) (cadr range))))
                    (push range merged)))
                (cons file (nreverse merged))))
            (nreverse order))))

(defun walkthrough--code-shown (step commit)
  "Return what STEP shows at COMMIT as `walkthrough--shown-hunks' does.
That is an alist from files to hunk plists with :start and :length."
  (mapcar (lambda (entry)
            (cons (car entry)
                  (mapcar (lambda (range)
                            (list :start (car range) :length (- (cadr range) (car range) -1)))
                          (cdr entry))))
          (walkthrough--code-ranges step commit)))

(defun walkthrough--insert-code-diff (step commit)
  "Insert and wash the code STEP shows at COMMIT, as context-only hunks."
  (let ((beg (point)))
    (pcase-dolist (`(,file . ,ranges) (walkthrough--code-ranges step commit))
      (insert (format "diff --git %s %s\n--- %s\n+++ %s\n" file file file file))
      (pcase-dolist (`(,start ,end) ranges)
        (insert (walkthrough--code-hunk commit file start end))))
    (if (= (point) beg)
        (magit-cancel-section)
      (let ((end (point-marker)))
        (set-marker-insertion-type end t)
        (save-restriction
          (narrow-to-region beg end)
          (goto-char beg)
          (magit-diff-wash-diffs '("--no-prefix")))
        (goto-char end)
        (set-marker end nil)))))

;;; Installing

(defun walkthrough--assign-ids (data)
  "Return DATA with an id on every finding and no marks or replies."
  (let ((steps (copy-sequence (alist-get 'steps data))))
    (dotimes (i (length steps))
      (let* ((step (aref steps i))
             (findings (copy-sequence (alist-get 'findings step))))
        (dotimes (k (length findings))
          (aset findings k
                (seq-reduce (lambda (finding key) (walkthrough--put finding key nil))
                            '(state reply follow_up)
                            (walkthrough--put (aref findings k)
                                              'id (format "s%d-f%d" (1+ i) (1+ k))))))
        (aset steps i (walkthrough--put step 'findings findings))))
    (walkthrough--put data 'steps steps)))

(defun walkthrough--map-steps (data fn)
  "Return DATA with each step replaced by (FN STEP INDEX)."
  (walkthrough--put data 'steps
                    (seq-into (seq-map-indexed fn (alist-get 'steps data)) 'vector)))

(defun walkthrough--plan-sent-p (data)
  "Return non-nil when plan DATA was sent: its \"go\" was handed off."
  (equal (alist-get 'state data) "sent"))

(defun walkthrough--unsent-plan-p (file)
  "Return non-nil when FILE holds a plan that was not sent."
  (when-let* (((file-exists-p file))
              (data (ignore-errors (walkthrough--read file))))
    (and (walkthrough--plan-p data)
         (not (walkthrough--plan-sent-p data)))))

(defun walkthrough-install (draft-file)
  "Validate the walkthrough in DRAFT-FILE and install it.
Return (ok . FILE) with the installed file, or (error . MESSAGES).  A
draft with errors changes nothing; a valid one replaces the branch's
earlier walkthrough, marks and all.  Its Mermaid diagrams are rendered
into the diagram cache first, and one that does not render is an error
like any other.  A plan replaces the branch's
earlier plan that was not sent only after the user agrees; when the
user refuses, nothing changes and the one message says so.  Never
signals for a bad draft."
  (condition-case err
      (let* ((data (walkthrough--read draft-file))
             (errors (if (listp data)
                         (append (walkthrough-validate data)
                                 (walkthrough--validate-diagrams data))
                       (list "draft: must be a JSON object"))))
        (if errors
            (cons 'error errors)
          ;; A tour, audit or plan is about one commit, kept as both ends
          ;; of its range, so everything that reads the range reads it.
          (let* ((code (walkthrough--code-p data))
                 (plan (walkthrough--plan-p data))
                 (area (and code (not plan) (alist-get 'area data)
                            (directory-file-name (alist-get 'area data))))
                 (file (cond (plan (walkthrough--file-for-plan (alist-get 'branch data)))
                             (code (walkthrough--file-for-code (walkthrough--kind data) area))
                             (t (walkthrough--file-for-branch (alist-get 'branch data)))))
                 (base (alist-get (if code 'commit 'base) data))
                 (head (alist-get (if code 'commit 'head) data)))
            (if (and plan
                     (walkthrough--unsent-plan-p file)
                     (not (yes-or-no-p
                           (format "Replace the plan of %s that was not sent? "
                                   (alist-get 'branch data)))))
                (cons 'error (list "Not opened: the user kept the current plan"))
              (walkthrough--write
               (walkthrough--assign-ids
                (seq-reduce (lambda (data pair) (walkthrough--put data (car pair) (cdr pair)))
                            `((commit . nil)
                              (area . ,area)
                              ;; The marks of a plan are the user's to set.
                              (state . nil)
                              (repo . ,(magit-toplevel))
                              (base . ,(magit-rev-parse base))
                              (head . ,(magit-rev-parse head)))
                            (if plan
                                (walkthrough--map-steps
                                 data (lambda (step _) (walkthrough--put step 'state nil)))
                              data)))
               file)
              (when walkthrough-open-after-install
                (walkthrough-open file))
              (cons 'ok file)))))
    ((json-error file-error)
     (cons 'error (list (format "draft: %s" (error-message-string err)))))))

;;; Diagrams

;; A fenced `mermaid' block in an explanation is rendered to an SVG image
;; once, when the walkthrough is installed, and kept in a cache beside the
;; installed walkthroughs.  The cache is keyed by the block's source and
;; the colours of the theme, so opening a walkthrough again costs no
;; render, and a changed theme renders anew.

(defcustom walkthrough-body-width 120
  "The width of a walkthrough's text in columns, or nil for the window's.
The text is centred at this width with `olivetti-mode', when the olivetti
package can be loaded; without it this does nothing.  Code lines longer
than this are wrapped."
  :type '(choice (integer :tag "Columns")
                 (const :tag "As wide as the window" nil)))

(defcustom walkthrough-mermaid-command "mmdc"
  "Program that renders a Mermaid diagram to an SVG image.
It is called like the `mmdc' of mermaid-cli.  When it is not found,
Mermaid blocks are shown as their source."
  :type 'string)

(defcustom walkthrough-mermaid-browser-args nil
  "Extra arguments for the browser that `walkthrough-mermaid-command' starts.
A list of strings, added to the browser's private profile directory.
The source of a diagram is written by an agent, so the browser's own
sandbox is left on by default.  Add \"--no-sandbox\" only where that
sandbox cannot start, such as inside another sandbox."
  :type '(repeat string))

(defvar walkthrough-render-diagram-function #'walkthrough--mmdc-render
  "Function that renders a Mermaid diagram to an SVG file.
Called as (SOURCE FILE) with the diagram's source and the file to write.
It returns nil when FILE was written, or else one line saying why the
diagram does not render.  It signals `file-missing' when there is no
renderer at all.")

(defun walkthrough--face-colour (face attribute)
  "Return ATTRIBUTE of FACE as \"#rrggbb\", or nil when it names no colour.
ATTRIBUTE is :foreground or :background."
  (when-let* ((name (face-attribute face attribute nil 'default))
              ((stringp name))
              ;; Each component has 16 bits; nil for \"unspecified-fg\".
              (rgb (color-values name)))
    (apply #'format "#%02x%02x%02x" (mapcar (lambda (value) (ash value -8)) rgb))))

(defun walkthrough--diagram-colours ()
  "Return the colours a diagram is drawn in, as a plist.
:background and :text are those of the face `default', :lines the
foreground of `shadow' and :borders that of `magit-section-heading'.
A colour the current frame does not define is nil."
  (list :background (walkthrough--face-colour 'default :background)
        :text (walkthrough--face-colour 'default :foreground)
        :lines (walkthrough--face-colour 'shadow :foreground)
        :borders (walkthrough--face-colour 'magit-section-heading :foreground)))

(defun walkthrough--diagram-directory ()
  "Return the directory of the rendered diagrams of the current repository."
  (file-name-as-directory (expand-file-name "diagrams" (walkthrough-directory))))

(defun walkthrough--diagram-file (source &optional directory)
  "Return the cache file of the Mermaid diagram SOURCE.
Its name is the SHA-256 of SOURCE and the colours it is drawn in, so a
changed theme gets a file of its own.  DIRECTORY, when non-nil, is the
value of `walkthrough--diagram-directory'."
  (let ((colours (walkthrough--diagram-colours)))
    (expand-file-name
     (concat (secure-hash 'sha256
                          (mapconcat (lambda (part) (or part ""))
                                     (list source
                                           (plist-get colours :background)
                                           (plist-get colours :text)
                                           (plist-get colours :lines)
                                           (plist-get colours :borders))
                                     "\0"))
             ".svg")
     (or directory (walkthrough--diagram-directory)))))

(defun walkthrough--mmdc-prepare (file)
  "Set up a run of `walkthrough-mermaid-command' that writes FILE.
Return (DIRECTORY . ARGUMENTS).  DIRECTORY is a new temporary directory
for the caller to delete afterwards.  It holds the Mermaid configuration,
with the theme's colours, and the browser's configuration, which gives
the browser a profile directory of its own there."
  (let* ((dir (file-name-as-directory (make-temp-file "walkthrough-mermaid" t)))
         (config (expand-file-name "config.json" dir))
         (puppeteer (expand-file-name "puppeteer.json" dir))
         (profile (expand-file-name "profile" dir))
         (colours (walkthrough--diagram-colours))
         (background (plist-get colours :background))
         (text (plist-get colours :text))
         (coding-system-for-write 'utf-8))
    (make-directory profile)
    (with-temp-file config
      (json-insert
       `((theme . "base")
         ;; Labels as SVG text.  The default is HTML in a foreignObject,
         ;; which the SVG library of Emacs leaves blank.
         (htmlLabels . :false)
         (flowchart . ((htmlLabels . :false)))
         (themeVariables
          . ,(seq-filter #'cdr
                         `((background . ,background)
                           (primaryColor . ,background)
                           (primaryTextColor . ,text)
                           (textColor . ,text)
                           (lineColor . ,(plist-get colours :lines))
                           (primaryBorderColor . ,(plist-get colours :borders))))))))
    (with-temp-file puppeteer
      (json-insert
       `((args . ,(vconcat (list (concat "--user-data-dir=" profile))
                           walkthrough-mermaid-browser-args)))))
    (cons dir (list "-i" "-" "-o" file "-b" "transparent"
                    "-c" config "-p" puppeteer))))

(defun walkthrough--mmdc-environment (dir)
  "Return the environment of a renderer whose temporary directory is DIR.
The browser would otherwise write its configuration and cache to the
user's home directory."
  (let ((dir (directory-file-name dir)))
    (append (list (concat "XDG_CONFIG_HOME=" dir)
                  (concat "XDG_CACHE_HOME=" dir))
            process-environment)))

(defun walkthrough--mmdc-error (status)
  "Return the first error line of the renderer's output in the current buffer.
STATUS is what the renderer exited with, named when the output holds no
error line."
  (goto-char (point-min))
  (let ((case-fold-search t))
    (if (re-search-forward "^.*\\berror\\b.*$" nil t)
        (replace-regexp-in-string "\\`[ \t]*Error:[ \t]*\\|:?[ \t]*\\'" ""
                                  (match-string 0))
      (format "%s exited with %s" walkthrough-mermaid-command status))))

(defun walkthrough--mmdc-render (source file)
  "Render the Mermaid diagram SOURCE to the SVG file FILE.
Return nil when FILE was written, or else the first error line of
`walkthrough-mermaid-command', and leave no FILE behind then.  Signal
`file-missing' when that program is not found."
  (let ((command (or (executable-find walkthrough-mermaid-command)
                     (signal 'file-missing
                             (list "Searching for program"
                                   "No such file or directory"
                                   walkthrough-mermaid-command)))))
    (pcase-let ((`(,dir . ,args) (walkthrough--mmdc-prepare file)))
      (unwind-protect
          (with-temp-buffer
            (let* ((process-environment (walkthrough--mmdc-environment dir))
                   (coding-system-for-write 'utf-8)
                   (status (apply #'call-process-region source nil command
                                  nil t nil args)))
              (unless (and (eql status 0) (file-exists-p file))
                (when (file-exists-p file)
                  (delete-file file))
                (walkthrough--mmdc-error status))))
        (delete-directory dir t)))))

(defvar walkthrough--diagram-renders (make-hash-table :test #'equal)
  "Hash table from a diagram's cache file to the process rendering it.")

(defun walkthrough--mmdc-render-async (source file callback)
  "Start rendering the Mermaid diagram SOURCE to FILE without waiting.
Call CALLBACK with no arguments once FILE is written.  A failed render
leaves no FILE and calls nothing.  When FILE is being rendered already,
CALLBACK is added to that render.  Return the process, or nil when
`walkthrough-mermaid-command' is not found."
  (if-let* ((running (gethash file walkthrough--diagram-renders))
            ((process-live-p running)))
      (progn (process-put running 'callbacks
                          (cons callback (process-get running 'callbacks)))
             running)
    (when-let* ((command (executable-find walkthrough-mermaid-command)))
      (pcase-let* ((`(,dir . ,args) (walkthrough--mmdc-prepare file))
                   (process-environment (walkthrough--mmdc-environment dir))
                   (process
                    (make-process
                     :name "walkthrough-mermaid"
                     :buffer nil
                     :command (cons command args)
                     :connection-type 'pipe
                     :coding 'utf-8
                     :noquery t
                     :sentinel
                     (lambda (process _event)
                       (unless (process-live-p process)
                         (remhash file walkthrough--diagram-renders)
                         (delete-directory dir t)
                         (if (and (eq (process-status process) 'exit)
                                  (zerop (process-exit-status process))
                                  (file-exists-p file))
                             (mapc #'funcall (process-get process 'callbacks))
                           (when (file-exists-p file)
                             (delete-file file))))))))
        (process-put process 'callbacks (list callback))
        (puthash file process walkthrough--diagram-renders)
        (process-send-string process source)
        (process-send-eof process)
        process))))

(defun walkthrough--ensure-diagram (source)
  "Render the Mermaid diagram SOURCE into the cache unless it is there.
Return nil when its image is in the cache afterwards, or else the line
`walkthrough-render-diagram-function' gave for why it does not render.
A missing renderer signals `file-missing'."
  (let ((file (walkthrough--diagram-file source)))
    (unless (file-exists-p file)
      (make-directory (file-name-directory file) t)
      (funcall walkthrough-render-diagram-function source file))))

(defun walkthrough--validate-diagrams (data)
  "Render the Mermaid diagrams of walkthrough DATA and return the errors.
Each distinct source is rendered once, and not at all when its image is
in the cache.  Without a renderer nothing is rendered and nothing is an
error: the diagrams are then shown as their source."
  (let ((steps (alist-get 'steps data))
        (seen (make-hash-table :test #'equal))
        errors)
    (condition-case nil
        (seq-do-indexed
         (lambda (step i)
           (when-let* (((listp step))
                       (explanation (alist-get 'explanation step))
                       ((stringp explanation)))
             (dolist (block (walkthrough--mermaid-blocks explanation))
               (let* ((source (walkthrough--mermaid-source block))
                      (known (or (gethash source seen)
                                 (puthash source
                                          (list (walkthrough--ensure-diagram source))
                                          seen))))
                 (when (car known)
                   (push (format "steps[%d].explanation: mermaid diagram does not render: %s"
                                 i (car known))
                         errors))))))
         (and (vectorp steps) steps))
      (file-missing nil))
    (nreverse errors)))

(defvar-keymap walkthrough-diagram-map
  :doc "Keymap on a Mermaid block in a walkthrough buffer."
  "TAB" #'walkthrough-toggle-diagram)

(defun walkthrough--diagram-image (file)
  "Return the image in FILE, at most as wide as the window's body."
  (create-image file 'svg nil
                :max-width (window-body-width
                            (get-buffer-window (current-buffer)) t)))

(defun walkthrough--show-diagram (beg end file)
  "Show the image in FILE in place of the Mermaid block from BEG to END."
  (with-silent-modifications
    (put-text-property beg end 'display (walkthrough--diagram-image file))))

(defun walkthrough--show-rendered (file)
  "Show the image in FILE on each Mermaid block of this buffer that it renders."
  (when (display-graphic-p)
    (let ((pos (point-min)))
      (while (< pos (point-max))
        (let ((next (next-single-property-change pos 'walkthrough-diagram
                                                 nil (point-max))))
          (when (equal (get-text-property pos 'walkthrough-diagram) file)
            (walkthrough--show-diagram pos next file))
          (setq pos next))))))

(defun walkthrough--render-missing-diagram (source file)
  "Render the Mermaid diagram SOURCE to FILE, which the cache lacks.
The image goes missing when the theme changes after the walkthrough was
installed.  The default renderer is started without waiting, and the
buffer's blocks are redrawn when it is done; until then they show their
source.  Another renderer is called at once.  Nothing here signals."
  (ignore-errors
    (make-directory (file-name-directory file) t)
    (if (eq walkthrough-render-diagram-function #'walkthrough--mmdc-render)
        (let ((buffer (current-buffer)))
          (walkthrough--mmdc-render-async
           source file
           (lambda ()
             (when (buffer-live-p buffer)
               (with-current-buffer buffer
                 (walkthrough--show-rendered file))))))
      (funcall walkthrough-render-diagram-function source file))))

(defun walkthrough--decorate-diagrams (start explanation)
  "Mark the Mermaid blocks of EXPLANATION, which was inserted at START.
Each block gets the keys of `walkthrough-diagram-map' and, on a
graphical frame, the image of its diagram in place of its source.  A
diagram whose image is not in the cache is rendered first."
  (when-let* ((blocks (walkthrough--mermaid-blocks explanation))
              (directory (walkthrough--diagram-directory)))
    (dolist (block blocks)
      (let* ((beg (+ start (plist-get block :beg)))
             (end (+ start (plist-get block :end)))
             (source (walkthrough--mermaid-source block))
             (file (walkthrough--diagram-file source directory)))
        (add-text-properties beg end (list 'walkthrough-diagram file
                                           'keymap walkthrough-diagram-map))
        (when (display-graphic-p)
          (unless (file-exists-p file)
            (walkthrough--render-missing-diagram source file))
          (when (file-exists-p file)
            (walkthrough--show-diagram beg end file)))))))

(defun walkthrough-toggle-diagram ()
  "Show the source of the diagram at point in place of its image, or back.
In a frame that cannot show images, or when the diagram was not
rendered, there is no image, and this says so."
  (interactive)
  (let ((file (or (get-text-property (point) 'walkthrough-diagram)
                  (user-error "No diagram at point"))))
    (let ((beg (or (previous-single-property-change (1+ (point)) 'walkthrough-diagram)
                   (point-min)))
          (end (or (next-single-property-change (point) 'walkthrough-diagram)
                   (point-max))))
      (cond ((get-text-property (point) 'display)
             (with-silent-modifications
               (remove-text-properties beg end '(display nil))))
            ((and (display-graphic-p) (file-exists-p file))
             (walkthrough--show-diagram beg end file))
            (t (message "There is no image to show for this diagram"))))))

;;; Finding states

(defun walkthrough--map-findings (data fn)
  "Return DATA with each finding replaced by (FN FINDING)."
  (let ((steps (copy-sequence (alist-get 'steps data))))
    (dotimes (i (length steps))
      (let ((step (aref steps i)))
        (aset steps i (walkthrough--put
                       step 'findings
                       (seq-into (seq-map fn (alist-get 'findings step)) 'vector)))))
    (walkthrough--put data 'steps steps)))

(defun walkthrough--update-finding (file id fn)
  "Replace finding ID in FILE by (FN FINDING).
Re-reads FILE first, so a change made to another finding since a buffer
last read it is kept."
  (walkthrough--write
   (walkthrough--map-findings
    (walkthrough--read file)
    (lambda (finding)
      (if (equal (alist-get 'id finding) id)
          (funcall fn finding)
        finding)))
   file))

(defun walkthrough--set-state (file id state)
  "Set the state of finding ID in FILE to STATE (nil for unmarked).
Re-reads FILE first, so a change made to another finding since this
buffer last read it is kept."
  (walkthrough--update-finding
   file id (lambda (finding) (walkthrough--put finding 'state state))))

;;; Rendering text

;; markdown-mode is optional, so its options are declared special here for
;; the `let' below to bind them dynamically when it is loaded.
(defvar markdown-hide-markup)
(defvar markdown-fontify-code-blocks-natively)
(declare-function markdown-mode "markdown-mode")
(declare-function olivetti-mode "olivetti")
(defvar olivetti-body-width)

(defun walkthrough--render-markdown (text)
  "Return Markdown TEXT fontified for display, with its markup hidden.
Faces are copied to `font-lock-face', which Magit buffers keep.  Without
`markdown-mode' the text is returned as it is."
  (let ((text (concat (string-trim-right text) "\n")))
    (if (not (require 'markdown-mode nil t))
        text
      (with-temp-buffer
        (insert text)
        (let ((markdown-hide-markup t)
              (markdown-fontify-code-blocks-natively nil))
          (delay-mode-hooks (markdown-mode))
          (font-lock-ensure))
        (let ((pos (point-min)))
          (while (< pos (point-max))
            (let ((next (next-single-property-change pos 'face nil (point-max))))
              (when-let* ((face (get-text-property pos 'face)))
                (put-text-property pos next 'font-lock-face face))
              (setq pos next))))
        (buffer-string)))))

;;; Rendering findings

(defface walkthrough-high '((t :inherit error :weight bold))
  "Face for the severity of a high-severity finding.")

(defface walkthrough-medium '((t :inherit warning :weight bold))
  "Face for the severity of a medium-severity finding.")

(defface walkthrough-low '((t :inherit shadow :weight bold))
  "Face for the severity of a low-severity finding.")

;; The finding background is not derived from the diff faces, so a finding
;; never reads as a highlighted diff line.
(defface walkthrough-finding
  '((((class color) (min-colors 88) (background light)) :background "#eef0f7" :extend t)
    (((class color) (min-colors 88) (background dark)) :background "#262a38" :extend t)
    (t :inherit secondary-selection :extend t))
  "Face for the background of a finding.")

(defface walkthrough-high-bar '((t :inherit error))
  "Face for the gutter bar of a high-severity finding.")

(defface walkthrough-medium-bar '((t :inherit warning))
  "Face for the gutter bar of a medium-severity finding.")

(defface walkthrough-low-bar '((t :inherit shadow))
  "Face for the gutter bar of a low-severity finding.")

(defface walkthrough-sent '((t :inherit shadow :extend t))
  "Face that dims a finding that was handed off.")

;; The look of magit-review.el's review comments, which this file does
;; not depend on.
(defface walkthrough-reply '((t :inherit font-lock-warning-face))
  "Face for the user's reply to a finding.")

(defface walkthrough-outcome '((t :inherit success))
  "Face for the outcome and the design note of a finding or a comment.")

(defface walkthrough-review-comment '((t :inherit font-lock-warning-face))
  "Face for a pending review comment on a step or a passage.")

(defface walkthrough-review-sent '((t :inherit shadow))
  "Face for a review comment on a step or a passage that was handed off.")

(defconst walkthrough--known-keys
  '(id state severity type title body failure_scenario verdict category anchor
       reply follow_up outcome design_note thread)
  "Finding keys this file knows; any other key is shown as text.")

(defvar-keymap walkthrough-finding-map
  :doc "Keys that act on the finding at point.")

(defvar-keymap walkthrough-plan-step-map
  :doc "Keys that act on the plan step whose heading point is on.")

(defun walkthrough--indent (text prefix)
  "Return TEXT with PREFIX before each of its lines.
The empty line after a final newline gets none."
  (replace-regexp-in-string "^\\(?:.\\|\n\\)" (concat prefix "\\&") text t))

(defun walkthrough--finding-block (finding &optional note)
  "Return FINDING rendered as a block of lines, ending in a newline.
Each line starts with a gutter bar in the severity's colour, so the text
after it sits in the code column of a diff.  The heading ends with the
finding's mark, the words \"· thread\" when the finding has a thread,
and NOTE when that is non-nil.  Below the body come the finding's
outcome and design note, when it has them, and then the user's reply.
Faces are set as `font-lock-face'."
  (let* ((severity (alist-get 'severity finding))
         (state (alist-get 'state finding))
         (meta (delq nil (list (when-let* ((v (alist-get 'verdict finding)))
                                 (format "verdict %s" v))
                               (when-let* ((c (alist-get 'category finding)))
                                 (format "category %s" c)))))
         (extra (seq-remove (lambda (pair) (memq (car pair) walkthrough--known-keys))
                            finding))
         (bar (propertize "▎" 'font-lock-face
                          (intern (format "walkthrough-%s-bar" severity))))
         ;; The lines below the heading: what was agreed, then the user's
         ;; reply last.
         (lines
          (concat
           (walkthrough--indent (walkthrough--render-markdown (alist-get 'body finding))
                                "  ")
           (when-let* ((failure (alist-get 'failure_scenario finding)))
             (walkthrough--indent
              (walkthrough--render-markdown (concat "Failure: " failure)) "  "))
           (when meta
             (format "  %s\n" (string-join meta " · ")))
           (mapconcat (lambda (pair) (format "  %s: %s\n" (car pair) (cdr pair)))
                      extra "")
           (when-let* ((outcome (alist-get 'outcome finding)))
             (walkthrough--indent
              (propertize (concat "⊙ Outcome  " (string-trim outcome) "\n")
                          'font-lock-face 'walkthrough-outcome)
              "  "))
           (when-let* ((design (alist-get 'design_note finding)))
             (walkthrough--indent
              (propertize (format "⊙ Design  %s\n" design)
                          'font-lock-face 'walkthrough-outcome)
              "  "))
           (when-let* ((reply (alist-get 'reply finding)))
             (walkthrough--indent
              (propertize (concat "▶ " (string-trim-right reply) "\n")
                          'font-lock-face 'walkthrough-reply)
              "  "))))
         (text
          (mapconcat
           (lambda (line) (concat bar line "\n"))
           (cons (concat
                  "◆ "
                  (propertize (concat (upcase severity)
                                      (when-let* ((type (alist-get 'type finding)))
                                        (concat " " (upcase type))))
                              'font-lock-face (intern (format "walkthrough-%s" severity)))
                  "  " (propertize (alist-get 'title finding) 'font-lock-face 'bold)
                  (if state (format "  [%s]" state) "")
                  (if (alist-get 'thread finding) "  · thread" "")
                  (if note (propertize (format "  (%s)" note) 'font-lock-face 'italic) ""))
                 (split-string (string-remove-suffix "\n" lines) "\n"))
           "")))
    ;; Wrapped lines keep the bar, so the block's extent stays visible.
    (put-text-property 0 (length text) 'wrap-prefix
                       (walkthrough--display-string (concat bar "  "))
                       text)
    (add-face-text-property 0 (length text) 'walkthrough-finding t text)
    (when (equal state "sent")
      (add-face-text-property 0 (length text) 'walkthrough-sent nil text))
    ;; `add-face-text-property' sets `face'; Magit buffers keep only
    ;; `font-lock-face', so move it there, merged with what is there.
    (let ((pos 0))
      (while (< pos (length text))
        (let ((next (next-property-change pos text (length text))))
          (when-let* ((face (get-text-property pos 'face text)))
            (put-text-property pos next 'font-lock-face
                               (delete-dups
                                (flatten-tree (list (get-text-property pos 'font-lock-face text)
                                                    face)))
                               text))
          (setq pos next))))
    (remove-text-properties 0 (length text) '(face nil) text)
    text))

(defun walkthrough--display-string (text)
  "Return TEXT with `font-lock-face' turned into `face', for an overlay."
  (let ((text (copy-sequence text)) (pos 0))
    (while (< pos (length text))
      (let ((next (next-single-property-change pos 'font-lock-face text (length text))))
        (when-let* ((face (get-text-property pos 'font-lock-face text)))
          (put-text-property pos next 'face face text))
        (setq pos next)))
    text))

(defun walkthrough--insert-finding (finding &optional note)
  "Insert FINDING as a section of its own, with NOTE on its first line."
  (let ((id (alist-get 'id finding)))
    (magit-insert-section (walkthrough-finding id)
      (insert (propertize (walkthrough--finding-block finding note)
                          'walkthrough-finding (list id)
                          'keymap walkthrough-finding-map)))))

(defun walkthrough--line-in-hunk-p (hunk line side)
  "Return non-nil when HUNK (a parsed hunk) shows LINE on SIDE."
  (pcase-let ((`(,start . ,length)
               (if (equal side "old")
                   (cons (plist-get hunk :old-start) (plist-get hunk :old-length))
                 (cons (plist-get hunk :start) (plist-get hunk :length)))))
    (and (> length 0) (<= start line (+ start length -1)))))

(defun walkthrough--shown-hunks (step diff)
  "Return an alist from file names to the hunks of DIFF that STEP shows."
  (let ((entries (delq nil (mapcar #'walkthrough--entry (alist-get 'files step))))
        shown)
    (pcase-dolist (`(,name . ,ranges) entries)
      (when-let* ((file (walkthrough--diff-file diff name)))
        (let ((hunks (if (and ranges (not (assoc name (seq-remove #'cdr entries))))
                         (seq-filter (lambda (hunk)
                                       (seq-some (lambda (range)
                                                   (walkthrough--hunk-overlaps-p hunk range))
                                                 ranges))
                                     (plist-get file :hunks))
                       (plist-get file :hunks))))
          (setf (alist-get name shown nil nil #'equal)
                (delete-dups (append (alist-get name shown nil nil #'equal) hunks))))))
    shown))

(defun walkthrough--anchor-line (finding)
  "Return (FILE LINE SIDE) of FINDING's anchor, or nil.
LINE is the last anchored line, below which the finding is drawn."
  (when-let* ((anchor (alist-get 'anchor finding)))
    (list (alist-get 'file anchor)
          (or (alist-get 'end_line anchor) (alist-get 'line anchor))
          (or (alist-get 'side anchor) "new"))))

(defun walkthrough--placed-p (finding shown)
  "Return non-nil when FINDING's anchor is in a hunk of SHOWN."
  (pcase (walkthrough--anchor-line finding)
    (`(,file ,line ,side)
     (seq-some (lambda (hunk) (walkthrough--line-in-hunk-p hunk line side))
               (alist-get file shown nil nil #'equal)))))

(defun walkthrough--hunk-line-position (hunk line side)
  "Return the position of LINE on SIDE in the washed HUNK section, or nil."
  (save-excursion
    (goto-char (oref hunk content))
    (let ((new (car (oref hunk to-range)))
          (old (car (oref hunk from-range)))
          found)
      (while (and (not found) (< (point) (oref hunk end)))
        (pcase (char-after)
          (?\s (when (if (equal side "old") (= old line) (= new line))
                 (setq found (point)))
               (cl-incf new) (cl-incf old))
          (?+ (when (and (not (equal side "old")) (= new line))
                (setq found (point)))
              (cl-incf new))
          (?- (when (and (equal side "old") (= old line))
                (setq found (point)))
              (cl-incf old)))
        (forward-line 1))
      found)))

(defun walkthrough--draw-anchored (findings diff-section)
  "Draw anchored FINDINGS below their lines in DIFF-SECTION's hunks."
  (let ((at (make-hash-table :test #'eql)))
    (magit-map-sections
     (lambda (section)
       (when (magit-section-match 'hunk section)
         (let ((file (oref (oref section parent) value)))
           (dolist (finding findings)
             (pcase (walkthrough--anchor-line finding)
               ((and `(,name ,line ,side) (guard (equal name file)))
                (when-let* ((pos (walkthrough--hunk-line-position section line side)))
                  (push finding (gethash pos at)))))))))
     diff-section)
    (maphash
     (lambda (pos found)
       (let* ((found (nreverse found))
              (end (save-excursion (goto-char pos) (min (point-max) (1+ (line-end-position)))))
              (ov (make-overlay pos end nil t nil)))
         (overlay-put ov 'walkthrough t)
         (overlay-put ov 'walkthrough-finding (mapcar (lambda (f) (alist-get 'id f)) found))
         (overlay-put ov 'keymap walkthrough-finding-map)
         (overlay-put ov 'after-string
                      (walkthrough--display-string
                       (mapconcat #'walkthrough--finding-block found "")))))
     at)))

;;; The buffer

(defvar-local walkthrough--file nil
  "The walkthrough file the current buffer shows.")

(defvar-local walkthrough--data nil
  "The walkthrough as the last refresh read it from `walkthrough--file'.")

(defvar-local walkthrough--header-line nil
  "The text `walkthrough--update-header-line' last put in the header line.")

(defvar-keymap walkthrough-mode-map
  :doc "Keymap for `walkthrough-mode'."
  "n" #'walkthrough-next
  "p" #'walkthrough-previous
  "N" #'walkthrough-next-step
  "P" #'walkthrough-previous-step)

(define-derived-mode walkthrough-mode magit-diff-mode "Walkthrough"
  "Mode for reading an agent's walkthrough of a branch.

The buffer is a Magit diff of the walkthrough's two commits, arranged in
the walkthrough's steps; diff commands work as in any other diff buffer.

\\{walkthrough-mode-map}"
  (add-to-invisibility-spec 'markdown-markup)
  ;; Explanations and findings are prose, often longer than the window is
  ;; wide; wrapping them is what makes them readable at all.
  (visual-line-mode 1)
  (when (and walkthrough-body-width (require 'olivetti nil t))
    (setq-local olivetti-body-width walkthrough-body-width)
    (olivetti-mode 1))
  (add-hook 'post-command-hook #'walkthrough--update-header-line nil t)
  (add-hook 'post-command-hook #'walkthrough--fontify-step-at-point nil t)
  (add-hook 'magit-refresh-buffer-hook #'walkthrough--fontify-step-at-point nil t))

(with-eval-after-load 'magit-mode
  (add-to-list 'magit-xref-modes 'walkthrough-mode))

(cl-defmethod magit-buffer-value (&context (major-mode walkthrough-mode))
  "Identify a walkthrough buffer by its file, not by its range."
  walkthrough--file)

(defun walkthrough--check-commits (data file)
  "Signal a `user-error' when the commits of DATA (read from FILE) are gone."
  (unless (and (magit-git-success "cat-file" "-e"
                                  (concat (alist-get 'base data) "^{commit}"))
               (magit-git-success "cat-file" "-e"
                                  (concat (alist-get 'head data) "^{commit}")))
    (user-error "The commits of walkthrough %s are gone; re-run %s"
                (file-name-nondirectory file)
                (cond ((walkthrough--plan-p data) "the hand-off it answers")
                      ((walkthrough--code-p data)
                       (concat "/project-" (walkthrough--kind data)))
                      (t (concat "/walkthrough on " (alist-get 'branch data)))))))

(defun walkthrough--diff-args (&optional args)
  "Return diff ARGS, or the default diff arguments, without --stat.
A diffstat per step would repeat itself; each step shows its own files."
  (seq-remove (lambda (arg) (member arg '("--stat" "--no-index")))
              (or args (car (magit-diff-arguments 'magit-diff-mode)))))

(defun walkthrough-open (file)
  "Show the walkthrough in FILE and return its buffer."
  (interactive (list (walkthrough--read-installed)))
  (let* ((data (walkthrough--read file))
         (repo (alist-get 'repo data))
         (default-directory (if (and repo (file-directory-p repo))
                                (file-name-as-directory repo)
                              default-directory)))
    (walkthrough--check-commits data file)
    (magit-setup-buffer #'walkthrough-mode t
      (walkthrough--file file)
      (magit-buffer-diff-range (format "%s..%s" (alist-get 'base data)
                                       (alist-get 'head data)))
      (magit-buffer-diff-typearg nil)
      (magit-buffer-diff-type 'committed)
      (magit-buffer-diff-args (walkthrough--diff-args))
      (magit-buffer-diff-files nil)
      (magit-buffer-diff-files-suspended nil))))

(defun walkthrough--branch-moved (data)
  "Return the branch tip of DATA when it is no longer DATA's head."
  (when-let* ((tip (magit-rev-parse "--verify" "--quiet"
                                    (concat "refs/heads/" (alist-get 'branch data)))))
    (unless (equal tip (alist-get 'head data))
      tip)))

(defun walkthrough--insert-moved (data)
  "Insert a warning when `HEAD' is no longer the one commit DATA is about."
  (when-let* ((now (magit-rev-parse "HEAD"))
              ((not (equal now (alist-get 'head data)))))
    (insert (propertize (format "The repository has moved since (HEAD is now %s).\n"
                                (magit-rev-abbrev now))
                        'font-lock-face 'warning))))

(defun walkthrough--insert-intro (data)
  "Insert the walkthrough's title and notices about DATA."
  (magit-insert-section (walkthrough-intro)
    (magit-insert-heading (alist-get 'title data))
    (cond
     ((walkthrough--plan-p data)
      (insert (format "Plan at %s on %s, in %d steps.\n"
                      (magit-rev-abbrev (alist-get 'head data))
                      (alist-get 'branch data)
                      (length (alist-get 'steps data)))
              "Nothing is changed until \"go\" is sent for the steps you approve.\n")
      (walkthrough--insert-moved data)
      (when (walkthrough--plan-sent-p data)
        (insert "Sent.\n")))
     ((walkthrough--code-p data)
      (insert (format "Code at %s%s, in %d steps.\n"
                      (magit-rev-abbrev (alist-get 'head data))
                      (if-let* ((area (alist-get 'area data))) (concat " in " area) "")
                      (length (alist-get 'steps data))))
      (walkthrough--insert-moved data)
      (unless (seq-empty-p (alist-get 'skipped data))
        (insert "Not covered:\n"
                (mapconcat (lambda (s) (concat "- " s "\n")) (alist-get 'skipped data) ""))))
     (t
      (insert (format "Changes in %s..%s on %s, in %d steps.\n"
                      (magit-rev-abbrev (alist-get 'base data))
                      (magit-rev-abbrev (alist-get 'head data))
                      (alist-get 'branch data)
                      (length (alist-get 'steps data))))
      (when-let* ((tip (walkthrough--branch-moved data)))
        (insert (propertize
                 (format "Branch %s has moved since this walkthrough (now at %s).\n"
                         (alist-get 'branch data) (magit-rev-abbrev tip))
                 'font-lock-face 'warning)))))
    ;; A tour and a plan have no findings by design, so saying so tells
    ;; nothing.
    (when (and (not (member (walkthrough--kind data) '("tour" "plan")))
               (seq-every-p (lambda (step) (seq-empty-p (alist-get 'findings step)))
                            (alist-get 'steps data)))
      (insert "No findings.\n"))
    (insert "\n")))

(defun walkthrough--diff-file (diff name)
  "Return the file plist called NAME in DIFF."
  (seq-find (lambda (f) (equal (plist-get f :file) name)) diff))

(defun walkthrough--drop-hunks (beg end ranged)
  "Drop the hunks between BEG and END that no range in RANGED overlaps.
RANGED maps file names to their ranges; other files are kept whole.  A
file left with no hunks is dropped entirely."
  (dolist (file (reverse (walkthrough--parse-diff-region beg end)))
    (when-let* ((ranges (cdr (assoc (plist-get file :file) ranged))))
      (let* ((hunks (plist-get file :hunks))
             (kept (seq-filter (lambda (hunk)
                                 (seq-some (lambda (range)
                                             (walkthrough--hunk-overlaps-p hunk range))
                                           ranges))
                               hunks)))
        (if (null kept)
            (delete-region (plist-get file :beg) (plist-get file :end))
          (dolist (hunk (reverse hunks))
            (unless (memq hunk kept)
              (delete-region (plist-get hunk :beg) (plist-get hunk :end)))))))))

(defun walkthrough--insert-step-diff (step diff args)
  "Insert and wash the diff of STEP's files.
DIFF is the parsed diff of the whole range and ARGS the diff arguments.
Files owned by line ranges keep only the hunks overlapping them; the
raw text is cut before Magit washes it, so its sections stay sound."
  (let* ((entries (delq nil (mapcar #'walkthrough--entry (alist-get 'files step))))
         (whole (mapcar #'car (seq-remove #'cdr entries)))
         (ranged (seq-remove (lambda (e) (member (car e) whole))
                             (seq-filter #'cdr entries)))
         ;; A renamed file is only seen as a rename with both of its names.
         (paths (delete-dups
                 (mapcan (lambda (entry)
                           (let ((file (walkthrough--diff-file diff (car entry))))
                             (delq nil (list (car entry) (plist-get file :old)))))
                         entries)))
         (git-args (list "diff" magit-buffer-diff-range "-p" "--no-prefix"
                         args "--" paths)))
    (if (null ranged)
        (magit-git-wash #'magit-diff-wash-diffs git-args)
      (let ((beg (point)))
        (magit-git-insert git-args)
        (walkthrough--drop-hunks beg (point) ranged)
        (if (= (point) beg)
            (magit-cancel-section)
          (unless (bolp)
            (insert "\n"))
          (let ((end (point-marker)))
            (set-marker-insertion-type end t)
            (save-restriction
              (narrow-to-region beg end)
              (goto-char beg)
              (magit-diff-wash-diffs (flatten-tree git-args)))
            (goto-char end)
            (set-marker end nil)))))))

(defconst walkthrough--diff-line-faces
  '(magit-diff-added magit-diff-added-highlight
    magit-diff-removed magit-diff-removed-highlight
    magit-diff-context magit-diff-context-highlight)
  "The faces Magit paints the body lines of a hunk with.")

(defun walkthrough--diff-line-face (pos)
  "Return the diff face of the hunk body line that starts at POS.
That is the face Magit painted the line with, which differs while its
hunk is highlighted.  A line that is not painted yet gets the face its
sign column stands for."
  (or (seq-find (lambda (face) (memq face walkthrough--diff-line-faces))
                (ensure-list (get-text-property pos 'font-lock-face)))
      (pcase (char-after pos)
        (?+ 'magit-diff-added)
        (?- 'magit-diff-removed)
        (_ 'magit-diff-context))))

(defun walkthrough--wrap-prefix-region (beg end)
  "Give the hunk body lines between BEG and END their `wrap-prefix'.
A long code line is wrapped, and its continuation would start in the
sign column, where it reads as a line of its own.  The prefix puts a
dim \"↪\" in the sign column and indents the continuation four columns
deeper than the line itself.  It carries the line's diff face, so the
line's background continues under it.  Hunk and file headings get no
prefix."
  (save-excursion
    (goto-char beg)
    (with-silent-modifications
      (while (< (point) end)
        (let ((section (get-text-property (point) 'magit-section))
              (bol (point)))
          (when (and section
                     (magit-section-match 'hunk section)
                     (oref section content)
                     (>= bol (oref section content)))
            (let ((face (walkthrough--diff-line-face bol))
                  (indentation (progn
                                 (forward-char 1)
                                 (skip-chars-forward " \t" (line-end-position))
                                 (1- (current-column)))))
              (put-text-property
               bol (min (point-max) (1+ (line-end-position)))
               'wrap-prefix
               (concat (propertize "↪" 'face (list 'shadow face))
                       (propertize (make-string (+ indentation 4) ?\s)
                                   'face face))))))
        (forward-line 1)))))

;; Magit paints a hunk's lines again when the hunk becomes current and when
;; it stops being current, each time with other faces.  The prefix is a
;; string in a property, which that leaves alone, so its background would
;; stand out on the highlighted hunk.
(cl-defmethod magit-section-paint :after ((section magit-hunk-section) _highlight)
  "Rebuild the wrap prefixes of hunk SECTION in a walkthrough buffer."
  (when (derived-mode-p 'walkthrough-mode)
    (walkthrough--wrap-prefix-region (oref section start) (oref section end))))

(defun walkthrough--findings-noun (count)
  "Return \"COUNT findings\", or \"1 finding\" when COUNT is 1."
  (format "%d finding%s" count (if (= count 1) "" "s")))

(defun walkthrough--finding-count (findings)
  "Return \"K findings (J SEVERITY)\" for FINDINGS, or nil when there are none.
SEVERITY is the highest one present and J how many have it."
  (when-let* ((severity (seq-find (lambda (severity)
                                    (seq-some (lambda (f) (equal (alist-get 'severity f) severity))
                                              findings))
                                  '("high" "medium" "low"))))
    (format "%s (%d %s)"
            (walkthrough--findings-noun (length findings))
            (seq-count (lambda (f) (equal (alist-get 'severity f) severity)) findings)
            severity)))

;; A step's diff has no heading, so Magit would highlight all of it with
;; `magit-section-highlight', and that overlay hides the faces of its added
;; and removed lines.  It hands the highlight to its files instead.
(defclass walkthrough-diff (magit-section) ()
  "The diff of one walkthrough step.")

(cl-defmethod magit-section-highlight ((section walkthrough-diff))
  "Highlight the files of SECTION rather than SECTION itself."
  (mapc #'magit-section-highlight (oref section children)))

(defun walkthrough--step-number (index)
  "Return (NUMBER . COUNT) for the step at INDEX of the current walkthrough.
NUMBER counts from 1.  A design step is not counted, and for one the
value is nil."
  (let ((steps (alist-get 'steps walkthrough--data)))
    (unless (walkthrough--design-p (elt steps index))
      (cons (- (1+ index)
               (seq-count #'walkthrough--design-p (seq-take steps index)))
            (seq-count (lambda (step) (not (walkthrough--design-p step))) steps)))))

(defun walkthrough--design-title (step)
  "Return the title of design STEP, or nil when it only says \"Design\".
A design step is headed \"Design\" already."
  (let ((title (alist-get 'title step)))
    (unless (string-equal-ignore-case (string-trim title) "Design")
      title)))

(defun walkthrough--insert-explanation (step)
  "Insert the explanation of STEP at point, with its diagrams."
  (let ((start (point))
        (explanation (alist-get 'explanation step)))
    (insert (walkthrough--render-markdown explanation))
    (walkthrough--decorate-diagrams start explanation)))

(defun walkthrough--insert-step (step index diff args)
  "Insert STEP, the one at INDEX, with DIFF and diff ARGS.
Its heading starts with \"Step N/M\", or is \"Design\" for a design
step, which the numbers leave out."
  ;; Selective, so a step highlights its parts one by one.  Otherwise its
  ;; first child decides, and a finding first covers the whole step.
  (magit-insert-section (walkthrough-step index nil :selective-highlight t)
    (magit-insert-heading
      (pcase (walkthrough--step-number index)
        (`(,number . ,count)
         (concat (propertize (format "Step %d/%d  " number count)
                             'font-lock-face 'magit-dimmed)
                 (propertize (alist-get 'title step)
                             'font-lock-face 'magit-section-heading)))
        (_ (if-let* ((title (walkthrough--design-title step)))
               (concat (propertize "Design  " 'font-lock-face 'magit-dimmed)
                       (propertize title 'font-lock-face 'magit-section-heading))
             (propertize "Design" 'font-lock-face 'magit-section-heading))))
      (when-let* ((found (walkthrough--finding-count
                          (append (alist-get 'findings step) nil))))
        (propertize (concat "  " found) 'font-lock-face 'magit-dimmed)))
    (walkthrough--insert-explanation step)
    (insert "\n")
    (let* ((code (walkthrough--code-p walkthrough--data))
           (commit (alist-get 'head walkthrough--data))
           (shown (if code
                      (walkthrough--code-shown step commit)
                    (walkthrough--shown-hunks step diff)))
           (findings (append (alist-get 'findings step) nil))
           (placed (seq-filter (lambda (f) (walkthrough--placed-p f shown)) findings)))
      ;; Findings without a line to sit under come first, in their order.
      (dolist (finding findings)
        (unless (memq finding placed)
          (walkthrough--insert-finding
           finding
           (pcase (walkthrough--anchor-line finding)
             (`(,file ,line ,_) (format "not placed: %s:%d" file line))))))
      (when (seq-difference findings placed)
        (insert "\n"))
      ;; Its own section, because an empty diff cancels the section it is
      ;; inserted into and would take the step's heading with it.
      (let ((diff-section (magit-insert-section (walkthrough-diff index)
                            (if code
                                (walkthrough--insert-code-diff step commit)
                              (walkthrough--insert-step-diff step diff args)))))
        ;; Before the findings, which bring a prefix of their own.
        ;; A cancelled section has no end.
        (when (and diff-section (oref diff-section end))
          (walkthrough--wrap-prefix-region (oref diff-section start)
                                           (oref diff-section end)))
        (when (and placed diff-section)
          (walkthrough--draw-anchored placed diff-section))))
    (insert "\n")))

(defun walkthrough--insert-plan-step (step index count)
  "Insert plan STEP, number INDEX of COUNT.
Below the heading come a line naming the review items the step answers,
its explanation and a line naming the paths it will touch.  There is no
diff, since nothing is changed yet.  The heading ends with the step's
mark and carries the keys of `walkthrough-plan-step-map'."
  (let ((section
         (magit-insert-section (walkthrough-step index nil :selective-highlight t)
           (magit-insert-heading
             (propertize (format "Step %d/%d  " (1+ index) count)
                         'font-lock-face 'magit-dimmed)
             (propertize (alist-get 'title step)
                         'font-lock-face 'magit-section-heading)
             (if-let* ((state (alist-get 'state step)))
                 (format "  [%s]" state)
               ""))
           ;; One line, which `walkthrough--explanation-bounds' skips.
           (insert (propertize (format "Items: %s\n"
                                       (string-join (append (alist-get 'items step) nil)
                                                    ", "))
                               'font-lock-face 'magit-dimmed))
           (walkthrough--insert-explanation step)
           (insert (propertize (if-let* ((touches (append (alist-get 'touches step) nil)))
                                   (format "Touches: %s\n" (string-join touches ", "))
                                 "Touches nothing\n")
                               'font-lock-face 'magit-dimmed))
           (insert "\n"))))
    ;; Magit gives a finished section's heading a keymap of its own, so
    ;; the step's keys are put in front of that one afterwards.
    (put-text-property (oref section start) (oref section content)
                       'keymap (make-composed-keymap
                                (list walkthrough-plan-step-map
                                      magit-section-heading-map)))))

(defun walkthrough-refresh-buffer ()
  "Refresh the current walkthrough buffer from its file."
  (let ((data (walkthrough--read walkthrough--file)))
    (walkthrough--check-commits data walkthrough--file)
    (setq walkthrough--data data)
    (setq magit-buffer-diff-range-oids (magit-hash-range magit-buffer-diff-range))
    (remove-overlays (point-min) (point-max) 'walkthrough t)
    (let* ((args (walkthrough--diff-args magit-buffer-diff-args))
           (steps (alist-get 'steps data))
           (walkthrough--code-cache (make-hash-table :test #'equal))
           (diff (unless (walkthrough--code-p data)
                   (walkthrough--parse-diff (alist-get 'base data)
                                            (alist-get 'head data) args))))
      (magit-insert-section (diffbuf)
        (walkthrough--insert-intro data)
        (seq-do-indexed (lambda (step index)
                          (if (walkthrough--plan-p data)
                              (walkthrough--insert-plan-step step index (length steps))
                            (walkthrough--insert-step step index diff args)))
                        steps))))
  ;; The refresh may have reset the header line, so set it again.
  (setq walkthrough--header-line nil)
  (walkthrough--update-header-line)
  (walkthrough-redraw-comments))

(defun walkthrough--step-section-at-point ()
  "Return the section of the step that contains point, or nil."
  (let ((section (magit-current-section)))
    (while (and section (not (magit-section-match 'walkthrough-step section)))
      (setq section (oref section parent)))
    section))

(defun walkthrough--step (section)
  "Return the step that the step SECTION shows."
  (elt (alist-get 'steps walkthrough--data) (oref section value)))

(defun walkthrough--step-at-point ()
  "Return the index of the step whose section contains point, or nil."
  (when-let* ((section (walkthrough--step-section-at-point)))
    (oref section value)))

(defvar-local walkthrough--fontified-step nil
  "The step section `walkthrough--fontify-step-at-point' last fontified.")

(defun walkthrough--fontify-step-at-point ()
  "Fontify the hunks of the step at point.
With `magit-diff-fontify-hunk' t, Magit fontifies a hunk once it becomes
current, and a refresh drops that again.  A step is read as a whole, but
point is often on its explanation, on a finding or on one of several hunks,
which would leave the rest of its code plain.  Marking or replying to a
finding refreshes, which would strip the step of its syntax faces too.  So
this runs after every command and after every refresh."
  (when-let* (((eq magit-diff-fontify-hunk t))
              (step (walkthrough--step-section-at-point))
              ;; After every command, so only work when the step changes.  A
              ;; refresh builds new sections, which never match the old one.
              ((not (eq step walkthrough--fontified-step))))
    (setq walkthrough--fontified-step step)
    (magit-map-sections (lambda (section)
                          ;; What Magit does to a hunk that becomes current.
                          (when (magit-section-match 'hunk section)
                            (magit-section--refine section)))
                        step)))

(defun walkthrough--update-header-line ()
  "Name the walkthrough, and the step point is in, in the header line."
  (let* ((plan (walkthrough--plan-p walkthrough--data))
         (title (format "%s: %s"
                        (pcase (walkthrough--kind walkthrough--data)
                          ("tour" "Tour") ("audit" "Audit") ("plan" "Plan")
                          (_ "Walkthrough"))
                        (alist-get 'title walkthrough--data)))
         (steps (alist-get 'steps walkthrough--data))
         (index (walkthrough--step-at-point))
         (line (if-let* ((step (and index (elt steps index))))
                   (pcase (and (not plan) (walkthrough--step-number index))
                     ((and 'nil (guard (not plan)))
                      ;; A design step is named, not numbered, and has
                      ;; findings only by exception.
                      (concat title " — Design"
                              (when-let* ((own (walkthrough--design-title step)))
                                (concat ": " own))
                              (when-let* ((findings (alist-get 'findings step))
                                          ((not (seq-empty-p findings))))
                                (concat " · " (walkthrough--findings-noun
                                               (length findings))))))
                     (number
                      (format "%s — Step %d/%d: %s%s"
                              title
                              (if plan (1+ index) (car number))
                              (if plan (length steps) (cdr number))
                              (alist-get 'title step)
                              ;; A plan step has a mark where others have findings.
                              (if plan
                                  (if-let* ((state (alist-get 'state step)))
                                      (concat " · " state)
                                    "")
                                (concat " · "
                                        (walkthrough--findings-noun
                                         (length (alist-get 'findings step))))))))
                 title)))
    ;; After every command, so only touch it when it changes.
    (unless (equal line walkthrough--header-line)
      (setq walkthrough--header-line line)
      (magit-set-header-line-format line))))

;;; Comments on steps

(defcustom walkthrough-comments-function nil
  "Function that returns the review comments to draw on the steps.
Called in a walkthrough buffer with the buffer's range label (see
`walkthrough-diff-label').  It returns the review comments on that range
that are about a step or a passage of its explanation, pending and sent,
each a plist with :text, :sent and the target's keys :step :steps
:number :count :title :files and :quote (nil for a comment on the step
as a whole).  A comment
that has an :outcome, what a discussion about it agreed, is drawn with
it.  When nil, no such comments are drawn."
  :type '(choice (const :tag "No comments" nil) function))

(defun walkthrough--passage-end (section quote)
  "Return the end of QUOTE in the explanation of the step SECTION, or nil."
  (pcase-let ((`(,start . ,end) (walkthrough--explanation-bounds section)))
    (when-let* ((at (string-search quote (buffer-substring-no-properties start end))))
      (+ start at (length quote)))))

(defun walkthrough--section-titled (title sections)
  "Return the first of the step SECTIONS whose step is titled TITLE, or nil."
  (seq-find (lambda (section)
              (equal (alist-get 'title (walkthrough--step section)) title))
            sections))

(defun walkthrough--comment-place (comment sections)
  "Return (SECTION . POS) for COMMENT, or nil when it matches nothing.
SECTIONS are the step sections, in order.  SECTION is the step COMMENT
is placed on and POS a position on the line below which it is drawn.
A passage is looked for in the step with COMMENT's title first, then in
the step with its number, so a quote that several steps share stays in
its own even when a re-run reorders the steps."
  (let ((titled (walkthrough--section-titled (plist-get comment :title) sections)))
    (if-let* ((quote (plist-get comment :quote)))
        (seq-some (lambda (section)
                    (when-let* ((end (walkthrough--passage-end section quote)))
                      (cons section (1- end))))
                  (let ((step (plist-get comment :step)))
                    (delq nil (append (list titled
                                            (and (integerp step) (> step 0)
                                                 (nth (1- step) sections)))
                                      sections))))
      (when titled
        (cons titled (oref titled start))))))

(defun walkthrough--comment-line (comment &optional note)
  "Return COMMENT as a line to show below what it is about.
NOTE, when non-nil, follows its text in parentheses.  A comment with an
:outcome gets a second line that shows it, with the same indentation."
  (let ((sent (plist-get comment :sent)))
    (concat
     (propertize (concat "\n    ▶ " (plist-get comment :text)
                         (if note (format " (%s)" note) "")
                         (if sent " (sent)" ""))
                 'face (if sent 'walkthrough-review-sent 'walkthrough-review-comment))
     (when-let* ((outcome (plist-get comment :outcome)))
       ;; One paragraph, kept on the one line.
       (propertize (concat "\n    ⊙ "
                           (replace-regexp-in-string "[ \t]*\n[ \t]*" " "
                                                     (string-trim outcome)))
                   'face 'walkthrough-outcome)))))

(defun walkthrough--comment-step-name (comment)
  "Return what the step headings called the step COMMENT is on.
That is \"step N\" with the number its heading showed, or \"Design\" for
a design step.  A comment from before targets carried that number is
named by its step's place among the steps."
  (cond ((not (plist-member comment :number))
         (format "step %s" (plist-get comment :step)))
        ((plist-get comment :number)
         (format "step %s" (plist-get comment :number)))
        (t "Design")))

(defun walkthrough--comment-count (count)
  "Return the note of COUNT review comments for a step heading."
  (propertize (format "  [%d review comment%s]" count (if (= count 1) "" "s"))
              'face 'walkthrough-review-comment))

(defun walkthrough-redraw-comments ()
  "Draw the review comments on the current walkthrough's steps again.
The comments come from `walkthrough-comments-function'.  A refresh draws
them too; this redraws them alone, after one was added, sent or
discarded.  Outside a walkthrough buffer it does nothing."
  (remove-overlays (point-min) (point-max) 'walkthrough-comments t)
  (when-let* (((derived-mode-p 'walkthrough-mode))
              walkthrough-comments-function
              (label (walkthrough-diff-label))
              (comments (funcall walkthrough-comments-function label)))
    (let* ((sections (mapcar #'magit-section-at (walkthrough--starts 'walkthrough-step)))
           (eol (lambda (pos) (save-excursion (goto-char pos) (line-end-position))))
           ;; Each as (COMMENT SECTION . POS).
           (placed (delq nil (mapcar (lambda (comment)
                                       (when-let* ((place (walkthrough--comment-place
                                                           comment sections)))
                                         (cons comment place)))
                                     comments)))
           ;; Line ends mapped to what is drawn there, last first.
           lines)
      ;; A heading's count comes before the comments drawn below it.
      (dolist (section sections)
        (let ((count (seq-count (lambda (place) (eq (cadr place) section)) placed)))
          (when (> count 0)
            (push (walkthrough--comment-count count)
                  (alist-get (funcall eol (oref section start)) lines)))))
      (pcase-dolist (`(,comment ,_ . ,pos) placed)
        (push (walkthrough--comment-line comment) (alist-get (funcall eol pos) lines)))
      ;; The rest are listed below the intro's last line, never dropped.
      (when-let* ((lost (seq-remove (lambda (comment) (assq comment placed)) comments))
                  (intro (magit-section-at (car (walkthrough--starts 'walkthrough-intro))))
                  (below (save-excursion (goto-char (oref intro end))
                                         (line-end-position -1))))
        (dolist (comment lost)
          (push (walkthrough--comment-line
                 comment (format "not placed: %s, %s"
                                 (walkthrough--comment-step-name comment)
                                 (plist-get comment :title)))
                (alist-get below lines))))
      (pcase-dolist (`(,pos . ,found) lines)
        (let ((ov (make-overlay pos pos)))
          (overlay-put ov 'walkthrough t)
          (overlay-put ov 'walkthrough-comments t)
          (overlay-put ov 'after-string (apply #'concat (reverse found))))))))

;;; Moving around

(defun walkthrough--starts (type)
  "Return the start positions of the sections of TYPE, in order."
  (let (starts)
    (magit-map-sections (lambda (section)
                          (when (magit-section-match type section)
                            (push (oref section start) starts))))
    (sort starts #'<)))

(defun walkthrough--goto-top (pos)
  "Move to POS and, when the buffer is shown, put its line at the window top."
  (goto-char pos)
  (when (eq (window-buffer) (current-buffer))
    (set-window-start nil (line-beginning-position))))

(defun walkthrough--goto (pos)
  "Move to POS, scrolling only when the window does not show it.
When the buffer is shown in the selected window and POS is outside what
the window shows, POS's line is put three lines below the window top,
so some of what precedes it stays in view.  A position that is already
visible leaves the window as it is."
  (let ((visible (and (eq (window-buffer) (current-buffer))
                      (pos-visible-in-window-p pos))))
    (goto-char pos)
    (when (and (eq (window-buffer) (current-buffer))
               (not visible))
      (recenter 3))))

(defun walkthrough--next-of (starts what)
  "Return the first of STARTS after point, or say there is no next WHAT."
  (or (seq-find (lambda (pos) (> pos (point))) starts)
      (user-error "No next %s" what)))

(defun walkthrough--previous-of (starts what)
  "Return the last of STARTS before point, or say there is no previous WHAT."
  (or (car (last (seq-filter (lambda (pos) (< pos (point))) starts)))
      (user-error "No previous %s" what)))

(defun walkthrough-next-step ()
  "Move to the heading of the next step and put it at the window top."
  (interactive)
  (walkthrough--goto-top
   (walkthrough--next-of (walkthrough--starts 'walkthrough-step) "step")))

(defun walkthrough-previous-step ()
  "Move to the heading of the previous step and put it at the window top."
  (interactive)
  (walkthrough--goto-top
   (walkthrough--previous-of (walkthrough--starts 'walkthrough-step) "step")))

(defun walkthrough--findings-at-point ()
  "Return the ids of the findings at point, or nil."
  (get-char-property (point) 'walkthrough-finding))

(defun walkthrough--stops ()
  "Return the positions of step headings and findings, in order."
  (sort (delete-dups
         (append (walkthrough--starts '(walkthrough-step walkthrough-finding))
                 (mapcar #'overlay-start
                         (seq-filter (lambda (ov) (overlay-get ov 'walkthrough-finding))
                                     (overlays-in (point-min) (point-max))))))
        #'<))

(defun walkthrough-next ()
  "Move to the next step heading or finding.
The window scrolls only when it does not show that place already."
  (interactive)
  (walkthrough--goto
   (walkthrough--next-of (walkthrough--stops) "step or finding")))

(defun walkthrough-previous ()
  "Move to the previous step heading or finding.
The window scrolls only when it does not show that place already."
  (interactive)
  (walkthrough--goto
   (walkthrough--previous-of (walkthrough--stops) "step or finding")))

;;; Comment targets

(defun walkthrough--comment-target (section quote)
  "Return the comment target of step SECTION with QUOTE."
  (let ((step (walkthrough--step section)))
    (list :step (1+ (oref section value))
          :steps (length (alist-get 'steps walkthrough--data))
          :number (car (walkthrough--step-number (oref section value)))
          :count (walkthrough--shown-count)
          :title (alist-get 'title step)
          :files (delq nil (mapcar (lambda (e) (car (walkthrough--entry e)))
                                   (alist-get 'files step)))
          :quote quote)))

(defun walkthrough--shown-count ()
  "Return the number of steps the step headings count.
That is every step but the design steps."
  (seq-count (lambda (step) (not (walkthrough--design-p step)))
             (alist-get 'steps walkthrough--data)))

(defun walkthrough--explanation-bounds (section)
  "Return (START . END) of the explanation of step SECTION.
The explanation is inserted first in the step's body, so it starts at
the body; in a plan it follows the one line that names the step's
items.  END is the end of its last line, before the newline."
  (let ((start (if (walkthrough--plan-p walkthrough--data)
                   (save-excursion
                     (goto-char (oref section content))
                     (forward-line 1)
                     (point))
                 (oref section content)))
        (explanation (alist-get 'explanation (walkthrough--step section))))
    (cons start (+ start (length (string-trim-right explanation))))))

(defconst walkthrough--list-item-regexp "\\`[ \t]*\\([-*+]\\|[0-9]+[.)]\\)[ \t]"
  "Regexp matching the first line of a Markdown list item.")

(defun walkthrough--passage (lines index)
  "Return the list item or paragraph of LINES that line INDEX is in.
A list item is its first line and the lines that continue it, without
its nested items.  A paragraph ends at a blank line or a list item.  A
Mermaid block is one passage, fences and blank lines included, since it
is shown as one image."
  (cl-flet ((blank-p (i) (string-blank-p (nth i lines)))
            (item-p (i) (string-match-p walkthrough--list-item-regexp (nth i lines))))
    (if-let* ((block (seq-find (lambda (block)
                                 (<= (plist-get block :line) (1+ index)
                                     (plist-get block :last)))
                               (walkthrough--mermaid-blocks
                                (string-join lines "\n")))))
        (string-trim-right
         (string-join (seq-subseq lines (1- (plist-get block :line))
                                  (plist-get block :last))
                      "\n"))
      (when (blank-p index)
        (user-error "No passage at point"))
      (let ((from index) (to index))
        (while (not (or (item-p from) (= from 0) (blank-p (1- from))))
          (cl-decf from))
        (while (not (or (= to (1- (length lines))) (blank-p (1+ to)) (item-p (1+ to))))
          (cl-incf to))
        (string-trim-right (string-join (seq-subseq lines from (1+ to)) "\n"))))))

(defun walkthrough--explanation-at (pos)
  "Return the section of the step whose explanation holds POS, or nil.
The newline that ends the explanation's last line counts as in it."
  (when-let* ((section (save-excursion
                         (goto-char pos)
                         (walkthrough--step-section-at-point))))
    (pcase-let ((`(,start . ,end) (walkthrough--explanation-bounds section)))
      (and (<= start pos end) section))))

(defun walkthrough--target-at-point ()
  "Return the comment target of the step heading or passage at point, or nil."
  (when-let* ((section (walkthrough--step-section-at-point)))
    (pcase-let ((`(,start . ,end) (walkthrough--explanation-bounds section)))
      (cond ((< (point) start) (walkthrough--comment-target section nil))
            ((<= (point) end)
             (walkthrough--comment-target
              section
              (walkthrough--passage
               (split-string (buffer-substring-no-properties start end) "\n")
               (- (line-number-at-pos) (line-number-at-pos start)))))))))

(defun walkthrough-comment-target ()
  "Return what a review comment at point would be about, or nil.
Point must be on a step heading or in a step's explanation; anywhere
else, findings, hunks, file headings and the intro included, the value
is nil.  Otherwise it is a plist: :step, the step's place among the
steps, from 1; :steps, how many steps there are; :number and :count, the
same two as the step headings show them, which leave a design step out,
so :number is nil on one; :title, the step's title; :files, the names
of the files it owns; and :quote, the passage commented on, or nil on
the heading, for a comment on the step as a whole.  A comment is placed
by :step and described to the user by :number.

The passage is the active region, which must lie within one step's
explanation; without one, it is the innermost list item at point, or
else the paragraph.  It is the explanation's Markdown source, hidden
markup included, with trailing whitespace trimmed.  On a Mermaid block,
shown as an image or not, it is the whole block.  A region with one
end outside the explanation, a region of only whitespace, or point on a
blank line between its blocks, signals a `user-error'."
  (if (use-region-p)
      (let ((first (walkthrough--explanation-at (region-beginning)))
            (last (walkthrough--explanation-at (1- (region-end)))))
        (cond ((and first (eq first last))
               (let ((quote (string-trim-right (buffer-substring-no-properties
                                                (region-beginning) (region-end)))))
                 (when (string-empty-p quote)
                   (user-error "No passage at point"))
                 (walkthrough--comment-target first quote)))
              ((or first last)
               (user-error "Region must stay within the explanation"))
              (t (walkthrough--target-at-point))))
    (walkthrough--target-at-point)))

;;; Marking findings

(defun walkthrough--finding-by-id (data id)
  "Return the finding ID in walkthrough DATA."
  (seq-some (lambda (step)
              (seq-find (lambda (f) (equal (alist-get 'id f) id))
                        (alist-get 'findings step)))
            (alist-get 'steps data)))

(defun walkthrough-finding-at-point-p ()
  "Return non-nil when point is on a finding."
  (and (walkthrough--findings-at-point) t))

(defun walkthrough--finding-for-command ()
  "Return the id of the finding a mark command acts on.
With several findings on the line, ask which."
  (let ((ids (or (walkthrough--findings-at-point)
                 (user-error "No finding at point"))))
    (if (null (cdr ids))
        (car ids)
      (let ((choices (mapcar (lambda (id)
                               (cons (alist-get 'title (walkthrough--finding-by-id
                                                        walkthrough--data id))
                                     id))
                             ids)))
        (cdr (assoc (completing-read "Finding: " choices nil t) choices))))))

(defun walkthrough--refresh-file-buffers (file)
  "Refresh every walkthrough buffer that shows FILE."
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (and (derived-mode-p 'walkthrough-mode)
                 (equal walkthrough--file file))
        (magit-refresh-buffer)))))

(defun walkthrough--mark (state allowed)
  "Set the finding at point to STATE when its state is in ALLOWED.
A sent finding takes a mark only when ALLOWED holds \"sent\", and is then
also made a follow-up, since it is marked again after its hand-off."
  (let* ((id (walkthrough--finding-for-command))
         ;; The file, not the buffer, is the truth: it may have changed.
         (current (alist-get 'state (walkthrough--finding-by-id
                                     (walkthrough--read walkthrough--file) id))))
    (cond ((member current allowed))
          ((equal current "sent")
           (user-error "That finding was already handed off"))
          (t
           (user-error "Cannot mark a %s finding %s" current (or state "unmarked"))))
    (walkthrough--update-finding
     walkthrough--file id
     (lambda (finding)
       (let ((marked (walkthrough--put finding 'state state)))
         (if (equal current "sent")
             (walkthrough--put marked 'follow_up t)
           marked))))
    (walkthrough--refresh-file-buffers walkthrough--file)))

(defun walkthrough-accept ()
  "Accept the finding at point: the next review hand-off sends it.
A finding that was already handed off is accepted again as a follow-up,
so the agent reads it as a continuation rather than a new finding."
  (interactive)
  (walkthrough--mark "accepted" '(nil "accepted" "dismissed" "sent")))

(defun walkthrough-accept-id (file id)
  "Accept finding ID of walkthrough FILE: the next review hand-off sends it.
Unlike `walkthrough-accept' this needs no point on the finding, so a
review hand-off can accept a finding it lists.  Signal a `user-error'
when FILE has no such finding or the finding was already handed off."
  (let ((finding (walkthrough--finding-by-id (walkthrough--read file) id)))
    (cond ((null finding)
           (user-error "No finding %s in %s" id file))
          ((equal (alist-get 'state finding) "sent")
           (user-error "That finding was already handed off")))
    (walkthrough--set-state file id "accepted")
    (walkthrough--refresh-file-buffers file)))

(defun walkthrough-dismiss ()
  "Dismiss the finding at point: it is never handed off."
  (interactive)
  (walkthrough--mark "dismissed" '(nil "accepted" "dismissed")))

(defun walkthrough-unmark ()
  "Remove the mark from the finding at point."
  (interactive)
  (walkthrough--mark nil '(nil "accepted" "dismissed")))

(defun walkthrough-read-reply ()
  "Read a reply to the finding at point, prefilled with its reply.
Return the finding's id and the reply, as a list."
  (let ((id (walkthrough--finding-for-command)))
    (list id (read-string "Reply: "
                          (alist-get 'reply (walkthrough--finding-by-id
                                             (walkthrough--read walkthrough--file)
                                             id))))))

(defun walkthrough-reply (id text)
  "Reply TEXT to finding ID, by default the finding at point.
The reply is kept with the finding and handed off with it once the
finding is accepted.  Replying marks nothing: the finding's state stays
as it is, and a sent finding is not handed off again until it is
accepted again.  Empty TEXT deletes the reply."
  (interactive (walkthrough-read-reply))
  (let ((text (string-trim text)))
    ;; Re-read, like the marks, so other changes to the file are kept.
    (walkthrough--update-finding
     walkthrough--file id
     (lambda (finding)
       (walkthrough--put finding 'reply (and (not (string-empty-p text)) text)))))
  (walkthrough--refresh-file-buffers walkthrough--file))

(defun walkthrough-set-outcome (file id outcome &optional note)
  "Record OUTCOME as what was agreed about finding ID of walkthrough FILE.
OUTCOME is one paragraph.  NOTE, when given, is the id of the design
note that holds a longer design and replaces the finding's; without
NOTE the finding keeps the note it has.  An empty OUTCOME removes the
outcome, and with it the design note.  No mark changes, so this works on
a finding in every state, and it needs no point on the finding.  Open
buffers of FILE are refreshed.  Signal a `user-error' when FILE has no
such finding."
  (let ((outcome (string-trim outcome))
        (note (and note (not (string-blank-p note)) (string-trim note))))
    (unless (walkthrough--finding-by-id (walkthrough--read file) id)
      (user-error "No finding %s in %s" id file))
    (walkthrough--update-finding
     file id
     (lambda (finding)
       (cond ((string-empty-p outcome)
              (walkthrough--put (walkthrough--put finding 'outcome nil)
                                'design_note nil))
             (note
              (walkthrough--put (walkthrough--put finding 'outcome outcome)
                                'design_note note))
             (t (walkthrough--put finding 'outcome outcome)))))
    (walkthrough--refresh-file-buffers file)))

(defun walkthrough-finding-thread (file id)
  "Return the thread of finding ID of walkthrough FILE, or nil.
That is the id of the agent conversation the finding is discussed in, as
`walkthrough-set-thread' recorded it."
  (alist-get 'thread (walkthrough--finding-by-id (walkthrough--read file) id)))

(defun walkthrough-set-thread (file id thread)
  "Record THREAD as the thread of finding ID of walkthrough FILE.
THREAD is the id of the agent conversation the finding is discussed in,
a string; nil removes it.  Nothing else about the finding changes, and
no point on the finding is needed.  The id is kept in FILE, so it
outlives this Emacs session.  Open buffers of FILE are refreshed.
Signal a `user-error' when FILE has no such finding."
  (unless (walkthrough--finding-by-id (walkthrough--read file) id)
    (user-error "No finding %s in %s" id file))
  (walkthrough--update-finding
   file id (lambda (finding) (walkthrough--put finding 'thread thread)))
  (walkthrough--refresh-file-buffers file))

(defun walkthrough-read-outcome ()
  "Read an outcome for the finding at point, prefilled with its outcome.
Return the finding's id and the outcome, as a list."
  (let ((id (walkthrough--finding-for-command)))
    (list id (read-string "Outcome (empty removes it): "
                          (alist-get 'outcome (walkthrough--finding-by-id
                                               (walkthrough--read walkthrough--file)
                                               id))))))

(defun walkthrough-edit-outcome (id outcome)
  "Set the outcome of finding ID to OUTCOME, by default the finding at point.
Interactively, read the outcome with the one the finding has as the
initial text.  An empty OUTCOME removes the outcome and its design note.
The finding's mark stays as it is (see `walkthrough-set-outcome')."
  (interactive (walkthrough-read-outcome))
  (walkthrough-set-outcome walkthrough--file id outcome))

(keymap-set walkthrough-finding-map "a" #'walkthrough-accept)
(keymap-set walkthrough-finding-map "x" #'walkthrough-dismiss)
(keymap-set walkthrough-finding-map "u" #'walkthrough-unmark)
(keymap-set walkthrough-finding-map "e" #'walkthrough-edit-outcome)

;;; Marking plan steps

(defun walkthrough-plan-buffer-p ()
  "Return non-nil when the current buffer shows a plan."
  (and (derived-mode-p 'walkthrough-mode)
       (walkthrough--plan-p walkthrough--data)
       t))

(defun walkthrough--mark-plan-steps (state &optional every)
  "Set the state of the plan step at point to STATE (nil for unmarked).
With EVERY, set it on every step that has no mark instead.  The file is
read again first, so a mark made elsewhere since this buffer last read
it is kept.  A plan that was sent takes no mark."
  (unless (walkthrough-plan-buffer-p)
    (user-error "Not in a plan"))
  (let ((index (or every
                   (walkthrough--step-at-point)
                   (user-error "No plan step at point")))
        (data (walkthrough--read walkthrough--file)))
    (when (walkthrough--plan-sent-p data)
      (user-error "This plan was already sent"))
    (walkthrough--write
     (walkthrough--map-steps
      data
      (lambda (step i)
        (if (if every (null (alist-get 'state step)) (= i index))
            (walkthrough--put step 'state state)
          step)))
     walkthrough--file)
    (walkthrough--refresh-file-buffers walkthrough--file)))

(defun walkthrough-plan-approve ()
  "Approve the plan step at point: the plan's \"go\" hands it off."
  (interactive)
  (walkthrough--mark-plan-steps "approved"))

(defun walkthrough-plan-drop ()
  "Drop the plan step at point: it is not handed off."
  (interactive)
  (walkthrough--mark-plan-steps "dropped"))

(defun walkthrough-plan-unmark ()
  "Remove the mark from the plan step at point."
  (interactive)
  (walkthrough--mark-plan-steps nil))

(defun walkthrough-plan-approve-all ()
  "Approve every step of the plan that has no mark.
Steps that were dropped stay dropped."
  (interactive)
  (walkthrough--mark-plan-steps "approved" t))

(keymap-set walkthrough-plan-step-map "a" #'walkthrough-plan-approve)
(keymap-set walkthrough-plan-step-map "x" #'walkthrough-plan-drop)
(keymap-set walkthrough-plan-step-map "u" #'walkthrough-plan-unmark)
(keymap-set walkthrough-plan-step-map "A" #'walkthrough-plan-approve-all)

;;; Patch excerpts

(defcustom walkthrough-excerpt-context 3
  "Lines of context `walkthrough-patch-excerpt' keeps around a range."
  :type 'natnum)

(defcustom walkthrough-excerpt-max-lines 40
  "About how many lines of a hunk `walkthrough-patch-excerpt' keeps.
Only a whole hunk is capped; an excerpt of a range is not."
  :type 'natnum)

(defun walkthrough--hunk-rows (hunk)
  "Split HUNK, a hunk's text, into its header's tail and its rows.
Return (TAIL . ROWS): TAIL is what follows the second @@ of the header,
and each row is (LINE OLD NEW), where OLD and NEW are the numbers of the
next line on each side at that row, which is the row's own line on the
sides it belongs to.  Return nil when HUNK is not a two-sided hunk,
such as a combined diff's."
  (let* ((lines (split-string hunk "\n"))
         (header (car lines)))
    (when (string-match
           "\\`@@ -\\([0-9]+\\)\\(?:,[0-9]+\\)? \\+\\([0-9]+\\)\\(?:,[0-9]+\\)? @@"
           header)
      (let ((tail (substring header (match-end 0)))
            ;; A side with no lines names the line before the hunk.
            (old (string-to-number (match-string 1 header)))
            (new (string-to-number (match-string 2 header)))
            (body (cdr lines))
            rows)
        (when (string-match-p "\\`@@ -[0-9]+,0 " header) (cl-incf old))
        (when (string-match-p " \\+[0-9]+,0 @@" header) (cl-incf new))
        (when (equal (car (last body)) "")
          (setq body (butlast body)))
        (dolist (line body)
          (push (list line old new) rows)
          (pcase (and (> (length line) 0) (aref line 0))
            (?\s (cl-incf old) (cl-incf new))
            (?- (cl-incf old))
            (?+ (cl-incf new))))
        (cons tail (nreverse rows))))))

(defun walkthrough--row-line (row)
  "Return the diff line of ROW (see `walkthrough--hunk-rows')."
  (car row))

(defun walkthrough--row-number (row side)
  "Return the number of ROW's next line on SIDE, \"old\" or \"new\"."
  (if (equal side "old") (nth 1 row) (nth 2 row)))

(defun walkthrough--row-on-side-p (row side)
  "Return non-nil when ROW (see `walkthrough--hunk-rows') is a line of SIDE."
  (let ((line (walkthrough--row-line row)))
    (memq (and (> (length line) 0) (aref line 0))
          (if (equal side "old") '(?\s ?-) '(?\s ?+)))))

(defun walkthrough--indices (pred seq)
  "Return the indices of the elements of SEQ that satisfy PRED, in order."
  (delq nil (seq-map-indexed (lambda (elt i) (and (funcall pred elt) i)) seq)))

(defun walkthrough--excerpt (tail rows kept &optional mark-cuts)
  "Return the ROWS whose index is in KEPT as a hunk with header TAIL.
The header spans the first to the last kept row.  With MARK-CUTS, a line
\"…\" stands for each run of rows left out."
  (let* ((first (seq-min kept))
         (span (seq-subseq rows first (1+ (seq-max kept)))))
    (cl-flet ((side-range (side)
                (let ((start (walkthrough--row-number (car span) side))
                      (count (seq-count (lambda (row) (walkthrough--row-on-side-p row side))
                                        span)))
                  (format "%d,%d" (if (zerop count) (1- start) start) count))))
      (concat
       (format "@@ -%s +%s @@%s\n" (side-range "old") (side-range "new") tail)
       (mapconcat
        #'identity
        (delq nil (seq-map-indexed
                   (lambda (row i)
                     (cond ((memq i kept) (concat (walkthrough--row-line row) "\n"))
                           ((and mark-cuts (or (zerop i) (memq (1- i) kept))) "…\n")))
                   rows))
        "")))))

(defun walkthrough-patch-excerpt (hunk &optional range side)
  "Return an excerpt of HUNK, a hunk's text: its @@ header and its lines.
RANGE is a (START . END) range of lines on SIDE, \"old\" or \"new\" (the
default).  The excerpt is the lines of RANGE with
`walkthrough-excerpt-context' lines of context around them, under a
header recomputed for them.  Without RANGE, or when no line of the hunk
is in it, the whole hunk is returned, cut to about
`walkthrough-excerpt-max-lines' lines kept around its changed lines,
with \"…\" where lines were left out; its header then spans the first to
the last line kept.  A hunk that is not two-sided is returned as it is."
  (pcase-let* ((parsed (walkthrough--hunk-rows hunk))
               (`(,tail . ,rows) parsed)
               (in-range (and range
                              (walkthrough--indices
                               (lambda (row)
                                 (and (walkthrough--row-on-side-p row side)
                                      (<= (car range)
                                          (walkthrough--row-number row side)
                                          (cdr range))))
                               rows))))
    (cond
     ((null parsed) hunk)
     (in-range
      (walkthrough--excerpt
       tail rows
       (number-sequence (max 0 (- (seq-min in-range) walkthrough-excerpt-context))
                        (min (1- (length rows))
                             (+ (seq-max in-range) walkthrough-excerpt-context)))))
     ((<= (length rows) walkthrough-excerpt-max-lines) hunk)
     (t
      ;; Keep the rows within the widest distance of a change that fits;
      ;; when even the changes alone do not, the first of them.
      (let* ((changes (walkthrough--indices
                       (lambda (row) (string-match-p "\\`[-+]" (walkthrough--row-line row)))
                       rows))
             (distance (seq-map-indexed
                        (lambda (_ i)
                          (if changes
                              (seq-min (mapcar (lambda (c) (abs (- c i))) changes))
                            i))
                        rows))
             (reach 0))
        (cl-flet ((rows-within (reach)
                    (walkthrough--indices (lambda (d) (<= d reach)) distance)))
          (while (<= (length (rows-within (1+ reach))) walkthrough-excerpt-max-lines)
            (cl-incf reach))
          (walkthrough--excerpt
           tail rows (seq-take (rows-within reach) walkthrough-excerpt-max-lines) t)))))))

;;; Handing findings off

(defun walkthrough--range-label (base head)
  "Return the label of the committed range BASE..HEAD.
Review comments use the same label, so a comment and a finding on the
same commits name the same diff.  A range of one commit is a tour's or
audit's code at that commit, and is labelled so."
  (if (equal base head)
      (format "code at %s" head)
    (format "diff of %s..%s" base head)))

(defun walkthrough--plan-label (data)
  "Return the label of plan DATA: \"plan at\" and its abbreviated commit.
Review comments on the plan's steps carry it, so they are told from
comments on a tour or audit of the same commit."
  (format "plan at %s" (magit-rev-abbrev (alist-get 'head data))))

(defun walkthrough-diff-label ()
  "Return the label of the current buffer's committed range, or nil.
The range is named by its commit ids, not by how it was spelled, so a
walkthrough and `magit-diff' of `main..topic' agree when they show the
same commits.  A plan shows no range; its label is that of
`walkthrough--plan-label'."
  (if (walkthrough-plan-buffer-p)
      (walkthrough--plan-label walkthrough--data)
    (when-let* ((range (or magit-buffer-diff-range-oids
                           (and magit-buffer-diff-range
                                (ignore-errors (magit-hash-range magit-buffer-diff-range))))))
      (when (string-match "\\`\\([^.]+\\)\\.\\.\\([^.]+\\)\\'" range)
        (walkthrough--range-label (match-string 1 range) (match-string 2 range))))))

(defun walkthrough--hand-off-item (data file finding diff)
  "Return FINDING of DATA (installed in FILE) as a hand-off item.
DIFF is the parsed diff of DATA's range, from whose anchored hunk the
patch excerpt is cut."
  (pcase-let* ((`(,name ,line ,side) (walkthrough--anchor-line finding))
               (anchor (alist-get 'anchor finding))
               (range (and anchor (cons (alist-get 'line anchor)
                                        (or (alist-get 'end_line anchor)
                                            (alist-get 'line anchor)))))
               (code (walkthrough--code-p data))
               (hunk (and name (not code)
                          (seq-find (lambda (h) (walkthrough--line-in-hunk-p h line side))
                                    (plist-get (walkthrough--diff-file diff name) :hunks)))))
    (list :repo (alist-get 'repo data)
          :kind 'finding
          :id (alist-get 'id finding)
          :walkthrough file
          :file name
          :new (and range (not (equal side "old")) range)
          :old (and range (equal side "old") range)
          :where (walkthrough--range-label (alist-get 'base data) (alist-get 'head data))
          :patch (cond
                  ((and code range (vectorp (walkthrough--code-lines (alist-get 'head data) name)))
                   (walkthrough--code-hunk (alist-get 'head data) name
                                           (max 1 (- (car range) walkthrough-excerpt-context))
                                           (+ (cdr range) walkthrough-excerpt-context)))
                  (hunk (walkthrough-patch-excerpt (plist-get hunk :text) range side)))
          :severity (alist-get 'severity finding)
          :type (alist-get 'type finding)
          :title (alist-get 'title finding)
          :text (concat (string-trim-right (alist-get 'body finding))
                        (when-let* ((failure (alist-get 'failure_scenario finding)))
                          (concat "\n\nFailure scenario: " failure)))
          :reply (alist-get 'reply finding)
          :outcome (alist-get 'outcome finding)
          :design-note (alist-get 'design_note finding)
          :thread (alist-get 'thread finding)
          :follow-up (and (alist-get 'follow_up finding) t)
          :sent (equal (alist-get 'state finding) "sent"))))

(defun walkthrough-finding-item (file id)
  "Return finding ID of walkthrough FILE as a hand-off item, or nil.
The item is shaped as `walkthrough-accepted-findings' returns them,
whatever the finding's state, and whether or not FILE is installed."
  (let* ((data (walkthrough--read file))
         (finding (walkthrough--finding-by-id data id))
         (default-directory (file-name-as-directory (alist-get 'repo data))))
    (and finding
         (walkthrough--hand-off-item
          data file finding
          (ignore-errors
            (walkthrough--parse-diff (alist-get 'base data) (alist-get 'head data) '("-U3")))))))

(defun walkthrough--installed-oldest-first ()
  "Return the repository's installed walkthrough files, oldest first."
  (sort (walkthrough--installed)
        (lambda (a b) (time-less-p (file-attribute-modification-time (file-attributes a))
                                   (file-attribute-modification-time (file-attributes b))))))

(defun walkthrough--hand-off-items (repo predicate)
  "Return the findings of REPO's walkthroughs that satisfy PREDICATE.
PREDICATE is called with each finding as its file stores it.  The
findings come as hand-off items (`walkthrough--hand-off-item'), oldest
walkthrough first."
  (let ((default-directory (file-name-as-directory repo)))
    (mapcan
     (lambda (file)
       (let* ((data (walkthrough--read file))
              (wanted (seq-filter
                       predicate
                       (seq-mapcat (lambda (step) (append (alist-get 'findings step) nil))
                                   (alist-get 'steps data))))
              (diff (and wanted (not (walkthrough--code-p data))
                         (ignore-errors
                           (walkthrough--parse-diff (alist-get 'base data)
                                                    (alist-get 'head data) '("-U3"))))))
         (mapcar (lambda (finding)
                   (walkthrough--hand-off-item data file finding diff))
                 wanted)))
     (walkthrough--installed-oldest-first))))

(defun walkthrough-accepted-findings (repo &optional include-sent)
  "Return the accepted findings of REPO's walkthroughs as hand-off items.
Each is a plist shaped like a review comment (:repo :file :new :old
:where :patch :text :sent) plus :kind `finding', :id, :severity, :title,
:reply, :outcome and :design-note (what a discussion about it agreed and
the id of its design note), :thread (the id of the thread it is
discussed in), :follow-up (handed off before and accepted
again) and :walkthrough, the file it came from.  :patch is the anchored lines'
excerpt (`walkthrough-patch-excerpt').  Sent findings are included
only when INCLUDE-SENT.  Oldest walkthrough first."
  (walkthrough--hand-off-items
   repo
   (lambda (finding)
     (member (alist-get 'state finding)
             (if include-sent '("accepted" "sent") '("accepted"))))))

(defun walkthrough-discussed-findings (repo)
  "Return the discussed, unmarked findings of REPO's walkthroughs.
Those are the findings the user neither accepted nor dismissed, and
that were not handed off, but that have a `thread' or an `outcome': they
were talked about and then left undecided.  They come as hand-off items
shaped like `walkthrough-accepted-findings' returns them, each with
:discussed t, oldest walkthrough first."
  (mapcar (lambda (item) (append item (list :discussed t)))
          (walkthrough--hand-off-items
           repo
           (lambda (finding)
             (and (null (alist-get 'state finding))
                  (or (alist-get 'thread finding)
                      (alist-get 'outcome finding)))))))

(defun walkthrough--unsent-plans (repo)
  "Return REPO's plans that were not sent, each (FILE . DATA), oldest first."
  (let ((default-directory (file-name-as-directory repo)))
    (seq-filter (lambda (plan)
                  (and (walkthrough--plan-p (cdr plan))
                       (not (walkthrough--plan-sent-p (cdr plan)))))
                (mapcar (lambda (file) (cons file (walkthrough--read file)))
                        (walkthrough--installed-oldest-first)))))

(defun walkthrough-plan-approved-steps (repo)
  "Return the approved steps of REPO's unsent plan as hand-off items.
Each is a plist with :kind `plan-step', :repo, :walkthrough (the plan's
file), :id (the step's number from 1), :title, :text (its explanation),
:items (the keys of the review items it answers), :touches (the paths it
will change), :where (the plan's label, which review comments on its
steps carry too), :commit (the commit the plan was written at) and
:sent nil.  They come in the plan's order.  `walkthrough-mark-sent' on
them marks the plan sent, after which it has no steps to hand off."
  (let ((default-directory (file-name-as-directory repo)))
    (mapcan
     (pcase-lambda (`(,file . ,data))
       (let ((label (walkthrough--plan-label data)))
         (delq nil
               (seq-map-indexed
                (lambda (step index)
                  (and (equal (alist-get 'state step) "approved")
                       (list :kind 'plan-step
                             :repo (alist-get 'repo data)
                             :walkthrough file
                             :id (1+ index)
                             :title (alist-get 'title step)
                             :text (string-trim-right (alist-get 'explanation step))
                             :items (append (alist-get 'items step) nil)
                             :touches (append (alist-get 'touches step) nil)
                             :where label
                             :commit (alist-get 'head data)
                             :sent nil)))
                (alist-get 'steps data)))))
     (walkthrough--unsent-plans repo))))

(defun walkthrough-plan-step-comments (repo)
  "Return the pending review comments on the steps of REPO's unsent plan.
They are what `walkthrough-comments-function' returns for the plan's
label, without the ones already sent.  Without that function there are
none."
  (when walkthrough-comments-function
    (let ((default-directory (file-name-as-directory repo)))
      (seq-remove
       (lambda (comment) (plist-get comment :sent))
       (seq-mapcat (lambda (label) (funcall walkthrough-comments-function label))
                   (delete-dups
                    (mapcar (lambda (plan) (walkthrough--plan-label (cdr plan)))
                            (walkthrough--unsent-plans repo))))))))

(defun walkthrough-mark-sent (items)
  "Mark the findings of hand-off ITEMS sent, in their files.
That ends a follow-up.  A plan one of whose steps is among ITEMS is
marked sent as a whole; its steps keep their marks.  Other items are
ignored.  Open walkthrough buffers are refreshed."
  (let ((by-file (seq-group-by (lambda (item) (plist-get item :walkthrough))
                               (seq-filter (lambda (item) (eq (plist-get item :kind) 'finding))
                                           items))))
    (pcase-dolist (`(,file . ,file-items) by-file)
      (let ((ids (mapcar (lambda (item) (plist-get item :id)) file-items)))
        (walkthrough--write
         (walkthrough--map-findings
          (walkthrough--read file)
          (lambda (finding)
            (if (member (alist-get 'id finding) ids)
                (walkthrough--put (walkthrough--put finding 'state "sent")
                                  'follow_up nil)
              finding)))
         file))
      (walkthrough--refresh-file-buffers file))
    (dolist (file (delete-dups
                   (delq nil (mapcar (lambda (item)
                                       (and (eq (plist-get item :kind) 'plan-step)
                                            (plist-get item :walkthrough)))
                                     items))))
      (walkthrough--write (walkthrough--put (walkthrough--read file) 'state "sent") file)
      (walkthrough--refresh-file-buffers file))))

;;; Finding walkthroughs

(defun walkthrough--installed ()
  "Return the installed walkthrough files of the current repository."
  (let ((dir (walkthrough-directory)))
    (and (file-directory-p dir)
         (seq-filter (lambda (file)
                       (equal (alist-get 'repo (ignore-errors (walkthrough--read file)))
                              (magit-toplevel)))
                     (directory-files dir t "\\`[^.].*\\.json\\'")))))

(defun walkthrough--installed-label (file)
  "Return how the picker names installed FILE.
A branch's walkthrough is named by its branch; a tour or audit (a file
named \":KIND[:AREA]\") by its kind and area."
  (let ((name (string-replace "%2F" "/" (file-name-base file))))
    (if (string-match "\\`:\\([^:]+\\)\\(?::\\(.*\\)\\)?\\'" name)
        (concat (match-string 1 name)
                (and (match-string 2 name) (concat ": " (match-string 2 name))))
      name)))

(defun walkthrough--read-installed (&optional kind)
  "Read one of the repository's walkthroughs, tours and audits.
With KIND, \"tour\" or \"audit\", only those of that kind."
  (let ((files (mapcar (lambda (file) (cons (walkthrough--installed-label file) file))
                       (or (seq-filter
                            (lambda (file)
                              (or (null kind)
                                  (string-prefix-p (concat ":" kind)
                                                   (file-name-nondirectory file))))
                            (walkthrough--installed))
                           (user-error "No %ss in this repository" (or kind "walkthrough"))))))
    (cdr (assoc (completing-read (if kind (format "%s: " (capitalize kind)) "Walkthrough: ")
                                 files nil t)
                files))))

(defun walkthrough--request-code (kind area)
  "Ask the coding agent for a project tour or audit (KIND) of AREA.
AREA nil is the whole project."
  (unless walkthrough-request-function
    (user-error "No agent is configured; set `walkthrough-request-function'"))
  (funcall walkthrough-request-function
           (concat "/project-" kind (and area (concat " " area)))
           t))

(defun walkthrough--read-area ()
  "Read a directory of the repository, relative to its toplevel."
  (let ((top (magit-toplevel)))
    (directory-file-name
     (file-relative-name (read-directory-name "Area: " top nil t) top))))

(defun walkthrough-request-tour (&optional area)
  "Ask the coding agent for a tour of the project.
With a prefix argument, read the AREA, a directory, to tour."
  (interactive (list (and current-prefix-arg (walkthrough--read-area))))
  (walkthrough--request-code "tour" area))

(defun walkthrough-request-audit (&optional area)
  "Ask the coding agent for an audit of the project.
With a prefix argument, read the AREA, a directory, to audit."
  (interactive (list (and current-prefix-arg (walkthrough--read-area))))
  (walkthrough--request-code "audit" area))

(defun walkthrough--open-code (kind pick)
  "Open the whole-project tour or audit (KIND), or with PICK choose one.
Without one, offer to ask the agent for it."
  (if pick
      (walkthrough-open (walkthrough--read-installed kind))
    (let ((file (walkthrough--file-for-code kind nil)))
      (cond ((file-exists-p file) (walkthrough-open file))
            ((y-or-n-p (format "No %s of this project yet.  Ask the agent for one? " kind))
             (walkthrough--request-code kind nil)
             nil)))))

(defun walkthrough-open-tour (&optional pick)
  "Open the project's tour and return its buffer.
With prefix argument PICK, choose among its tours, one per area."
  (interactive "P")
  (walkthrough--open-code "tour" pick))

(defun walkthrough-open-audit (&optional pick)
  "Open the project's audit and return its buffer.
With prefix argument PICK, choose among its audits, one per area."
  (interactive "P")
  (walkthrough--open-code "audit" pick))

(defun walkthrough-open-plan ()
  "Open the plan of the current branch and return its buffer.
The agent writes a plan in answer to a review hand-off, so there is
nothing to ask for here: without a plan, signal a `user-error'."
  (interactive)
  (let* ((branch (or (magit-get-current-branch)
                     (user-error "No branch is checked out")))
         (file (walkthrough--file-for-plan branch)))
    (unless (file-exists-p file)
      (user-error "No plan for %s yet" branch))
    (walkthrough-open file)))

(defun walkthrough-request (&optional base)
  "Ask the coding agent for a walkthrough of the current branch.
With a prefix argument, read the BASE to compare against; otherwise the
agent uses the merge-base with the default branch."
  (interactive (list (and current-prefix-arg
                          (magit-read-branch-or-commit "Walkthrough since"))))
  (unless walkthrough-request-function
    (user-error "No agent is configured; set `walkthrough-request-function'"))
  (funcall walkthrough-request-function
           (if base (concat "/walkthrough " base) "/walkthrough")
           t))

(defun walkthrough-open-current (&optional pick)
  "Open the walkthrough of the current branch and return its buffer.
With prefix argument PICK, choose among the repository's walkthroughs.
Without a walkthrough for the branch, offer to ask the agent for one."
  (interactive "P")
  (if pick
      (walkthrough-open (walkthrough--read-installed))
    (let* ((branch (or (magit-get-current-branch)
                       (user-error "No branch is checked out")))
           (file (walkthrough--file-for-branch branch)))
      (cond ((file-exists-p file) (walkthrough-open file))
            ((y-or-n-p (format "No walkthrough of %s yet.  Ask the agent for one? "
                               branch))
             (walkthrough-request)
             nil)))))

(provide 'walkthrough)
;;; walkthrough.el ends here
