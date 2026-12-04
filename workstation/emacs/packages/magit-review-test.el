;; -*- lexical-binding: t; -*-
;;; magit-review-test.el --- ERT suite for magit-review.el

;;; Commentary:

;; Run with `nix build .#test-magit-review -L' (tests/magit-review.nix), or
;; locally, with walkthrough.el beside this file, with
;;
;;   emacs -batch -L . -l magit-review-test.el -f ert-run-tests-batch-and-exit
;;
;; The tests drive the review commands the way the user does, in real Magit
;; buffers, and look only at what the user or the agent sees: the prompt
;; handed to `magit-review-send-function', the comments drawn in the
;; buffers, and `magit-review-items'.
;;
;; Every test runs in a throwaway repository built by
;; `magit-review-test--with-repo'.  `main' has two commits: `init' adds a
;; README and is pushed to `origin' (a bare repository beside it), and
;; `base', tagged `v1', adds a.el (30 lines) and b.el.  The checked-out
;; branch `feat/x' tracks `origin/main' and changes line 20 of a.el in one
;; commit, `one', whose message names `base' by its commit id.  The
;; status buffer lists `one' and `base' as \"Unmerged into origin/main\".
;; One stash changes b.el's first line.  In the work tree line 10 of a.el
;; is changed and not staged, b.el's second line is changed and staged,
;; and new.el is untracked.

;;; Code:

(require 'ert)
(require 'magit-review)
(require 'walkthrough)

(defvar magit-review-test--repo nil
  "Toplevel of the current test repository.")

(defvar magit-review-test--sent nil
  "Hand-offs captured by the test send function, newest first.
Each is (TEXT SUBMIT), or (TEXT SUBMIT THREAD) from the three-argument
agent of `magit-review-test--with-threads'.")

(defun magit-review-test--git (&rest args)
  "Run git with ARGS in `default-directory', signalling on failure.
Return its trimmed standard output."
  (with-temp-buffer
    (let ((status (apply #'process-file "git" nil t nil args)))
      (unless (zerop status)
        (error "git %s failed: %s" (string-join args " ") (buffer-string)))
      (string-trim (buffer-string)))))

(defun magit-review-test--write (file content)
  "Write CONTENT to FILE, relative to `default-directory'."
  (with-temp-file file
    (insert content)))

(defun magit-review-test--lines (n &optional change)
  "Return N lines \"line I\", with line numbers in CHANGE edited."
  (mapconcat (lambda (i)
               (if (memq i change)
                   (format "line %d changed\n" i)
                 (format "line %d\n" i)))
             (number-sequence 1 n) ""))

(defun magit-review-test--agent ()
  "Return the buffer standing in for the agent's terminal."
  (get-buffer-create " *magit-review-test-agent*"))

(defmacro magit-review-test--with-repo (&rest body)
  "Run BODY in a fresh fixture repository with `base' and `head' bound.
Hand-offs go to `magit-review-test--sent' instead of an agent, and Magit
buffers draw review comments on refresh, as the configuration has them.
The route is `implement', whose prompt is the items alone, and no route
has instructions, so a hand-off made at once opens with the prompt's own
sentence; the hand-off buffer's tests bind
`magit-review-test--instructions' instead, and the tests of the
`overview' route bind that route."
  (declare (indent 0))
  `(let* ((root (file-name-as-directory
                 (file-truename (make-temp-file "magit-review-test" t))))
          (magit-review-test--repo (file-name-as-directory
                                    (expand-file-name "repo" root)))
          (default-directory (progn (make-directory magit-review-test--repo)
                                    magit-review-test--repo))
          (magit-refresh-verbose nil)
          ;; Off in batch Emacs, and a region is only active with it.
          (transient-mark-mode t)
          (magit-review-comments nil)
          (magit-review-test--sent nil)
          (magit-review-route 'implement)
          (magit-review-route-instructions nil)
          (magit-review-send-function
           (lambda (text submit)
             (push (list text submit) magit-review-test--sent)
             (magit-review-test--agent)))
          (magit-refresh-buffer-hook
           (cons #'magit-review-decorate magit-refresh-buffer-hook)))
     (unwind-protect
         (progn
           (magit-review-test--git "init" "--quiet" "--bare" "-b" "main"
                                   (expand-file-name "origin.git" root))
           (magit-review-test--git "init" "--quiet" "-b" "main" ".")
           (magit-review-test--git "remote" "add" "origin"
                                   (expand-file-name "origin.git" root))
           (magit-review-test--write "README" "fixture\n")
           (magit-review-test--git "add" ".")
           (magit-review-test--git "commit" "--quiet" "-m" "init")
           (magit-review-test--git "push" "--quiet" "-u" "origin" "main")
           (magit-review-test--write "a.el" (magit-review-test--lines 30))
           (magit-review-test--write "b.el" "b line 1\nb line 2\n")
           (magit-review-test--git "add" ".")
           (magit-review-test--git "commit" "--quiet" "-m" "base")
           (magit-review-test--git "tag" "v1")
           (magit-review-test--git "checkout" "--quiet" "-b" "feat/x")
           (magit-review-test--git "branch" "--quiet" "--set-upstream-to=origin/main")
           (magit-review-test--write "a.el" (magit-review-test--lines 30 '(20)))
           (magit-review-test--git "commit" "--quiet" "-am"
                                   (format "one\n\nLine 20 needs what %s left out."
                                           (magit-review-test--git "rev-parse" "HEAD")))
           (magit-review-test--write "b.el" "b line 1 stashed\nb line 2\n")
           (magit-review-test--git "stash" "push" "--quiet" "-m" "stashed b")
           (magit-review-test--write "b.el" "b line 1\nb line 2 staged\n")
           (magit-review-test--git "add" "b.el")
           (magit-review-test--write "a.el" (magit-review-test--lines 30 '(10 20)))
           (magit-review-test--write "new.el" "new\n")
           (let ((base (magit-review-test--git "rev-parse" "main"))
                 (head (magit-review-test--git "rev-parse" "HEAD")))
             (ignore base head)
             ,@body))
       (dolist (buffer (buffer-list))
         (with-current-buffer buffer
           (when (and (derived-mode-p 'magit-mode 'magit-review-handoff-mode)
                      (string-prefix-p magit-review-test--repo
                                       (expand-file-name default-directory)))
             (let ((kill-buffer-query-functions nil))
               (kill-buffer buffer)))))
       (dolist (name '(" *magit-review-test-agent*" "*magit-review*"
                       "*magit-review-prompt*"))
         (when-let* ((buffer (get-buffer name)))
           (kill-buffer buffer)))
       (delete-directory root t))))

(defun magit-review-test--expand ()
  "Expand every file section of the current buffer, as the user would."
  (magit-map-sections (lambda (section)
                        (when (magit-section-match 'file section)
                          (magit-section-show section)))))

(defun magit-review-test--status ()
  "Show the fixture's status buffer with its files expanded; return it."
  (let ((buffer (save-window-excursion
                  (magit-status-setup-buffer magit-review-test--repo)
                  (magit-get-mode-buffer 'magit-status-mode))))
    (with-current-buffer buffer
      (magit-review-test--expand))
    buffer))

(defun magit-review-test--goto (regexp &optional section-type)
  "Move point to the start of the first line matching REGEXP.
With SECTION-TYPE, skip lines outside a section of that type, such as
`staged'.  Fail when there is no such line."
  (goto-char (point-min))
  (let (found)
    (while (and (not found) (re-search-forward regexp nil t))
      (when (or (null section-type)
                (let ((section (magit-current-section)))
                  (while (and section
                              (not (magit-section-match section-type section)))
                    (setq section (oref section parent)))
                  section))
        (setq found (line-beginning-position))))
    (unless found
      (ert-fail (list "no line matching" regexp section-type)))
    (goto-char found)))

(defun magit-review-test--select (from to &optional section-type)
  "Select from the line matching FROM to the end of the line matching TO.
SECTION-TYPE is as for `magit-review-test--goto'."
  (magit-review-test--goto from section-type)
  (push-mark (point) t t)
  (magit-review-test--goto to section-type)
  (goto-char (line-end-position)))

(defconst magit-review-test--opening-end
  (concat "what it is on: a file with its new/old line range and the diff or commit it "
          "refers to, one or more commits, or another item Magit shows.\n\n")
  "How the opening sentence of every prompt ends.")

(defun magit-review-test--prompt ()
  "Return the text of the latest hand-off; fail when there was none."
  (or (car (car magit-review-test--sent))
      (ert-fail "nothing was handed off")))

(defun magit-review-test--send ()
  "Hand the pending items off at once, as `C-u @ s' does."
  (magit-review-send t))

(defmacro magit-review-test--with-options (options &rest body)
  "Run BODY with OPTIONS as the value of the `@' menu.
OPTIONS is a form that returns a list of strings such as \"--main\"."
  (declare (indent 1))
  `(cl-letf (((symbol-function 'transient-args)
              (lambda (prefix)
                (should (eq prefix 'magit-review))
                ,options)))
     ,@body))

(defmacro magit-review-test--with-main (&rest body)
  "Run BODY with the `--main' option of the `@' menu on.
A direct comment then goes to the main instance, with the two arguments
the fixture's send function takes.  Without it a direct comment goes to
a thread, with three (see `magit-review-test--with-threads')."
  (declare (indent 0))
  `(magit-review-test--with-options '("--main") ,@body))

;;; Commenting and handing off

(ert-deftest magit-review-test-hunk-comment ()
  "A hunk comment names its file, both line ranges and the diff, with the hunk."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "Rename this")
      (magit-review-test--send))
    (should (equal magit-review-test--sent
                   `((,(concat
                        "Please address my review comments.  Each one names "
                        magit-review-test--opening-end
                        "## a.el new L7-13 old L7-13 (unstaged changes)\n"
                        "\n"
                        "Rename this\n"
                        "\n"
                        "```diff\n"
                        "@@ -7,7 +7,7 @@ line 6\n"
                        " line 7\n line 8\n line 9\n"
                        "-line 10\n+line 10 changed\n"
                        " line 11\n line 12\n line 13\n"
                        "```\n")
                      t))))))

(ert-deftest magit-review-test-region-comments ()
  "A region names the lines it covers on each side, with only its patch.
The comments are handed off oldest first."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--select "^\\+line 10 changed$" "^\\+line 10 changed$")
      (magit-review-comment "Added line")
      (magit-review-test--select "^-line 10$" "^-line 10$")
      (magit-review-comment "Removed line")
      (magit-review-test--select "^-line 10$" "^ line 11$")
      (magit-review-comment "Both sides")
      ;; Commenting ends the region, so the next comment is on the hunk.
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "Whole hunk")
      (magit-review-test--send))
    (should (equal (magit-review-test--prompt)
                   (concat
                    "Please address my review comments.  Each one names "
                    magit-review-test--opening-end
                    "## a.el new L10-10 (unstaged changes)\n"
                    "\n"
                    "Added line\n"
                    "\n"
                    "```diff\n"
                    "@@ -7,7 +7,8 @@ line 6\n"
                    " line 7\n line 8\n line 9\n"
                    " line 10\n+line 10 changed\n"
                    " line 11\n line 12\n line 13\n"
                    "```\n"
                    "\n"
                    "## a.el old L10-10 (unstaged changes)\n"
                    "\n"
                    "Removed line\n"
                    "\n"
                    "```diff\n"
                    "@@ -7,7 +7,6 @@ line 6\n"
                    " line 7\n line 8\n line 9\n"
                    "-line 10\n"
                    " line 11\n line 12\n line 13\n"
                    "```\n"
                    "\n"
                    "## a.el new L10-11 old L10-11 (unstaged changes)\n"
                    "\n"
                    "Both sides\n"
                    "\n"
                    "```diff\n"
                    "@@ -7,7 +7,7 @@ line 6\n"
                    " line 7\n line 8\n line 9\n"
                    "-line 10\n+line 10 changed\n"
                    " line 11\n line 12\n line 13\n"
                    "```\n"
                    "\n"
                    "## a.el new L7-13 old L7-13 (unstaged changes)\n"
                    "\n"
                    "Whole hunk\n"
                    "\n"
                    "```diff\n"
                    "@@ -7,7 +7,7 @@ line 6\n"
                    " line 7\n line 8\n line 9\n"
                    "-line 10\n+line 10 changed\n"
                    " line 11\n line 12\n line 13\n"
                    "```\n")))))

(ert-deftest magit-review-test-file-and-staged-comments ()
  "A file comment carries no range or patch; staged hunks are labelled so."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^modified +a\\.el$" 'unstaged)
      (magit-review-comment "Whole file")
      (magit-review-test--goto "^@@ -1,2 \\+1,2 @@" 'staged)
      (magit-review-comment "Staged hunk")
      (magit-review-test--send))
    (should (equal (magit-review-test--prompt)
                   (concat
                    "Please address my review comments.  Each one names "
                    magit-review-test--opening-end
                    "## a.el (unstaged changes)\n"
                    "\n"
                    "Whole file\n"
                    "\n"
                    "## b.el new L1-2 old L1-2 (staged changes)\n"
                    "\n"
                    "Staged hunk\n"
                    "\n"
                    "```diff\n"
                    "@@ -1,2 +1,2 @@\n"
                    " b line 1\n-b line 2\n+b line 2 staged\n"
                    "```\n")))))

(ert-deftest magit-review-test-empty-comment ()
  "An empty comment is refused and nothing is queued."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (should-error (magit-review-comment "") :type 'user-error)
      (should (null (magit-review-items magit-review-test--repo t))))))

(defun magit-review-test--texts (&optional include-sent)
  "Return the texts of the fixture's review items, oldest first.
Sent items are left out unless INCLUDE-SENT; each sent one is marked
\"(sent)\"."
  (mapcar (lambda (item)
            (concat (plist-get item :text)
                    (if (plist-get item :sent) " (sent)" "")))
          (magit-review-items magit-review-test--repo include-sent)))

(ert-deftest magit-review-test-direct-comment ()
  "A direct comment goes out alone at once; the queued ones stay pending."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "Queued")
      (magit-review-test--goto "^@@ -1,2 \\+1,2 @@" 'staged)
      (magit-review-test--with-main (magit-review-comment-send "Why staged?"))
      (should (equal magit-review-test--sent
                     `((,(concat
                          "Here is a review comment: a question or a request.  "
                          "It names " magit-review-test--opening-end
                          "## b.el new L1-2 old L1-2 (staged changes)\n"
                          "\n"
                          "Why staged?\n"
                          "\n"
                          "```diff\n"
                          "@@ -1,2 +1,2 @@\n"
                          " b line 1\n-b line 2\n+b line 2 staged\n"
                          "```\n")
                        t))))
      (should (equal (magit-review-test--texts) '("Queued")))
      (should (equal (magit-review-test--texts t) '("Queued" "Why staged? (sent)")))
      ;; With a prefix argument it is only pasted, and the agent is shown.
      (magit-review-test--with-main (magit-review-comment-send "Just paste" t))
      (should (equal (cadr (car magit-review-test--sent)) nil))
      (should (get-buffer-window (magit-review-test--agent)))
      (should (equal (magit-review-test--texts) '("Queued"))))))

(ert-deftest magit-review-test-send-marks-sent ()
  "A hand-off marks what it sent, which is not handed off again."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "First")
      (magit-review-test--send)
      (should (null (magit-review-test--texts)))
      (should (equal (magit-review-test--texts t) '("First (sent)")))
      (should (string-match-p
               "No pending review comments"
               (cadr (should-error (magit-review-test--send) :type 'user-error))))
      ;; Pasting hands off only what is new, without submitting it.
      (magit-review-comment "Second")
      (magit-review-paste)
      (should (equal (cadr (car magit-review-test--sent)) nil))
      (should (string-match-p "^Second$" (magit-review-test--prompt)))
      (should-not (string-match-p "^First$" (magit-review-test--prompt)))
      (should (equal (magit-review-test--texts t) '("First (sent)" "Second (sent)"))))))

(ert-deftest magit-review-test-list ()
  "The list shows pending comments, and sent ones too with a prefix."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (should-error (magit-review-list) :type 'user-error)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "First")
      (magit-review-test--send)
      (magit-review-test--goto "^@@ -1,2 \\+1,2 @@" 'staged)
      (magit-review-comment "Second")
      (cl-flet ((listed (&optional include-sent)
                  (magit-review-list include-sent)
                  (with-current-buffer "*magit-review*"
                    (buffer-substring-no-properties (point-min) (point-max)))))
        (let ((pending (listed)))
          (should-not (string-match-p "^First$" pending))
          (should (string-match-p
                   "^## b\\.el new L1-2 old L1-2 (staged changes)\n\nSecond$"
                   pending)))
        (let ((all (listed t)))
          (should (string-match-p
                   (concat "^## a\\.el new L7-13 old L7-13 (unstaged changes)"
                           " \\[already sent\\]\n\nFirst$")
                   all))
          (should (string-match-p "^Second$" all))))
      ;; Listing hands nothing off.
      (should (= 1 (length magit-review-test--sent))))))

(ert-deftest magit-review-test-discard ()
  "Discarding forgets pending and sent comments after asking.
A prefix keeps the sent ones."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-test--with-main (magit-review-comment-send "Sent"))
      (magit-review-comment "Pending one")
      (magit-review-comment "Pending two")
      (let (asked)
        (cl-letf (((symbol-function 'y-or-n-p)
                   (lambda (prompt) (push prompt asked) nil)))
          (magit-review-discard))
        (should (equal asked '("Discard 3 review comment(s)? ")))
        (should (equal (magit-review-test--texts) '("Pending one" "Pending two"))))
      (cl-letf (((symbol-function 'y-or-n-p) #'always))
        (magit-review-discard t)
        (should (null (magit-review-test--texts)))
        (should (equal (magit-review-test--texts t) '("Sent (sent)")))
        (should-error (magit-review-discard t) :type 'user-error)
        (magit-review-discard)
        (should (null (magit-review-test--texts t)))
        (should-error (magit-review-discard) :type 'user-error)))))

(ert-deftest magit-review-test-no-agent ()
  "Without a send function the hand-off says so."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "First")
      (let ((magit-review-send-function nil))
        (should (string-match-p
                 "No agent is configured"
                 (cadr (should-error (magit-review-test--send) :type 'user-error)))))
      (should (equal (magit-review-test--texts) '("First"))))))

;;; Drawing

(defun magit-review-test--drawn ()
  "Return the review comments drawn in the current buffer, in buffer order.
Each is (LINE . TEXT): the line they are drawn below, its runs of spaces
collapsed, and the text drawn there, with its faces."
  (mapcar (lambda (overlay)
            (cons (save-excursion
                    (goto-char (overlay-start overlay))
                    (replace-regexp-in-string
                     "  +" " " (buffer-substring-no-properties
                                (line-beginning-position) (line-end-position))))
                  (overlay-get overlay 'after-string)))
          (sort (seq-filter (lambda (overlay) (overlay-get overlay 'magit-review))
                            (overlays-in (point-min) (point-max)))
                (lambda (a b) (< (overlay-start a) (overlay-start b))))))

(defun magit-review-test--plain (drawn)
  "Return DRAWN, from `magit-review-test--drawn', without text properties."
  (mapcar (lambda (entry) (cons (car entry) (substring-no-properties (cdr entry))))
          drawn))

(defun magit-review-test--face-at (text needle)
  "Return the face of TEXT where NEEDLE starts in it."
  (get-text-property (or (string-search needle text)
                         (ert-fail (list "not drawn" needle text)))
                     'face text))

(ert-deftest magit-review-test-drawn-in-status ()
  "Comments are drawn below their last line, unsent highlighted, sent dimmed."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^modified +a\\.el$" 'unstaged)
      (magit-review-comment "File note")
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "Hunk note")
      (magit-review-test--select "^\\+line 10 changed$" "^\\+line 10 changed$")
      (magit-review-comment "Added note")
      (magit-review-test--select "^-line 10$" "^-line 10$")
      (magit-review-comment "Removed note")
      (should (equal (magit-review-test--plain (magit-review-test--drawn))
                     '(("modified a.el" . "  [4 review comments]\n    ▶ File note")
                       ("-line 10" . "\n    ▶ Removed note")
                       ("+line 10 changed" . "\n    ▶ Added note")
                       (" line 13" . "\n    ▶ Hunk note"))))
      (dolist (entry (magit-review-test--drawn))
        (should (eq (magit-review-test--face-at (cdr entry) "▶")
                    'magit-review-comment)))
      (should (eq (magit-review-test--face-at (cdar (magit-review-test--drawn)) "[4")
                  'magit-review-comment))
      ;; Once sent, they stay drawn, dimmed; the count still counts them.
      (magit-review-test--send)
      (should (equal (magit-review-test--plain (magit-review-test--drawn))
                     '(("modified a.el" . "  [4 review comments]\n    ▶ File note (sent)")
                       ("-line 10" . "\n    ▶ Removed note (sent)")
                       ("+line 10 changed" . "\n    ▶ Added note (sent)")
                       (" line 13" . "\n    ▶ Hunk note (sent)"))))
      (dolist (entry (magit-review-test--drawn))
        (should (eq (magit-review-test--face-at (cdr entry) "▶")
                    'magit-review-sent)))
      ;; A refresh draws them again, and discarding removes them.
      (magit-refresh-buffer)
      (should (= 4 (length (magit-review-test--drawn))))
      (cl-letf (((symbol-function 'y-or-n-p) #'always))
        (magit-review-discard))
      (should (null (magit-review-test--drawn))))))

(defun magit-review-test--show (mode command &rest args)
  "Call Magit COMMAND with ARGS and return its MODE buffer, files expanded."
  (let ((buffer (save-window-excursion
                  (apply command args)
                  (magit-get-mode-buffer mode))))
    (with-current-buffer buffer
      (magit-review-test--expand))
    buffer))

(defun magit-review-test--walkthrough (base head)
  "Install a walkthrough of the fixture from BASE to HEAD; return its buffer.
Its one step owns a.el, with a finding anchored at line 20 and a general
finding not tied to a line."
  (let ((draft (make-temp-file "magit-review-draft" nil ".json"))
        (walkthrough-open-after-install nil))
    (unwind-protect
        (progn
          (let ((coding-system-for-write 'utf-8))
            (with-temp-file draft
              (json-insert
               `((version . 1)
                 (title . "Fixture change")
                 (branch . "feat/x")
                 (base . ,base)
                 (head . ,head)
                 (steps
                  . [((title . "Line 20")
                      (explanation . "Changes line 20 of a.el.")
                      (files . ["a.el"])
                      (findings
                       . [((severity . "high")
                           (title . "Line 20 is wrong")
                           (body . "The changed line breaks the count.")
                           (anchor . ((file . "a.el") (line . 20))))
                          ((severity . "low")
                           (title . "General remark")
                           (body . "Not tied to a line."))]))])))))
          (let ((result (walkthrough-install draft)))
            (unless (eq (car result) 'ok)
              (ert-fail (list "walkthrough not installed" (cdr result))))
            (save-window-excursion
              (walkthrough-open (cdr result)))))
      (delete-file draft))))

(ert-deftest magit-review-test-drawn-in-diff-buffers ()
  "A comment is drawn in every buffer that shows the same diff, only there.
A committed range is labelled by its commits, so a walkthrough of the
same commits shows a comment made in `magit-diff'."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "Unstaged note"))
    (with-current-buffer (magit-review-test--show 'magit-diff-mode #'magit-diff-unstaged)
      (should (equal (assoc " line 13" (magit-review-test--plain (magit-review-test--drawn)))
                     '(" line 13" . "\n    ▶ Unstaged note"))))
    (with-current-buffer (magit-review-test--show 'magit-diff-mode #'magit-diff-range
                                                  "main..feat/x")
      (should (null (magit-review-test--drawn)))
      (magit-review-test--goto "^@@ -17,7 \\+17,7 @@")
      (magit-review-comment "Range note")
      (should (equal (assoc " line 23" (magit-review-test--plain (magit-review-test--drawn)))
                     '(" line 23" . "\n    ▶ Range note"))))
    (with-current-buffer (magit-review-test--walkthrough base head)
      (should (equal (assoc " line 23" (magit-review-test--plain (magit-review-test--drawn)))
                     '(" line 23" . "\n    ▶ Range note"))))
    (with-current-buffer (magit-review-test--status)
      (should-not (seq-find (lambda (entry) (string-search "Range note" (cdr entry)))
                            (magit-review-test--plain (magit-review-test--drawn))))
      (magit-review-test--send))
    (should (string-match-p
             (concat "^## a\\.el new L17-23 old L17-23 (diff of "
                     base "\\.\\." head ")\n\nRange note$")
             (magit-review-test--prompt)))))

(ert-deftest magit-review-test-revision-comment ()
  "A hunk comment in a commit's revision buffer is labelled with its commits.
Magit records the revision's diff as the range from its parent, so the
label is that range's."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--show 'magit-revision-mode
                                                  #'magit-show-commit head)
      (magit-review-test--goto "^@@ -17,7 \\+17,7 @@")
      (magit-review-comment "Commit note")
      (should (equal (assoc " line 23" (magit-review-test--plain (magit-review-test--drawn)))
                     '(" line 23" . "\n    ▶ Commit note")))
      (magit-review-test--send))
    (should (string-match-p
             (concat "^## a\\.el new L17-23 old L17-23 (diff of " base "\\.\\." head
                     ")\n\nCommit note\n\n```diff\n@@ -17,7 \\+17,7 @@ line 16\n")
             (magit-review-test--prompt)))))

;;; Commits and stashes

(defun magit-review-test--log (&rest args)
  "Show the log of `feat/x' with extra ARGS, such as \"--patch\"; return it."
  (magit-review-test--show 'magit-log-mode #'magit-log-setup-buffer
                           (list "feat/x") (append '("-n256" "--decorate") args) nil))

(defun magit-review-test--short (rev)
  "Return the abbreviated commit id of REV, as git shows it."
  (magit-review-test--git "rev-parse" "--short" rev))

(ert-deftest magit-review-test-commit-in-log ()
  "A comment on a commit line names it by short id and subject, with no patch."
  (magit-review-test--with-repo
    (let ((one (magit-review-test--short "HEAD")))
      (with-current-buffer (magit-review-test--log)
        (magit-review-test--goto " one$")
        (magit-review-comment "Split this")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,(concat one " feat/x one") . "\n    ▶ Split this"))))
        (magit-review-test--send))
      (should (equal (magit-review-test--prompt)
                     (concat "Please address my review comments.  Each one names "
                             magit-review-test--opening-end
                             "## Commit " one " one\n"
                             "\n"
                             "Split this\n"))))))

(ert-deftest magit-review-test-commit-in-status ()
  "A comment on a commit in the status buffer's list is drawn in the log too."
  (magit-review-test--with-repo
    (let ((short-base (magit-review-test--short "main")))
      (with-current-buffer (magit-review-test--status)
        (magit-review-test--goto " base$" 'unpushed)
        (magit-review-comment "Reword")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,(concat short-base " v1 main base") . "\n    ▶ Reword")))))
      (with-current-buffer (magit-review-test--log)
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,(concat short-base " v1 main base") . "\n    ▶ Reword"))))
        (magit-review-test--send))
      (should (string-match-p (concat "^## Commit " short-base " base\n\nReword\n\\'")
                              (magit-review-test--prompt))))))

(ert-deftest magit-review-test-several-commits ()
  "A region over commit lines puts one comment on all of them.
It is drawn once, below the last of them in the buffer, and the prompt
lists them."
  (magit-review-test--with-repo
    (let* ((one (magit-review-test--short "HEAD"))
           (short-base (magit-review-test--short "main"))
           (both (concat "- " one " one\n- " short-base " base\n")))
      (with-current-buffer (magit-review-test--log)
        ;; Selected upwards, so point is on the first of them.
        (magit-review-test--select " base$" " one$")
        (magit-review-comment "Squash these")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,(concat short-base " v1 main base") . "\n    ▶ Squash these")))))
      (with-current-buffer (magit-review-test--status)
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,(concat short-base " v1 main base") . "\n    ▶ Squash these"))))
        (magit-review-test--select " one$" " base$" 'unpushed)
        (magit-review-comment "Or reorder them")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,(concat short-base " v1 main base")
                          . "\n    ▶ Squash these\n    ▶ Or reorder them"))))
        (magit-review-test--send))
      (should (equal (magit-review-test--prompt)
                     (concat "Please address my review comments.  Each one names "
                             magit-review-test--opening-end
                             "## Commits\n\n" both "\nSquash these\n"
                             "\n"
                             "## Commits\n\n" both "\nOr reorder them\n"))))))

(ert-deftest magit-review-test-commit-shown-twice ()
  "A comment on one commit is drawn below every line that shows it.
One on several commits is still drawn once, below the last of them.
With a push branch at `base', the status buffer lists `one' both as
unpushed to it and as unmerged into the upstream."
  (magit-review-test--with-repo
    (magit-review-test--git "push" "--quiet" "origin" "main:refs/heads/feat/x")
    (magit-review-test--git "config" "remote.pushDefault" "origin")
    (let ((one (concat (magit-review-test--short "HEAD") " feat/x one"))
          (short-base (concat (magit-review-test--short "main")
                              " v1 main origin/feat/x base")))
      (with-current-buffer (magit-review-test--status)
        (magit-review-test--goto " one$" 'unpushed)
        (magit-review-comment "Split this")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,one . "\n    ▶ Split this")
                         (,one . "\n    ▶ Split this"))))
        (magit-review-test--select " one$" " base$" 'unpushed)
        (magit-review-comment "Squash these")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,one . "\n    ▶ Split this")
                         (,one . "\n    ▶ Split this")
                         (,short-base . "\n    ▶ Squash these"))))))))

(ert-deftest magit-review-test-rewritten-commit ()
  "A comment on a commit that is rewritten later stays pending, undrawn.
It is listed and handed off with the commit's old id and subject."
  (magit-review-test--with-repo
    (let ((one (concat "## Commit " (magit-review-test--short "HEAD") " one\n\nSplit this")))
      (with-current-buffer (magit-review-test--log)
        (magit-review-test--goto " one$")
        (magit-review-comment "Split this"))
      ;; Reword it, leaving the staged change out.
      (magit-review-test--git "commit" "--quiet" "--amend" "--only" "-m" "one, reworded")
      (with-current-buffer (magit-review-test--log)
        (should (null (magit-review-test--drawn))))
      (with-current-buffer (magit-review-test--status)
        (should (null (magit-review-test--drawn)))
        (should (equal (magit-review-test--texts) '("Split this")))
        (magit-review-list)
        (should (string-search one (with-current-buffer "*magit-review*"
                                     (buffer-string))))
        (magit-review-test--send))
      (should (string-search (concat one "\n") (magit-review-test--prompt))))))

(defun magit-review-test--revision (rev)
  "Show the revision buffer of REV; return it."
  (magit-review-test--show 'magit-revision-mode #'magit-show-commit rev))

(ert-deftest magit-review-test-revision-headers-and-message ()
  "A revision buffer's headers and commit message are on its commit.
A region of the message is quoted, and a commit id that the message
mentions does not make the comment about that commit."
  (magit-review-test--with-repo
    (let ((one (concat "## Commit " (magit-review-test--short "HEAD") " one\n\n")))
      (with-current-buffer (magit-review-test--revision head)
        (magit-review-test--goto (concat "^feat/x " head "$"))
        (magit-review-comment "On the headers")
        (magit-review-test--goto "^Author:")
        (magit-review-comment "On the author")
        (magit-review-test--goto "^one$")
        (magit-review-comment "On the summary")
        (magit-review-test--goto "^Line 20 needs")
        (search-forward base)
        (backward-char)
        (magit-review-comment "On the mention")
        (magit-review-test--goto "^Line 20 needs")
        (search-forward "needs")
        (push-mark (match-beginning 0) t t)
        (search-forward "left out")
        (magit-review-comment "Reword")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,(concat "feat/x " head)
                          . ,(concat "\n    ▶ On the headers"
                                     "\n    ▶ On the author"
                                     "\n    ▶ On the summary"
                                     "\n    ▶ On the mention"
                                     "\n    ▶ Reword")))))
        (magit-review-test--send))
      (should (equal (magit-review-test--prompt)
                     (concat "Please address my review comments.  Each one names "
                             magit-review-test--opening-end
                             one "On the headers\n\n"
                             one "On the author\n\n"
                             one "On the summary\n\n"
                             one "On the mention\n\n"
                             one "> needs what " base " left out\n\nReword\n"))))))

(ert-deftest magit-review-test-revision-parent ()
  "A parent row in a revision buffer is on the parent commit.
The comment is drawn there, in the log and in the parent's own revision
buffer, below its headers."
  (magit-review-test--with-repo
    (let ((short-base (magit-review-test--short "main")))
      (with-current-buffer (magit-review-test--revision head)
        (magit-review-test--goto "^Parent: ")
        (magit-review-comment "Parent note")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,(concat "Parent: " short-base " base") . "\n    ▶ Parent note")))))
      (with-current-buffer (magit-review-test--log)
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `((,(concat short-base " v1 main base") . "\n    ▶ Parent note")))))
      (with-current-buffer (magit-review-test--revision base)
        (let ((drawn (magit-review-test--plain (magit-review-test--drawn))))
          (should (= 1 (length drawn)))
          (should (string-suffix-p (concat " " base) (car (car drawn))))
          (should (equal (cdr (car drawn)) "\n    ▶ Parent note"))))
      (magit-review-test--send)
      (should (equal (magit-review-test--prompt)
                     (concat "Please address my review comments.  Each one names "
                             magit-review-test--opening-end
                             "## Commit " short-base " base\n\nParent note\n"))))))

(ert-deftest magit-review-test-stash ()
  "A stash comment names the stash by short id, `stash@{N}' and message.
It stays on the same stash when another one is pushed, and is drawn in
the status, stash list and stash buffers."
  (magit-review-test--with-repo
    (let ((stash (magit-review-test--short "stash@{0}")))
      (with-current-buffer (magit-review-test--status)
        (magit-review-test--goto "^stash@{0} ")
        (magit-review-comment "Still needed?")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       '(("stash@{0} On feat/x: stashed b" . "\n    ▶ Still needed?")))))
      (magit-review-test--write "README" "fixture changed\n")
      (magit-review-test--git "stash" "push" "--quiet" "-m" "second" "--" "README")
      (with-current-buffer (magit-review-test--status)
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       '(("stash@{1} On feat/x: stashed b" . "\n    ▶ Still needed?")))))
      (with-current-buffer (magit-review-test--show 'magit-stash-mode
                                                    #'magit-stash-show "stash@{1}")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       '(("Unstaged" . "\n    ▶ Still needed?")))))
      (with-current-buffer (magit-review-test--show 'magit-stashes-mode #'magit-stash-list)
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       '(("stash@{1} On feat/x: stashed b" . "\n    ▶ Still needed?"))))
        (magit-review-test--send)
        (should (equal (magit-review-test--prompt)
                       (concat "Please address my review comments.  Each one names "
                               magit-review-test--opening-end
                               "## Stash " stash " (stash@{0}) On feat/x: stashed b\n"
                               "\n"
                               "Still needed?\n")))
        (magit-review-test--select "^stash@{0} " "^stash@{1} ")
        (magit-review-comment "Drop both")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       '(("stash@{1} On feat/x: stashed b"
                          . "\n    ▶ Still needed? (sent)\n    ▶ Drop both"))))
        (magit-review-test--send)
        (should (equal (magit-review-test--prompt)
                       (concat "Please address my review comments.  Each one names "
                               magit-review-test--opening-end
                               "## Stashes\n"
                               "\n"
                               "- " (magit-review-test--short "stash@{0}")
                               " (stash@{0}) On feat/x: second\n"
                               "- " stash " (stash@{1}) On feat/x: stashed b\n"
                               "\n"
                               "Drop both\n")))))))

(ert-deftest magit-review-test-stash-buffer ()
  "A stash buffer as a whole, and its staged and untracked rows, are its stash.
A comment on any of them is a stash comment, drawn on the stash's row."
  (magit-review-test--with-repo
    (magit-review-test--git "stash" "push" "--quiet" "--include-untracked"
                            "-m" "everything")
    (let ((stash (concat "## Stash " (magit-review-test--short "stash@{0}")
                         " (stash@{0}) On feat/x: everything\n\n"))
          (drawn (concat "\n    ▶ Whole stash\n    ▶ Staged part"
                         "\n    ▶ Untracked part\n    ▶ Both parts")))
      (with-current-buffer (magit-review-test--show 'magit-stash-mode
                                                    #'magit-stash-show "stash@{0}")
        (goto-char (point-max))
        (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "Whole stash")))
          (call-interactively #'magit-review-comment))
        (magit-review-test--goto "^Staged")
        (magit-review-comment "Staged part")
        (magit-review-test--goto "^Untracked files")
        (magit-review-comment "Untracked part")
        ;; A region over its rows is on the stash once.
        (magit-review-test--select "^Staged" "^Untracked files")
        (magit-review-comment "Both parts")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `(("Unstaged" . ,drawn)))))
      (with-current-buffer (magit-review-test--status)
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       `(("stash@{0} On feat/x: everything" . ,drawn))))
        (magit-review-test--send))
      (should (equal (magit-review-test--prompt)
                     (concat "Please address my review comments.  Each one names "
                             magit-review-test--opening-end
                             stash "Whole stash\n\n"
                             stash "Staged part\n\n"
                             stash "Untracked part\n\n"
                             stash "Both parts\n"))))))

;;; Groups and other sections

(ert-deftest magit-review-test-groups ()
  "A comment on a group heading is on all its changes, with no patch."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^Staged changes")
      (magit-review-comment "Write a commit message")
      (magit-review-test--goto "^Unstaged changes")
      (magit-review-comment "Stage these?")
      (magit-review-test--goto "^Untracked files")
      (magit-review-comment "Ignore these")
      (should (equal (magit-review-test--plain (magit-review-test--drawn))
                     '(("Untracked files (1)" . "\n    ▶ Ignore these")
                       ("Unstaged changes (1)" . "\n    ▶ Stage these?")
                       ("Staged changes (1)" . "\n    ▶ Write a commit message"))))
      (magit-review-test--send))
    (should (equal (magit-review-test--prompt)
                   (concat "Please address my review comments.  Each one names "
                           magit-review-test--opening-end
                           "## All staged changes\n\nWrite a commit message\n\n"
                           "## All unstaged changes\n\nStage these?\n\n"
                           "## All untracked files\n\nIgnore these\n")))))

(defun magit-review-test--refs ()
  "Show the refs buffer; return it."
  (magit-review-test--show 'magit-refs-mode #'magit-refs-setup-buffer "HEAD" nil))

(ert-deftest magit-review-test-other-sections ()
  "A comment on any other section names its kind, value and heading.
It is drawn below every heading of the same kind and value, so a branch
comment shows in the status and refs buffers alike."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^Head:")
      (magit-review-comment "Rebase onto main")
      (magit-review-test--goto "^Unmerged into")
      (magit-review-comment "Too many")
      (should (equal (magit-review-test--plain (magit-review-test--drawn))
                     '(("Head: feat/x one" . "\n    ▶ Rebase onto main")
                       ("Unmerged into origin/main (2)" . "\n    ▶ Too many")))))
    (with-current-buffer (magit-review-test--refs)
      (let ((drawn (magit-review-test--plain (magit-review-test--drawn))))
        (should (= 1 (length drawn)))
        (should (string-match-p "\\`@ feat/x.* one\\'" (car (car drawn))))
        (should (equal (cdr (car drawn)) "\n    ▶ Rebase onto main")))
      (magit-review-test--send))
    (should (equal (magit-review-test--prompt)
                   (concat "Please address my review comments.  Each one names "
                           magit-review-test--opening-end
                           "## branch feat/x, shown as \"Head: feat/x one\"\n"
                           "\n"
                           "Rebase onto main\n"
                           "\n"
                           "## unpushed @{upstream}.., shown as "
                           "\"Unmerged into origin/main (2)\"\n"
                           "\n"
                           "Too many\n")))))

(ert-deftest magit-review-test-direct-comment-on-tag ()
  "A direct comment works on any item, such as a tag."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--refs)
      (magit-review-test--goto "^  v1 ")
      (magit-review-test--with-main
        (magit-review-comment-send "Is this released?")))
    (should (equal magit-review-test--sent
                   `((,(concat "Here is a review comment: a question or a request.  "
                               "It names " magit-review-test--opening-end
                               "## tag v1, shown as \"v1 base\"\n"
                               "\n"
                               "Is this released?\n")
                      t))))))

(ert-deftest magit-review-test-root-refused ()
  "Commenting on a buffer as a whole is refused before asking for the text."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (goto-char (point-max))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (&rest _) (ert-fail "asked for a comment"))))
        (should (string-match-p
                 "Nothing to comment on here"
                 (cadr (should-error (call-interactively #'magit-review-comment)
                                     :type 'user-error)))))
      (should-error (magit-review-comment "Whole buffer") :type 'user-error)
      (should (null (magit-review-items magit-review-test--repo t))))))

(ert-deftest magit-review-test-branch-region-single ()
  "A region over several branches comments only on the one at point."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--refs)
      (magit-review-test--select "^@ feat/x" "^  main")
      (magit-review-comment "Delete it")
      (let ((drawn (magit-review-test--plain (magit-review-test--drawn))))
        (should (= 1 (length drawn)))
        (should (string-match-p "\\` main.* base\\'" (car (car drawn)))))
      (magit-review-test--send))
    (should (string-match-p "^## branch main, shown as \"main.* base\"\n\nDelete it\n\\'"
                            (magit-review-test--prompt)))
    (should (= 1 (length (magit-review-items magit-review-test--repo t))))))

;;; Diff labels

(ert-deftest magit-review-test-log-patch-label ()
  "A hunk in a log showing patches is labelled with its commit's diff.
So the comment is on the same hunk in the commit's revision buffer and
in a walkthrough of that one commit."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--log "--patch")
      (magit-review-test--goto "^@@ -17,7 \\+17,7 @@")
      (magit-review-comment "Log note")
      (should (equal (magit-review-test--plain (magit-review-test--drawn))
                     '(("modified a.el" . "  [1 review comment]")
                       (" line 23" . "\n    ▶ Log note")))))
    (with-current-buffer (magit-review-test--revision head)
      (should (equal (magit-review-test--plain (magit-review-test--drawn))
                     '(("modified a.el" . "  [1 review comment]")
                       (" line 23" . "\n    ▶ Log note")))))
    (with-current-buffer (magit-review-test--walkthrough base head)
      (should (equal (assoc " line 23" (magit-review-test--plain (magit-review-test--drawn)))
                     '(" line 23" . "\n    ▶ Log note")))
      (magit-review-test--send))
    (should (string-match-p
             (concat "^## a\\.el new L17-23 old L17-23 (diff of " base "\\.\\." head
                     ")\n\nLog note\n")
             (magit-review-test--prompt)))))

(ert-deftest magit-review-test-root-commit-label ()
  "A root commit's hunks are labelled by its full id, however it was named."
  (magit-review-test--with-repo
    (let ((init (magit-review-test--git "rev-parse" "main~1")))
      (with-current-buffer (magit-review-test--revision "main~1")
        (magit-review-test--goto "^@@ -0,0 \\+1 @@")
        (magit-review-comment "Root note")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       '(("new file README" . "  [1 review comment]")
                         ("+fixture" . "\n    ▶ Root note")))))
      (with-current-buffer (magit-review-test--log "--patch")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       '(("new file README" . "  [1 review comment]")
                         ("+fixture" . "\n    ▶ Root note"))))
        (magit-review-test--send))
      (should (equal (magit-review-test--prompt)
                     (concat "Please address my review comments.  Each one names "
                             magit-review-test--opening-end
                             "## README new L1-1 (diff of " init ")\n"
                             "\n"
                             "Root note\n"
                             "\n"
                             "```diff\n@@ -0,0 +1 @@\n+fixture\n```\n"))))))

;;; Walkthrough findings

(defun magit-review-test--goto-finding (title)
  "Move point to the walkthrough finding titled TITLE, the way `n' does."
  (goto-char (point-min))
  (while (not (and (walkthrough-finding-at-point-p)
                   (string-search
                    title
                    (mapconcat
                     #'identity
                     (cons (buffer-substring-no-properties
                            (line-beginning-position) (line-end-position))
                           (mapcan (lambda (overlay)
                                     (delq nil (list (overlay-get overlay 'before-string)
                                                     (overlay-get overlay 'after-string))))
                                   (overlays-at (point))))
                     ""))))
    (walkthrough-next)))

(defun magit-review-test--reply (text)
  "Write TEXT with `@ c' on the finding at point, as the user would."
  (cl-letf (((symbol-function 'read-string) (lambda (&rest _) text)))
    (call-interactively #'magit-review-comment)))

(ert-deftest magit-review-test-findings-and-replies ()
  "Accepted findings and replies go out after the comments, in one prompt.
A reply accepts nothing.  A finding already handed off that is accepted
again goes out once more, as a follow-up."
  (magit-review-test--with-repo
    (let ((label (format "diff of %s..%s" base head))
          (hunk (concat "```diff\n"
                        "@@ -17,7 +17,7 @@ line 16\n"
                        " line 17\n line 18\n line 19\n"
                        "-line 20\n+line 20 changed\n"
                        " line 21\n line 22\n line 23\n"
                        "```\n"))
          ;; walkthrough.el cuts a finding's patch to three rows around
          ;; its anchored line, the removed line counting as one.
          (excerpt (concat "```diff\n"
                           "@@ -18,6 +18,6 @@ line 16\n"
                           " line 18\n line 19\n"
                           "-line 20\n+line 20 changed\n"
                           " line 21\n line 22\n line 23\n"
                           "```\n"))
          (walkthrough (magit-review-test--walkthrough base head)))
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "Line 20 is wrong")
        (walkthrough-accept)
        (magit-review-test--goto-finding "General remark")
        (magit-review-test--reply "Do it anyway.")
        ;; The reply alone does not queue the finding.
        (should (equal (magit-review-test--texts)
                       '("The changed line breaks the count.")))
        (magit-review-test--goto-finding "General remark")
        (walkthrough-accept)
        (magit-review-test--goto "^@@ -17,7 \\+17,7 @@")
        (magit-review-comment "Hunk note")
        (magit-review-test--send))
      (should (equal (magit-review-test--prompt)
                     (concat
                      "Please address my review comments and the review "
                      "findings I accepted.  Each one names "
                      magit-review-test--opening-end
                      "## a.el new L17-23 old L17-23 (" label ")\n"
                      "\n"
                      "Hunk note\n"
                      "\n"
                      hunk
                      "\n"
                      "## Finding [high] Line 20 is wrong: a.el new L20-20 (" label ")\n"
                      "\n"
                      "The changed line breaks the count.\n"
                      "\n"
                      excerpt
                      "\n"
                      "## Finding [low] General remark: no file (" label ")\n"
                      "\n"
                      "Not tied to a line.\n"
                      "\n"
                      "My reply: Do it anyway.\n")))
      (should (null (magit-review-test--texts)))
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "Line 20 is wrong")
        (magit-review-test--reply "Still wrong.")
        (should (null (magit-review-test--texts)))
        (magit-review-test--goto-finding "Line 20 is wrong")
        (walkthrough-accept)
        (magit-review-test--send))
      (should (equal (magit-review-test--prompt)
                     (concat
                      "Please address my review comments and the review "
                      "findings I accepted.  Each one names "
                      magit-review-test--opening-end
                      "## Follow-up on finding [high] Line 20 is wrong: "
                      "a.el new L20-20 (" label ")\n"
                      "\n"
                      "The changed line breaks the count.\n"
                      "\n"
                      "My reply: Still wrong.\n"
                      "\n"
                      excerpt)))
      (should (null (magit-review-test--texts))))))

;;; Sending a finding at once

(defun magit-review-test--send-reply (text &optional no-submit)
  "Send TEXT with `@ d' on the finding at point, as the user would.
With NO-SUBMIT, as with a prefix argument."
  (cl-letf (((symbol-function 'read-string) (lambda (&rest _) text)))
    (let ((current-prefix-arg (and no-submit '(4))))
      (call-interactively #'magit-review-comment-send))))

(defun magit-review-test--ask-main (text &optional no-submit)
  "Send TEXT with `@ d' on the finding at point, with `--main' on.
With NO-SUBMIT, as with a prefix argument."
  (magit-review-test--with-main
    (magit-review-test--send-reply text no-submit)))

(defun magit-review-test--accepted-and-sent-findings ()
  "Return the fixture's accepted and sent findings as (TITLE REPLY FOLLOW-UP SENT)."
  (mapcar (lambda (item)
            (list (plist-get item :title) (plist-get item :reply)
                  (plist-get item :follow-up) (plist-get item :sent)))
          (seq-filter #'magit-review--finding-p
                      (magit-review-items magit-review-test--repo t))))

(defun magit-review-test--finding (walkthrough title)
  "Return the finding titled TITLE as the file of WALKTHROUGH stores it.
WALKTHROUGH is the walkthrough's buffer."
  (seq-some (lambda (step)
              (seq-find (lambda (finding) (equal (alist-get 'title finding) title))
                        (alist-get 'findings step)))
            (alist-get 'steps (walkthrough--read
                               (with-current-buffer walkthrough (magit-buffer-value))))))

(ert-deftest magit-review-test-direct-comment-on-finding ()
  "`@ d' on a finding hands it off alone at once with what the user typed.
Here it asks the main instance (`--main').  The text is not kept as the finding's reply and no mark changes: an
unmarked, an accepted, a dismissed and a sent finding stay what they
were.  Other pending items stay queued."
  (magit-review-test--with-repo
    (let ((label (format "diff of %s..%s" base head))
          (intro (concat "Here is a review finding with my reply: a question or "
                         "a request.  It names " magit-review-test--opening-end))
          (excerpt (concat "```diff\n"
                           "@@ -18,6 +18,6 @@ line 16\n"
                           " line 18\n line 19\n"
                           "-line 20\n+line 20 changed\n"
                           " line 21\n line 22\n line 23\n"
                           "```\n"))
          (walkthrough (magit-review-test--walkthrough base head)))
      (with-current-buffer walkthrough
        (magit-review-test--goto "^@@ -17,7 \\+17,7 @@")
        (magit-review-comment "Hunk note")
        (magit-review-test--goto-finding "Line 20 is wrong")
        (walkthrough-accept)
        (magit-review-test--goto-finding "General remark")
        (magit-review-test--reply "Kept reply.")
        (magit-review-test--goto-finding "General remark")
        ;; An empty text is refused and nothing is sent.
        (should-error (magit-review-test--ask-main "  ") :type 'user-error)
        (should (null magit-review-test--sent))
        ;; The text is read without the reply as its initial text, and it
        ;; is not stored as the reply.
        (let ((initial 'unread))
          (cl-letf (((symbol-function 'read-string)
                     (lambda (_prompt &optional init &rest _)
                       (setq initial init)
                       "Why?"))
                    ((symbol-function 'walkthrough-reply)
                     (lambda (&rest _) (ert-fail "the text was stored as a reply"))))
            (magit-review-test--with-main
              (call-interactively #'magit-review-comment-send)))
          (should (member initial '(nil "")))))
      (should (equal magit-review-test--sent
                     `((,(concat intro
                                 "## Finding [low] General remark: no file (" label ")\n"
                                 "\n"
                                 "Not tied to a line.\n"
                                 "\n"
                                 "My reply: Why?\n")
                        t))))
      ;; An unmarked finding stays unmarked, with the reply it had.
      (let ((finding (magit-review-test--finding walkthrough "General remark")))
        (should-not (alist-get 'state finding))
        (should-not (alist-get 'follow_up finding))
        (should (equal (alist-get 'reply finding) "Kept reply.")))
      (should (equal (magit-review-test--texts)
                     '("Hunk note" "The changed line breaks the count.")))
      ;; An accepted finding stays accepted and pending; with a prefix
      ;; argument it is only pasted.
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "Line 20 is wrong")
        (magit-review-test--ask-main "Paste only" t))
      (should (equal (car magit-review-test--sent)
                     (list (concat intro
                                   "## Finding [high] Line 20 is wrong: a.el new L20-20 ("
                                   label ")\n"
                                   "\n"
                                   "The changed line breaks the count.\n"
                                   "\n"
                                   "My reply: Paste only\n"
                                   "\n"
                                   excerpt)
                           nil)))
      (should (equal (magit-review-test--accepted-and-sent-findings)
                     '(("Line 20 is wrong" nil nil nil))))
      ;; A dismissed finding stays dismissed.
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "General remark")
        (walkthrough-dismiss)
        (magit-review-test--goto-finding "General remark")
        (magit-review-test--ask-main "And?"))
      (should (= 3 (length magit-review-test--sent)))
      (should (string-suffix-p "My reply: And?\n" (magit-review-test--prompt)))
      (should (equal (alist-get 'state (magit-review-test--finding
                                        walkthrough "General remark"))
                     "dismissed"))
      ;; A sent finding stays sent, and is no follow-up.
      (with-current-buffer walkthrough
        (magit-review-test--send)
        (magit-review-test--goto-finding "Line 20 is wrong")
        (magit-review-test--ask-main "Still?"))
      (should (= 5 (length magit-review-test--sent)))
      (should (string-match-p "^## Finding \\[high\\] Line 20 is wrong: .* \\[already sent\\]$"
                              (magit-review-test--prompt)))
      (should (string-match-p "^My reply: Still\\?$" (magit-review-test--prompt)))
      (let ((finding (magit-review-test--finding walkthrough "Line 20 is wrong")))
        (should (equal (alist-get 'state finding) "sent"))
        (should-not (alist-get 'follow_up finding))
        (should-not (alist-get 'reply finding)))
      (should (null (magit-review-test--texts))))))

;; `walkthrough--installed' is stubbed: the bug was a walkthrough not among them.
(ert-deftest magit-review-test-direct-reply-to-uninstalled-walkthrough ()
  "`@ d' hands off the finding of a walkthrough not among the installed ones."
  (magit-review-test--with-repo
    (let ((walkthrough (magit-review-test--walkthrough base head)))
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "General remark")
        (cl-letf (((symbol-function 'walkthrough--installed) #'ignore))
          (magit-review-test--ask-main "Why?")))
      (should (= 1 (length magit-review-test--sent)))
      (should (string-suffix-p "\n\nNot tied to a line.\n\nMy reply: Why?\n"
                               (caar magit-review-test--sent))))))

;;; Threads

(ert-deftest magit-review-test-thread-mode ()
  "A thread per item is the default for `@ d'; `--main' turns it off.
Saved values of the removed options `--thread' and `--new-thread' are
ignored."
  (dolist (case '((() . item)
                  (("--thread") . item)
                  (("--new-thread") . item)
                  (("--main") . nil)
                  (("--main" "--thread") . nil)))
    (magit-review-test--with-options (car case)
      (should (eq (magit-review--thread-mode) (cdr case))))))

(ert-deftest magit-review-test-thread-options-remembered ()
  "The `@' options keep their value on exit and quit, and only `@ d'
reads them: `@ c', `@ l', `@ s' and `@ p' never consult the thread mode."
  (should (equal (oref (get 'magit-review 'transient--prefix) remember-value)
                 '(exit quit)))
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (cl-letf (((symbol-function 'magit-review--thread-mode)
                 (lambda () (error "Thread mode consulted"))))
        (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
        (magit-review-comment "First")
        (magit-review-list)
        (should (equal (magit-review-test--texts) '("First")))
        (save-current-buffer (magit-review-paste))
        (magit-review-comment "Second")
        (magit-review-test--send)
        (should (= 2 (length magit-review-test--sent)))))))

(defvar magit-review-test--thread-id nil
  "When non-nil, the id the three-argument agent returns for a string THREAD.
It stands for a thread whose conversation got a new id.")

(defmacro magit-review-test--with-threads (&rest body)
  "Run BODY with a three-argument agent and the default options of `@'.
Each hand-off pushes its arguments, (TEXT SUBMIT) or (TEXT SUBMIT THREAD),
onto `magit-review-test--sent'.  The agent returns what the send
function's contract says: its own buffer without THREAD, the string
\"thread-1\" for `new', and for a string THREAD that string, or
`magit-review-test--thread-id' when a test has set it."
  (declare (indent 0))
  `(let ((magit-review-test--thread-id nil)
         (magit-review-send-function
          (lambda (text submit &rest thread)
            (push (append (list text submit) thread) magit-review-test--sent)
            (pcase (car thread)
              ('nil (magit-review-test--agent))
              ('new "thread-1")
              (id (or magit-review-test--thread-id id))))))
     (magit-review-test--with-options nil
       ,@body)))

(defun magit-review-test--comment (text)
  "Return the fixture's latest review comment with TEXT."
  (or (seq-find (lambda (c) (equal (plist-get c :text) text))
                magit-review-comments)
      (ert-fail (list "no comment" text))))

(defun magit-review-test--threads-used ()
  "Return the THREAD argument of each hand-off, oldest first."
  (reverse (mapcar #'caddr magit-review-test--sent)))

(ert-deftest magit-review-test-thread-only-direct-comments ()
  "Only `@ d' goes to a thread.
`@ s' and `@ p' go to the main conversation with two arguments and link
no item to a thread; `C-u @ d' only pastes into the thread."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "First")
      (magit-review-test--with-threads
        (magit-review-test--send)
        (should (equal (mapcar #'cdr magit-review-test--sent) '((t))))
        (magit-review-comment "Second")
        (save-current-buffer (magit-review-paste))
        (should (equal (cdar magit-review-test--sent) '(nil)))
        (should-not (plist-get (magit-review-test--comment "First") :thread))
        (should-not (plist-get (magit-review-test--comment "Second") :thread))
        (magit-review-test--goto "^@@ -1,2 \\+1,2 @@" 'staged)
        (magit-review-comment-send "Why staged?")
        (should (equal (cdar magit-review-test--sent) '(t new)))
        ;; The thread is shown by the send function, not by the hand-off:
        ;; what it returned is an id, not a buffer.
        (magit-review-test--goto "^Untracked files")
        (magit-review-comment-send "Paste only" t)
        (should (equal (cdar magit-review-test--sent) '(nil new)))
        (should (= 4 (length magit-review-test--sent)))
        (should (null (magit-review-test--texts)))))))

(ert-deftest magit-review-test-thread-per-item-comments ()
  "A direct comment starts a thread, whose id becomes the comment's.
A later direct comment on the same target goes back to that thread, and
one on another target starts its own.  When the thread comes back under
another id, that id replaces the stored one."
  (magit-review-test--with-repo
    (magit-review-test--with-threads
      (with-current-buffer (magit-review-test--status)
        (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
        (magit-review-comment-send "First")
        (should (equal (magit-review-test--threads-used) '(new)))
        (should (equal (plist-get (magit-review-test--comment "First") :thread)
                       "thread-1"))
        (magit-review-comment-send "Again")
        (should (equal (magit-review-test--threads-used) '(new "thread-1")))
        (should (equal (plist-get (magit-review-test--comment "Again") :thread)
                       "thread-1"))
        ;; The thread was resumed, or replaced, under another id.
        (setq magit-review-test--thread-id "thread-2")
        (magit-review-comment-send "Moved")
        (should (equal (magit-review-test--threads-used)
                       '(new "thread-1" "thread-1")))
        (should (equal (plist-get (magit-review-test--comment "Moved") :thread)
                       "thread-2"))
        (setq magit-review-test--thread-id nil)
        (magit-review-comment-send "After")
        (should (equal (caddr (car magit-review-test--sent)) "thread-2"))
        ;; A direct comment on another target starts its own thread.
        (magit-review-test--goto "^modified +a\\.el$" 'unstaged)
        (magit-review-comment-send "Whole file")
        (should (eq (caddr (car magit-review-test--sent)) 'new))
        (should (equal (plist-get (magit-review-test--comment "Whole file") :thread)
                       "thread-1"))
        ;; Every one of them was marked sent.
        (should (null (magit-review-test--texts)))))))

(ert-deftest magit-review-test-thread-drawn ()
  "A comment that has a thread says so where it is drawn."
  (magit-review-test--with-repo
    (magit-review-test--with-threads
      (with-current-buffer (magit-review-test--status)
        (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
        (magit-review-comment "Queued")
        (magit-review-comment-send "Asked")
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       '(("modified a.el" . "  [2 review comments]")
                         (" line 13" . "\n    ▶ Queued\n    ▶ Asked (sent) · thread"))))))))

(ert-deftest magit-review-test-thread-main-option ()
  "With `--main', a direct comment goes to the main instance.
The send function gets exactly two arguments, the prompt has no footer,
and no thread id is stored, though the target has a thread."
  (magit-review-test--with-repo
    (magit-review-test--with-threads
      (let ((magit-review-thread-footer-function (lambda (key) (concat "Footer " key))))
        (with-current-buffer (magit-review-test--status)
          (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
          (magit-review-comment-send "First")
          (magit-review-test--with-main
            (magit-review-comment-send "Main"))
          (should (equal (mapcar #'length magit-review-test--sent) '(2 3)))
          (should (equal (cdar magit-review-test--sent) '(t)))
          (should-not (string-search "Footer" (magit-review-test--prompt)))
          (should-not (plist-get (magit-review-test--comment "Main") :thread))
          (should (plist-get (magit-review-test--comment "Main") :sent)))))))

(ert-deftest magit-review-test-thread-footer ()
  "A threaded direct comment's prompt ends with the footer for its item key.
Without a footer function the prompt has no extra line."
  (magit-review-test--with-repo
    (magit-review-test--with-threads
      (with-current-buffer (magit-review-test--status)
        (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
        (let ((magit-review-thread-footer-function nil))
          (magit-review-comment-send "Same"))
        (let* ((plain (magit-review-test--prompt))
               (keys nil)
               (magit-review-thread-footer-function
                (lambda (key)
                  (push key keys)
                  (format "Side discussion about `%s'." key))))
          (should (string-suffix-p "\n```\n" plain))
          (magit-review-comment-send "Same")
          (let ((key (magit-review-item-key (magit-review-test--comment "Same"))))
            (should (string-match-p "\\`comment:[0-9]+\\'" key))
            (should (equal keys (list key)))
            (should (equal (magit-review-test--prompt)
                           (concat plain "\n"
                                   (format "Side discussion about `%s'." key)))))
          ;; A footer function that returns nothing adds nothing.
          (let ((magit-review-thread-footer-function #'ignore))
            (magit-review-comment-send "Same"))
          (should (equal (magit-review-test--prompt) plain)))))))

(ert-deftest magit-review-test-thread-finding ()
  "`@ d' on a finding goes to the finding's thread, or starts one.
The id comes from `walkthrough-finding-thread' and the one the send
function returns is stored with `walkthrough-set-thread'.  The finding
is neither accepted nor marked sent, and the text is not its reply."
  (magit-review-test--with-repo
    (let* ((walkthrough (magit-review-test--walkthrough base head))
           (file (with-current-buffer walkthrough (magit-buffer-value)))
           (id (alist-get 'id (magit-review-test--finding walkthrough "General remark")))
           (stored nil)
           (calls nil)
           (magit-review-thread-footer-function (lambda (key) (concat "Footer " key))))
      (magit-review-test--with-threads
        (cl-letf (((symbol-function 'walkthrough-finding-thread)
                   (lambda (f i)
                     (should (equal (list f i) (list file id)))
                     stored))
                  ((symbol-function 'walkthrough-set-thread)
                   (lambda (f i thread)
                     (should (equal (list f i) (list file id)))
                     (push thread calls)
                     (setq stored thread))))
          (with-current-buffer walkthrough
            (magit-review-test--goto-finding "General remark")
            (magit-review-test--send-reply "Why?")
            (should (equal (magit-review-test--threads-used) '(new)))
            (should (equal calls '("thread-1")))
            (should (string-match-p "\n\nMy reply: Why\\?\n\nFooter finding:"
                                    (magit-review-test--prompt)))
            (should (string-suffix-p
                     (format "\nFooter finding:%s:%s" (file-name-nondirectory file) id)
                     (magit-review-test--prompt)))
            ;; The next one goes back to the stored thread; pasting too.
            (magit-review-test--goto-finding "General remark")
            (magit-review-test--send-reply "And now?" t)
            (should (equal (cdar magit-review-test--sent) '(nil "thread-1")))
            (should (equal stored "thread-1"))
            ;; A thread that came back under another id is stored anew.
            (setq magit-review-test--thread-id "thread-2")
            (magit-review-test--goto-finding "General remark")
            (magit-review-test--send-reply "Still there?")
            (should (equal (caddr (car magit-review-test--sent)) "thread-1"))
            (should (equal stored "thread-2"))
            (should (equal (car calls) "thread-2")))))
      ;; Asking in a thread neither accepts a finding nor marks it sent.
      (should (null (magit-review-test--accepted-and-sent-findings)))
      (let ((finding (magit-review-test--finding walkthrough "General remark")))
        (should-not (alist-get 'state finding))
        (should-not (alist-get 'reply finding))))))

(ert-deftest magit-review-test-thread-finding-stored-in-file ()
  "A finding's thread id is kept in its walkthrough's file.
So the next `@ d' on it finds the thread without anything in memory."
  (magit-review-test--with-repo
    (let ((walkthrough (magit-review-test--walkthrough base head)))
      (magit-review-test--with-threads
        (with-current-buffer walkthrough
          (magit-review-test--goto-finding "Line 20 is wrong")
          (magit-review-test--send-reply "Why?")
          (should (equal (alist-get 'thread (magit-review-test--finding
                                             walkthrough "Line 20 is wrong"))
                         "thread-1"))
          (magit-review-test--goto-finding "Line 20 is wrong")
          (magit-review-test--send-reply "And now?")
          (should (equal (magit-review-test--threads-used) '(new "thread-1"))))))))

(ert-deftest magit-review-test-thread-failure-sends-nothing ()
  "When the agent or the thread cannot be reached, nothing is marked sent.
No thread id is stored either, on a comment or on a finding."
  (magit-review-test--with-repo
    (let ((walkthrough (magit-review-test--walkthrough base head))
          (magit-review-send-function
           (lambda (_text _submit &optional _thread)
             (user-error "No conversation id"))))
      (magit-review-test--with-options nil
        (with-current-buffer walkthrough
          (magit-review-test--goto-finding "Line 20 is wrong")
          (walkthrough-accept)
          (magit-review-test--goto "^@@ -17,7 \\+17,7 @@")
          (magit-review-comment "Hunk note")
          (should-error (magit-review-test--send) :type 'user-error)
          (should-error (magit-review-comment-send "Now") :type 'user-error)
          (magit-review-test--goto-finding "General remark")
          (should-error (magit-review-test--send-reply "Why?") :type 'user-error)))
      (should (equal (magit-review-test--texts)
                     '("Hunk note" "Now" "The changed line breaks the count.")))
      (should-not (plist-get (magit-review-test--comment "Now") :thread))
      (should-not (alist-get 'thread (magit-review-test--finding
                                      walkthrough "General remark")))
      (should (equal (magit-review-test--accepted-and-sent-findings)
                     '(("Line 20 is wrong" nil nil nil)))))))

(ert-deftest magit-review-test-show-main ()
  "`@ m' calls the configured function, and is offered only when one is set."
  (let* ((calls 0)
         (magit-review-show-main-function (lambda () (cl-incf calls))))
    (magit-review-show-main)
    (should (= calls 1)))
  (let ((magit-review-show-main-function nil))
    (should-error (magit-review-show-main) :type 'user-error))
  (should (transient-get-suffix 'magit-review "m"))
  (should (transient-get-suffix 'magit-review "-m"))
  (should-error (transient-get-suffix 'magit-review "-t")))

;;; Item keys

(ert-deftest magit-review-test-comment-ids ()
  "Every comment gets an integer :id that no other comment has.
The id is not part of what the comment is on."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "A")
      (magit-review-comment "B")
      (magit-review-test--goto "^Untracked files")
      (magit-review-test--with-main (magit-review-comment-send "C")))
    (let ((ids (mapcar (lambda (c) (plist-get c :id)) magit-review-comments)))
      (should (equal (length ids) 3))
      (should (seq-every-p #'integerp ids))
      (should (equal (length (delete-dups (copy-sequence ids))) 3)))
    (should (equal (magit-review--comment-target (magit-review-test--comment "A"))
                   (magit-review--comment-target (magit-review-test--comment "B"))))
    (let ((target (magit-review--comment-target
                   (append (magit-review-test--comment "A")
                           (list :outcome "Agreed." :design-note "x-1")))))
      (should-not (plist-member target :id))
      (should-not (plist-member target :outcome))
      (should-not (plist-member target :design-note)))))

(ert-deftest magit-review-test-item-key ()
  "A comment's key holds its id; a finding's its file's base name and id.
The base name of a tour or audit holds colons itself."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "A"))
    (let ((comment (magit-review-test--comment "A")))
      (should (equal (magit-review-item-key comment)
                     (format "comment:%d" (plist-get comment :id)))))
    (let ((walkthrough (magit-review-test--walkthrough base head)))
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "General remark")
        (walkthrough-accept))
      (let ((item (car (seq-filter #'magit-review--finding-p
                                   (magit-review-items magit-review-test--repo)))))
        (should (equal (plist-get item :title) "General remark"))
        (should (equal (magit-review-item-key item)
                       (concat "finding:feat%2Fx.json:" (plist-get item :id))))))
    (should (equal (magit-review-item-key
                    (list :kind 'finding
                          :walkthrough "/repo/.git/walkthroughs/:audit:workstation%2Fagents.json"
                          :id "s1-f2"))
                   "finding::audit:workstation%2Fagents.json:s1-f2"))))

(ert-deftest magit-review-test-resolve-key ()
  "A key resolves to its comment, or to its finding's installed file and id.
A finding key is cut at its last colon, so a base name may hold colons.
An unknown key and the key of a discarded comment resolve to nothing."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (magit-review-test--goto "^@@ -7,7 \\+7,7 @@")
      (magit-review-comment "A"))
    (let* ((repo magit-review-test--repo)
           (comment (magit-review-test--comment "A"))
           (comment-key (magit-review-item-key comment))
           (walkthrough (magit-review-test--walkthrough base head))
           (file (with-current-buffer walkthrough (magit-buffer-value)))
           (audit (expand-file-name ":audit:workstation%2Fagents.json"
                                    (file-name-directory file))))
      (should (eq (magit-review--resolve-key repo comment-key) comment))
      (should (equal (file-name-nondirectory file) "feat%2Fx.json"))
      (should (equal (magit-review--resolve-key repo "finding:feat%2Fx.json:s1-f2")
                     (list 'finding file "s1-f2")))
      ;; A second installed file whose name holds colons.
      (copy-file file audit)
      (should (equal (magit-review--resolve-key
                      repo "finding::audit:workstation%2Fagents.json:s1-f1")
                     (list 'finding audit "s1-f1")))
      (should-not (magit-review--resolve-key repo "comment:999999"))
      (should-not (magit-review--resolve-key repo "comment:x"))
      (should-not (magit-review--resolve-key repo "finding:other.json:s1-f1"))
      (should-not (magit-review--resolve-key repo "finding:s1-f1"))
      (should-not (magit-review--resolve-key repo "nothing"))
      (with-current-buffer (magit-review-test--status)
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
          (magit-review-discard)))
      (should-not (magit-review--resolve-key repo comment-key)))))

;;; Outcomes

(ert-deftest magit-review-test-set-outcome-comment ()
  "An outcome is recorded on the comment its key names, and drawn with it.
An unknown key and an outcome that is too long are refused in one line."
  (magit-review-test--with-repo
    (magit-review-test--queue "A")
    (let* ((repo magit-review-test--repo)
           (status (magit-review-test--status))
           (comment (magit-review-test--comment "A"))
           (key (magit-review-item-key comment))
           (recorded (concat "Recorded on " (magit-review--heading comment))))
      (should (string-match-p "\\`Recorded on a\\.el new L7-13 old L7-13 (" recorded))
      (should (equal (magit-review-set-outcome repo key "Rename it.") recorded))
      (should (equal (plist-get comment :outcome) "Rename it."))
      (should-not (plist-get comment :design-note))
      (should-not (plist-get comment :sent))
      ;; A design note comes with its outcome, which replaces the old one.
      (should (equal (magit-review-set-outcome repo key "Split it." "bd-7") recorded))
      (should (equal (plist-get comment :outcome) "Split it."))
      (should (equal (plist-get comment :design-note) "bd-7"))
      ;; A new outcome without a note keeps the note there is.
      (magit-review-set-outcome repo key "Split it\nin two.")
      (should (equal (plist-get comment :outcome) "Split it\nin two."))
      (should (equal (plist-get comment :design-note) "bd-7"))
      (should (eq (magit-review--resolve-key repo key) comment))
      ;; The Magit buffers of the repository were redrawn, the outcome on
      ;; a second line below the comment.
      (with-current-buffer status
        (let ((drawn (magit-review-test--drawn)))
          (should (equal (magit-review-test--plain drawn)
                         '(("modified a.el" . "  [1 review comment]")
                           (" line 13" . "\n    ▶ A\n    ⊙ Split it in two."))))
          (should (eq (magit-review-test--face-at (cdadr drawn) "▶")
                      'magit-review-comment))
          (should (eq (magit-review-test--face-at (cdadr drawn) "⊙")
                      'magit-review-outcome))))
      ;; Refusals name the argument, in one line, and change nothing.
      (let ((err (should-error (magit-review-set-outcome repo "comment:999999" "No."))))
        (should (equal (error-message-string err)
                       "item: no review item comment:999999")))
      (let ((err (should-error (magit-review-set-outcome
                                repo key (make-string 742 ?x)))))
        (should (equal (error-message-string err)
                       "outcome: 742 characters, at most 600; put the rest in a design note")))
      (should (equal (plist-get comment :outcome) "Split it\nin two."))
      (should (equal (magit-review-set-outcome repo key (make-string 600 ?x)) recorded))
      ;; An empty outcome removes it, and the note that belonged to it.
      (magit-review-set-outcome repo key " ")
      (should-not (plist-get comment :outcome))
      (should-not (plist-get comment :design-note))
      (with-current-buffer status
        (should (equal (magit-review-test--plain (magit-review-test--drawn))
                       '(("modified a.el" . "  [1 review comment]")
                         (" line 13" . "\n    ▶ A"))))))))

(ert-deftest magit-review-test-set-outcome-finding ()
  "A finding key hands the outcome to the walkthrough that holds the finding."
  (magit-review-test--with-repo
    (let* ((repo magit-review-test--repo)
           (walkthrough (magit-review-test--walkthrough base head))
           (file (with-current-buffer walkthrough (magit-buffer-value)))
           (recorded (format "Recorded on Finding [low] General remark: no file (diff of %s..%s)"
                             base head))
           calls)
      (cl-letf (((symbol-function 'walkthrough-set-outcome)
                 (lambda (&rest args) (push args calls))))
        (should (equal (magit-review-set-outcome
                        repo "finding:feat%2Fx.json:s1-f2" "Leave it." "bd-3")
                       recorded))
        (should (equal calls (list (list file "s1-f2" "Leave it." "bd-3"))))
        (should (equal (magit-review-set-outcome
                        repo "finding:feat%2Fx.json:s1-f2" "Leave it.")
                       recorded))
        (should (equal (car calls) (list file "s1-f2" "Leave it." nil)))
        ;; A file that is not installed, and an id the file does not have.
        (dolist (key '("finding:other.json:s1-f2" "finding:feat%2Fx.json:s9-f9"))
          (let ((err (should-error (magit-review-set-outcome repo key "No."))))
            (should (equal (error-message-string err)
                           (concat "item: no review item " key)))))
        (let ((err (should-error (magit-review-set-outcome
                                  repo "finding:feat%2Fx.json:s1-f2"
                                  (make-string 601 ?x)))))
          (should (equal (error-message-string err)
                         "outcome: 601 characters, at most 600; put the rest in a design note")))
        (should (= 2 (length calls))))
      ;; For real, the outcome lands in the file, marks nothing and reaches
      ;; the hand-off prompt once the finding is accepted.
      (should (equal (magit-review-set-outcome
                      repo "finding:feat%2Fx.json:s1-f2" "Leave it." "bd-3")
                     recorded))
      (let ((finding (magit-review-test--finding walkthrough "General remark")))
        (should (equal (alist-get 'outcome finding) "Leave it."))
        (should (equal (alist-get 'design_note finding) "bd-3"))
        (should-not (alist-get 'state finding)))
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "General remark")
        (walkthrough-accept)
        (magit-review-test--send))
      (should (string-suffix-p
               (concat "\n\nNot tied to a line.\n"
                       "\n"
                       "Agreed outcome (from a discussion that is not in this conversation):\n"
                       "> Leave it.\n"
                       "Design note: bd-3\n")
               (magit-review-test--prompt))))))

(ert-deftest magit-review-test-format-outcome ()
  "An item with an outcome is formatted with it, quoted, and its design note."
  (let* ((magit-review-design-note-hint nil)
         (opening "Agreed outcome (from a discussion that is not in this conversation):\n")
         (plain (list :repo "/r/" :target 'group :group 'staged
                      :text "Why staged?" :sent nil :id 1))
         (agreed (append plain (list :outcome "Keep it staged.\nSplit the commit.")))
         (noted (append agreed (list :design-note "bd-12")))
         (diff (list :repo "/r/" :target 'diff :file "a.el" :where "unstaged changes"
                     :new '(1 . 1) :old nil :patch "@@ -1 +1 @@\n+x\n"
                     :text "Why?" :sent nil :id 2 :outcome "Drop it.")))
    ;; The package's own default names no tracker.
    (should-not (default-toplevel-value 'magit-review-design-note-hint))
    (should-not (string-search "Agreed outcome" (magit-review-format (list plain))))
    (should (string-suffix-p
             (concat "\n\nWhy staged?\n\n" opening
                     "> Keep it staged.\n> Split the commit.\n")
             (magit-review-format (list agreed))))
    (should (string-suffix-p
             (concat "\n\nWhy staged?\n\n" opening
                     "> Keep it staged.\n> Split the commit.\nDesign note: bd-12\n")
             (magit-review-format (list noted))))
    ;; The hint follows the note's id, which stands in for `<id>' in it.
    (let ((magit-review-design-note-hint "(see the tracker)"))
      (should (string-suffix-p "> Split the commit.\nDesign note: bd-12 (see the tracker)\n"
                               (magit-review-format (list noted)))))
    (let ((magit-review-design-note-hint "(read it with `bd show <id>`)"))
      (should (string-suffix-p
               "> Split the commit.\nDesign note: bd-12 (read it with `bd show bd-12`)\n"
               (magit-review-format (list noted))))
      ;; Without a note there is no such line, whatever the hint.
      (should-not (string-search "Design note" (magit-review-format (list agreed)))))
    ;; The block closes its item: below the patch and above the next item.
    (should (string-suffix-p
             (concat "\n\nWhy?\n\n```diff\n@@ -1 +1 @@\n+x\n```\n\n"
                     opening "> Drop it.\n"
                     "\n## All staged changes\n\nWhy staged?\n")
             (magit-review-format (list diff plain))))))

(ert-deftest magit-review-test-edit-outcome ()
  "`@ e' edits the outcome of a comment, or of the finding at point.
The comments that have an outcome are offered, the one on the thing at
point first; an empty text removes the outcome and the design note."
  (magit-review-test--with-repo
    (should (memq 'magit-review-edit-outcome
                  (flatten-tree (transient-get-suffix 'magit-review "e"))))
    (magit-review-test--queue "First" "Second" "Third")
    (let ((first (magit-review-test--comment "First"))
          (second (magit-review-test--comment "Second"))
          (third (magit-review-test--comment "Third"))
          offered initial)
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_prompt collection &rest _)
                   (setq offered (all-completions "" collection))
                   (car offered)))
                ((symbol-function 'read-string)
                 (lambda (_prompt &optional init &rest _)
                   (setq initial init)
                   "New outcome.")))
        (with-current-buffer (magit-review-test--status)
          ;; No comment has an outcome yet.
          (should-error (call-interactively #'magit-review-edit-outcome)
                        :type 'user-error)
          (plist-put first :outcome "First outcome.")
          (plist-put second :outcome "Second outcome.")
          (plist-put second :design-note "bd-2")
          ;; Point is on the second comment's hunk, so that one comes first.
          (magit-review-test--goto "^@@ -1,2 \\+1,2 @@" 'staged)
          (call-interactively #'magit-review-edit-outcome)
          (should (= 2 (length offered)))
          (should (string-search "Second" (car offered)))
          (should (string-search "First" (cadr offered)))
          (should (equal initial "Second outcome."))
          (should (equal (plist-get second :outcome) "New outcome."))
          (should (equal (plist-get second :design-note) "bd-2"))
          (should (equal (plist-get first :outcome) "First outcome."))
          (should-not (plist-get third :outcome))
          ;; The buffer was redrawn with the new text.
          (should (seq-some (lambda (entry) (string-search "⊙ New outcome." (cdr entry)))
                            (magit-review-test--drawn)))
          ;; Elsewhere they come oldest first.
          (magit-review-test--goto "^Untracked files")
          (call-interactively #'magit-review-edit-outcome)
          (should (string-search "First" (car offered)))
          (should (equal initial "First outcome."))
          (should (equal (plist-get first :outcome) "New outcome."))))
      ;; An empty text removes the outcome and the design note.
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_prompt collection &rest _)
                   (seq-find (lambda (choice) (string-search "Second" choice))
                             (all-completions "" collection))))
                ((symbol-function 'read-string) (lambda (&rest _) "  ")))
        (with-current-buffer (magit-review-test--status)
          (call-interactively #'magit-review-edit-outcome)))
      (should-not (plist-get second :outcome))
      (should-not (plist-get second :design-note))
      (should (equal (plist-get first :outcome) "New outcome.")))
    ;; On a walkthrough finding it is the finding's outcome that is edited.
    (let ((walkthrough (magit-review-test--walkthrough base head))
          (calls 0))
      (cl-letf (((symbol-function 'walkthrough-edit-outcome)
                 (lambda (&rest _) (interactive) (cl-incf calls)))
                ((symbol-function 'completing-read)
                 (lambda (&rest _) (ert-fail "a comment was offered on a finding"))))
        (with-current-buffer walkthrough
          (magit-review-test--goto-finding "General remark")
          (call-interactively #'magit-review-edit-outcome)))
      (should (= calls 1)))))

(ert-deftest magit-review-test-walkthrough-comment-outcome ()
  "A step comment's outcome is passed on to the walkthrough that draws it."
  (magit-review-test--with-repo
    (let ((walkthrough (magit-review-test--walkthrough base head)))
      (with-current-buffer walkthrough
        (magit-review-test--goto "^Step 1/1")
        (magit-review-comment "Why one step?")
        (let ((label (walkthrough-diff-label)))
          (should (equal (magit-review-walkthrough-comments label)
                         (list (append (list :text "Why one step?" :sent nil :outcome nil)
                                       (plist-get (magit-review-test--comment "Why one step?")
                                                  :step)))))
          (magit-review-set-outcome
           magit-review-test--repo
           (magit-review-item-key (magit-review-test--comment "Why one step?"))
           "It is one concept.")
          (should (equal (plist-get (car (magit-review-walkthrough-comments label))
                                    :outcome)
                         "It is one concept.")))))))

;;; The hand-off buffer

(defconst magit-review-test--instructions
  '((overview . "Plan first.")
    (implement . "Do it now.")
    (spec . "Spec it first."))
  "Route instructions of the hand-off buffer's tests.")

(defun magit-review-test--handoff ()
  "Return the fixture's hand-off buffer, or nil when there is none."
  (seq-find (lambda (buffer)
              (with-current-buffer buffer
                (and (derived-mode-p 'magit-review-handoff-mode)
                     (equal (expand-file-name default-directory)
                            magit-review-test--repo))))
            (buffer-list)))

(defmacro magit-review-test--in-handoff (&rest body)
  "Run BODY in the fixture's hand-off buffer; fail when there is none."
  (declare (indent 0))
  `(with-current-buffer (or (magit-review-test--handoff)
                            (ert-fail "no hand-off buffer"))
     ,@body))

(defun magit-review-test--handoff-text ()
  "Return the text of the current hand-off buffer, without properties."
  (buffer-substring-no-properties (point-min) (point-max)))

(defun magit-review-test--handoff-line (regexp)
  "Move point to the start of the hand-off buffer's line matching REGEXP."
  (goto-char (point-min))
  (unless (re-search-forward regexp nil t)
    (ert-fail (list "no hand-off line matching" regexp
                    (magit-review-test--handoff-text))))
  (goto-char (line-beginning-position)))

(defun magit-review-test--key (key)
  "Run the command KEY is bound to at point, as pressing it would."
  (let ((command (key-binding (kbd key))))
    (unless (commandp command)
      (ert-fail (list "no command on" key command)))
    (call-interactively command)))

(defun magit-review-test--queue (&rest texts)
  "Queue up to three comments with TEXTS from the fixture's status buffer.
The first is on the unstaged hunk of a.el, the second on the staged hunk
of b.el and the third on the untracked files."
  (with-current-buffer (magit-review-test--status)
    (cl-loop for text in texts
             for place in '(("^@@ -7,7 \\+7,7 @@")
                            ("^@@ -1,2 \\+1,2 @@" staged)
                            ("^Untracked files"))
             do (apply #'magit-review-test--goto place)
             do (magit-review-comment text))))

(defun magit-review-test--open-handoff ()
  "Open the fixture's hand-off buffer, as `@ s' does in its status buffer."
  (with-current-buffer (magit-review-test--status)
    (magit-review-send)))

(defun magit-review-test--put-finding (walkthrough title key value)
  "Set KEY of the finding titled TITLE to VALUE in WALKTHROUGH's file.
WALKTHROUGH is the walkthrough's buffer."
  (let ((file (with-current-buffer walkthrough (magit-buffer-value))))
    (walkthrough--write
     (walkthrough--map-findings
      (walkthrough--read file)
      (lambda (finding)
        (if (equal (alist-get 'title finding) title)
            (walkthrough--put finding key value)
          finding)))
     file)))

(ert-deftest magit-review-test-route-defaults ()
  "The route starts as `overview', and no default instruction names an agent.
Each says to follow an item's agreed outcome."
  (let ((route (eval (car (get 'magit-review-route 'standard-value)) t))
        (instructions (eval (car (get 'magit-review-route-instructions
                                      'standard-value))
                            t)))
    (should (eq route 'overview))
    (should (equal (mapcar #'car instructions) '(overview implement spec go)))
    (pcase-dolist (`(,_ . ,text) instructions)
      (should (string-match-p "agreed outcome" text))
      (let ((case-fold-search t))
        (should-not (string-match-p "claude\\|skill\\|/implement\\|/to-spec\\|\\_<bd\\_>"
                                    text))))
    (should (string-match-p "one line per item" (alist-get 'overview instructions)))
    (should (string-match-p "\"go\"" (alist-get 'overview instructions)))
    (should (string-match-p "specification" (alist-get 'spec instructions)))
    (should (string-match-p "approved" (alist-get 'go instructions)))))

(ert-deftest magit-review-test-handoff-opens ()
  "`@ s' pops the hand-off buffer and sends nothing.
With nothing pending it says so and makes no buffer."
  (magit-review-test--with-repo
    (with-current-buffer (magit-review-test--status)
      (should (string-match-p
               "No pending review comments"
               (cadr (should-error (magit-review-send) :type 'user-error)))))
    (should-not (magit-review-test--handoff))
    (magit-review-test--queue "First")
    (magit-review-test--open-handoff)
    (should (magit-review-test--handoff))
    (should (eq (window-buffer) (magit-review-test--handoff)))
    (should (null magit-review-test--sent))
    (should (equal (magit-review-test--texts) '("First")))))

(ert-deftest magit-review-test-handoff-lists-items ()
  "The buffer lists every pending comment and accepted finding, included.
Each line has the kind or severity, the title or first line and the
place; an outcome is marked at the line's end.  A discussed, unmarked
finding is listed excluded, and including it accepts it on send."
  (magit-review-test--with-repo
    (let ((magit-review-route-instructions magit-review-test--instructions)
          (magit-review-route 'overview)
          (walkthrough (magit-review-test--walkthrough base head)))
      (magit-review-test--queue "Rename this\nand that" "Why staged?" "Why untracked?")
      (plist-put (magit-review-test--comment "Why untracked?") :outcome "Track it.")
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "Line 20 is wrong")
        (walkthrough-accept)
        (magit-review-send))
      (magit-review-test--in-handoff
        (should (equal header-line-format
                       "Review hand-off · repo · 4 of 4 items → main instance"))
        (let ((text (magit-review-test--handoff-text)))
          (should (string-prefix-p
                   (concat "How    (•) Overview first   ( ) Implement now"
                           "   ( ) Spec first\n\nItems\n")
                   text))
          (should (string-suffix-p "\n\nInstructions\nPlan first." text))
          ;; In hand-off order: the comments oldest first, then the findings.
          (should (string-match
                   (concat
                    "^Items\n"
                    " \\[x\\] comment +Rename this +a\\.el:7\n"
                    " \\[x\\] comment +Why staged\\? +b\\.el:1\n"
                    " \\[x\\] comment +Why untracked\\? +untracked +⊙ outcome\n"
                    " \\[x\\] HIGH +Line 20 is wrong +a\\.el:20\n"
                    "\nInstructions\n")
                   text)))
        ;; A discussed, unmarked finding is offered, excluded.
        (magit-review-test--put-finding walkthrough "General remark"
                                        'thread "conversation-1")
        (goto-char (point-min))
        (magit-review-test--key "g")
        (should (equal header-line-format
                       "Review hand-off · repo · 4 of 5 items → main instance"))
        (magit-review-test--handoff-line
         "^ \\[ \\] LOW +General remark +no file +discussed, unmarked$")
        (magit-review-test--key "SPC")
        (should (looking-at-p " \\[x\\] LOW +General remark"))
        (should (equal header-line-format
                       "Review hand-off · repo · 5 of 5 items → main instance"))
        (magit-review-test--key "C-c C-c"))
      (should (= 1 (length magit-review-test--sent)))
      (should (string-match-p "^## Finding \\[low\\] General remark: "
                              (magit-review-test--prompt)))
      (should (null (magit-review-test--texts)))
      (should (equal (magit-review-test--accepted-and-sent-findings)
                     '(("Line 20 is wrong" nil nil t)
                       ("General remark" nil nil t)))))))

(ert-deftest magit-review-test-handoff-exclude-and-send ()
  "`SPC' excludes an item; `C-c C-c' sends the others once, in list order.
Only those are marked sent, and the excluded item stays pending."
  (magit-review-test--with-repo
    (let ((magit-review-route-instructions magit-review-test--instructions)
          (magit-review-route 'overview)
          expected)
      (magit-review-test--queue "Alpha" "Beta" "Gamma")
      (setq expected (magit-review-format
                      (list (magit-review-test--comment "Alpha")
                            (magit-review-test--comment "Gamma"))
                      "Plan first.\n" t))
      (magit-review-test--open-handoff)
      (magit-review-test--in-handoff
        (magit-review-test--handoff-line "^ \\[x\\] comment +Beta")
        (magit-review-test--key "SPC")
        (should (looking-at-p " \\[ \\] comment +Beta"))
        (should (equal header-line-format
                       "Review hand-off · repo · 2 of 3 items → main instance"))
        (should (null magit-review-test--sent))
        (magit-review-test--key "C-c C-c"))
      (should (equal magit-review-test--sent (list (list expected t))))
      (should (< (string-search "\nAlpha\n" expected)
                 (string-search "\nGamma\n" expected)))
      (should-not (string-search "Beta" expected))
      (should (equal (magit-review-test--texts) '("Beta")))
      (should (equal (magit-review-test--texts t)
                     '("Alpha (sent)" "Beta" "Gamma (sent)")))
      ;; The buffer is gone once its hand-off is sent.
      (should-not (magit-review-test--handoff)))))

(ert-deftest magit-review-test-handoff-toggle-back ()
  "`SPC' on an excluded item includes it again."
  (magit-review-test--with-repo
    (magit-review-test--queue "Alpha" "Beta")
    (magit-review-test--open-handoff)
    (magit-review-test--in-handoff
      (magit-review-test--handoff-line "^ \\[x\\] comment +Alpha")
      (magit-review-test--key "SPC")
      (magit-review-test--key "SPC")
      (should (looking-at-p " \\[x\\] comment +Alpha"))
      (magit-review-test--key "C-c C-c"))
    (should (= 1 (length magit-review-test--sent)))
    (should (null (magit-review-test--texts)))))

(ert-deftest magit-review-test-handoff-cancel ()
  "`C-c C-k' sends nothing and changes no state."
  (magit-review-test--with-repo
    (let ((walkthrough (magit-review-test--walkthrough base head)))
      (magit-review-test--queue "Alpha" "Beta")
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "Line 20 is wrong")
        (walkthrough-accept))
      (magit-review-test--put-finding walkthrough "General remark"
                                      'thread "conversation-1")
      (magit-review-test--open-handoff)
      (magit-review-test--in-handoff
        (magit-review-test--handoff-line "^ \\[x\\] comment +Beta")
        (magit-review-test--key "SPC")
        (magit-review-test--handoff-line "^ \\[ \\] LOW +General remark")
        (magit-review-test--key "SPC")
        (magit-review-test--key "C-c C-k"))
      (should (null magit-review-test--sent))
      (should-not (magit-review-test--handoff))
      (should (equal (magit-review-test--texts)
                     '("Alpha" "Beta" "The changed line breaks the count.")))
      ;; The discussed finding was not accepted.
      (should (equal (magit-review-test--accepted-and-sent-findings)
                     '(("Line 20 is wrong" nil nil nil)))))))

(ert-deftest magit-review-test-handoff-nothing-included ()
  "`C-c C-c' with every item excluded is refused and sends nothing."
  (magit-review-test--with-repo
    (magit-review-test--queue "Alpha" "Beta")
    (magit-review-test--open-handoff)
    (magit-review-test--in-handoff
      (magit-review-test--handoff-line "^ \\[x\\] comment +Alpha")
      (magit-review-test--key "SPC")
      (magit-review-test--handoff-line "^ \\[x\\] comment +Beta")
      (magit-review-test--key "SPC")
      (should (equal header-line-format
                     "Review hand-off · repo · 0 of 2 items → main instance"))
      (should-error (magit-review-test--key "C-c C-c") :type 'user-error)
      (should-error (magit-review-test--key "C-c C-p") :type 'user-error))
    (should (null magit-review-test--sent))
    (should (magit-review-test--handoff))
    (should (equal (magit-review-test--texts) '("Alpha" "Beta")))))

(ert-deftest magit-review-test-handoff-instructions ()
  "The prompt starts with the buffer's instructions, also once edited.
They are the only text that can be changed, and typing there is not
shadowed by the buffer's keys."
  (magit-review-test--with-repo
    (let ((magit-review-route-instructions magit-review-test--instructions)
          (magit-review-route 'overview))
      (magit-review-test--queue "Alpha")
      (magit-review-test--open-handoff)
      (magit-review-test--in-handoff
        (magit-review-test--key "C-c C-c"))
      ;; On the overview route each item's key follows its heading.
      (should (string-prefix-p
               (format (concat "Plan first.\n\n"
                               "## a.el new L7-13 old L7-13 (unstaged changes)\n"
                               "Item key: `%s`\n\nAlpha\n")
                       (magit-review-item-key (magit-review-test--comment "Alpha")))
               (magit-review-test--prompt)))
      (magit-review-test--queue "Beta")
      (magit-review-test--open-handoff)
      (magit-review-test--in-handoff
        ;; Everything above the instructions is read-only.
        (goto-char (point-min))
        (should-error (insert "x") :type 'text-read-only)
        (should (eq (key-binding "m") #'magit-review-handoff-next-route))
        (magit-review-test--handoff-line "^ \\[x\\] comment +Beta")
        (should-error (delete-char 1) :type 'text-read-only)
        (should (eq (key-binding (kbd "SPC")) #'magit-review-handoff-toggle))
        ;; The instructions take text at their start, inside and at their end.
        (magit-review-test--handoff-line "^Plan first\\.$")
        (dolist (key '("m" "g" "k" "SPC" "RET"))
          (should-not (string-prefix-p "magit-review-handoff-"
                                       (symbol-name (key-binding (kbd key))))))
        (should (eq (key-binding "m") #'self-insert-command))
        (insert "Note: ")
        (goto-char (point-max))
        (should (eq (key-binding "m") #'self-insert-command))
        (should (eq (key-binding (kbd "C-c C-c")) #'magit-review-handoff-send))
        (insert " Be brief.")
        (magit-review-test--key "C-c C-c"))
      (should (string-prefix-p
               "Note: Plan first. Be brief.\n\n## a.el new L7-13 old L7-13 "
               (magit-review-test--prompt))))))

(ert-deftest magit-review-test-handoff-empty-instructions ()
  "With the instructions emptied, the prompt opens with its own sentence."
  (magit-review-test--with-repo
    (let ((magit-review-route-instructions magit-review-test--instructions)
          (magit-review-route 'overview))
      (magit-review-test--queue "Alpha")
      (magit-review-test--open-handoff)
      (magit-review-test--in-handoff
        (magit-review-test--handoff-line "^Plan first\\.$")
        (delete-region (point) (point-max))
        (should (eq (key-binding "m") #'self-insert-command))
        (magit-review-test--key "C-c C-c"))
      (should (string-prefix-p
               (concat "Please address my review comments.  Each one names "
                       magit-review-test--opening-end
                       "## a.el new L7-13 old L7-13 (unstaged changes)\n")
               (magit-review-test--prompt))))))

(ert-deftest magit-review-test-handoff-route ()
  "`m' moves to the next route and replaces instructions that were not edited.
Edited ones are replaced only after asking."
  (magit-review-test--with-repo
    (let ((magit-review-route-instructions magit-review-test--instructions)
          (magit-review-route 'overview)
          asked)
      (magit-review-test--queue "Alpha")
      (magit-review-test--open-handoff)
      (magit-review-test--in-handoff
        (cl-flet ((shows (route-line instructions)
                    (let ((text (magit-review-test--handoff-text)))
                      (and (string-prefix-p (concat "How    " route-line "\n") text)
                           (string-suffix-p (concat "\nInstructions\n" instructions)
                                            text)))))
          (should (shows "(•) Overview first   ( ) Implement now   ( ) Spec first"
                         "Plan first."))
          (goto-char (point-min))
          (magit-review-test--key "m")
          (should (eq magit-review-route 'implement))
          (should (shows "( ) Overview first   (•) Implement now   ( ) Spec first"
                         "Do it now."))
          (magit-review-test--key "m")
          (should (eq magit-review-route 'spec))
          (should (shows "( ) Overview first   ( ) Implement now   (•) Spec first"
                         "Spec it first."))
          (magit-review-test--key "m")
          (should (eq magit-review-route 'overview))
          (should (shows "(•) Overview first   ( ) Implement now   ( ) Spec first"
                         "Plan first."))
          ;; Edited instructions are kept unless the user agrees.
          (goto-char (point-max))
          (insert " Be brief.")
          (goto-char (point-min))
          (cl-letf (((symbol-function 'y-or-n-p)
                     (lambda (prompt) (push prompt asked) nil)))
            (magit-review-test--key "m"))
          (should (= 1 (length asked)))
          (should (eq magit-review-route 'implement))
          (should (shows "( ) Overview first   (•) Implement now   ( ) Spec first"
                         "Plan first. Be brief."))
          (cl-letf (((symbol-function 'y-or-n-p)
                     (lambda (prompt) (push prompt asked) t)))
            (magit-review-test--key "m"))
          (should (= 2 (length asked)))
          (should (eq magit-review-route 'spec))
          (should (shows "( ) Overview first   ( ) Implement now   (•) Spec first"
                         "Spec it first."))
          (magit-review-test--key "C-c C-c")))
      (should (string-prefix-p "Spec it first.\n\n## a.el "
                               (magit-review-test--prompt))))))

(ert-deftest magit-review-test-handoff-send-now ()
  "With a prefix argument `@ s' sends at once, with the route's instructions.
It opens no buffer.  The send function gets exactly two arguments from
`C-u @ s', `@ p' and the hand-off buffer, though a thread is the default
for `@ d': the fixture's takes no third."
  (magit-review-test--with-repo
    (let ((magit-review-route-instructions magit-review-test--instructions)
          (magit-review-route 'implement))
      (cl-letf (((symbol-function 'magit-review--thread-mode)
                 (lambda () 'item)))
        (magit-review-test--queue "Alpha")
        (with-current-buffer (magit-review-test--status)
          (let ((current-prefix-arg '(4)))
            (call-interactively #'magit-review-send)))
        (should-not (magit-review-test--handoff))
        (should (equal (mapcar #'cadr magit-review-test--sent) '(t)))
        (should (string-prefix-p
                 "Do it now.\n\n## a.el new L7-13 old L7-13 (unstaged changes)\n\nAlpha\n"
                 (magit-review-test--prompt)))
        (should (null (magit-review-test--texts)))
        ;; Pasting sends the same prompt, without submitting it.
        (magit-review-test--queue "Beta")
        (let ((expected (magit-review-format
                         (list (magit-review-test--comment "Beta")) "Do it now.\n")))
          (with-current-buffer (magit-review-test--status)
            (save-current-buffer (magit-review-paste)))
          (should (equal (car magit-review-test--sent) (list expected nil))))
        (should-not (magit-review-test--handoff))
        (magit-review-test--queue "Gamma")
        (magit-review-test--open-handoff)
        (magit-review-test--in-handoff
          (should (string-prefix-p
                   "How    ( ) Overview first   (•) Implement now   ( ) Spec first\n"
                   (magit-review-test--handoff-text)))
          (magit-review-test--key "C-c C-c"))
        (should (= 3 (length magit-review-test--sent)))
        (should (seq-every-p (lambda (call) (= 2 (length call)))
                             magit-review-test--sent))
        (should (seq-every-p (lambda (comment) (null (plist-get comment :thread)))
                             magit-review-comments))))))

(ert-deftest magit-review-test-handoff-refresh-and-discard ()
  "`g' reads the items again, so a discarded comment is gone from the list.
`k' discards the comment on the line after asking, and refuses a finding.
An item that is gone when `C-c C-c' is pressed is not sent."
  (magit-review-test--with-repo
    (let ((walkthrough (magit-review-test--walkthrough base head))
          asked)
      (magit-review-test--queue "Alpha" "Beta" "Gamma")
      (with-current-buffer walkthrough
        (magit-review-test--goto-finding "Line 20 is wrong")
        (walkthrough-accept))
      (magit-review-test--open-handoff)
      (setq magit-review-comments
            (delq (magit-review-test--comment "Alpha") magit-review-comments))
      (magit-review-test--in-handoff
        (should (string-match-p "^ \\[x\\] comment +Alpha" (magit-review-test--handoff-text)))
        (goto-char (point-min))
        (magit-review-test--key "g")
        (should-not (string-search "Alpha" (magit-review-test--handoff-text)))
        (should (equal header-line-format
                       "Review hand-off · repo · 3 of 3 items → main instance"))
        (magit-review-test--handoff-line "^ \\[x\\] comment +Beta")
        (cl-letf (((symbol-function 'y-or-n-p)
                   (lambda (prompt) (push prompt asked) nil)))
          (magit-review-test--key "k"))
        (should (= 1 (length asked)))
        (should (equal (magit-review-test--texts)
                       '("Beta" "Gamma" "The changed line breaks the count.")))
        (cl-letf (((symbol-function 'y-or-n-p) #'always))
          (magit-review-test--key "k"))
        (should (equal (magit-review-test--texts)
                       '("Gamma" "The changed line breaks the count.")))
        (should-not (string-search "Beta" (magit-review-test--handoff-text)))
        (should (equal header-line-format
                       "Review hand-off · repo · 2 of 2 items → main instance"))
        (magit-review-test--handoff-line "^ \\[x\\] HIGH +Line 20 is wrong")
        (should-error (magit-review-test--key "k") :type 'user-error)
        ;; Gone behind the buffer's back, and not sent.
        (setq magit-review-comments
              (delq (magit-review-test--comment "Gamma") magit-review-comments))
        (magit-review-test--key "C-c C-c"))
      (should (= 1 (length magit-review-test--sent)))
      (should-not (string-search "Gamma" (magit-review-test--prompt)))
      (should (string-match-p "^## Finding \\[high\\] Line 20 is wrong: "
                              (magit-review-test--prompt))))))

(ert-deftest magit-review-test-handoff-prompt ()
  "`C-c C-p' shows the prompt that would be sent, and sends nothing."
  (magit-review-test--with-repo
    (let ((magit-review-route-instructions magit-review-test--instructions)
          (magit-review-route 'overview))
      (magit-review-test--queue "Alpha" "Beta")
      (magit-review-test--open-handoff)
      (magit-review-test--in-handoff
        (magit-review-test--handoff-line "^ \\[x\\] comment +Beta")
        (magit-review-test--key "SPC")
        (magit-review-test--key "C-c C-p"))
      (with-current-buffer "*magit-review-prompt*"
        (should buffer-read-only)
        (should (equal (buffer-substring-no-properties (point-min) (point-max))
                       (magit-review-format
                        (list (magit-review-test--comment "Alpha"))
                        "Plan first.\n" t))))
      (should (null magit-review-test--sent))
      (should (magit-review-test--handoff))
      (should (equal (magit-review-test--texts) '("Alpha" "Beta"))))))

(ert-deftest magit-review-test-handoff-visit ()
  "`RET' on a diff comment's line visits its file at the commented line."
  (magit-review-test--with-repo
    (magit-review-test--queue "Alpha")
    (magit-review-test--open-handoff)
    (magit-review-test--in-handoff
      (magit-review-test--handoff-line "^ \\[x\\] comment +Alpha")
      (save-window-excursion
        (magit-review-test--key "RET")
        (unwind-protect
            (progn
              (should (equal buffer-file-name
                             (expand-file-name "a.el" magit-review-test--repo)))
              (should (= 7 (line-number-at-pos))))
          (when buffer-file-name
            (kill-buffer)))))))

;;; Plans

(defun magit-review-test--plan-label ()
  "Return the label of a plan written at the fixture's `HEAD'."
  (format "plan at %s" (magit-review-test--git "rev-parse" "--short" "HEAD")))

(defun magit-review-test--plan-step (number title commit)
  "Return step NUMBER of a plan written at COMMIT, titled TITLE.
It is shaped as `walkthrough-plan-approved-steps' returns an approved
step."
  (list :kind 'plan-step
        :repo magit-review-test--repo
        :walkthrough (expand-file-name ".git/walkthroughs/:plan:feat%2Fx.json"
                                       magit-review-test--repo)
        :id number
        :title title
        :text (format "What step %d will change." number)
        :items (list "finding:feat%2Fx.json:s1-f1" (format "comment:%d" number))
        :touches (and (= number 1) (list "a.el" "b.el"))
        :where (magit-review-test--plan-label)
        :commit commit
        :sent nil))

(defun magit-review-test--step-comment (label number title text)
  "Queue a review comment with TEXT on step NUMBER, titled TITLE.
LABEL names the walkthrough or plan the step belongs to.  Return the
comment."
  (let ((comment (list :repo magit-review-test--repo
                       :target 'step
                       :where label
                       :step (list :step number :steps 2 :title title
                                   :files nil :quote nil)
                       :text text
                       :sent nil
                       :id (cl-incf magit-review--last-id))))
    (push comment magit-review-comments)
    comment))

(defvar magit-review-test--marked nil
  "What `walkthrough-mark-sent' was called with under a stubbed plan.")

(defmacro magit-review-test--with-plan (steps &rest body)
  "Run BODY with every buffer of the fixture standing in for a plan buffer.
STEPS is a form that returns the plan's approved steps.  The plan's
label is that of `magit-review-test--plan-label', and the steps marked
sent are collected in `magit-review-test--marked'."
  (declare (indent 1))
  `(let ((magit-review-test--marked nil))
     (cl-letf (((symbol-function 'walkthrough-plan-buffer-p) (lambda () t))
               ((symbol-function 'walkthrough-plan-approved-steps)
                (lambda (repo)
                  (should (equal repo magit-review-test--repo))
                  ,steps))
               ((symbol-function 'walkthrough-diff-label)
                (lambda () (magit-review-test--plan-label)))
               ((symbol-function 'walkthrough-mark-sent)
                (lambda (items) (push items magit-review-test--marked))))
       ,@body)))

(ert-deftest magit-review-test-overview-records-items ()
  "An overview hand-off records the keys of the items it sent, per repository."
  (magit-review-test--with-repo
    (let ((magit-review-route-instructions magit-review-test--instructions)
          (magit-review-route 'overview)
          (magit-review-last-overview-items nil))
      (should (null (magit-review-overview-item-keys magit-review-test--repo)))
      (magit-review-test--queue "Alpha" "Beta" "Gamma")
      (let ((alpha (magit-review-item-key (magit-review-test--comment "Alpha")))
            (beta (magit-review-item-key (magit-review-test--comment "Beta")))
            (gamma (magit-review-item-key (magit-review-test--comment "Gamma"))))
        (magit-review-test--open-handoff)
        (magit-review-test--in-handoff
          (magit-review-test--handoff-line "^ \\[x\\] comment +Beta")
          (magit-review-test--key "SPC")
          ;; Nothing is recorded before the hand-off is sent.
          (should (null (magit-review-overview-item-keys magit-review-test--repo)))
          (magit-review-test--key "C-c C-c"))
        (should (equal (magit-review-overview-item-keys magit-review-test--repo)
                       (list alpha gamma)))
        (should (equal (mapcar #'car magit-review-last-overview-items)
                       (list magit-review-test--repo)))
        ;; Another repository has none.
        (should (null (magit-review-overview-item-keys "/elsewhere/")))
        ;; A hand-off on another route answers no plan and records nothing.
        (setq magit-review-route 'implement)
        (magit-review-test--open-handoff)
        (magit-review-test--in-handoff
          (should (string-search "(•) Implement now" (magit-review-test--handoff-text)))
          (magit-review-test--key "C-c C-c"))
        (should (= 2 (length magit-review-test--sent)))
        (should (equal (magit-review-overview-item-keys magit-review-test--repo)
                       (list alpha gamma)))
        ;; Sent at once on the overview route, the keys are recorded too.
        (setq magit-review-route 'overview)
        (magit-review-test--queue "Delta")
        (with-current-buffer (magit-review-test--status)
          (magit-review-test--send))
        (should (equal (magit-review-overview-item-keys magit-review-test--repo)
                       (list (magit-review-item-key
                              (magit-review-test--comment "Delta")))))
        (should-not (member beta (magit-review-overview-item-keys
                                  magit-review-test--repo)))))))

(ert-deftest magit-review-test-format-plan-step ()
  "A plan step is headed by its title and lists its items and what it touches."
  (magit-review-test--with-repo
    (let ((prompt (magit-review-format
                   (list (magit-review-test--plan-step 1 "Weak table" head)
                         (magit-review-test--plan-step 2 "No change: one send" head))
                   "Go now.\n")))
      (should (string-prefix-p
               (concat "Go now.\n\n## Plan step: Weak table\n\n"
                       "Items: finding:feat%2Fx.json:s1-f1, comment:1\n"
                       "Touches: a.el, b.el\n\n"
                       "What step 1 will change.\n")
               prompt))
      (should (string-search
               (concat "\n## Plan step: No change: one send\n\n"
                       "Items: finding:feat%2Fx.json:s1-f1, comment:2\n"
                       "Touches: nothing\n\n"
                       "What step 2 will change.\n")
               prompt))
      (should-not (string-search "no file" prompt)))))

(ert-deftest magit-review-test-plan-handoff ()
  "`@ s' in a plan buffer hands off \"go\": the approved steps and their comments."
  (magit-review-test--with-repo
    (let* ((magit-review-route-instructions
            (cons '(go . "Go now.") magit-review-test--instructions))
           (magit-review-route 'overview)
           (magit-review-last-overview-items nil)
           (label (magit-review-test--plan-label))
           (steps (list (magit-review-test--plan-step 1 "Weak table" head)
                        (magit-review-test--plan-step 2 "No change: one send" head)))
           on-plan elsewhere expected)
      (magit-review-test--queue "Alpha")
      (setq on-plan (magit-review-test--step-comment label 1 "Weak table"
                                                     "Use a hash table."))
      (setq elsewhere (magit-review-test--step-comment
                       (format "diff of %s..%s" base head) 1 "Line 20" "Not the plan's."))
      (setq expected (magit-review-format (append steps (list on-plan)) "Go now.\n"))
      (magit-review-test--with-plan steps
        (magit-review-test--open-handoff)
        (magit-review-test--in-handoff
          (let ((text (magit-review-test--handoff-text)))
            ;; The route is fixed: no choice is shown and none can be made.
            (should (string-prefix-p
                     "How    Go: implement the approved steps\n\nItems\n" text))
            (should-not (string-search "Overview first" text))
            (should-not (string-search "has moved" text))
            (should (string-suffix-p "\nInstructions\nGo now." text))
            (should-not (string-search "Alpha" text))
            (should-not (string-search "Line 20" text)))
          (should (equal header-line-format
                         "Review hand-off · repo · 3 of 3 items → main instance"))
          (magit-review-test--handoff-line "^ \\[x\\] step +Weak table +a\\.el \\+1$")
          (magit-review-test--handoff-line "^ \\[x\\] step +No change: one send +no change$")
          (magit-review-test--handoff-line "^ \\[x\\] comment +Step 1 · Use a hash table\\.")
          (goto-char (point-min))
          (should-error (magit-review-test--key "m") :type 'user-error)
          (should (eq magit-review-route 'overview))
          (should (string-prefix-p "How    Go: implement the approved steps\n"
                                   (magit-review-test--handoff-text)))
          ;; `g' reads the same items again.
          (magit-review-test--key "g")
          (should (equal header-line-format
                         "Review hand-off · repo · 3 of 3 items → main instance"))
          (should (null magit-review-test--sent))
          (magit-review-test--key "C-c C-c"))
        (should (equal magit-review-test--sent (list (list expected t))))
        ;; The steps are marked through the walkthrough, the comment here.
        (should (equal magit-review-test--marked (list steps)))
        (should (plist-get on-plan :sent))
        (should-not (plist-get elsewhere :sent))
        (should-not (plist-get (magit-review-test--comment "Alpha") :sent))
        (should-not (magit-review-test--handoff))
        ;; A "go" answers a plan; it is not an overview to plan for.
        (should (null (magit-review-overview-item-keys magit-review-test--repo)))
        (should (eq magit-review-route 'overview))))))

(ert-deftest magit-review-test-plan-handoff-exclude ()
  "A step left out of a \"go\" is not sent, and only the others are marked."
  (magit-review-test--with-repo
    (let ((steps (list (magit-review-test--plan-step 1 "Weak table" head)
                       (magit-review-test--plan-step 2 "No change: one send" head))))
      (magit-review-test--with-plan steps
        (magit-review-test--open-handoff)
        (magit-review-test--in-handoff
          (magit-review-test--handoff-line "^ \\[x\\] step +No change")
          (magit-review-test--key "SPC")
          (should (looking-at-p " \\[ \\] step +No change"))
          ;; A step is dropped in its plan, not discarded here.
          (should-error (magit-review-test--key "k") :type 'user-error)
          (magit-review-test--key "C-c C-c"))
        (should (equal (magit-review-test--prompt)
                       (magit-review-format (list (car steps)))))
        (should (equal magit-review-test--marked (list (list (car steps)))))))))

(ert-deftest magit-review-test-plan-handoff-nothing-approved ()
  "Without an approved step there is no \"go\", whatever was commented."
  (magit-review-test--with-repo
    (magit-review-test--queue "Alpha")
    (magit-review-test--step-comment (magit-review-test--plan-label) 1 "Weak table"
                                     "Use a hash table.")
    (magit-review-test--with-plan nil
      (with-current-buffer (magit-review-test--status)
        (should (string-match-p
                 "No approved plan step"
                 (cadr (should-error (magit-review-send) :type 'user-error))))
        (should-error (magit-review-send t) :type 'user-error))
      (should-not (magit-review-test--handoff))
      (should (null magit-review-test--sent))
      (should (null magit-review-test--marked)))))

(ert-deftest magit-review-test-plan-handoff-now ()
  "With a prefix argument `@ s' in a plan buffer sends \"go\" at once."
  (magit-review-test--with-repo
    (let* ((magit-review-route-instructions
            (cons '(go . "Go now.") magit-review-test--instructions))
           (steps (list (magit-review-test--plan-step 1 "Weak table" head)))
           (comment (magit-review-test--step-comment
                     (magit-review-test--plan-label) 1 "Weak table" "Use a hash table."))
           (expected (magit-review-format (append steps (list comment)) "Go now.\n")))
      (magit-review-test--queue "Alpha")
      (magit-review-test--with-plan steps
        (with-current-buffer (magit-review-test--status)
          (magit-review-send t))
        (should-not (magit-review-test--handoff))
        (should (equal magit-review-test--sent (list (list expected t))))
        (should (equal magit-review-test--marked (list steps)))
        (should (plist-get comment :sent))
        (should (equal (magit-review-test--texts) '("Alpha")))))))

(ert-deftest magit-review-test-plan-handoff-moved ()
  "A plan written at another commit than `HEAD' is flagged, and still sent."
  (magit-review-test--with-repo
    (let ((steps (list (magit-review-test--plan-step 1 "Weak table" base))))
      (magit-review-test--with-plan steps
        (magit-review-test--open-handoff)
        (magit-review-test--in-handoff
          (should (string-prefix-p
                   (format (concat "How    Go: implement the approved steps\n\n"
                                   "The repository has moved since this plan was written"
                                   " (HEAD is now %s).\n\nItems\n [x] step ")
                           (magit-review-test--git "rev-parse" "--short" "HEAD"))
                   (magit-review-test--handoff-text)))
          (magit-review-test--key "C-c C-c"))
        (should (= 1 (length magit-review-test--sent)))
        (should (equal magit-review-test--marked (list steps)))))))

(ert-deftest magit-review-test-plan-real-buffer ()
  "A real plan: its step comments carry its label and \"go\" marks it sent."
  (magit-review-test--with-repo
    (let* ((walkthrough-comments-function #'magit-review-walkthrough-comments)
           (walkthrough-open-after-install nil)
           (draft (make-temp-file "magit-review-plan" nil ".json"))
           (file (progn
                   (let ((coding-system-for-write 'utf-8))
                     (with-temp-file draft
                       (json-insert
                        (list (cons 'version 1)
                              (cons 'kind "plan")
                              (cons 'title "Plan for 2 review items")
                              (cons 'branch "feat/x")
                              (cons 'commit head)
                              (cons 'steps
                                    (vector
                                     (list (cons 'title "Weak table")
                                           (cons 'explanation "Keeps threads in a weak table.")
                                           (cons 'items ["comment:1"])
                                           (cons 'touches ["a.el"]))
                                     (list (cons 'title "No change: one send")
                                           (cons 'explanation "Why nothing is done.")
                                           (cons 'items ["comment:2"])
                                           (cons 'touches []))))))))
                   (unwind-protect
                       (let ((result (walkthrough-install draft)))
                         (unless (eq (car result) 'ok)
                           (ert-fail (list "plan not installed" (cdr result))))
                         (cdr result))
                     (delete-file draft))))
           (plan (save-window-excursion (walkthrough-open file)))
           (press (lambda (key)
                    (call-interactively
                     (keymap-lookup (get-char-property (point) 'keymap) key)))))
      (magit-review-test--queue "Alpha")
      (with-current-buffer plan
        ;; Nothing is approved yet.
        (should-error (magit-review-send) :type 'user-error)
        (magit-review-test--goto "^Step 1/2  Weak table")
        (funcall press "a")
        (magit-review-test--goto "^Step 1/2  Weak table")
        (magit-review-comment "Use a hash table.")
        (let ((comment (magit-review-test--comment "Use a hash table.")))
          (should (eq (plist-get comment :target) 'step))
          (should (equal (plist-get comment :where) (magit-review-test--plan-label))))
        ;; It is drawn under the step it is on.
        (should (seq-some (lambda (overlay)
                            (string-search "▶ Use a hash table."
                                           (or (overlay-get overlay 'after-string) "")))
                          (overlays-in (point-min) (point-max))))
        (magit-review-send))
      (magit-review-test--in-handoff
        (let ((text (magit-review-test--handoff-text)))
          (should (string-prefix-p "How    Go: implement the approved steps\n\nItems\n"
                                   text))
          (should-not (string-search "No change" text))
          (should-not (string-search "Alpha" text)))
        (magit-review-test--handoff-line "^ \\[x\\] step +Weak table +a\\.el$")
        (magit-review-test--handoff-line "^ \\[x\\] comment +Step 1 · Use a hash table\\.")
        (magit-review-test--key "C-c C-c"))
      (let ((prompt (magit-review-test--prompt)))
        (should (string-search
                 "## Plan step: Weak table\n\nItems: comment:1\nTouches: a.el\n\nKeeps threads in a weak table.\n"
                 prompt))
        (should (string-search (format "## Step 1/2: Weak table (%s)\n\nUse a hash table.\n"
                                       (magit-review-test--plan-label))
                               prompt)))
      (should (equal (alist-get 'state (walkthrough--read file)) "sent"))
      (should (plist-get (magit-review-test--comment "Use a hash table.") :sent))
      (should (equal (magit-review-test--texts) '("Alpha")))
      ;; A sent plan has nothing left to go on.
      (with-current-buffer plan
        (should-error (magit-review-send) :type 'user-error)))))

(ert-deftest magit-review-test-menu-plan ()
  "The `@' menu opens the branch's plan with `P'."
  (should (string-match-p
           "walkthrough-open-plan"
           (format "%S" (transient-get-suffix 'magit-review "P")))))

(ert-deftest magit-review-test-overview-prints-item-keys ()
  "An overview hand-off names each item's key under its heading.
The plan that answers it must name every item by that key.  A hand-off
on another route prints none."
  (magit-review-test--with-repo
    (let ((magit-review-route-instructions magit-review-test--instructions)
          (magit-review-route 'overview)
          (magit-review-last-overview-items nil))
      (magit-review-test--queue "Alpha" "Beta")
      (let* ((alpha (magit-review-test--comment "Alpha"))
             (beta (magit-review-test--comment "Beta"))
             (plain (magit-review-format (list alpha beta) "Plan first.\n"))
             (keyed (magit-review-format (list alpha beta) "Plan first.\n" t)))
        ;; The formatter prints the keys only when asked to.
        (should-not (string-search "Item key:" plain))
        (should (string-prefix-p
                 (format (concat "Plan first.\n\n"
                                 "## a.el new L7-13 old L7-13 (unstaged changes)\n"
                                 "Item key: `%s`\n\nAlpha\n")
                         (magit-review-item-key alpha))
                 keyed))
        (should (string-search
                 (format "## b.el new L1-2 old L1-2 (staged changes)\nItem key: `%s`\n\nBeta\n"
                         (magit-review-item-key beta))
                 keyed))
        ;; The hand-off buffer shows and sends the keyed prompt.
        (magit-review-test--open-handoff)
        (magit-review-test--in-handoff
          (magit-review-test--key "C-c C-p"))
        (with-current-buffer "*magit-review-prompt*"
          (should (equal (buffer-substring-no-properties (point-min) (point-max))
                         keyed)))
        (magit-review-test--in-handoff
          (magit-review-test--key "C-c C-c"))
        (should (equal (magit-review-test--prompt) keyed)))
      ;; So does a hand-off made at once.
      (magit-review-test--queue "Gamma")
      (let ((keyed (magit-review-format
                    (list (magit-review-test--comment "Gamma")) "Plan first.\n" t)))
        (with-current-buffer (magit-review-test--status)
          (magit-review-test--send))
        (should (equal (magit-review-test--prompt) keyed))
        (should (string-search "\nItem key: `comment:" keyed)))
      ;; Another route asks for no plan, so it names no keys.
      (setq magit-review-route 'implement)
      (magit-review-test--queue "Delta")
      (with-current-buffer (magit-review-test--status)
        (magit-review-test--send))
      (should (string-search "\n\nDelta\n" (magit-review-test--prompt)))
      (should-not (string-search "Item key:" (magit-review-test--prompt)))
      (magit-review-test--queue "Epsilon")
      (magit-review-test--open-handoff)
      (magit-review-test--in-handoff
        (magit-review-test--key "C-c C-p")
        (magit-review-test--key "C-c C-c"))
      (with-current-buffer "*magit-review-prompt*"
        (should-not (string-search "Item key:" (buffer-string))))
      (should (string-search "\n\nEpsilon\n" (magit-review-test--prompt)))
      (should-not (string-search "Item key:" (magit-review-test--prompt))))))

(ert-deftest magit-review-test-step-heading-numbers ()
  "A step comment is headed by the number the walkthrough's heading shows.
A design step is not counted there, so the target's :number and :count
are what the prompt and the hand-off buffer print, not its place among
the steps.  A comment on the design step itself is headed \"Design\"."
  (cl-flet ((comment (step)
              (list :target 'step :where "diff of a..b" :step step
                    :text "Why?" :sent nil :id 1)))
    (let ((second (comment '(:step 2 :steps 3 :number 1 :count 2 :title "Core"
                                   :files ("a.el") :quote nil)))
          (design (comment '(:step 1 :steps 3 :number nil :count 2 :title "Design"
                                   :files nil :quote nil)))
          (titled (comment '(:step 1 :steps 3 :number nil :count 2
                                   :title "How it fits" :files nil
                                   :quote "The flow.")))
          ;; A comment made before targets carried the shown number.
          (old (comment '(:step 2 :steps 2 :title "Cleanup" :files nil :quote nil))))
      (should (equal (magit-review--heading second)
                     "Step 1/2: Core (files a.el; diff of a..b)"))
      (should (equal (magit-review--heading design) "Design (diff of a..b)"))
      (should (equal (magit-review--heading titled)
                     "Design: How it fits (diff of a..b)"))
      (should (equal (magit-review--heading old) "Step 2/2: Cleanup (diff of a..b)"))
      (should (string-search "\n## Step 1/2: Core (files a.el; diff of a..b)\n\nWhy?\n"
                             (magit-review-format (list second))))
      (should (equal (magit-review--entry-title second) "Step 1 · Why?"))
      (should (equal (magit-review--entry-title design) "Design · Why?"))
      (should (equal (magit-review--entry-title titled) "Design · \"The flow.\""))
      (should (equal (magit-review--entry-title old) "Step 2 · Why?")))))

(provide 'magit-review-test)
;;; magit-review-test.el ends here
