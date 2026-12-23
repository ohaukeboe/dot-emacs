;; -*- lexical-binding: t; -*-
;;; walkthrough-test.el --- ERT suite for walkthrough.el

;;; Commentary:

;; Run with `nix build .#test-walkthrough -L' (tests/walkthrough.nix), or
;; locally with
;;
;;   emacs -batch -L . -l walkthrough-test.el -f ert-run-tests-batch-and-exit
;;
;; Every test runs in a throwaway repository built by
;; `walkthrough-test--with-repo': `main' has a.el (250 lines) and c.el, and
;; the branch `feat/x' adds three commits on top -- b.el is added, a.el is
;; changed near line 10 and near line 200 (two hunks far apart), c.el is
;; deleted and the binary img.bin is added.

;;; Code:

(require 'ert)
(require 'walkthrough)

(defvar walkthrough-test--repo nil
  "Toplevel of the current test repository.")

(defun walkthrough-test--git (&rest args)
  "Run git with ARGS in `default-directory', signalling on failure.
Return its trimmed standard output."
  (with-temp-buffer
    (let ((status (apply #'process-file "git" nil t nil args)))
      (unless (zerop status)
        (error "git %s failed: %s" (string-join args " ") (buffer-string)))
      (string-trim (buffer-string)))))

(defun walkthrough-test--write (file content)
  "Write CONTENT to FILE, relative to `default-directory'."
  (let ((coding-system-for-write 'no-conversion))
    (with-temp-file file
      (set-buffer-multibyte nil)
      (insert content))))

(defun walkthrough-test--lines (n &optional change)
  "Return N lines \"line I\", with line numbers in CHANGE edited."
  (mapconcat (lambda (i)
               (if (memq i change)
                   (format "line %d changed\n" i)
                 (format "line %d\n" i)))
             (number-sequence 1 n) ""))

(defmacro walkthrough-test--with-repo (&rest body)
  "Run BODY in a fresh fixture repository with `base' and `head' bound."
  (declare (indent 0))
  `(let* ((walkthrough-test--repo (file-name-as-directory
                                   (file-truename
                                    (make-temp-file "walkthrough-test" t))))
          (default-directory walkthrough-test--repo)
          (magit-refresh-verbose nil))
     (unwind-protect
         (progn
           (walkthrough-test--git "init" "--quiet" "-b" "main" ".")
           (walkthrough-test--write "a.el" (walkthrough-test--lines 250))
           (walkthrough-test--write "c.el" "to be deleted\n")
           (walkthrough-test--git "add" ".")
           (walkthrough-test--git "commit" "--quiet" "-m" "base")
           (walkthrough-test--git "checkout" "--quiet" "-b" "feat/x")
           (walkthrough-test--write "b.el" "new file\nsecond line\n")
           (walkthrough-test--write "a.el" (walkthrough-test--lines 250 '(10)))
           (walkthrough-test--git "add" ".")
           (walkthrough-test--git "commit" "--quiet" "-m" "one")
           (walkthrough-test--write "a.el" (walkthrough-test--lines 250 '(10 200)))
           (walkthrough-test--git "rm" "--quiet" "c.el")
           (walkthrough-test--git "add" ".")
           (walkthrough-test--git "commit" "--quiet" "-m" "two")
           (walkthrough-test--write "img.bin" (string 0 1 2 255 0 3))
           (walkthrough-test--git "add" ".")
           (walkthrough-test--git "commit" "--quiet" "-m" "three")
           (let ((base (walkthrough-test--git "rev-parse" "main"))
                 (head (walkthrough-test--git "rev-parse" "HEAD")))
             (ignore base head)
             ,@body))
       (dolist (buffer (buffer-list))
         (with-current-buffer buffer
           (when (and (derived-mode-p 'magit-mode)
                      (string-prefix-p walkthrough-test--repo
                                       (expand-file-name default-directory)))
             (let ((kill-buffer-query-functions nil))
               (kill-buffer buffer)))))
       (delete-directory walkthrough-test--repo t))))

(defun walkthrough-test--draft (base head &rest overrides)
  "Return a valid draft alist for the fixture between BASE and HEAD.
OVERRIDES is a plist of top-level keys to replace, e.g. :steps."
  (let ((draft
         `((version . 1)
           (title . "Fixture change")
           (branch . "feat/x")
           (base . ,base)
           (head . ,head)
           (steps
            . [((title . "Core")
                (explanation . "Adds `b.el` and changes a.el near the top.")
                (files . [((file . "a.el") (ranges . [[1 50]])) "b.el"])
                (findings
                 . [((severity . "high")
                     (title . "Line 10 is wrong")
                     (body . "The changed line breaks the count.")
                     (failure_scenario . "Read line 10, get the wrong value.")
                     (verdict . "CONFIRMED")
                     (anchor . ((file . "a.el") (line . 10))))
                    ((severity . "low")
                     (title . "General remark")
                     (body . "Not tied to a line."))]))
               ((title . "Cleanup")
                (explanation . "Changes a.el near the end, deletes c.el, adds a binary.")
                (files . [((file . "a.el") (ranges . [[150 250]])) "c.el" "img.bin"])
                (findings . []))]))))
    ;; The quasi-quoted parts without a comma are shared constants, so
    ;; overriding in place would leak into every later test.
    (setq draft (copy-tree draft t))
    (cl-loop for (key value) on overrides by #'cddr
             do (setf (alist-get (intern (substring (symbol-name key) 1)) draft)
                      value))
    draft))

(defun walkthrough-test--write-draft (draft)
  "Write DRAFT as JSON to a temporary file and return its name."
  (let ((file (make-temp-file "walkthrough-draft" nil ".json"))
        (coding-system-for-write 'utf-8))
    (with-temp-file file
      (json-insert draft))
    file))

(defun walkthrough-test--step (title files &optional findings)
  "Return a step alist with TITLE, FILES (a vector) and FINDINGS."
  `((title . ,title)
    (explanation . "Explanation.")
    (files . ,files)
    (findings . ,(or findings []))))

(defun walkthrough-test--has-error (errors regexp)
  "Return non-nil when one of ERRORS matches REGEXP; fail otherwise."
  (or (seq-find (lambda (e) (string-match-p regexp e)) errors)
      (ert-fail (list "no error matching" regexp errors))))

;;; Parsing the diff

(ert-deftest walkthrough-test-parse-diff ()
  "One entry per file, in diff order, with each hunk's new-side span."
  (walkthrough-test--with-repo
    (let* ((files (walkthrough--parse-diff base head '("-U3")))
           (by-name (lambda (name)
                      (seq-find (lambda (f) (equal (plist-get f :file) name))
                                files))))
      (should (equal (mapcar (lambda (f) (plist-get f :file)) files)
                     '("a.el" "b.el" "c.el" "img.bin")))
      (should (equal (mapcar (lambda (h) (list (plist-get h :start)
                                               (plist-get h :length)))
                             (plist-get (funcall by-name "a.el") :hunks))
                     '((7 7) (197 7))))
      (should (equal (mapcar (lambda (h) (plist-get h :header))
                             (plist-get (funcall by-name "b.el") :hunks))
                     '("@@ -0,0 +1,2 @@")))
      ;; The deleted file is named by its old path, and its one hunk has no
      ;; lines on the new side.
      (should (equal (mapcar (lambda (h) (list (plist-get h :start)
                                               (plist-get h :length)))
                             (plist-get (funcall by-name "c.el") :hunks))
                     '((0 0))))
      (should (null (plist-get (funcall by-name "img.bin") :hunks))))))

(ert-deftest walkthrough-test-hunk-overlap ()
  "A hunk +c,d covers c..c+d-1; a hunk +c,0 covers the position c."
  (let ((hunk (lambda (start length) (list :start start :length length))))
    (should (walkthrough--hunk-overlaps-p (funcall hunk 7 7) '(1 7)))
    (should (walkthrough--hunk-overlaps-p (funcall hunk 7 7) '(13 20)))
    (should-not (walkthrough--hunk-overlaps-p (funcall hunk 7 7) '(14 20)))
    (should-not (walkthrough--hunk-overlaps-p (funcall hunk 7 7) '(1 6)))
    (should (walkthrough--hunk-overlaps-p (funcall hunk 12 0) '(12 20)))
    (should (walkthrough--hunk-overlaps-p (funcall hunk 12 0) '(1 12)))
    (should-not (walkthrough--hunk-overlaps-p (funcall hunk 12 0) '(13 20)))
    (should (walkthrough--hunk-overlaps-p (funcall hunk 12 1) '(12 12)))
    ;; Emptying a file gives +0,0, which no range starting at 1 would reach
    ;; if it covered line 0.
    (should (walkthrough--hunk-overlaps-p (funcall hunk 0 0) '(1 1)))
    (should-not (walkthrough--hunk-overlaps-p (funcall hunk 0 0) '(2 5)))))

;;; Validation

(ert-deftest walkthrough-test-validate-accepts-split-file ()
  "A valid draft, with a.el split across two steps by ranges, has no errors."
  (walkthrough-test--with-repo
    (should (null (walkthrough-validate (walkthrough-test--draft base head))))))

(ert-deftest walkthrough-test-validate-coverage ()
  "Missing, duplicated and conflicting hunks are named."
  (walkthrough-test--with-repo
    ;; b.el and the binary owned by nobody.
    (let ((errors (walkthrough-validate
                   (walkthrough-test--draft
                    base head
                    :steps (vector (walkthrough-test--step
                                    "Only a and c" ["a.el" "c.el"]))))))
      (walkthrough-test--has-error errors "^hunk b\\.el @@ -0,0 \\+1,2 @@: owned by no step$")
      (walkthrough-test--has-error errors "^file img\\.bin: owned by no step$"))
    ;; a.el whole in one step and by range in another.
    (let ((errors (walkthrough-validate
                   (walkthrough-test--draft
                    base head
                    :steps (vector (walkthrough-test--step
                                    "Whole" ["a.el" "b.el" "c.el" "img.bin"])
                                   (walkthrough-test--step
                                    "Range" [((file . "a.el") (ranges . [[1 20]]))]))))))
      (walkthrough-test--has-error
       errors "^steps\\[1\\]\\.files\\[0\\]: a\\.el is owned by steps\\[0\\] as a whole file$")
      (walkthrough-test--has-error
       errors "^hunk a\\.el @@ -7,7 \\+7,7 @@: owned by steps\\[0\\] and steps\\[1\\]$"))
    ;; A range on the binary file, which has no hunks to split.
    (let ((errors (walkthrough-validate
                   (walkthrough-test--draft
                    base head
                    :steps (vector (walkthrough-test--step
                                    "All" ["a.el" "b.el" "c.el"
                                           ((file . "img.bin") (ranges . [[1 1]]))]))))))
      (walkthrough-test--has-error
       errors "^steps\\[0\\]\\.files\\[3\\]: img\\.bin has no hunks to split; own it whole$"))
    ;; A file that is not changed at all.
    (let ((errors (walkthrough-validate
                   (walkthrough-test--draft
                    base head
                    :steps (vector (walkthrough-test--step
                                    "All" ["a.el" "b.el" "c.el" "img.bin" "z.el"]))))))
      (walkthrough-test--has-error
       errors "^steps\\[0\\]\\.files\\[4\\]: z\\.el is not changed between base and head$"))))

(ert-deftest walkthrough-test-validate-schema ()
  "Schema errors name the field."
  (walkthrough-test--with-repo
    (let ((errors (walkthrough-validate
                   (walkthrough-test--draft
                    base "0000000000000000000000000000000000000000"
                    :version 2 :title ""))))
      (walkthrough-test--has-error errors "^version: must be 1$")
      (walkthrough-test--has-error errors "^title: must be a non-empty string$")
      (walkthrough-test--has-error errors "^head: 0000000000000000000000000000000000000000 is not a commit$"))
    (let* ((bad-finding '((severity . "urgent") (title . "") (body . "x")
                          (anchor . ((file . "img.bin") (line . 1)))))
           (errors (walkthrough-validate
                    (walkthrough-test--draft
                     base head
                     :steps (vector
                             `((title . "")
                               (explanation . "x")
                               (files . ["a.el" "b.el" "c.el"
                                         ((file . "d.el") (ranges . [[5 2]]))])
                               (findings . [,bad-finding]))
                             (walkthrough-test--step "Rest" ["img.bin"]))))))
      (walkthrough-test--has-error errors "^steps\\[0\\]\\.title: must be a non-empty string$")
      (walkthrough-test--has-error errors "^steps\\[0\\]\\.files\\[3\\]\\.ranges\\[0\\]: \\[5, 2\\] must satisfy 1 <= start <= end$")
      (walkthrough-test--has-error errors "^steps\\[0\\]\\.findings\\[0\\]\\.severity: must be one of high, medium, low$")
      (walkthrough-test--has-error errors "^steps\\[0\\]\\.findings\\[0\\]\\.title: must be a non-empty string$")
      (walkthrough-test--has-error errors "^steps\\[0\\]\\.findings\\[0\\]\\.anchor\\.file: img\\.bin is not owned by this step$"))
    ;; A base that is not an ancestor of head.
    (let ((errors (walkthrough-validate (walkthrough-test--draft head base))))
      (walkthrough-test--has-error errors "^base: is not an ancestor of head$"))))

(ert-deftest walkthrough-test-validate-malformed ()
  "Values of the wrong type are errors that name the field, not signals."
  (walkthrough-test--with-repo
    (let* ((walkthrough-open-after-install nil)
           (finding (lambda (anchor)
                      `((severity . "low") (title . "t") (body . "b")
                        (anchor . ,anchor))))
           (result (walkthrough-install
                    (walkthrough-test--write-draft
                     (walkthrough-test--draft
                      base head
                      :steps (vector
                              "not a step"
                              (walkthrough-test--step
                               "Ranges" [((file . "a.el") (ranges . "10-20"))
                                         "b.el" "c.el" "img.bin"]
                               (vector (funcall finding "a.el:3")))
                              `((title . "Findings") (explanation . "x")
                                (files . ["b.el"]) (findings . "none"))
                              (walkthrough-test--step
                               "Finding" ["b.el"] ["just text"])))))))
      (should (eq (car result) 'error))
      (let ((errors (cdr result)))
        (walkthrough-test--has-error errors "^steps\\[0\\]: must be an object$")
        (walkthrough-test--has-error errors "^steps\\[1\\]\\.files\\[0\\]\\.ranges: must be a non-empty array$")
        (walkthrough-test--has-error errors "^steps\\[1\\]\\.findings\\[0\\]\\.anchor: must be an object$")
        (walkthrough-test--has-error errors "^steps\\[2\\]\\.findings: must be an array$")
        (walkthrough-test--has-error errors "^steps\\[3\\]\\.findings\\[0\\]: must be an object$")))))

(ert-deftest walkthrough-test-validate-unusual-files ()
  "A path with a space, and a file emptied (+0,0), can be owned."
  (walkthrough-test--with-repo
    (walkthrough-test--write "my file.el" "spaced\n")
    ;; c.el is back, emptied: against main that is a hunk -1 +0,0.
    (walkthrough-test--write "c.el" "")
    (walkthrough-test--git "add" ".")
    (walkthrough-test--git "commit" "--quiet" "-m" "four")
    (let* ((head (walkthrough-test--git "rev-parse" "HEAD"))
           (files (walkthrough--parse-diff base head '("-U3"))))
      (should (member "my file.el" (mapcar (lambda (f) (plist-get f :file)) files)))
      (should (null (walkthrough-validate
                     (walkthrough-test--draft
                      base head
                      :steps (vector (walkthrough-test--step
                                      "All" ["a.el" "b.el" "img.bin" "my file.el"
                                             ((file . "c.el") (ranges . [[1 1]]))])))))))))

;;; Installing

(ert-deftest walkthrough-test-install ()
  "A valid draft is installed with repo and ids; an invalid one changes nothing."
  (walkthrough-test--with-repo
    (let* ((walkthrough-open-after-install nil)
           (result (walkthrough-install
                    (walkthrough-test--write-draft (walkthrough-test--draft base head))))
           (file (cdr result)))
      (should (eq (car result) 'ok))
      (should (equal file (expand-file-name ".git/walkthroughs/feat%2Fx.json"
                                            walkthrough-test--repo)))
      (let* ((data (walkthrough--read file))
             (step (aref (alist-get 'steps data) 0)))
        (should (equal (alist-get 'repo data) walkthrough-test--repo))
        (should (equal (mapcar (lambda (f) (alist-get 'id f))
                               (alist-get 'findings step))
                       '("s1-f1" "s1-f2"))))
      ;; An invalid draft returns its errors and leaves the file untouched.
      (let ((before (with-temp-buffer (insert-file-contents-literally file)
                                      (buffer-string)))
            (bad (walkthrough-install
                  (walkthrough-test--write-draft
                   (walkthrough-test--draft base head :title "")))))
        (should (eq (car bad) 'error))
        (walkthrough-test--has-error (cdr bad) "^title: ")
        (should (equal before (with-temp-buffer (insert-file-contents-literally file)
                                                (buffer-string)))))
      ;; Text outside ASCII survives the write, both at install and on a mark.
      (walkthrough-install
       (walkthrough-test--write-draft
        (walkthrough-test--draft base head :title "\u00c6 \u2014 \u00f8")))
      (walkthrough--set-state file "s1-f1" "accepted")
      (should (equal (alist-get 'title (walkthrough--read file)) "\u00c6 \u2014 \u00f8"))
      ;; A file that is not JSON at all is an error, not a signal.
      (let ((junk (make-temp-file "walkthrough-junk" nil ".json" "{nope")))
        (should (eq (car (walkthrough-install junk)) 'error)))
      ;; A re-run replaces the file and carries no marks over.
      (walkthrough--set-state file "s1-f1" "accepted")
      (walkthrough-install
       (walkthrough-test--write-draft (walkthrough-test--draft base head)))
      (let ((finding (aref (alist-get 'findings
                                      (aref (alist-get 'steps (walkthrough--read file)) 0))
                           0)))
        (should (null (alist-get 'state finding)))))))

;;; The buffer

(defun walkthrough-test--open (draft)
  "Install DRAFT without showing it, then open it and return the buffer."
  (let* ((walkthrough-open-after-install nil)
         (result (walkthrough-install (walkthrough-test--write-draft draft))))
    (unless (eq (car result) 'ok)
      (ert-fail (list "install failed" (cdr result))))
    (walkthrough-open (cdr result))))

(defun walkthrough-test--sections (type)
  "Return the sections of TYPE in the current buffer, in buffer order."
  (let (found)
    (magit-map-sections (lambda (s) (when (magit-section-match type s) (push s found))))
    (sort found (lambda (a b) (< (oref a start) (oref b start))))))

(defun walkthrough-test--text (section)
  "Return the text of SECTION without properties."
  (buffer-substring-no-properties (oref section start) (oref section end)))

(defun walkthrough-test--count (regexp &optional section)
  "Count matches of REGEXP in SECTION, or in the whole buffer."
  (let ((text (if section
                  (walkthrough-test--text section)
                (buffer-substring-no-properties (point-min) (point-max))))
        (count 0) (start 0))
    (while (string-match regexp text start)
      (setq count (1+ count) start (match-end 0)))
    count))

(ert-deftest walkthrough-test-buffer-steps ()
  "Steps appear in order, and every hunk once, split files included."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
      (should (derived-mode-p 'magit-diff-mode))
      (should (eq major-mode 'walkthrough-mode))
      (should visual-line-mode)
      (should (eq magit-buffer-diff-type 'committed))
      (should (equal magit-buffer-diff-range (format "%s..%s" base head)))
      (should (null magit-buffer-revision))
      (let ((steps (walkthrough-test--sections 'walkthrough-step)))
        (should (= (length steps) 2))
        (should (string-match-p "Core" (walkthrough-test--text (car steps))))
        (should (string-match-p "Adds `?b\\.el`? and changes a\\.el near the top\\."
                                (walkthrough-test--text (car steps))))
        (should (string-match-p "Cleanup" (walkthrough-test--text (cadr steps))))
        ;; The split file: its first hunk in step 1 only, its second in step 2.
        (should (= 1 (walkthrough-test--count "^@@ -7,7 \\+7,7 @@" (car steps))))
        (should (= 0 (walkthrough-test--count "^@@ -197,7 \\+197,7 @@" (car steps))))
        (should (= 1 (walkthrough-test--count "^@@ -197,7 \\+197,7 @@" (cadr steps))))
        (should (= 0 (walkthrough-test--count "^@@ -7,7 \\+7,7 @@" (cadr steps)))))
      ;; Every hunk of the range, exactly once across the buffer.
      (dolist (file (walkthrough--parse-diff base head '("-U3")))
        (dolist (hunk (plist-get file :hunks))
          (should (= 1 (walkthrough-test--count
                        (concat "^" (regexp-quote (plist-get hunk :header))))))))
      ;; The hunks are Magit's own sections.
      (should (walkthrough-test--sections 'hunk)))))

(ert-deftest walkthrough-test-buffer-empty-step-and-navigation ()
  "A step whose diff is empty keeps its heading; N and P land on headings."
  (walkthrough-test--with-repo
    (let ((draft (walkthrough-test--draft base head)))
      ;; A third step owning a range of a.el that no hunk overlaps.
      (setf (alist-get 'steps draft)
            (vconcat (alist-get 'steps draft)
                     (vector (walkthrough-test--step
                              "Nothing" [((file . "a.el") (ranges . [[100 120]]))]))))
      (with-current-buffer (walkthrough-test--open draft)
        (let ((steps (walkthrough-test--sections 'walkthrough-step)))
          (should (= (length steps) 3))
          (should (string-match-p "Nothing" (walkthrough-test--text (nth 2 steps))))
          (goto-char (point-min))
          (walkthrough-next-step)
          (should (= (point) (oref (nth 0 steps) start)))
          (walkthrough-next-step)
          (should (= (point) (oref (nth 1 steps) start)))
          (walkthrough-next-step)
          (should (= (point) (oref (nth 2 steps) start)))
          (should-error (walkthrough-next-step) :type 'user-error)
          (walkthrough-previous-step)
          (should (= (point) (oref (nth 1 steps) start))))
        ;; A refresh rebuilds the same steps.
        (magit-refresh-buffer)
        (should (= 3 (length (walkthrough-test--sections 'walkthrough-step))))))))

(ert-deftest walkthrough-test-buffer-visits-head ()
  "RET on an added line visits the file as of the head commit."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
      (goto-char (point-min))
      (re-search-forward "^\\+line 10 changed")
      (let ((buffer (save-window-excursion
                      (call-interactively #'magit-diff-visit-file)
                      (current-buffer))))
        (with-current-buffer buffer
          (should (equal (magit-rev-parse magit-buffer-revision) head))
          (should (= (line-number-at-pos) 10)))))))

(ert-deftest walkthrough-test-buffer-moved-and-gone ()
  "A moved branch is noted; a walkthrough whose commits are gone says so."
  (walkthrough-test--with-repo
    (let ((file (cdr (let ((walkthrough-open-after-install nil))
                       (walkthrough-install
                        (walkthrough-test--write-draft
                         (walkthrough-test--draft base head)))))))
      (with-current-buffer (walkthrough-open file)
        (should-not (string-match-p "has moved" (buffer-string))))
      (walkthrough-test--write "b.el" "changed again\n")
      (walkthrough-test--git "commit" "--quiet" "-am" "four")
      (with-current-buffer (walkthrough-open file)
        (magit-refresh-buffer)
        (should (string-match-p "Branch feat/x has moved" (buffer-string))))
      (walkthrough--write (walkthrough--put (walkthrough--read file) 'head
                                            "1111111111111111111111111111111111111111")
                          file)
      (should (string-match-p
               "re-run"
               (cadr (should-error (walkthrough-open file) :type 'user-error)))))))

;;; Comment targets

(defconst walkthrough-test--explanation
  (concat "Splits the lookup in two.\n"
          "The `findByEan` query stays.\n"
          "\n"
          "- **findByEan** inner-joins the EAN table\n"
          "  and orders by item number.\n"
          "  - Nested: returns every match.\n"
          "- Keeps the file list sorted.\n"
          "\n"
          "Both files are read at startup.\n")
  "The first step's explanation in the comment tests.
A paragraph of two lines, a bullet with a continuation line and a
sub-item, a bullet that the second step repeats, and a closing
paragraph; with inline code and bold markup.")

(defun walkthrough-test--explained-draft (base head)
  "Return the fixture draft between BASE and HEAD, explained at length.
Step 1's explanation is `walkthrough-test--explanation'; step 2's ends
in the bullet that step 1 has too."
  (let* ((draft (walkthrough-test--draft base head))
         (steps (alist-get 'steps draft)))
    (setf (alist-get 'explanation (aref steps 0)) walkthrough-test--explanation)
    (setf (alist-get 'explanation (aref steps 1))
          (concat "Changes a.el near the end, deletes c.el, adds a binary.\n"
                  "\n"
                  "- Keeps the file list sorted."))
    draft))

(defun walkthrough-test--pos (string &optional end)
  "Return the position of the start of STRING, or of its end when END.
The search is case-sensitive."
  (save-excursion
    (goto-char (point-min))
    (let ((case-fold-search nil))
      (search-forward string))
    (if end (point) (match-beginning 0))))

(defun walkthrough-test--target-at (string)
  "Return the comment target with point at the start of STRING."
  (goto-char (walkthrough-test--pos string))
  (walkthrough-comment-target))

(ert-deftest walkthrough-test-comment-target-heading ()
  "A step heading is a target for the whole step, with no quote."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--explained-draft base head))
      (let ((core '(:step 1 :steps 2 :number 1 :count 2 :title "Core" :files ("a.el" "b.el") :quote nil)))
        (should (equal (walkthrough-test--target-at "Step 1/2") core))
        (end-of-line)
        (should (equal (walkthrough-comment-target) core)))
      (should (equal (walkthrough-test--target-at "Cleanup")
                     '(:step 2 :steps 2 :number 2 :count 2 :title "Cleanup"
                             :files ("a.el" "c.el" "img.bin") :quote nil))))))

(ert-deftest walkthrough-test-comment-target-paragraph ()
  "Outside a list, the passage is the paragraph at point."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--explained-draft base head))
      (should (equal (walkthrough-test--target-at "query stays")
                     '(:step 1 :steps 2 :number 1 :count 2 :title "Core" :files ("a.el" "b.el")
                             :quote "Splits the lookup in two.\nThe `findByEan` query stays.")))
      (should (equal (plist-get (walkthrough-test--target-at "Splits") :quote)
                     "Splits the lookup in two.\nThe `findByEan` query stays."))
      ;; The end of the explanation's last line is still in it.
      (walkthrough-test--target-at "Both files are read")
      (end-of-line)
      (should (equal (plist-get (walkthrough-comment-target) :quote)
                     "Both files are read at startup."))
      (should (equal (walkthrough-test--target-at "Changes a.el near the end")
                     '(:step 2 :steps 2 :number 2 :count 2 :title "Cleanup"
                             :files ("a.el" "c.el" "img.bin")
                             :quote "Changes a.el near the end, deletes c.el, adds a binary."))))))

(ert-deftest walkthrough-test-comment-target-blank-line ()
  "A blank line between blocks of an explanation has no passage."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--explained-draft base head))
      (dolist (after '("query stays." "- Keeps the file list sorted."))
        (goto-char (point-min))
        (search-forward after)
        (forward-line 1)
        (should (looking-at-p "$"))
        (should (equal (cadr (should-error (walkthrough-comment-target)
                                           :type 'user-error))
                       "No passage at point"))))))

(ert-deftest walkthrough-test-comment-target-list-items ()
  "In a list, the passage is the innermost item's own lines."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--explained-draft base head))
      ;; A bullet: its marker line and continuation line, not its sub-item.
      (dolist (at '("inner-joins" "and orders by"))
        (should (equal (plist-get (walkthrough-test--target-at at) :quote)
                       "- **findByEan** inner-joins the EAN table\n  and orders by item number.")))
      ;; A nested sub-item: only the sub-item.
      (should (equal (plist-get (walkthrough-test--target-at "Nested") :quote)
                     "  - Nested: returns every match."))
      (should (equal (plist-get (walkthrough-test--target-at "Keeps the file") :quote)
                     "- Keeps the file list sorted.")))))

(defun walkthrough-test--target-with-region (mark point)
  "Return the comment target with the region active from MARK to POINT.
Batch Emacs has `transient-mark-mode' off, so it is turned on here."
  (let ((transient-mark-mode t))
    (set-mark mark)
    (goto-char point)
    (unwind-protect (walkthrough-comment-target)
      (deactivate-mark))))

(ert-deftest walkthrough-test-comment-target-region ()
  "A region inside one explanation is exactly the passage."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--explained-draft base head))
      (let ((from (walkthrough-test--pos "inner-joins"))
            (to (walkthrough-test--pos "EAN" t)))
        (should (equal (walkthrough-test--target-with-region from to)
                       '(:step 1 :steps 2 :number 1 :count 2 :title "Core" :files ("a.el" "b.el")
                               :quote "inner-joins the EAN")))
        (should (equal (plist-get (walkthrough-test--target-with-region to from) :quote)
                       "inner-joins the EAN")))
      ;; Across lines, and across an item and its sub-item.
      (should (equal (plist-get (walkthrough-test--target-with-region
                                 (walkthrough-test--pos "orders by")
                                 (walkthrough-test--pos "Nested: returns" t))
                                :quote)
                     "orders by item number.\n  - Nested: returns"))
      ;; A whole last line, its newline included, without the trailing newline.
      (let ((line (walkthrough-test--pos "Both files are read")))
        (should (equal (plist-get (walkthrough-test--target-with-region
                                   line (save-excursion (goto-char line)
                                                        (forward-line 1)
                                                        (point)))
                                  :quote)
                       "Both files are read at startup."))))))

(ert-deftest walkthrough-test-comment-target-region-leaves-explanation ()
  "A region with one end outside the explanation is refused."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--explained-draft base head))
      (let ((inside (walkthrough-test--pos "inner-joins")))
        (dolist (outside (list (walkthrough-test--pos "General remark")
                               (walkthrough-test--pos "+line 10 changed")
                               (walkthrough-test--pos "Step 1/2")
                               (walkthrough-test--pos "Changes a.el near the end")))
          (dolist (ends (list (cons inside outside) (cons outside inside)))
            (should (equal (cadr (should-error (walkthrough-test--target-with-region
                                                (car ends) (cdr ends))
                                               :type 'user-error))
                           "Region must stay within the explanation"))))))))

(ert-deftest walkthrough-test-comment-target-region-blank ()
  "A region of only whitespace inside an explanation has no passage."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--explained-draft base head))
      (let ((item (walkthrough-test--pos "and orders by")))
        ;; The indentation of a continuation line, and the blank line
        ;; between two blocks with the newlines around it.
        (dolist (ends (list (cons (- item 2) item)
                            (cons (walkthrough-test--pos "query stays." t)
                                  (walkthrough-test--pos "- **findByEan**"))))
          (should (string-blank-p (buffer-substring-no-properties (car ends) (cdr ends))))
          (should (equal (cadr (should-error (walkthrough-test--target-with-region
                                              (car ends) (cdr ends))
                                             :type 'user-error))
                         "No passage at point")))))))

(ert-deftest walkthrough-test-comment-target-elsewhere ()
  "The intro, findings, hunks and file headings are no comment target."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--explained-draft base head))
      (dolist (pos (list (point-min)
                         (walkthrough-test--pos "Changes in")
                         (oref (car (walkthrough-test--sections 'walkthrough-finding))
                               start)
                         (walkthrough-test--pos "General remark")
                         ;; The anchored finding's line.
                         (walkthrough-test--pos "+line 10 changed")
                         (oref (car (walkthrough-test--sections 'hunk)) start)
                         (oref (car (walkthrough-test--sections 'file)) start)
                         (oref (car (last (walkthrough-test--sections 'file))) start)))
        (goto-char pos)
        (should-not (walkthrough-comment-target)))
      ;; A region within a hunk is left to the hunk.
      (should-not (walkthrough-test--target-with-region
                   (walkthrough-test--pos "-line 10")
                   (walkthrough-test--pos "+line 10 changed" t))))))

(ert-deftest walkthrough-test-comment-target-keeps-markup ()
  "The quote is the Markdown source, with the markup the buffer hides."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--explained-draft base head))
      ;; The backticks and asterisks are in the text, but not shown.
      (dolist (markup '("`findByEan`" "**findByEan**"))
        (should (invisible-p (walkthrough-test--pos markup))))
      (should (string-match-p "The `findByEan` query"
                              (plist-get (walkthrough-test--target-at "query stays")
                                         :quote)))
      (should (string-prefix-p "- **findByEan** inner"
                               (plist-get (walkthrough-test--target-at "inner-joins")
                                          :quote)))
      (should (equal (plist-get (walkthrough-test--target-with-region
                                 (walkthrough-test--pos "`findByEan`")
                                 (walkthrough-test--pos "`findByEan`" t))
                                :quote)
                     "`findByEan`")))))

;;; Findings

(defun walkthrough-test--finding-overlay (id)
  "Return the overlay drawing finding ID, or nil."
  (seq-find (lambda (ov) (member id (overlay-get ov 'walkthrough-finding)))
            (overlays-in (point-min) (point-max))))

(defun walkthrough-test--finding-section (id)
  "Return the section showing finding ID, or nil."
  (seq-find (lambda (s) (equal (oref s value) id))
            (walkthrough-test--sections 'walkthrough-finding)))

(defun walkthrough-test--with-extra-findings (draft)
  "Return DRAFT with a not-placed finding in step 1 and one in step 2."
  (let* ((steps (alist-get 'steps draft))
         (one (aref steps 0))
         (two (aref steps 1)))
    (aset steps 0 (walkthrough--put
                   one 'findings
                   (vconcat (alist-get 'findings one)
                            [((severity . "medium")
                              (title . "Far away")
                              (body . "Line 120 is not in this step's hunks.")
                              (anchor . ((file . "a.el") (line . 120))))])))
    (aset steps 1 (walkthrough--put
                   two 'findings
                   [((severity . "low")
                     (title . "Binary checked in")
                     (body . "Consider LFS.")
                     (confidence . "x"))]))
    draft))

(ert-deftest walkthrough-test-finding-placement ()
  "Anchored, not placed and unanchored findings each go where they belong."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--with-extra-findings
                           (walkthrough-test--draft base head)))
      (let* ((steps (walkthrough-test--sections 'walkthrough-step))
             (diff (car (walkthrough-test--sections 'walkthrough-diff)))
             (anchored (walkthrough-test--finding-overlay "s1-f1")))
        ;; Anchored: drawn right below its line, inside the hunk.
        (should anchored)
        (save-excursion
          (goto-char (overlay-start anchored))
          (should (looking-at-p "\\+line 10 changed$")))
        (let ((text (overlay-get anchored 'after-string)))
          (should (string-match-p "\\`.*HIGH.*Line 10 is wrong" text))
          (should (string-match-p "Read line 10, get the wrong value\\." text))
          (should (string-match-p "CONFIRMED" text)))
        ;; Unanchored: a section of its step, before the diff.
        (let ((general (walkthrough-test--finding-section "s1-f2")))
          (should general)
          (should (< (oref general start) (oref diff start)))
          (should (> (oref general start) (oref (car steps) start)))
          (should (string-match-p "\\`.*LOW.*General remark"
                                  (walkthrough-test--text general))))
        ;; Anchored to a line the step does not show: at the top, marked.
        (let ((far (walkthrough-test--finding-section "s1-f3")))
          (should far)
          (should-not (walkthrough-test--finding-overlay "s1-f3"))
          (should (string-match-p "not placed" (walkthrough-test--text far))))
        ;; An unknown key is shown as text.
        (should (string-match-p "confidence: x"
                                (walkthrough-test--text
                                 (walkthrough-test--finding-section "s2-f1"))))
        (should-not (string-match-p "No findings" (buffer-string)))))
    ;; With no findings at all, the intro says so.
    (let ((draft (walkthrough-test--draft base head)))
      (seq-doseq (step (alist-get 'steps draft))
        (setf (alist-get 'findings step) []))
      (with-current-buffer (walkthrough-test--open draft)
        (should (string-match-p "No findings" (buffer-string)))))))

(defun walkthrough-test--faces (string pos &optional prop)
  "Return the faces of STRING at POS under PROP (default `face'), as a list."
  (flatten-tree (get-text-property pos (or prop 'face) string)))

(defun walkthrough-test--check-block (text severity prop)
  "Check that TEXT is one finding block of SEVERITY, faces under PROP.
Every line starts with the bar in the severity's bar face, the heading
with ◆ and the severity, and the whole block has the finding face."
  (let ((bar (intern (format "walkthrough-%s-bar" severity)))
        (pos 0))
    (should (string-match-p (format "\\`▎◆ %s " (upcase severity)) text))
    (dolist (line (split-string text "\n" t))
      (should (string-prefix-p "▎" line))
      (should (memq bar (walkthrough-test--faces text pos prop)))
      (setq pos (+ pos (length line) 1)))
    (dotimes (i (length text))
      (should (memq 'walkthrough-finding (walkthrough-test--faces text i prop))))))

(ert-deftest walkthrough-test-finding-blocks ()
  "Placed and unplaced findings are the same block, unlike the diff."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--with-extra-findings
                           (walkthrough-test--draft base head)))
      ;; The finding background is its own, not a diff face's.
      (should-not (memq 'magit-diff-context-highlight
                        (ensure-list (face-attribute 'walkthrough-finding :inherit))))
      (walkthrough-test--check-block
       (overlay-get (walkthrough-test--finding-overlay "s1-f1") 'after-string)
       "high" 'face)
      (let ((general (walkthrough-test--finding-section "s1-f2")))
        (walkthrough-test--check-block
         (buffer-substring (oref general start) (oref general end))
         "low" 'font-lock-face))
      (let* ((far (walkthrough-test--finding-section "s1-f3"))
             (text (buffer-substring (oref far start) (oref far end))))
        (walkthrough-test--check-block text "medium" 'font-lock-face)
        (should (string-match-p "\\`▎◆ MEDIUM +Far away.*not placed" text)))
      ;; A sent finding keeps its block, dimmed, with its state in the heading.
      (walkthrough--set-state walkthrough--file "s1-f1" "sent")
      (magit-refresh-buffer)
      (let ((text (overlay-get (walkthrough-test--finding-overlay "s1-f1")
                               'after-string)))
        (walkthrough-test--check-block text "high" 'face)
        (should (string-match-p "\\`▎◆ HIGH +Line 10 is wrong +\\[sent\\]" text))
        (dotimes (i (length text))
          (should (memq 'walkthrough-sent (walkthrough-test--faces text i))))))))

(ert-deftest walkthrough-test-step-finding-count ()
  "A step heading ends in a dimmed finding count, left out without findings."
  (walkthrough-test--with-repo
    (let ((draft (walkthrough-test--with-extra-findings
                  (walkthrough-test--draft base head))))
      (setf (alist-get 'steps draft)
            (vconcat (alist-get 'steps draft)
                     (vector (walkthrough-test--step
                              "Quiet" [((file . "a.el") (ranges . [[100 120]]))]))))
      (with-current-buffer (walkthrough-test--open draft)
        (let ((headings (mapcar (lambda (s)
                                  (buffer-substring (oref s start)
                                                    (save-excursion
                                                      (goto-char (oref s start))
                                                      (line-end-position))))
                                (walkthrough-test--sections 'walkthrough-step))))
          (should (equal (mapcar #'substring-no-properties headings)
                         '("Step 1/3  Core  3 findings (1 high)"
                           "Step 2/3  Cleanup  1 finding (1 low)"
                           "Step 3/3  Quiet")))
          (let ((first (car headings)))
            (should (memq 'magit-dimmed
                          (walkthrough-test--faces
                           first (string-match "3 findings" first) 'font-lock-face)))))))))

(defun walkthrough-test--stop ()
  "Name the stop at point: a finding's id, or the step heading's index."
  (or (car (walkthrough--findings-at-point))
      (when-let* ((section (magit-current-section))
                  ((magit-section-match 'walkthrough-step section))
                  ((= (point) (oref section start))))
        (oref section value))))

(ert-deftest walkthrough-test-finding-navigation ()
  "n and p stop at step headings and findings, in buffer order.
What they do to the window needs a real one: see the display tests."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--with-extra-findings
                           (walkthrough-test--draft base head)))
      ;; Window-start is only meaningful for a buffer shown in a window.
      (switch-to-buffer (current-buffer))
      (goto-char (point-min))
      (let (visited)
        (while (ignore-errors (walkthrough-next) t)
          (push (walkthrough-test--stop) visited))
        (should (equal (nreverse visited) '(0 "s1-f2" "s1-f3" "s1-f1" 1 "s2-f1"))))
      (should-error (walkthrough-next) :type 'user-error)
      (walkthrough-previous)
      (should (eql (walkthrough-test--stop) 1))
      (walkthrough-previous)
      (should (equal (walkthrough--findings-at-point) '("s1-f1")))
      (goto-char (point-min))
      (should-error (walkthrough-previous) :type 'user-error)
      ;; N and P jump by step, and put the heading at the window top.
      (walkthrough-next-step)
      (walkthrough-next-step)
      (should (eql (walkthrough-test--stop) 1))
      (should (= (window-start) (point)))
      ;; Marking rewrites the file; the unknown key is still there.
      (walkthrough--set-state walkthrough--file "s1-f1" "accepted")
      (let ((finding (aref (alist-get 'findings
                                      (aref (alist-get 'steps
                                                       (walkthrough--read walkthrough--file))
                                            1))
                           0)))
        (should (equal (alist-get 'confidence finding) "x"))))))

(defun walkthrough-test--header-line ()
  "Return the header line after a command, without properties."
  (run-hooks 'post-command-hook)
  (string-trim (substring-no-properties header-line-format)))

(ert-deftest walkthrough-test-header-line ()
  "The header line names the step point is in and its finding count."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--with-extra-findings
                           (walkthrough-test--draft base head)))
      (let ((steps (walkthrough-test--sections 'walkthrough-step)))
        (goto-char (point-min))
        (should (equal (walkthrough-test--header-line) "Walkthrough: Fixture change"))
        (goto-char (oref (car steps) start))
        (should (equal (walkthrough-test--header-line)
                       "Walkthrough: Fixture change — Step 1/2: Core · 3 findings"))
        ;; Deep inside a step's diff, still that step.
        (goto-char (overlay-start (walkthrough-test--finding-overlay "s1-f1")))
        (should (string-suffix-p "Step 1/2: Core · 3 findings"
                                 (walkthrough-test--header-line)))
        (goto-char (oref (cadr steps) start))
        (should (string-suffix-p "Step 2/2: Cleanup · 1 finding"
                                 (walkthrough-test--header-line)))))))

;;; Highlighting

(defun walkthrough-test--within-p (inner outer)
  "Return non-nil when section INNER lies inside section OUTER."
  (and (>= (oref inner start) (oref outer start))
       (<= (oref inner end) (oref outer end))))

(defun walkthrough-test--masking-overlays ()
  "Return the section highlight overlays that cover lines of a hunk.
Over a hunk they hide the faces of its added and removed lines."
  (seq-filter (lambda (ov)
                (and (eq (overlay-get ov 'font-lock-face) 'magit-section-highlight)
                     (seq-some (lambda (hunk)
                                 (and (< (overlay-start ov) (oref hunk end))
                                      (> (overlay-end ov) (oref hunk content))))
                               (walkthrough-test--sections 'hunk))))
              magit-section-highlight-overlays))

(defun walkthrough-test--idle ()
  "Run the pending idle fontification of the current buffer to its end."
  (while walkthrough--fontify-timer
    (timer-event-handler walkthrough--fontify-timer)))

(ert-deftest walkthrough-test-step-highlight ()
  "On a step heading its hunks keep their diff faces and get syntax faces."
  (walkthrough-test--with-repo
    (let ((magit-diff-fontify-hunk t))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        ;; The first step starts with a finding that has no line, which
        ;; must not decide how the step is highlighted.
        (let ((step (car (walkthrough-test--sections 'walkthrough-step))))
          (goto-char (oref step start))
          ;; The two halves of `post-command-hook' in a walkthrough.
          (magit-section-update-highlight t)
          (walkthrough--fontify-step-at-point)
          (walkthrough-test--idle)
          (should-not (walkthrough-test--masking-overlays))
          (dolist (hunk (walkthrough-test--sections 'hunk))
            (should (eq (oref hunk fontified)
                        (walkthrough-test--within-p hunk step)))))))))

(ert-deftest walkthrough-test-refresh-fontifies-step ()
  "A refresh with point on a finding leaves the syntax faces of its step."
  (walkthrough-test--with-repo
    (let ((magit-diff-fontify-hunk t))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (walkthrough-test--goto-finding "s1-f2")
        (magit-refresh-buffer)
        (walkthrough-test--idle)
        (should (equal (walkthrough--findings-at-point) '("s1-f2")))
        (let ((step (car (walkthrough-test--sections 'walkthrough-step))))
          (dolist (hunk (walkthrough-test--sections 'hunk))
            (should (eq (oref hunk fontified)
                        (walkthrough-test--within-p hunk step)))))))))

(ert-deftest walkthrough-test-move-fontifies-step ()
  "Moving onto a finding fontifies every hunk of its step.
Magit only fontifies the section that becomes current, and a finding is
not a hunk, so arriving on one left the code of its step plain."
  (walkthrough-test--with-repo
    (let ((magit-diff-fontify-hunk t))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (let ((step (car (walkthrough-test--sections 'walkthrough-step))))
          (should-not (seq-some (lambda (hunk) (oref hunk fontified))
                                (walkthrough-test--sections 'hunk)))
          (run-hooks 'pre-command-hook)
          (walkthrough-test--goto-finding "s1-f2")
          (run-hooks 'post-command-hook)
          (walkthrough-test--idle)
          (should (equal (walkthrough--findings-at-point) '("s1-f2")))
          (dolist (hunk (walkthrough-test--sections 'hunk))
            (should (eq (oref hunk fontified)
                        (walkthrough-test--within-p hunk step)))))))))

(ert-deftest walkthrough-test-fontify-yields-to-input ()
  "Fontifying a step stops while input is pending and goes on when idle.
A step can have a hundred hunks, which took Emacs many seconds."
  (walkthrough-test--with-repo
    (let ((magit-diff-fontify-hunk t))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (walkthrough-test--goto-finding "s1-f2")
        (run-hooks 'post-command-hook)
        (cl-letf (((symbol-function 'input-pending-p) #'always))
          (timer-event-handler walkthrough--fontify-timer))
        (should walkthrough--fontify-timer)
        (should-not (seq-some (lambda (hunk) (oref hunk fontified))
                              (walkthrough-test--sections 'hunk)))
        (walkthrough-test--idle)
        (should (seq-some (lambda (hunk) (oref hunk fontified))
                          (walkthrough-test--sections 'hunk)))))))

(ert-deftest walkthrough-test-fontify-one-hunk-per-run ()
  "One run of the fontify timer does one hunk, and re-arms for the rest.
A timer can run inside another function's wait for input, such as
`dbus-call-method', where `input-pending-p' does not see the user's keys
and redisplay is inhibited, so a run that went on until input froze Emacs
for the whole step."
  (walkthrough-test--with-repo
    (let ((magit-diff-fontify-hunk t))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (walkthrough-test--goto-finding "s1-f2")
        (run-hooks 'post-command-hook)
        (let ((hunks (seq-filter (lambda (hunk)
                                   (walkthrough-test--within-p hunk walkthrough--fontified-step))
                                 (walkthrough-test--sections 'hunk))))
          (should (> (length hunks) 1))
          (cl-letf (((symbol-function 'input-pending-p) #'ignore))
            (timer-event-handler walkthrough--fontify-timer))
          (should (= (seq-count (lambda (hunk) (oref hunk fontified)) hunks) 1))
          (should walkthrough--fontify-timer)
          (walkthrough-test--idle)
          (should (seq-every-p (lambda (hunk) (oref hunk fontified)) hunks)))))))

(ert-deftest walkthrough-test-fontify-each-hunk-once ()
  "A hunk that stays unfontified is refined once, and the rest still are.
Magit leaves some hunks unfontified after a refine; taking the first
unfontified hunk on every run refined that one forever."
  (walkthrough-test--with-repo
    (let ((magit-diff-fontify-hunk t)
          (refined nil))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (walkthrough-test--goto-finding "s1-f2")
        (run-hooks 'post-command-hook)
        (let* ((hunks (seq-filter (lambda (hunk)
                                    (walkthrough-test--within-p hunk walkthrough--fontified-step))
                                  (walkthrough-test--sections 'hunk)))
               (stuck (car hunks))
               (real (symbol-function 'magit-section--refine)))
          (cl-letf (((symbol-function 'magit-section--refine)
                     (lambda (section)
                       (push section refined)
                       (unless (eq section stuck) (funcall real section)))))
            (dotimes (_ 10)
              (when walkthrough--fontify-timer
                (timer-event-handler walkthrough--fontify-timer))))
          (should (= (seq-count (lambda (s) (eq s stuck)) refined) 1))
          (should (seq-every-p (lambda (hunk) (oref hunk fontified)) (cdr hunks)))
          (should-not walkthrough--fontify-timer))))))

(ert-deftest walkthrough-test-step-highlight-defers-refine ()
  "Highlighting a step refines none of its hunks at once.
Magit's highlight refines every painted hunk below the section at point,
and a step heading has them all below it, so arriving on the heading of
a step with a hundred hunks froze Emacs.  The idle timer does them."
  (walkthrough-test--with-repo
    (let ((magit-diff-fontify-hunk t)
          (calls 0))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (let ((step (car (walkthrough-test--sections 'walkthrough-step)))
              (real (symbol-function 'magit-diff--update-hunk-syntax)))
          (goto-char (oref step start))
          (cl-letf (((symbol-function 'magit-diff--update-hunk-syntax)
                     (lambda (&rest args) (cl-incf calls) (apply real args))))
            (magit-section-update-highlight t))
          (should (= calls 0))
          (walkthrough--fontify-step-at-point)
          (walkthrough-test--idle)
          (should (seq-every-p (lambda (hunk) (oref hunk fontified))
                               (seq-filter (lambda (hunk) (walkthrough-test--within-p hunk step))
                                           (walkthrough-test--sections 'hunk)))))))))

;;; Marks

(defun walkthrough-test--state (file id)
  "Return the state of finding ID in FILE, as stored."
  (seq-some (lambda (step)
              (seq-some (lambda (f) (and (equal (alist-get 'id f) id)
                                         (or (alist-get 'state f) 'unmarked)))
                        (alist-get 'findings step)))
            (alist-get 'steps (walkthrough--read file))))

(defun walkthrough-test--goto-finding (id)
  "Move point to the start of finding ID."
  (goto-char (point-min))
  (while (not (member id (walkthrough--findings-at-point)))
    (walkthrough-next)))

(ert-deftest walkthrough-test-marks ()
  "Marks follow the state machine, land in the file and survive a reload."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--draft base head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (with-current-buffer buffer
        (walkthrough-test--goto-finding "s1-f1")
        (walkthrough-accept)
        (should (equal (walkthrough-test--state file "s1-f1") "accepted"))
        (walkthrough-test--goto-finding "s1-f1")
        (walkthrough-dismiss)
        (should (equal (walkthrough-test--state file "s1-f1") "dismissed"))
        (walkthrough-test--goto-finding "s1-f1")
        (walkthrough-accept)
        (should (equal (walkthrough-test--state file "s1-f1") "accepted"))
        (walkthrough-test--goto-finding "s1-f1")
        (walkthrough-unmark)
        (should (eq (walkthrough-test--state file "s1-f1") 'unmarked))
        ;; The state is shown on the finding.
        (walkthrough-test--goto-finding "s1-f2")
        (walkthrough-dismiss)
        (should (string-match-p "\\[dismissed\\]"
                                (walkthrough-test--text
                                 (walkthrough-test--finding-section "s1-f2"))))
        ;; A change made to another finding behind the buffer's back is kept.
        (walkthrough--set-state file "s1-f2" "accepted")
        (walkthrough-test--goto-finding "s1-f1")
        (walkthrough-accept)
        (should (equal (walkthrough-test--state file "s1-f1") "accepted"))
        (should (equal (walkthrough-test--state file "s1-f2") "accepted"))
        ;; A sent finding refuses to be dismissed or unmarked.
        (walkthrough--set-state file "s1-f1" "sent")
        (magit-refresh-buffer)
        (walkthrough-test--goto-finding "s1-f1")
        (should-error (walkthrough-dismiss) :type 'user-error)
        (should-error (walkthrough-unmark) :type 'user-error)
        (should (equal (walkthrough-test--state file "s1-f1") "sent"))
        (should-not (alist-get 'follow_up (walkthrough-test--finding file "s1-f1")))
        ;; Accepting it again makes it a follow-up.
        (walkthrough-accept)
        (should (equal (walkthrough-test--state file "s1-f1") "accepted"))
        (should (eq (alist-get 'follow_up (walkthrough-test--finding file "s1-f1")) t)))
      ;; Marks survive killing the buffer and opening the file again.
      (kill-buffer buffer)
      (with-current-buffer (walkthrough-open file)
        (should (string-match-p "\\[accepted\\]"
                                (walkthrough-test--text
                                 (walkthrough-test--finding-section "s1-f2"))))))))

(ert-deftest walkthrough-test-accepted-findings ()
  "Accepted, unsent findings come back shaped like review comments."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--draft base head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (should (null (walkthrough-accepted-findings walkthrough-test--repo)))
      (walkthrough--set-state file "s1-f1" "accepted")
      (walkthrough--set-state file "s1-f2" "dismissed")
      (let ((items (walkthrough-accepted-findings walkthrough-test--repo)))
        (should (= (length items) 1))
        (let ((item (car items)))
          (should (equal (plist-get item :repo) walkthrough-test--repo))
          (should (eq (plist-get item :kind) 'finding))
          (should (equal (plist-get item :id) "s1-f1"))
          (should (equal (plist-get item :file) "a.el"))
          (should (equal (plist-get item :new) '(10 . 10)))
          (should (null (plist-get item :old)))
          (should (equal (plist-get item :severity) "high"))
          (should (equal (plist-get item :title) "Line 10 is wrong"))
          (should (string-match-p "breaks the count" (plist-get item :text)))
          (should (string-match-p "Read line 10" (plist-get item :text)))
          (should (string-prefix-p "@@ -8,6 +8,6 @@" (plist-get item :patch)))
          (should (string-match-p "^\\+line 10 changed$" (plist-get item :patch)))
          (should (equal (plist-get item :where) (format "diff of %s..%s" base head)))
          (should (equal (plist-get item :walkthrough) file))
          (with-current-buffer buffer
            (should (equal (plist-get item :where) (walkthrough-diff-label)))))
        (walkthrough-mark-sent items)
        (should (equal (walkthrough-test--state file "s1-f1") "sent"))
        (should (null (walkthrough-accepted-findings walkthrough-test--repo)))
        (should (= 1 (length (walkthrough-accepted-findings walkthrough-test--repo t))))
        ;; The open buffer was refreshed and shows the finding as sent.
        (with-current-buffer buffer
          (should (string-match-p
                   "\\[sent\\]"
                   (overlay-get (walkthrough-test--finding-overlay "s1-f1")
                                'after-string))))))))

;;; Replies

(defun walkthrough-test--finding (file id)
  "Return finding ID in FILE, as stored."
  (seq-some (lambda (step)
              (seq-find (lambda (f) (equal (alist-get 'id f) id))
                        (alist-get 'findings step)))
            (alist-get 'steps (walkthrough--read file))))

(ert-deftest walkthrough-test-reply ()
  "A reply is kept in the file and drawn in its block, and marks nothing."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--draft base head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (with-current-buffer buffer
        (walkthrough-test--goto-finding "s1-f2")
        (walkthrough-reply "s1-f2" "Yes, but use json-insert.")
        (should (equal (alist-get 'reply (walkthrough-test--finding file "s1-f2"))
                       "Yes, but use json-insert."))
        (should (eq (walkthrough-test--state file "s1-f2") 'unmarked))
        ;; Inside the block, below the body, in the reply face.
        (let* ((general (walkthrough-test--finding-section "s1-f2"))
               (text (buffer-substring (oref general start) (oref general end)))
               (at (string-match "▶ Yes, but use json-insert\\." text)))
          (walkthrough-test--check-block text "low" 'font-lock-face)
          (should (> at (string-match "Not tied to a line" text)))
          (should (memq 'walkthrough-reply
                        (walkthrough-test--faces text at 'font-lock-face))))
        ;; A placed finding draws it too.
        (walkthrough-reply "s1-f1" "Why is this a problem?")
        (should (string-match-p
                 "▶ Why is this a problem\\?"
                 (overlay-get (walkthrough-test--finding-overlay "s1-f1")
                              'after-string))))
      ;; Replies survive killing the buffer and opening the file again.
      (kill-buffer buffer)
      (with-current-buffer (walkthrough-open file)
        (should (string-match-p "▶ Yes, but use json-insert"
                                (walkthrough-test--text
                                 (walkthrough-test--finding-section "s1-f2"))))))))

(ert-deftest walkthrough-test-reply-states ()
  "Replying changes no mark; an empty reply deletes it, marks keep it."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--draft base head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (with-current-buffer buffer
        ;; An unmarked finding stays unmarked.
        (walkthrough-reply "s1-f2" "Is this needed?")
        (should (eq (walkthrough-test--state file "s1-f2") 'unmarked))
        (should-not (alist-get 'follow_up (walkthrough-test--finding file "s1-f2")))
        ;; A dismissed finding stays dismissed.
        (walkthrough--set-state file "s1-f2" "dismissed")
        (walkthrough-reply "s1-f2" "On second thought, fix it.")
        (should (equal (alist-get 'reply (walkthrough-test--finding file "s1-f2"))
                       "On second thought, fix it."))
        (should (equal (walkthrough-test--state file "s1-f2") "dismissed"))
        (should-not (alist-get 'follow_up (walkthrough-test--finding file "s1-f2")))
        ;; Commenting again edits the one reply, the old text pre-filled.
        (walkthrough-test--goto-finding "s1-f2")
        (let (initial)
          (cl-letf (((symbol-function 'read-string)
                     (lambda (_prompt &optional init &rest _)
                       (setq initial init)
                       "Fix it in b.el.")))
            (call-interactively #'walkthrough-reply))
          (should (equal initial "On second thought, fix it.")))
        (should (equal (alist-get 'reply (walkthrough-test--finding file "s1-f2"))
                       "Fix it in b.el."))
        (should (equal (walkthrough-test--state file "s1-f2") "dismissed"))
        (should (= 1 (walkthrough-test--count "▶")))
        ;; Accepting, dismissing and unmarking keep the reply, still shown.
        (walkthrough-test--goto-finding "s1-f2")
        (walkthrough-accept)
        (walkthrough-test--goto-finding "s1-f2")
        (walkthrough-dismiss)
        (walkthrough-test--goto-finding "s1-f2")
        (walkthrough-unmark)
        (should (equal (alist-get 'reply (walkthrough-test--finding file "s1-f2"))
                       "Fix it in b.el."))
        (should (string-match-p "▶ Fix it in b\\.el\\."
                                (walkthrough-test--text
                                 (walkthrough-test--finding-section "s1-f2"))))
        ;; An empty reply deletes it and leaves the mark.
        (walkthrough-reply "s1-f2" "  ")
        (should-not (alist-get 'reply (walkthrough-test--finding file "s1-f2")))
        (should (eq (walkthrough-test--state file "s1-f2") 'unmarked))
        (should (= 0 (walkthrough-test--count "▶")))
        ;; A sent finding stays sent, and is no follow-up.
        (walkthrough--set-state file "s1-f1" "sent")
        (walkthrough-reply "s1-f1" "That fix was wrong; also handle 0.")
        (should (equal (alist-get 'reply (walkthrough-test--finding file "s1-f1"))
                       "That fix was wrong; also handle 0."))
        (should (equal (walkthrough-test--state file "s1-f1") "sent"))
        (should-not (alist-get 'follow_up (walkthrough-test--finding file "s1-f1")))))))

(ert-deftest walkthrough-test-reply-hand-off ()
  "A reply is handed off with its finding once that is accepted.
Accepting a sent finding hands it off again as a follow-up, which
sending ends."
  (walkthrough-test--with-repo
    (let* ((draft (walkthrough-test--draft base head))
           (buffer (walkthrough-test--open draft))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (with-current-buffer buffer
        (should-not (progn (goto-char (point-min)) (walkthrough-finding-at-point-p)))
        (walkthrough-test--goto-finding "s1-f1")
        (should (walkthrough-finding-at-point-p))
        ;; The reply alone hands nothing off.
        (walkthrough-reply "s1-f1" "Use json-insert.")
        (should (null (walkthrough-accepted-findings walkthrough-test--repo)))
        (walkthrough-test--goto-finding "s1-f1")
        (walkthrough-accept)
        (let ((item (car (walkthrough-accepted-findings walkthrough-test--repo))))
          (should (equal (plist-get item :reply) "Use json-insert."))
          (should-not (plist-get item :follow-up))
          (walkthrough-mark-sent (list item)))
        ;; Nor does a reply to the sent finding; accepting it does.
        (walkthrough-reply "s1-f1" "That was wrong; also handle 0.")
        (should (null (walkthrough-accepted-findings walkthrough-test--repo)))
        (walkthrough-test--goto-finding "s1-f1")
        (walkthrough-accept)
        (let ((items (walkthrough-accepted-findings walkthrough-test--repo)))
          (should (= 1 (length items)))
          (should (equal (plist-get (car items) :reply) "That was wrong; also handle 0."))
          (should (plist-get (car items) :follow-up))
          (walkthrough-mark-sent items))
        (should (equal (walkthrough-test--state file "s1-f1") "sent"))
        (should-not (alist-get 'follow_up (walkthrough-test--finding file "s1-f1")))
        (should (alist-get 'reply (walkthrough-test--finding file "s1-f1"))))
      ;; Replies are Emacs's: installing a walkthrough drops any.
      (let ((finding (aref (alist-get 'findings (aref (alist-get 'steps draft) 0)) 0)))
        (setf (alist-get 'reply finding) "Written by the agent")
        (setf (alist-get 'follow_up finding) t))
      (walkthrough-test--open draft)
      (should-not (alist-get 'reply (walkthrough-test--finding file "s1-f1")))
      (should-not (alist-get 'follow_up (walkthrough-test--finding file "s1-f1"))))))

;;; Outcomes

(defun walkthrough-test--block (id)
  "Return the block of the unplaced finding ID as drawn, with its faces."
  (let ((section (walkthrough-test--finding-section id)))
    (buffer-substring (oref section start) (oref section end))))

(ert-deftest walkthrough-test-set-outcome ()
  "An outcome and a design note are written to the file and mark nothing.
They can be set on a finding in every state, and an empty outcome
removes them."
  (walkthrough-test--with-repo
    (let ((draft (walkthrough-test--draft base head)))
      (setf (alist-get 'findings (aref (alist-get 'steps draft) 0))
            (vconcat (mapcar (lambda (title)
                               `((severity . "low") (title . ,title) (body . "Body.")))
                             '("Unmarked" "Accepted" "Dismissed" "Sent"))))
      (let* ((buffer (walkthrough-test--open draft))
             (file (buffer-local-value 'walkthrough--file buffer)))
        (pcase-dolist (`(,id . ,state) '(("s1-f1" . nil) ("s1-f2" . "accepted")
                                         ("s1-f3" . "dismissed") ("s1-f4" . "sent")))
          (when state
            (walkthrough--set-state file id state))
          ;; No point on the finding and no walkthrough buffer is needed.
          (with-temp-buffer
            (walkthrough-set-outcome file id "Rename it."))
          (let ((finding (walkthrough-test--finding file id)))
            (should (equal (alist-get 'outcome finding) "Rename it."))
            (should-not (alist-get 'design_note finding))
            (should-not (alist-get 'follow_up finding)))
          (should (equal (walkthrough-test--state file id) (or state 'unmarked))))
        ;; A design note comes with its outcome, which replaces the old one.
        (walkthrough-set-outcome file "s1-f1" "Split the function." "bd-12")
        (let ((finding (walkthrough-test--finding file "s1-f1")))
          (should (equal (alist-get 'outcome finding) "Split the function."))
          (should (equal (alist-get 'design_note finding) "bd-12")))
        ;; A new outcome without a note keeps the note there is.
        (walkthrough-set-outcome file "s1-f1" "Split it in two.")
        (let ((finding (walkthrough-test--finding file "s1-f1")))
          (should (equal (alist-get 'outcome finding) "Split it in two."))
          (should (equal (alist-get 'design_note finding) "bd-12")))
        (should (eq (walkthrough-test--state file "s1-f1") 'unmarked))
        ;; The open buffer was refreshed and shows the outcome.
        (with-current-buffer buffer
          (should (string-match-p "⊙ Outcome  Split it in two\\."
                                  (walkthrough-test--block "s1-f1"))))
        ;; An empty outcome removes it, and the note that belonged to it.
        (walkthrough-set-outcome file "s1-f1" "  ")
        (let ((finding (walkthrough-test--finding file "s1-f1")))
          (should-not (alist-get 'outcome finding))
          (should-not (alist-get 'design_note finding)))
        (should (eq (walkthrough-test--state file "s1-f1") 'unmarked))
        ;; The other findings kept theirs.
        (should (equal (alist-get 'outcome (walkthrough-test--finding file "s1-f4"))
                       "Rename it."))
        (should-error (walkthrough-set-outcome file "s9-f9" "Nothing.")
                      :type 'user-error)))))

(ert-deftest walkthrough-test-outcome-block ()
  "A finding shows its outcome and design note below its body, above its reply.
The keys Emacs sets are not shown as extra \"key: value\" text."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--draft base head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (with-current-buffer buffer
        (walkthrough-reply "s1-f2" "Why?")
        (walkthrough-set-outcome file "s1-f2" "Leave it, but document it.")
        (let* ((text (walkthrough-test--block "s1-f2"))
               (body (string-match "Not tied to a line" text))
               (outcome (string-match "⊙ Outcome  Leave it, but document it\\." text))
               (reply (string-match "▶ Why\\?" text)))
          (walkthrough-test--check-block text "low" 'font-lock-face)
          (should (< body outcome reply))
          (should (string-match-p "^▎  ⊙ Outcome  Leave it, but document it\\.$" text))
          (should (memq 'walkthrough-outcome
                        (walkthrough-test--faces text outcome 'font-lock-face)))
          (should-not (string-search "⊙ Design" text)))
        ;; A design note has a line of its own, below the outcome.
        (walkthrough-set-outcome file "s1-f2" "Leave it, but document it." "bd-12")
        (let* ((text (walkthrough-test--block "s1-f2"))
               (outcome (string-match "⊙ Outcome  Leave it" text))
               (design (string-match "⊙ Design  bd-12" text))
               (reply (string-match "▶ Why\\?" text)))
          (walkthrough-test--check-block text "low" 'font-lock-face)
          (should (< outcome design reply))
          (should (string-match-p "^▎  ⊙ Design  bd-12$" text))
          (should (memq 'walkthrough-outcome
                        (walkthrough-test--faces text design 'font-lock-face))))
        ;; A placed finding draws them too.
        (walkthrough-set-outcome file "s1-f1" "Fix the count." "bd-13")
        (should (string-match-p
                 "^▎  ⊙ Outcome  Fix the count\\.\n▎  ⊙ Design  bd-13$"
                 (overlay-get (walkthrough-test--finding-overlay "s1-f1")
                              'after-string)))
        ;; None of the three keys is drawn as a key the file does not know.
        (walkthrough-test--put-finding file "s1-f2" 'thread "conversation-1")
        (magit-refresh-buffer)
        (let ((text (walkthrough-test--block "s1-f2")))
          (should-not (string-match-p "\\(outcome\\|design_note\\|thread\\): " text))
          (should-not (string-search "conversation-1" text)))))))

(ert-deftest walkthrough-test-outcome-hand-off ()
  "A hand-off item carries its finding's outcome and design note."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--draft base head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (walkthrough--set-state file "s1-f1" "accepted")
      (walkthrough--set-state file "s1-f2" "accepted")
      (walkthrough-set-outcome file "s1-f1" "Fix the count." "bd-13")
      (pcase-let ((`(,with ,without)
                   (walkthrough-accepted-findings walkthrough-test--repo)))
        (should (equal (plist-get with :id) "s1-f1"))
        (should (equal (plist-get with :outcome) "Fix the count."))
        (should (equal (plist-get with :design-note) "bd-13"))
        (should (plist-member without :outcome))
        (should-not (plist-get without :outcome))
        (should-not (plist-get without :design-note)))
      (let ((item (walkthrough-finding-item file "s1-f1")))
        (should (equal (plist-get item :outcome) "Fix the count."))
        (should (equal (plist-get item :design-note) "bd-13"))))))

(ert-deftest walkthrough-test-edit-outcome ()
  "`e' on a finding edits its outcome, prefilled; an empty one removes it."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--draft base head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (should (eq (keymap-lookup walkthrough-finding-map "e")
                  #'walkthrough-edit-outcome))
      (with-current-buffer buffer
        (walkthrough-set-outcome file "s1-f2" "Old outcome." "bd-1")
        (dolist (typed '("New outcome." ""))
          (walkthrough-test--goto-finding "s1-f2")
          (let ((initial 'unread))
            (cl-letf (((symbol-function 'read-string)
                       (lambda (_prompt &optional init &rest _)
                         (setq initial init)
                         typed)))
              (call-interactively #'walkthrough-edit-outcome))
            (if (string-empty-p typed)
                (should (equal initial "New outcome."))
              (should (equal initial "Old outcome."))
              (let ((finding (walkthrough-test--finding file "s1-f2")))
                (should (equal (alist-get 'outcome finding) "New outcome."))
                (should (equal (alist-get 'design_note finding) "bd-1"))))))
        (should-not (alist-get 'outcome (walkthrough-test--finding file "s1-f2")))
        (should (eq (walkthrough-test--state file "s1-f2") 'unmarked))
        ;; Away from a finding there is nothing to edit.
        (goto-char (point-min))
        (should-error (call-interactively #'walkthrough-edit-outcome)
                      :type 'user-error)))))

(ert-deftest walkthrough-test-draft-rejects-emacs-keys ()
  "A draft may not set the keys Emacs sets on a finding."
  (walkthrough-test--with-repo
    (should-not (walkthrough-validate (walkthrough-test--draft base head)))
    (dolist (key '(outcome design_note thread))
      (let* ((draft (walkthrough-test--draft base head))
             (findings (alist-get 'findings (aref (alist-get 'steps draft) 0))))
        (aset findings 1 (cons (cons key "Written by the agent") (aref findings 1)))
        (should (member (format "steps[0].findings[1].%s: set by Emacs, not allowed in a draft"
                                key)
                        (walkthrough-validate draft)))
        (let ((result (walkthrough-install (walkthrough-test--write-draft draft))))
          (should (eq (car result) 'error))
          (should (member (format "steps[0].findings[1].%s: set by Emacs, not allowed in a draft"
                                  key)
                          (cdr result))))))))

;;; Threads

(ert-deftest walkthrough-test-thread ()
  "A finding's thread is written to its file, read back and shown.
Setting it changes nothing else about the finding, and it survives the
hand-off that marks the finding sent."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--draft base head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (should-not (walkthrough-finding-thread file "s1-f1"))
      (with-current-buffer buffer
        (walkthrough-reply "s1-f1" "Why?")
        (should-not (string-search "· thread" (walkthrough-test--block "s1-f2"))))
      (walkthrough--set-state file "s1-f1" "accepted")
      (let ((before (walkthrough-test--finding file "s1-f1"))
            (other (walkthrough-test--finding file "s1-f2")))
        ;; No point on the finding and no walkthrough buffer is needed.
        (with-temp-buffer
          (walkthrough-set-thread file "s1-f1" "conversation-1"))
        (let ((after (walkthrough-test--finding file "s1-f1")))
          (should (equal (alist-get 'thread after) "conversation-1"))
          (should (equal (assq-delete-all 'thread (copy-alist after))
                         (assq-delete-all 'thread (copy-alist before)))))
        (should (equal (walkthrough-test--finding file "s1-f2") other)))
      (should (equal (walkthrough-finding-thread file "s1-f1") "conversation-1"))
      (should-not (walkthrough-finding-thread file "s1-f2"))
      (should-not (walkthrough-finding-thread file "s9-f9"))
      (should-error (walkthrough-set-thread file "s9-f9" "conversation-2")
                    :type 'user-error)
      ;; The hand-off item carries it, and marking the finding sent keeps it.
      (let ((items (walkthrough-accepted-findings walkthrough-test--repo)))
        (should (equal (mapcar (lambda (item) (plist-get item :thread)) items)
                       '("conversation-1")))
        (walkthrough-mark-sent items))
      (should (equal (walkthrough-test--state file "s1-f1") "sent"))
      (should (equal (walkthrough-finding-thread file "s1-f1") "conversation-1"))
      ;; The open buffer was refreshed: the heading line of a finding with
      ;; a thread says so, placed or not, and the id itself is not shown.
      (walkthrough-set-thread file "s1-f2" "conversation-2")
      (with-current-buffer buffer
        (let ((placed (overlay-get (walkthrough-test--finding-overlay "s1-f1")
                                   'after-string))
              (block (walkthrough-test--block "s1-f2")))
          (should (string-match-p "^▎◆ HIGH  Line 10 is wrong  \\[sent\\]  · thread$"
                                  placed))
          (should (string-match-p "\\`▎◆ LOW  General remark  · thread\n" block))
          (should-not (string-search "conversation-" (concat placed block))))))))

;;; Patch excerpts

(defconst walkthrough-test--hunk
  (concat "@@ -10,12 +10,13 @@ (defun foo ()\n"
          " l10\n l11\n l12\n l13\n l14\n"
          "-l15\n+l15 new\n+l15b\n"
          " l16\n l17\n l18\n l19\n l20\n l21\n")
  "A hunk replacing old line 15 by new lines 15 and 16.")

(ert-deftest walkthrough-test-excerpt-range ()
  "A range is cut out with three lines of context and a corrected header."
  (should (equal (walkthrough-patch-excerpt walkthrough-test--hunk '(16 . 16))
                 (concat "@@ -14,5 +14,6 @@ (defun foo ()\n"
                         " l14\n-l15\n+l15 new\n+l15b\n l16\n l17\n l18\n"))))

(ert-deftest walkthrough-test-excerpt-old-side-and-edges ()
  "Old-side ranges count old lines; the context stops at the hunk's edges."
  (should (equal (walkthrough-patch-excerpt walkthrough-test--hunk '(15 . 15) "old")
                 (concat "@@ -12,5 +12,6 @@ (defun foo ()\n"
                         " l12\n l13\n l14\n-l15\n+l15 new\n+l15b\n l16\n")))
  (should (equal (walkthrough-patch-excerpt walkthrough-test--hunk '(10 . 10))
                 "@@ -10,4 +10,4 @@ (defun foo ()\n l10\n l11\n l12\n l13\n"))
  ;; A combined diff's hunk is not cut.
  (let ((combined (concat "@@@ -1,2 -1,2 +1,3 @@@\n" (make-string 50 ?x) "\n")))
    (should (equal (walkthrough-patch-excerpt combined) combined)))
  ;; A short hunk comes back whole, its header kept for a side with no lines.
  (let ((new-file "@@ -0,0 +1,2 @@\n+new file\n+second line\n"))
    (should (equal (walkthrough-patch-excerpt new-file '(2 . 2)) new-file)))
  (let ((pure-addition "@@ -4,0 +5,1 @@\n+added\n"))
    (should (equal (walkthrough-patch-excerpt pure-addition '(5 . 5)) pure-addition))))

(defun walkthrough-test--hunk-of (header rows)
  "Return a hunk with HEADER and ROWS, each a string or (FROM TO PREFIX).
(FROM TO PREFIX) stands for the lines PREFIX\"lI\" for I from FROM to TO."
  (concat header "\n"
          (mapconcat (lambda (row)
                       (if (stringp row)
                           (concat row "\n")
                         (pcase-let ((`(,from ,to ,prefix) row))
                           (mapconcat (lambda (i) (format "%sl%d\n" prefix i))
                                      (number-sequence from to) ""))))
                     rows "")))

(ert-deftest walkthrough-test-excerpt-capped-hunk ()
  "A whole hunk is capped at 40 lines around its changes, with … for cuts."
  ;; A hunk within the cap comes back as it is.
  (should (equal (walkthrough-patch-excerpt walkthrough-test--hunk)
                 walkthrough-test--hunk))
  ;; A new file keeps its first 40 lines.
  (let ((excerpt (walkthrough-patch-excerpt
                  (walkthrough-test--hunk-of "@@ -0,0 +1,100 @@" '((1 100 "+"))))))
    (should (equal excerpt (walkthrough-test--hunk-of
                            "@@ -0,0 +1,40 @@" '((1 40 "+") "…")))))
  ;; One change in a long hunk keeps the context nearest it, cut on both ends.
  (let ((excerpt (walkthrough-patch-excerpt
                  (walkthrough-test--hunk-of "@@ -1,60 +1,60 @@ (defun bar ()"
                                             '((1 30 " ") "-l31" "+l31 new" (32 60 " "))))))
    (should (equal excerpt (walkthrough-test--hunk-of
                            "@@ -12,39 +12,39 @@ (defun bar ()"
                            '("…" (12 30 " ") "-l31" "+l31 new" (32 50 " ") "…")))))
  ;; Changes far apart keep the lines around each, the cut between marked.
  (let ((excerpt (walkthrough-patch-excerpt
                  (walkthrough-test--hunk-of "@@ -1,59 +1,61 @@"
                                             '((1 5 " ") "+a" (6 54 " ") "+b" (55 59 " "))))))
    (should (equal excerpt (walkthrough-test--hunk-of
                            "@@ -1,59 +1,61 @@"
                            '((1 5 " ") "+a" (6 19 " ") "…" (41 54 " ") "+b" (55 59 " ")))))))

(ert-deftest walkthrough-test-accepted-finding-excerpt ()
  "A hand-off item's patch is its anchored lines with three lines of context."
  (walkthrough-test--with-repo
    (let* ((draft (walkthrough-test--draft base head))
           (finding (aref (alist-get 'findings (aref (alist-get 'steps draft) 0)) 0)))
      (setf (alist-get 'line (alist-get 'anchor finding)) 8)
      (let ((file (buffer-local-value 'walkthrough--file (walkthrough-test--open draft))))
        (walkthrough--set-state file "s1-f1" "accepted")
        (let ((patch (plist-get (car (walkthrough-accepted-findings walkthrough-test--repo))
                                :patch)))
          (should (string-prefix-p "@@ -7,4 +7,4 @@" patch))
          (should (string-suffix-p "\n line 7\n line 8\n line 9\n-line 10\n+line 10 changed\n"
                                   patch)))))))

;;; Comment identity

(ert-deftest walkthrough-test-diff-label ()
  "A walkthrough and `magit-diff' of the same commits share one label.
The regression case for review comments: the label used to come from
`magit-buffer-range', which Magit renamed, so every range diff was
labelled plain \"diff\"."
  (walkthrough-test--with-repo
    (let ((expected (format "diff of %s..%s" base head)))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (should (equal (walkthrough-diff-label) expected)))
      (with-current-buffer (save-window-excursion
                             (magit-diff-range "main..feat/x")
                             (magit-get-mode-buffer 'magit-diff-mode))
        (should (equal magit-buffer-diff-range "main..feat/x"))
        (should (equal (walkthrough-diff-label) expected)))
      ;; Unstaged changes have no committed range.
      (with-current-buffer (save-window-excursion
                             (magit-diff-unstaged)
                             (magit-get-mode-buffer 'magit-diff-mode))
        (should (null (walkthrough-diff-label)))))))

;;; Comments on steps

(defun walkthrough-test--label (from to)
  "Return the label of the diff of the commits FROM..TO."
  (format "diff of %s..%s" from to))

(defun walkthrough-test--comment (where step title quote text)
  "Return a review comment on step STEP, titled TITLE, of the diff WHERE.
QUOTE is its passage, nil for a comment on the step as a whole, and TEXT
what the user wrote."
  (list :where where :step step :steps 2 :title title :files '("a.el")
        :quote quote :text text :sent nil))

(defun walkthrough-test--comments (comments)
  "Return a `walkthrough-comments-function' that knows COMMENTS.
Like the configuration's, it returns those whose :where is the label."
  (lambda (label)
    (seq-filter (lambda (c) (equal (plist-get c :where) label)) comments)))

(defun walkthrough-test--below (regexp &optional nth)
  "Return what is drawn below the first line matching REGEXP, or nil.
With NTH, below the NTH line matching it.  What is drawn is the
after-strings of the overlays ending at the line's end."
  (save-excursion
    (goto-char (point-min))
    (re-search-forward regexp nil nil nth)
    (let* ((eol (line-end-position))
           (strings (delq nil (mapcar (lambda (ov)
                                        (and (= (overlay-end ov) eol)
                                             (overlay-get ov 'after-string)))
                                      (overlays-in eol eol)))))
      (and strings (apply #'concat strings)))))

(ert-deftest walkthrough-test-comment-passage ()
  "A passage comment is drawn below the passage's last line."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (walkthrough-comments-function
            (walkthrough-test--comments
             (list (walkthrough-test--comment
                    where 1 "Core"
                    "- **findByEan** inner-joins the EAN table\n  and orders by item number."
                    "Why an inner join?")
                   (walkthrough-test--comment
                    where 1 "Core" "read at startup" "Lazily?")))))
      (with-current-buffer (walkthrough-test--open
                            (walkthrough-test--explained-draft base head))
        ;; A list item: below its continuation line, above its sub-item.
        (let ((below (walkthrough-test--below "^  and orders by item number\\.$")))
          (should (equal (substring-no-properties below) "\n    ▶ Why an inner join?"))
          (should (memq 'walkthrough-review-comment
                        (walkthrough-test--faces below (string-match "Why" below)))))
        (should-not (walkthrough-test--below "the EAN table$"))
        (should-not (walkthrough-test--below "every match\\.$"))
        ;; A phrase: below the line it ends on.
        (should (equal (substring-no-properties
                        (walkthrough-test--below "read at startup\\.$"))
                       "\n    ▶ Lazily?"))))))

(ert-deftest walkthrough-test-comment-step ()
  "A comment on a step is drawn below the step's heading."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (walkthrough-comments-function
            (walkthrough-test--comments
             (list (walkthrough-test--comment
                    where 2 "Cleanup" nil "This step mixes two concepts.")))))
      (with-current-buffer (walkthrough-test--open
                            (walkthrough-test--explained-draft base head))
        (let ((below (walkthrough-test--below "^Step 2/2  Cleanup")))
          (should (string-suffix-p "\n    ▶ This step mixes two concepts."
                                   (substring-no-properties below)))
          (should (memq 'walkthrough-review-comment
                        (walkthrough-test--faces below (string-match "This" below)))))
        (should-not (walkthrough-test--below "^Step 1/2  Core"))))))

(ert-deftest walkthrough-test-comment-sent ()
  "A sent comment is drawn dimmed and marked, once it is redrawn."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (comment (walkthrough-test--comment
                     where 1 "Core" "Keeps the file list sorted." "Sorted how?"))
           (walkthrough-comments-function (walkthrough-test--comments (list comment))))
      (with-current-buffer (walkthrough-test--open
                            (walkthrough-test--explained-draft base head))
        (should (equal (substring-no-properties
                        (walkthrough-test--below "^- Keeps the file list sorted\\.$"))
                       "\n    ▶ Sorted how?"))
        ;; What the configuration does once it handed the comment off.
        (plist-put comment :sent t)
        (walkthrough-redraw-comments)
        (let ((below (walkthrough-test--below "^- Keeps the file list sorted\\.$")))
          (should (equal (substring-no-properties below) "\n    ▶ Sorted how? (sent)"))
          (dotimes (i (length below))
            (should (memq 'walkthrough-review-sent (walkthrough-test--faces below i)))
            (should-not (memq 'walkthrough-review-comment
                              (walkthrough-test--faces below i)))))))))

(ert-deftest walkthrough-test-comment-outcome ()
  "A comment's outcome is drawn on a second line below it, in its own face."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (comment (walkthrough-test--comment
                     where 1 "Core" "Keeps the file list sorted." "Sorted how?"))
           (walkthrough-comments-function (walkthrough-test--comments (list comment))))
      (with-current-buffer (walkthrough-test--open
                            (walkthrough-test--explained-draft base head))
        (should (equal (substring-no-properties
                        (walkthrough-test--below "^- Keeps the file list sorted\\.$"))
                       "\n    ▶ Sorted how?"))
        ;; What the configuration does once an outcome was recorded.
        (plist-put comment :outcome "By name,\nascending.")
        (walkthrough-redraw-comments)
        (let* ((below (walkthrough-test--below "^- Keeps the file list sorted\\.$"))
               (at (string-search "⊙" below)))
          (should (equal (substring-no-properties below)
                         "\n    ▶ Sorted how?\n    ⊙ By name, ascending."))
          (should (memq 'walkthrough-review-comment
                        (walkthrough-test--faces below (string-search "▶" below))))
          (cl-loop for i from at below (length below)
                   do (should (memq 'walkthrough-outcome
                                    (walkthrough-test--faces below i)))))
        ;; A sent comment keeps its outcome.
        (plist-put comment :sent t)
        (walkthrough-redraw-comments)
        (should (equal (substring-no-properties
                        (walkthrough-test--below "^- Keeps the file list sorted\\.$"))
                       "\n    ▶ Sorted how? (sent)\n    ⊙ By name, ascending."))))))

(ert-deftest walkthrough-test-comment-count ()
  "A step heading counts the comments on the step and its passages."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (on-step (walkthrough-test--comment where 1 "Core" nil "Split this step."))
           (on-passage (walkthrough-test--comment
                        where 1 "Core" "read at startup" "Lazily?"))
           (walkthrough-comments-function
            (walkthrough-test--comments (list on-step on-passage))))
      (with-current-buffer (walkthrough-test--open
                            (walkthrough-test--explained-draft base head))
        ;; After the finding count, then the comment on the step.
        (let ((below (walkthrough-test--below "^Step 1/2  Core  2 findings (1 high)$")))
          (should (equal (substring-no-properties below)
                         "  [2 review comments]\n    ▶ Split this step."))
          (should (memq 'walkthrough-review-comment (walkthrough-test--faces below 2))))
        (should-not (walkthrough-test--below "^Step 2/2  Cleanup$"))
        ;; One comment left, on a passage: the count alone.
        (let ((walkthrough-comments-function
               (walkthrough-test--comments (list on-passage))))
          (walkthrough-redraw-comments))
        (should (equal (substring-no-properties
                        (walkthrough-test--below "^Step 1/2  Core  2 findings (1 high)$"))
                       "  [1 review comment]"))))))

(ert-deftest walkthrough-test-comment-label ()
  "Only the comments on the walkthrough's own commits are drawn."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (asked nil)
           (comments (walkthrough-test--comments
                      (list (walkthrough-test--comment
                             where 1 "Core" "read at startup" "Lazily?")
                            (walkthrough-test--comment
                             (walkthrough-test--label head base)
                             1 "Core" "Keeps the file list sorted." "Elsewhere")
                            (walkthrough-test--comment
                             "unstaged changes" 2 "Cleanup" nil "Not here either"))))
           (walkthrough-comments-function (lambda (label)
                                            (push label asked)
                                            (funcall comments label))))
      (with-current-buffer (walkthrough-test--open
                            (walkthrough-test--explained-draft base head))
        (should (equal (delete-dups asked) (list where)))
        (should (walkthrough-test--below "read at startup\\.$"))
        (should-not (walkthrough-test--below "^- Keeps the file list sorted\\.$"))
        (should-not (walkthrough-test--below "^Step 2/2  Cleanup$"))
        (should-not (seq-some (lambda (ov)
                                (string-match-p "Elsewhere\\|Not here"
                                                (or (overlay-get ov 'after-string) "")))
                              (overlays-in (point-min) (point-max))))
        ;; Without a function, nothing is drawn.
        (let ((walkthrough-comments-function nil))
          (magit-refresh-buffer))
        (should-not (walkthrough-test--below "read at startup\\.$"))))))

(ert-deftest walkthrough-test-comment-refresh ()
  "Comments are drawn again, once, whenever the buffer is refreshed."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (walkthrough-comments-function
            (walkthrough-test--comments
             (list (walkthrough-test--comment where 1 "Core" nil "Split this step.")
                   (walkthrough-test--comment
                    where 1 "Core" "read at startup" "Lazily?")))))
      (with-current-buffer (walkthrough-test--open
                            (walkthrough-test--explained-draft base head))
        (let ((heading (walkthrough-test--below "^Step 1/2  Core  2 findings (1 high)$"))
              (passage (walkthrough-test--below "read at startup\\.$")))
          (magit-refresh-buffer)
          ;; Marking a finding refreshes too.
          (walkthrough-test--goto-finding "s1-f2")
          (walkthrough-accept)
          (should (equal (walkthrough-test--below
                          "^Step 1/2  Core  2 findings (1 high)$")
                         heading))
          (should (equal (walkthrough-test--below "read at startup\\.$") passage))
          (should (= 2 (seq-count (lambda (ov)
                                    (string-search "▶" (or (overlay-get ov 'after-string)
                                                           "")))
                                  (overlays-in (point-min) (point-max))))))))))

(ert-deftest walkthrough-test-comment-rerun-reordered ()
  "After a re-run with the steps reordered, comments follow their text and step."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (walkthrough-comments-function
            (walkthrough-test--comments
             (list (walkthrough-test--comment where 1 "Core" nil "Split this step.")
                   (walkthrough-test--comment
                    where 1 "Core" "read at startup" "Lazily?"))))
           (draft (walkthrough-test--explained-draft base head)))
      (walkthrough-test--open draft)
      (let ((steps (alist-get 'steps draft)))
        (setf (alist-get 'steps draft) (vector (aref steps 1) (aref steps 0))))
      (with-current-buffer (walkthrough-test--open draft)
        (should (equal (substring-no-properties
                        (walkthrough-test--below "^Step 2/2  Core  2 findings (1 high)$"))
                       "  [2 review comments]\n    ▶ Split this step."))
        (should-not (walkthrough-test--below "^Step 1/2  Cleanup$"))
        (should (equal (substring-no-properties
                        (walkthrough-test--below "read at startup\\.$"))
                       "\n    ▶ Lazily?"))))))

(ert-deftest walkthrough-test-comment-rerun-shared-quote ()
  "A quote that two steps share stays in the step it was made in."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (walkthrough-comments-function
            (walkthrough-test--comments
             (list (walkthrough-test--comment
                    where 2 "Cleanup" "- Keeps the file list sorted." "Sorted how?"))))
           (draft (walkthrough-test--explained-draft base head)))
      (walkthrough-test--open draft)
      (setf (alist-get 'title (aref (alist-get 'steps draft) 1)) "Tidying up")
      (with-current-buffer (walkthrough-test--open draft)
        (should-not (walkthrough-test--below "^- Keeps the file list sorted\\.$"))
        (should (equal (substring-no-properties
                        (walkthrough-test--below "^- Keeps the file list sorted\\.$" 2))
                       "\n    ▶ Sorted how?"))
        (should (equal (substring-no-properties
                        (walkthrough-test--below "^Step 2/2  Tidying up$"))
                       "  [1 review comment]"))
        (should-not (walkthrough-test--below "^Step 1/2  Core"))))))

(ert-deftest walkthrough-test-comment-rerun-reordered-shared-quote ()
  "A shared quote follows its step's title when the steps are reordered."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (walkthrough-comments-function
            (walkthrough-test--comments
             (list (walkthrough-test--comment
                    where 2 "Cleanup" "- Keeps the file list sorted." "Sorted how?"))))
           (draft (walkthrough-test--explained-draft base head)))
      (walkthrough-test--open draft)
      (let ((steps (alist-get 'steps draft)))
        (setf (alist-get 'steps draft) (vector (aref steps 1) (aref steps 0))))
      (with-current-buffer (walkthrough-test--open draft)
        ;; Cleanup is now step 1, so its copy of the quote comes first.
        (should (equal (substring-no-properties
                        (walkthrough-test--below "^- Keeps the file list sorted\\.$"))
                       "\n    ▶ Sorted how?"))
        (should-not (walkthrough-test--below "^- Keeps the file list sorted\\.$" 2))
        (should (equal (substring-no-properties
                        (walkthrough-test--below "^Step 1/2  Cleanup$"))
                       "  [1 review comment]"))
        (should-not (walkthrough-test--below "^Step 2/2  Core"))))))

(ert-deftest walkthrough-test-comment-rerun-not-placed ()
  "A comment whose passage or step is gone is listed under the intro."
  (walkthrough-test--with-repo
    (let* ((where (walkthrough-test--label base head))
           (gone-step (walkthrough-test--comment
                       where 3 "Docs" "Documents the helper." "Where?"))
           (walkthrough-comments-function
            (walkthrough-test--comments
             (list (walkthrough-test--comment
                    where 1 "Core" "read at startup" "Lazily?")
                   (walkthrough-test--comment where 2 "Cleanup" nil "Split this step.")
                   gone-step)))
           (draft (walkthrough-test--explained-draft base head)))
      (walkthrough-test--open draft)
      ;; The re-run drops the closing paragraph and retitles the second step.
      (let ((steps (alist-get 'steps draft)))
        (setf (alist-get 'explanation (aref steps 0))
              (car (split-string walkthrough-test--explanation "\n\nBoth")))
        (setf (alist-get 'title (aref steps 1)) "Tidying up"))
      (with-current-buffer (walkthrough-test--open draft)
        (should-not (string-search "read at startup" (buffer-string)))
        (plist-put gone-step :sent t)
        (walkthrough-redraw-comments)
        (let ((below (walkthrough-test--below "^Changes in .* in 2 steps\\.$")))
          (should (equal (substring-no-properties below)
                         (concat "\n    ▶ Lazily? (not placed: step 1, Core)"
                                 "\n    ▶ Split this step. (not placed: step 2, Cleanup)"
                                 "\n    ▶ Where? (not placed: step 3, Docs) (sent)")))
          (should (memq 'walkthrough-review-comment
                        (walkthrough-test--faces below (string-match "Lazily" below))))
          (should (memq 'walkthrough-review-sent
                        (walkthrough-test--faces below (string-match "Where" below)))))
        ;; Comments not placed are on no step.
        (should-not (walkthrough-test--below "^Step 1/2  Core"))
        (should-not (walkthrough-test--below "^Step 2/2  Tidying up$"))))))

;;; Starting and reopening

(ert-deftest walkthrough-test-request ()
  "The request goes through `walkthrough-request-function', or nowhere."
  (let (sent)
    (let ((walkthrough-request-function
           (lambda (text submit) (push (list text submit) sent))))
      (walkthrough-request)
      (walkthrough-request "main")
      (should (equal (nreverse sent) '(("/walkthrough" t) ("/walkthrough main" t)))))
    (let ((walkthrough-request-function nil))
      (should (string-match-p
               "No agent is configured"
               (cadr (should-error (walkthrough-request) :type 'user-error)))))))

(ert-deftest walkthrough-test-open-current ()
  "The current branch's walkthrough opens; without one, a request is offered."
  (walkthrough-test--with-repo
    (let* ((sent nil)
           (walkthrough-request-function (lambda (text _) (push text sent))))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
        (walkthrough-open-current)
        (should (equal sent '("/walkthrough"))))
      (let ((walkthrough-open-after-install nil))
        (walkthrough-install (walkthrough-test--write-draft
                              (walkthrough-test--draft base head))))
      (with-current-buffer (walkthrough-open-current)
        (should (eq major-mode 'walkthrough-mode))
        (should (string-suffix-p "feat%2Fx.json" walkthrough--file)))
      ;; With a prefix, pick among the repository's walkthroughs by branch.
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_prompt collection &rest _)
                   (should (equal (mapcar #'car collection) '("feat/x")))
                   "feat/x")))
        (with-current-buffer (walkthrough-open-current t)
          (should (eq major-mode 'walkthrough-mode)))))))

;;; Tours and audits

(defconst walkthrough-test--diagram
  "Overview.\n\n```text\nA --> B --> C\n```\n"
  "An explanation holding a small diagram.")

(defun walkthrough-test--code-draft (kind commit &rest overrides)
  "Return a valid tour or audit draft of KIND about COMMIT.
OVERRIDES is a plist of top-level keys to replace, as for
`walkthrough-test--draft'."
  (let ((draft
         (copy-tree
          `((version . 1)
            (kind . ,kind)
            (title . ,(format "Fixture %s" kind))
            (commit . ,commit)
            (steps
             . [((title . "Overview")
                 (explanation . ,walkthrough-test--diagram))
                ((title . "Parts")
                 (explanation . "How a.el is laid out.")
                 (files . [((file . "a.el") (ranges . [[5 9]]))]))]))
          t)))
    (cl-loop for (key value) on overrides by #'cddr
             do (setf (alist-get (intern (substring (symbol-name key) 1)) draft)
                      value))
    draft))

(defun walkthrough-test--code-step (title files &optional findings explanation)
  "Return a tour or audit step with TITLE, FILES, FINDINGS, EXPLANATION."
  `((title . ,title)
    (explanation . ,(or explanation "Explanation."))
    ,@(and files `((files . ,files)))
    (findings . ,(or findings []))))

(defun walkthrough-test--defect (line &optional end)
  "Return a confirmed defect anchored at a.el LINE..END."
  `((severity . "high") (type . "defect") (title . "Off by one")
    (body . "The bound is wrong.") (failure_scenario . "Read the last line.")
    (verdict . "CONFIRMED")
    (anchor . ((file . "a.el") (line . ,line) ,@(and end `((end_line . ,end)))))))

(ert-deftest walkthrough-test-code-validate ()
  "Tours and audits are checked against the commit, not a diff."
  (walkthrough-test--with-repo
    (should (null (walkthrough-validate (walkthrough-test--code-draft "tour" head))))
    (should (null (walkthrough-validate (walkthrough-test--code-draft "audit" head))))
    ;; A step without files, and a long prose line, are fine.
    (should (null (walkthrough-validate
                   (walkthrough-test--code-draft
                    "tour" head
                    :steps (vector `((title . "Overview")
                                     (explanation . ,(concat walkthrough-test--diagram
                                                             (make-string 120 ?x)))))))))
    (should (walkthrough-test--has-error
             (walkthrough-validate (walkthrough-test--code-draft "bogus" head))
             "^kind: must be changes, tour, audit or plan$"))
    (should (walkthrough-test--has-error
             (walkthrough-validate
              (walkthrough-test--code-draft
               "tour" "0000000000000000000000000000000000000000"))
             "^commit: 0000000000000000000000000000000000000000 is not a commit$"))
    (let ((errors (walkthrough-validate
                   (walkthrough-test--code-draft
                    "tour" head
                    :steps (vector
                            `((title . "Overview")
                              (explanation
                               . ,(concat "Wide.\n\n```text\n" (make-string 100 ?-) "\n```\n")))
                            (walkthrough-test--code-step
                             "Files"
                             [((file . "z.el") (ranges . [[1 2]]))
                              ((file . "img.bin") (ranges . [[1 1]]))
                              ((file . "a.el") (ranges . [[240 260] [1 120]]))
                              "a.el"]))))))
      (walkthrough-test--has-error
       errors "^steps\\[0\\]\\.explanation line 4: diagram is 100 columns wide, at most 90$")
      (walkthrough-test--has-error errors "^steps\\[1\\]\\.files\\[0\\]: z\\.el does not exist at ")
      (walkthrough-test--has-error errors "^steps\\[1\\]\\.files\\[1\\]: img\\.bin is not a text file at ")
      (walkthrough-test--has-error
       errors "^steps\\[1\\]\\.files\\[2\\]\\.ranges\\[0\\]: \\[240, 260\\] ends after line 250 of a\\.el$")
      (walkthrough-test--has-error
       errors "^steps\\[1\\]\\.files\\[2\\]\\.ranges\\[1\\]: \\[1, 120\\] spans 120 lines, at most 80$")
      (walkthrough-test--has-error
       errors "^steps\\[1\\]\\.files\\[3\\]: must be {file, ranges} in a tour or audit$"))))

(ert-deftest walkthrough-test-code-tour-rules ()
  "A tour opens with a diagram and carries no findings."
  (walkthrough-test--with-repo
    (let ((errors (walkthrough-validate
                   (walkthrough-test--code-draft
                    "tour" head
                    :steps (vector (walkthrough-test--code-step "Overview" nil)
                                   (walkthrough-test--code-step
                                    "Parts" nil (vector (walkthrough-test--defect 10))))))))
      (walkthrough-test--has-error
       errors "^steps\\[0\\]\\.explanation: a tour's first step needs a diagram (a fenced block)$")
      (walkthrough-test--has-error errors "^steps\\[1\\]\\.findings: a tour has no findings$"))))

(ert-deftest walkthrough-test-code-audit-rules ()
  "Audit findings have a type; defects a verdict and a failure scenario."
  (walkthrough-test--with-repo
    (let* ((smell '((severity . "low") (type . "smell") (title . "Twice")
                    (body . "Same code twice.")
                    (anchor . ((file . "b.el") (line . 1)))))
           (bad (lambda (&rest pairs)
                  (let ((f (copy-tree (walkthrough-test--defect 10))))
                    (cl-loop for (k v) on pairs by #'cddr
                             do (setf (alist-get k f) v))
                    f)))
           (draft (lambda (findings)
                    (walkthrough-test--code-draft
                     "audit" head
                     :steps (vector (walkthrough-test--code-step "Area" nil findings))))))
      ;; A smell needs neither; an anchor's file need not be excerpted.
      (should (null (walkthrough-validate (funcall draft (vector smell)))))
      (let ((errors (walkthrough-validate
                     (funcall draft
                              (vector (funcall bad 'type "bug")
                                      (funcall bad 'verdict nil 'failure_scenario nil)
                                      (funcall bad 'anchor '((file . "a.el") (line . 10)
                                                             (side . "old")))
                                      (funcall bad 'anchor '((file . "a.el") (line . 300))))))))
        (walkthrough-test--has-error errors "^steps\\[0\\]\\.findings\\[0\\]\\.type: must be defect or smell$")
        (walkthrough-test--has-error
         errors "^steps\\[0\\]\\.findings\\[1\\]\\.verdict: a defect needs CONFIRMED or PLAUSIBLE$")
        (walkthrough-test--has-error
         errors "^steps\\[0\\]\\.findings\\[1\\]\\.failure_scenario: a defect needs one$")
        (walkthrough-test--has-error
         errors "^steps\\[0\\]\\.findings\\[2\\]\\.anchor\\.side: not allowed in an audit$")
        (walkthrough-test--has-error
         errors "^steps\\[0\\]\\.findings\\[3\\]\\.anchor: line 300 is after the end of a\\.el (250 lines)$")))))

(ert-deftest walkthrough-test-code-install ()
  "Tours and audits install beside branch walkthroughs, at their commit."
  (walkthrough-test--with-repo
    (let* ((walkthrough-open-after-install nil)
           (short (walkthrough-test--git "rev-parse" "--short" "HEAD"))
           (result (walkthrough-install
                    (walkthrough-test--write-draft (walkthrough-test--code-draft "tour" short))))
           (file (cdr result)))
      (should (eq (car result) 'ok))
      (should (equal file (expand-file-name ".git/walkthroughs/:tour.json" walkthrough-test--repo)))
      (let ((data (walkthrough--read file)))
        (should (equal (alist-get 'base data) head))
        (should (equal (alist-get 'head data) head))
        (should (equal (alist-get 'repo data) walkthrough-test--repo))
        (should-not (assq 'branch data))
        (should-not (assq 'commit data)))
      (should (equal (cdr (walkthrough-install
                           (walkthrough-test--write-draft
                            (walkthrough-test--code-draft "audit" head :area "dir/sub/"))))
                     (expand-file-name ".git/walkthroughs/:audit:dir%2Fsub.json"
                                       walkthrough-test--repo)))
      ;; An invalid draft leaves the installed one byte for byte.
      (let ((before (with-temp-buffer (insert-file-contents-literally file) (buffer-string))))
        (should (eq 'error (car (walkthrough-install
                                 (walkthrough-test--write-draft
                                  (walkthrough-test--code-draft "tour" head :title ""))))))
        (should (equal before (with-temp-buffer (insert-file-contents-literally file)
                                                (buffer-string)))))
      ;; A draft without a kind is still checked for hunk coverage.
      (walkthrough-test--has-error
       (walkthrough-validate
        (walkthrough-test--draft base head
                                 :steps (vector (walkthrough-test--step "a" ["a.el"]))))
       "owned by no step"))))

(defun walkthrough-test--hunk-ranges ()
  "Return (FILE START LENGTH) of each hunk in the buffer, in order."
  (mapcar (lambda (h) (cons (oref (oref h parent) value) (oref h to-range)))
          (walkthrough-test--sections 'hunk)))

(ert-deftest walkthrough-test-code-render ()
  "A tour step shows its excerpts at the commit as context-only hunks."
  (walkthrough-test--with-repo
    ;; The work tree differs, and must not leak into the excerpt.
    (walkthrough-test--write "a.el" (walkthrough-test--lines 250 '(6)))
    (let ((draft (walkthrough-test--code-draft
                  "tour" head
                  :skipped ["vendor/: third-party"]
                  :steps (vector `((title . "Overview")
                                   (explanation . ,walkthrough-test--diagram))
                                 (walkthrough-test--code-step
                                  "Parts" [((file . "a.el") (ranges . [[5 9] [8 12] [40 41]]))
                                           ((file . "b.el") (ranges . [[1 2]]))])))))
      (with-current-buffer (walkthrough-test--open draft)
        (should (equal magit-buffer-diff-range (format "%s..%s" head head)))
        (should (equal (walkthrough-test--hunk-ranges)
                       '(("a.el" 5 8) ("a.el" 40 2) ("b.el" 1 2))))
        (let ((steps (walkthrough-test--sections 'walkthrough-step)))
          (should (= 0 (walkthrough-test--count "^ " (car steps))))
          (should (= 1 (walkthrough-test--count "^ line 6$" (cadr steps))))
          (should (= 1 (walkthrough-test--count "^ line 10 changed$" (cadr steps))))
          (should (= 0 (walkthrough-test--count "^[-+]line" (cadr steps)))))
        (should (equal (walkthrough-diff-label) (format "code at %s" head)))
        (should (string-match-p "^Code at [0-9a-f]+, in 2 steps\\.$" (buffer-string)))
        (should (string-match-p "^Not covered:\n- vendor/: third-party$" (buffer-string)))
        (should-not (string-match-p "has moved" (buffer-string)))
        (should-not (string-match-p "No findings" (buffer-string)))
        ;; RET visits the file as of the commit, at the line (research R2).
        (goto-char (point-min))
        (re-search-forward "^ line 41$")
        (let ((buffer (save-window-excursion
                        (call-interactively #'magit-diff-visit-file)
                        (current-buffer))))
          (with-current-buffer buffer
            (should (equal (magit-rev-parse magit-buffer-revision) head))
            (should (= (line-number-at-pos) 41)))))
      (walkthrough-test--git "commit" "--quiet" "-am" "four")
      (with-current-buffer (walkthrough-open (walkthrough--file-for-code "tour" nil))
        (should (string-match-p "The repository has moved since (HEAD is now"
                                (buffer-string)))))))

(ert-deftest walkthrough-test-code-audit-render ()
  "Audit findings show the code they are anchored to."
  (walkthrough-test--with-repo
    (let* ((general '((severity . "low") (type . "smell") (title . "No tests")
                      (body . "Nothing tests this area.")))
           (draft (walkthrough-test--code-draft
                   "audit" head
                   :steps (vector (walkthrough-test--code-step
                                   "Area" nil
                                   (vector (walkthrough-test--defect 20 21) general))))))
      (with-current-buffer (walkthrough-test--open draft)
        (should (equal (walkthrough-test--hunk-ranges) '(("a.el" 17 8))))
        (let ((ov (seq-find (lambda (ov) (overlay-get ov 'walkthrough-finding))
                            (overlays-in (point-min) (point-max)))))
          (should ov)
          (should (equal (buffer-substring-no-properties
                          (overlay-start ov)
                          (save-excursion (goto-char (overlay-start ov)) (line-end-position)))
                         " line 21"))
          (should (string-match-p "HIGH DEFECT  Off by one" (overlay-get ov 'after-string))))
        (let ((finding (car (walkthrough-test--sections 'walkthrough-finding)))
              (diff (car (walkthrough-test--sections 'walkthrough-diff))))
          (should (string-match-p "LOW SMELL  No tests" (walkthrough-test--text finding)))
          (should (< (oref finding start) (oref diff start))))))
    (with-current-buffer (walkthrough-test--open
                          (walkthrough-test--code-draft
                           "audit" head :area "lib" :skipped ["lib/gen.el: generated"]))
      (should (string-match-p "^Code at [0-9a-f]+ in lib, in 2 steps\\.$" (buffer-string)))
      (should (string-match-p "^No findings\\.$" (buffer-string)))
      (should (string-match-p "^Not covered:" (buffer-string))))))

(ert-deftest walkthrough-test-code-hand-off ()
  "Accepted audit findings join the hand-off with their code."
  (walkthrough-test--with-repo
    (let ((walkthrough-open-after-install nil)
          (reply (copy-tree (walkthrough-test--defect 100))))
      (setf (alist-get 'title reply) "Replied")
      (walkthrough-install (walkthrough-test--write-draft (walkthrough-test--draft base head)))
      (walkthrough--set-state (walkthrough--file-for-branch "feat/x") "s1-f1" "accepted")
      (let ((file (cdr (walkthrough-install
                        (walkthrough-test--write-draft
                         (walkthrough-test--code-draft
                          "audit" head
                          :steps (vector (walkthrough-test--code-step
                                          "Area" nil
                                          (vector (walkthrough-test--defect 20 21)
                                                  (walkthrough-test--defect 50)
                                                  reply)))))))))
        (with-current-buffer (walkthrough-open file)
          (goto-char (point-min))
          (re-search-forward "^ line 21$")
          (walkthrough-accept)
          (goto-char (point-min))
          (re-search-forward "^ line 50$")
          (walkthrough-dismiss)
          (walkthrough-reply "s1-f3" "Fix it this way"))
        ;; The reply marks nothing; the finding is accepted on its own.
        (should (equal (mapcar (lambda (f) (alist-get 'state f))
                               (alist-get 'findings (aref (alist-get 'steps (walkthrough--read file)) 0)))
                       '("accepted" "dismissed" nil)))
        (walkthrough--set-state file "s1-f3" "accepted")
        (should (equal (mapcar (lambda (f) (alist-get 'state f))
                               (alist-get 'findings (aref (alist-get 'steps (walkthrough--read file)) 0)))
                       '("accepted" "dismissed" "accepted")))
        (let* ((items (walkthrough-accepted-findings walkthrough-test--repo))
               (audit (seq-filter (lambda (i) (equal (plist-get i :walkthrough) file)) items))
               (item (car audit)))
          (should (= 3 (length items)))
          (should (= 2 (length audit)))
          (should (equal (plist-get item :where) (format "code at %s" head)))
          (should (equal (plist-get item :new) '(20 . 21)))
          (should (null (plist-get item :old)))
          (should (equal (plist-get item :type) "defect"))
          (should (equal (plist-get item :patch) (walkthrough--code-hunk head "a.el" 17 24)))
          (should (string-prefix-p "@@ -17,8 +17,8 @@\n line 17\n" (plist-get item :patch)))
          (walkthrough-mark-sent audit)
          (should (equal (mapcar (lambda (f) (alist-get 'state f))
                                 (alist-get 'findings (aref (alist-get 'steps (walkthrough--read file)) 0)))
                         '("sent" "dismissed" "sent"))))))))

(ert-deftest walkthrough-test-code-comment-targets ()
  "A diagram is a passage of its step; an excerpt is a hunk."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open (walkthrough-test--code-draft "tour" head))
      (goto-char (point-min))
      (re-search-forward "^A --> B")
      (set-mark (line-beginning-position))
      (end-of-line)
      (activate-mark)
      (let ((transient-mark-mode t))
        (should (equal (plist-get (walkthrough-comment-target) :quote) "A --> B --> C"))
        (should (equal (plist-get (walkthrough-comment-target) :step) 1)))
      (deactivate-mark)
      (re-search-forward "^ line 7$")
      (should (null (walkthrough-comment-target)))
      (should (= 7 (magit-diff-hunk-line (magit-current-section) nil))))))

(ert-deftest walkthrough-test-code-open-and-request ()
  "Tours and audits are requested and reopened like walkthroughs."
  (walkthrough-test--with-repo
    (let* ((sent nil)
           (walkthrough-request-function (lambda (text submit) (push (list text submit) sent))))
      (walkthrough-request-tour)
      (walkthrough-request-tour "lib")
      (walkthrough-request-audit)
      (walkthrough-request-audit "lib")
      (should (equal (nreverse sent)
                     '(("/project-tour" t) ("/project-tour lib" t)
                       ("/project-audit" t) ("/project-audit lib" t))))
      (setq sent nil)
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
        (should (null (walkthrough-open-tour)))
        (should (equal sent '(("/project-tour" t)))))
      (let ((walkthrough-open-after-install nil))
        (walkthrough-install (walkthrough-test--write-draft (walkthrough-test--draft base head)))
        (walkthrough-install (walkthrough-test--write-draft (walkthrough-test--code-draft "tour" head)))
        (walkthrough-install (walkthrough-test--write-draft
                              (walkthrough-test--code-draft "audit" head :area "a/b"))))
      (with-current-buffer (walkthrough-open-tour)
        (should (string-suffix-p ":tour.json" walkthrough--file)))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_prompt collection &rest _)
                   (should (equal (sort (mapcar #'car collection) #'string<)
                                  '("audit: a/b" "feat/x" "tour")))
                   "audit: a/b")))
        (with-current-buffer (walkthrough-open-current t)
          (should (string-suffix-p ":audit:a%2Fb.json" walkthrough--file))))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_prompt collection &rest _)
                   (should (equal (mapcar #'car collection) '("audit: a/b")))
                   "audit: a/b")))
        (with-current-buffer (walkthrough-open-audit t)
          (should (string-suffix-p ":audit:a%2Fb.json" walkthrough--file)))))))

;;; Discussed findings and accepting by id

(defun walkthrough-test--put-finding (file id key value)
  "Set KEY of finding ID in FILE to VALUE, as a thread or a tool would."
  (walkthrough--write
   (walkthrough--map-findings
    (walkthrough--read file)
    (lambda (finding)
      (if (equal (alist-get 'id finding) id)
          (walkthrough--put finding key value)
        finding)))
   file))

(ert-deftest walkthrough-test-discussed-findings ()
  "Unmarked findings with a thread or an outcome come back as hand-off items.
Accepted, dismissed and sent ones are left out, and so is an unmarked
finding that has neither key."
  (walkthrough-test--with-repo
    (let* ((draft (walkthrough-test--draft base head))
           (titles '("Has a thread" "Has an outcome" "Has neither"
                     "Accepted" "Dismissed" "Sent")))
      (setf (alist-get 'findings (aref (alist-get 'steps draft) 0))
            (vconcat (mapcar (lambda (title)
                               `((severity . "low") (title . ,title) (body . "Body.")))
                             titles)))
      (let* ((buffer (walkthrough-test--open draft))
             (file (buffer-local-value 'walkthrough--file buffer)))
        (should (null (walkthrough-discussed-findings walkthrough-test--repo)))
        (walkthrough-test--put-finding file "s1-f1" 'thread "conversation-1")
        (walkthrough-test--put-finding file "s1-f2" 'outcome "Rename it.")
        (walkthrough--set-state file "s1-f4" "accepted")
        (walkthrough-test--put-finding file "s1-f4" 'thread "conversation-2")
        (walkthrough--set-state file "s1-f5" "dismissed")
        (walkthrough-test--put-finding file "s1-f5" 'outcome "Leave it.")
        (walkthrough--set-state file "s1-f6" "sent")
        (walkthrough-test--put-finding file "s1-f6" 'thread "conversation-3")
        (let ((items (walkthrough-discussed-findings walkthrough-test--repo)))
          (should (equal (mapcar (lambda (item) (plist-get item :title)) items)
                         '("Has a thread" "Has an outcome")))
          (dolist (item items)
            (should (eq (plist-get item :discussed) t))
            (should (eq (plist-get item :kind) 'finding))
            (should (equal (plist-get item :repo) walkthrough-test--repo))
            (should (equal (plist-get item :walkthrough) file))
            (should (equal (plist-get item :severity) "low"))
            (should (equal (plist-get item :text) "Body."))
            (should (equal (plist-get item :where)
                           (format "diff of %s..%s" base head)))
            (should (null (plist-get item :sent))))
          (should (equal (mapcar (lambda (item) (plist-get item :id)) items)
                         '("s1-f1" "s1-f2"))))
        ;; The accepted one is an accepted finding, not a discussed one.
        (should (equal (mapcar (lambda (item) (plist-get item :title))
                               (walkthrough-accepted-findings walkthrough-test--repo))
                       '("Accepted")))
        (should (null (plist-get (car (walkthrough-accepted-findings
                                       walkthrough-test--repo))
                                 :discussed)))))))

(ert-deftest walkthrough-test-accept-id ()
  "A finding is accepted by file and id, without point on it.
One already handed off, and an id the file does not have, are refused."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--draft base head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (with-temp-buffer
        (walkthrough-accept-id file "s1-f1"))
      (should (equal (walkthrough-test--state file "s1-f1") "accepted"))
      (should (eq (walkthrough-test--state file "s1-f2") 'unmarked))
      ;; The open buffer was refreshed and shows the finding as accepted.
      (with-current-buffer buffer
        (should (string-match-p
                 "accepted"
                 (overlay-get (walkthrough-test--finding-overlay "s1-f1")
                              'after-string))))
      (walkthrough--set-state file "s1-f2" "sent")
      (should-error (walkthrough-accept-id file "s1-f2") :type 'user-error)
      (should (equal (walkthrough-test--state file "s1-f2") "sent"))
      (should-error (walkthrough-accept-id file "s9-f9") :type 'user-error))))

;;; Plans

(defun walkthrough-test--plan-step (title items &optional touches)
  "Return a plan step with TITLE, ITEMS and TOUCHES, both vectors."
  (list (cons 'title title)
        (cons 'explanation "Explanation.")
        (cons 'items items)
        (cons 'touches (or touches []))))

(defun walkthrough-test--plan-draft (commit &rest overrides)
  "Return a valid plan draft for the fixture, written at COMMIT.
Its first step answers a finding and touches two files; its second
answers comment:7 and changes nothing.  OVERRIDES is a plist of
top-level keys to replace, as for `walkthrough-test--draft'."
  (let ((draft
         (copy-tree
          (list (cons 'version 1)
                (cons 'kind "plan")
                (cons 'title "Plan for 2 review items")
                (cons 'branch "feat/x")
                (cons 'commit commit)
                (cons 'steps
                      (vector
                       (list (cons 'title "Weak table for finding threads")
                             (cons 'explanation
                                   "Keeps the threads in a weak table.\n\nNothing else moves.")
                             (cons 'items ["finding:feat%2Fx.json:s1-f1"])
                             (cons 'touches ["a.el" "b.el"]))
                       (list (cons 'title "No change: one send per thread")
                             (cons 'explanation "Why nothing is done.")
                             (cons 'items ["comment:7"])
                             (cons 'touches [])))))
          t)))
    (cl-loop for (key value) on overrides by #'cddr
             do (setf (alist-get (intern (substring (symbol-name key) 1)) draft)
                      value))
    draft))

(defun walkthrough-test--step-states (file)
  "Return the state of each step of the plan in FILE, as stored."
  (mapcar (lambda (step) (alist-get 'state step))
          (alist-get 'steps (walkthrough--read file))))

(defun walkthrough-test--goto-step (index)
  "Move point to the heading of the step numbered INDEX from 0."
  (goto-char (oref (nth index (walkthrough-test--sections 'walkthrough-step)) start)))

(defun walkthrough-test--press (key)
  "Run the command the keymap of the text at point has on KEY."
  (let* ((map (get-char-property (point) 'keymap))
         (command (and (keymapp map) (keymap-lookup map key))))
    (unless (commandp command)
      (ert-fail (list "no command on" key command)))
    (call-interactively command)))

(defun walkthrough-test--contents (file)
  "Return the bytes of FILE as a string."
  (with-temp-buffer
    (insert-file-contents-literally file)
    (buffer-string)))

(ert-deftest walkthrough-test-plan-install ()
  "A plan installs under its branch's name, at one commit, and shows no diff."
  (walkthrough-test--with-repo
    (let* ((walkthrough-open-after-install nil)
           (short (walkthrough-test--git "rev-parse" "--short" "HEAD"))
           (draft (walkthrough-test--plan-draft short))
           (result (progn
                     ;; A mark in a draft is not the user's and is dropped.
                     (push (cons 'state "approved") (aref (alist-get 'steps draft) 0))
                     (walkthrough-install (walkthrough-test--write-draft draft))))
           (file (cdr result)))
      (should (eq (car result) 'ok))
      (should (equal file (expand-file-name ".git/walkthroughs/:plan:feat%2Fx.json"
                                            walkthrough-test--repo)))
      (let ((data (walkthrough--read file)))
        (should (equal (alist-get 'kind data) "plan"))
        (should (equal (alist-get 'branch data) "feat/x"))
        (should (equal (alist-get 'base data) head))
        (should (equal (alist-get 'head data) head))
        (should (equal (alist-get 'repo data) walkthrough-test--repo))
        (should-not (assq 'commit data))
        (should-not (alist-get 'state data)))
      (should (equal (walkthrough-test--step-states file) '(nil nil)))
      (with-current-buffer (walkthrough-open file)
        (should (eq major-mode 'walkthrough-mode))
        (should (walkthrough-plan-buffer-p))
        (should (= 2 (length (walkthrough-test--sections 'walkthrough-step))))
        (should-not (walkthrough-test--sections 'file))
        (should-not (walkthrough-test--sections 'hunk)))
      ;; A walkthrough of changes is not a plan, and lives beside it.
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (should-not (walkthrough-plan-buffer-p)))
      (should (file-exists-p file)))))

(ert-deftest walkthrough-test-plan-validate ()
  "A plan's steps name items and touches, never files or findings."
  (walkthrough-test--with-repo
    (should (null (walkthrough-validate (walkthrough-test--plan-draft head))))
    (should (equal (walkthrough-validate
                    (walkthrough-test--plan-draft
                     head
                     :steps (vector
                             (append (walkthrough-test--plan-step "Empty" [])
                                     (list (cons 'files ["a.el"])))
                             (append (walkthrough-test--plan-step "Found" ["comment:7"])
                                     (list (cons 'findings
                                                 (vector (list (cons 'severity "low")
                                                               (cons 'title "T")
                                                               (cons 'body "B")))))))))
                   '("steps[0].items: a plan step needs at least one item"
                     "steps[0].files: a plan step has touches, not files"
                     "steps[1].findings: a plan has no findings")))
    ;; A step without the key at all has no item either.
    (should (equal (walkthrough-validate
                    (walkthrough-test--plan-draft
                     head
                     :steps (vector (list (cons 'title "Bare")
                                          (cons 'explanation "Explanation.")))))
                   '("steps[0].items: a plan step needs at least one item")))
    (walkthrough-test--has-error
     (walkthrough-validate (walkthrough-test--plan-draft head :branch ""))
     "^branch: must be a non-empty string$")
    (walkthrough-test--has-error
     (walkthrough-validate
      (walkthrough-test--plan-draft "1111111111111111111111111111111111111111"))
     "^commit: 1111111111111111111111111111111111111111 is not a commit$")
    ;; Every item of the hand-off the plan answers must be in some step.
    (let ((walkthrough-plan-expected-items '("comment:7" "comment:9")))
      (should (equal (walkthrough-validate
                      (walkthrough-test--plan-draft
                       head
                       :steps (vector (walkthrough-test--plan-step "Other" ["comment:8"]))))
                     '("steps: no step covers item comment:7"
                       "steps: no step covers item comment:9")))
      (should (equal (walkthrough-validate (walkthrough-test--plan-draft head))
                     '("steps: no step covers item comment:9")))
      (let ((walkthrough-open-after-install nil))
        (should (equal (walkthrough-install
                        (walkthrough-test--write-draft (walkthrough-test--plan-draft head)))
                       '(error "steps: no step covers item comment:9")))))
    (let ((walkthrough-plan-expected-items
           '("comment:7" "finding:feat%2Fx.json:s1-f1")))
      (should (null (walkthrough-validate (walkthrough-test--plan-draft head)))))
    ;; Without the keys, as after a restart, coverage is not checked.
    (let ((walkthrough-plan-expected-items nil))
      (should (null (walkthrough-validate
                     (walkthrough-test--plan-draft
                      head
                      :steps (vector (walkthrough-test--plan-step "Other" ["comment:8"])))))))))

(ert-deftest walkthrough-test-plan-render ()
  "A plan step shows its heading, items, explanation and what it touches."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open (walkthrough-test--plan-draft head))
      (let* ((steps (walkthrough-test--sections 'walkthrough-step))
             (first (walkthrough-test--text (car steps)))
             (second (walkthrough-test--text (cadr steps)))
             (intro (walkthrough-test--text
                     (car (walkthrough-test--sections 'walkthrough-intro)))))
        (should (string-prefix-p
                 (concat "Step 1/2  Weak table for finding threads\n"
                         "Items: finding:feat%2Fx.json:s1-f1\n"
                         "Keeps the threads in a weak table.\n\nNothing else moves.\n")
                 first))
        (should (string-match-p "\nTouches: a\\.el, b\\.el\n" first))
        (should (< (string-search "Nothing else moves." first)
                   (string-search "Touches: " first)))
        (should (string-prefix-p
                 "Step 2/2  No change: one send per thread\nItems: comment:7\n" second))
        (should (string-match-p "\nTouches nothing\n" second))
        (should (string-match-p
                 (format "^Plan at %s on feat/x, in 2 steps\\.$"
                         (walkthrough-test--git "rev-parse" "--short" "HEAD"))
                 intro))
        (should (string-match-p "Nothing is changed until \"go\"" intro))
        (should-not (string-match-p "No findings\\|has moved\\|^Sent\\.$" intro))
        (goto-char (point-min))
        (should (equal (walkthrough-test--header-line) "Plan: Plan for 2 review items"))
        (goto-char (oref (car steps) start))
        (should (equal (walkthrough-test--header-line)
                       (concat "Plan: Plan for 2 review items — "
                               "Step 1/2: Weak table for finding threads")))))))

(ert-deftest walkthrough-test-plan-marks ()
  "`a', `x', `u' and `A' on a plan step's heading mark it in the file."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--plan-draft head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (with-current-buffer buffer
        (walkthrough-test--goto-step 0)
        (should (eq (keymap-lookup walkthrough-plan-step-map "a")
                    (keymap-lookup (get-char-property (point) 'keymap) "a")))
        (walkthrough-test--press "a")
        (should (equal (walkthrough-test--step-states file) '("approved" nil)))
        (should (string-match-p
                 "^Step 1/2  Weak table for finding threads  \\[approved\\]$"
                 (buffer-string)))
        (walkthrough-test--goto-step 0)
        (walkthrough-test--press "x")
        (should (equal (walkthrough-test--step-states file) '("dropped" nil)))
        (should (string-match-p
                 "^Step 1/2  Weak table for finding threads  \\[dropped\\]$"
                 (buffer-string)))
        (walkthrough-test--goto-step 0)
        (walkthrough-test--press "u")
        (should (equal (walkthrough-test--step-states file) '(nil nil)))
        (should (string-match-p "^Step 1/2  Weak table for finding threads$"
                                (buffer-string)))
        ;; `A' approves the steps that have no mark, and only those.
        (walkthrough-test--goto-step 1)
        (walkthrough-test--press "x")
        (walkthrough-test--goto-step 0)
        (walkthrough-test--press "A")
        (should (equal (walkthrough-test--step-states file) '("approved" "dropped")))
        ;; The keys are on the heading alone.
        (goto-char (oref (car (walkthrough-test--sections 'walkthrough-step)) content))
        (should-not (let ((map (get-char-property (point) 'keymap)))
                      (and (keymapp map) (keymap-lookup map "a"))))
        ;; A sent plan says so and takes no mark.
        (walkthrough--write (walkthrough--put (walkthrough--read file) 'state "sent") file)
        (magit-refresh-buffer)
        (should (string-match-p
                 "^Sent\\.$"
                 (walkthrough-test--text
                  (car (walkthrough-test--sections 'walkthrough-intro)))))
        (walkthrough-test--goto-step 0)
        (dolist (key '("a" "x" "u" "A"))
          (should-error (walkthrough-test--press key) :type 'user-error))
        (should (equal (walkthrough-test--step-states file) '("approved" "dropped"))))
      ;; Marks survive killing the buffer and opening the file again.
      (kill-buffer buffer)
      (with-current-buffer (walkthrough-open file)
        (should (string-match-p "\\[dropped\\]$" (buffer-string)))))))

(ert-deftest walkthrough-test-plan-approved-steps ()
  "The approved steps of an unsent plan are hand-off items; sending marks the plan."
  (walkthrough-test--with-repo
    (let* ((buffer (walkthrough-test--open (walkthrough-test--plan-draft head)))
           (file (buffer-local-value 'walkthrough--file buffer)))
      (should (null (walkthrough-plan-approved-steps walkthrough-test--repo)))
      (with-current-buffer buffer
        (walkthrough-test--goto-step 0)
        (walkthrough-test--press "a")
        (walkthrough-test--goto-step 1)
        (walkthrough-test--press "x"))
      (let* ((items (walkthrough-plan-approved-steps walkthrough-test--repo))
             (item (car items)))
        (should (= 1 (length items)))
        (should (eq (plist-get item :kind) 'plan-step))
        (should (equal (plist-get item :title) "Weak table for finding threads"))
        (should (equal (plist-get item :text)
                       "Keeps the threads in a weak table.\n\nNothing else moves."))
        (should (equal (plist-get item :items) '("finding:feat%2Fx.json:s1-f1")))
        (should (equal (plist-get item :touches) '("a.el" "b.el")))
        (should (equal (plist-get item :walkthrough) file))
        (should (equal (plist-get item :commit) head))
        (should (equal (plist-get item :where)
                       (format "plan at %s"
                               (walkthrough-test--git "rev-parse" "--short" "HEAD"))))
        (walkthrough-mark-sent items)
        (should (equal (alist-get 'state (walkthrough--read file)) "sent"))
        ;; The steps keep their marks.
        (should (equal (walkthrough-test--step-states file) '("approved" "dropped")))
        (should (null (walkthrough-plan-approved-steps walkthrough-test--repo)))
        (with-current-buffer buffer
          (should (string-match-p "^Sent\\.$" (buffer-string))))))))

(ert-deftest walkthrough-test-plan-replace-asks ()
  "An unsent plan of the branch is replaced only after the user agrees."
  (walkthrough-test--with-repo
    (let* ((walkthrough-open-after-install nil)
           (asked nil)
           (file (cdr (walkthrough-install
                       (walkthrough-test--write-draft
                        (walkthrough-test--plan-draft head)))))
           (before (walkthrough-test--contents file))
           (second (lambda ()
                     (walkthrough-install
                      (walkthrough-test--write-draft
                       (walkthrough-test--plan-draft head :title "Second plan"))))))
      (cl-letf (((symbol-function 'yes-or-no-p)
                 (lambda (prompt) (push prompt asked) nil)))
        (should (equal (funcall second)
                       '(error "Not opened: the user kept the current plan")))
        (should (= 1 (length asked)))
        (should (equal before (walkthrough-test--contents file)))
        ;; A draft with errors is reported without asking.
        (should (eq 'error (car (walkthrough-install
                                 (walkthrough-test--write-draft
                                  (walkthrough-test--plan-draft head :title ""))))))
        (should (= 1 (length asked))))
      (cl-letf (((symbol-function 'yes-or-no-p)
                 (lambda (prompt) (push prompt asked) t)))
        (should (equal (funcall second) (cons 'ok file))))
      (should (= 2 (length asked)))
      (should (equal (alist-get 'title (walkthrough--read file)) "Second plan"))
      ;; A plan that was sent is done with, and is replaced without asking.
      (walkthrough--write (walkthrough--put (walkthrough--read file) 'state "sent") file)
      (cl-letf (((symbol-function 'yes-or-no-p)
                 (lambda (prompt) (push prompt asked) nil)))
        (should (equal (walkthrough-install
                        (walkthrough-test--write-draft
                         (walkthrough-test--plan-draft head)))
                       (cons 'ok file))))
      (should (= 2 (length asked)))
      (should-not (alist-get 'state (walkthrough--read file))))))

(ert-deftest walkthrough-test-plan-comments ()
  "A plan's label is its own, and comments on its steps are drawn and listed."
  (walkthrough-test--with-repo
    (let* ((label (format "plan at %s" (walkthrough-test--git "rev-parse" "--short" "HEAD")))
           (title "Weak table for finding threads")
           (comments
            (list (walkthrough-test--comment label 1 title nil "Use a hash table.")
                  (walkthrough-test--comment label 1 title "Nothing else moves."
                                             "Are you sure?")
                  (plist-put (walkthrough-test--comment
                              label 2 "No change: one send per thread" nil "Went out.")
                             :sent t)
                  ;; A tour at the same commit is another thing.
                  (walkthrough-test--comment (format "code at %s" head) 1 title nil
                                             "Elsewhere")))
           (walkthrough-comments-function (walkthrough-test--comments comments)))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--plan-draft head))
        (should (equal (walkthrough-diff-label) label))
        ;; A comment made here is on the step, or on a passage of it.
        (walkthrough-test--goto-step 0)
        (should (equal (walkthrough-comment-target)
                       (list :step 1 :steps 2 :number 1 :count 2 :title title :files nil :quote nil)))
        (goto-char (point-min))
        (re-search-forward "^Nothing else")
        (should (equal (plist-get (walkthrough-comment-target) :quote)
                       "Nothing else moves."))
        (re-search-forward "^Touches: ")
        (should (null (walkthrough-comment-target)))
        (should (string-match-p
                 "▶ Use a hash table\\."
                 (walkthrough-test--below "^Step 1/2  Weak table for finding threads$")))
        (should (string-match-p
                 "▶ Are you sure\\?"
                 (walkthrough-test--below "^Nothing else moves\\.$")))
        (should (string-match-p
                 "▶ Went out\\. (sent)"
                 (walkthrough-test--below "^Step 2/2  No change: one send per thread$")))
        (should-not (seq-some (lambda (ov)
                                (string-match-p "Elsewhere"
                                                (or (overlay-get ov 'after-string) "")))
                              (overlays-in (point-min) (point-max)))))
      ;; The pending ones are what a "go" takes along.
      (should (equal (mapcar (lambda (comment) (plist-get comment :text))
                             (walkthrough-plan-step-comments walkthrough-test--repo))
                     '("Use a hash table." "Are you sure?")))
      (let ((walkthrough-comments-function nil))
        (should (null (walkthrough-plan-step-comments walkthrough-test--repo))))
      ;; A tour at the plan's commit keeps the label of its code.
      (with-current-buffer (walkthrough-test--open (walkthrough-test--code-draft "tour" head))
        (should (equal (walkthrough-diff-label) (format "code at %s" head)))))))

(ert-deftest walkthrough-test-plan-moved ()
  "A plan says so when the repository is no longer at its commit."
  (walkthrough-test--with-repo
    (let ((file (cdr (let ((walkthrough-open-after-install nil))
                       (walkthrough-install
                        (walkthrough-test--write-draft
                         (walkthrough-test--plan-draft head)))))))
      (with-current-buffer (walkthrough-open file)
        (should-not (string-match-p "has moved" (buffer-string))))
      (walkthrough-test--write "b.el" "changed again\n")
      (walkthrough-test--git "commit" "--quiet" "-am" "four")
      (with-current-buffer (walkthrough-open file)
        (magit-refresh-buffer)
        (should (string-match-p
                 (format "^The repository has moved since (HEAD is now %s)\\.$"
                         (walkthrough-test--git "rev-parse" "--short" "HEAD"))
                 (buffer-string)))))))

(ert-deftest walkthrough-test-open-plan ()
  "The current branch's plan is reopened; without one there is nothing to open."
  (walkthrough-test--with-repo
    (should (string-match-p
             "No plan"
             (cadr (should-error (walkthrough-open-plan) :type 'user-error))))
    (let ((walkthrough-open-after-install nil))
      (walkthrough-install
       (walkthrough-test--write-draft (walkthrough-test--plan-draft head))))
    (with-current-buffer (walkthrough-open-plan)
      (should (walkthrough-plan-buffer-p))
      (should (string-suffix-p ":plan:feat%2Fx.json" walkthrough--file)))))

;;; The design step

(defconst walkthrough-test--mermaid
  "Flow.\n\n```mermaid\nflowchart LR\n  A --> B\n\n  B --> C\n```\n\n**Decisions**\n\n- **Fork.** Because. Rejected: none.\n"
  "An explanation holding a Mermaid diagram with a blank line in it.")

(defconst walkthrough-test--mermaid-block
  "```mermaid\nflowchart LR\n  A --> B\n\n  B --> C\n```"
  "The fenced block of `walkthrough-test--mermaid', fences included.")

(defun walkthrough-test--design-step (&rest overrides)
  "Return a valid design step, with the keys in the plist OVERRIDES replaced."
  (let ((step (copy-tree `((kind . "design")
                            (title . "Design")
                            (explanation . ,walkthrough-test--mermaid)
                            (files . []))
                         t)))
    (cl-loop for (key value) on overrides by #'cddr
             do (setf (alist-get (intern (substring (symbol-name key) 1)) step)
                      value))
    step))

(defun walkthrough-test--four-steps ()
  "Return four steps that together cover the fixture's diff."
  (list (walkthrough-test--step "Top" [((file . "a.el") (ranges . [[1 50]]))])
        (walkthrough-test--step "New" ["b.el"])
        (walkthrough-test--step "End" [((file . "a.el") (ranges . [[150 250]]))])
        (walkthrough-test--step "Rest" ["c.el" "img.bin"])))

(defun walkthrough-test--designed-draft (base head &optional explanation)
  "Return the fixture draft between BASE and HEAD with a design step first.
EXPLANATION replaces the design step's explanation."
  (let ((draft (walkthrough-test--draft base head)))
    (setf (alist-get 'steps draft)
          (vconcat (vector (if explanation
                               (walkthrough-test--design-step :explanation explanation)
                             (walkthrough-test--design-step)))
                   (alist-get 'steps draft)))
    draft))

(defvar walkthrough-test--rendered nil
  "The sources the stub renderer was called with, newest first.")

(defun walkthrough-test--render-ok (source file)
  "Record SOURCE, write a minimal SVG image to FILE and return nil."
  (push source walkthrough-test--rendered)
  (let ((coding-system-for-write 'utf-8))
    (write-region
     "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\"></svg>\n"
     nil file nil 'silent))
  nil)

(defmacro walkthrough-test--with-renderer (renderer &rest body)
  "Run BODY with RENDERER as the diagram renderer and no recorded calls."
  (declare (indent 1))
  `(let ((walkthrough-render-diagram-function ,renderer)
         (walkthrough-test--rendered nil))
     ,@body))

(defun walkthrough-test--diagram-files ()
  "Return the names of the cached diagram images of the test repository."
  (let ((dir (expand-file-name "diagrams" (walkthrough-directory))))
    (and (file-directory-p dir)
         (directory-files dir nil "\\.svg\\'"))))

(ert-deftest walkthrough-test-design-step-validation ()
  "A design step is first, owns no files and holds a diagram."
  (walkthrough-test--with-repo
    (should (null (walkthrough-validate (walkthrough-test--designed-draft base head))))
    (let* ((draft (walkthrough-test--draft base head))
           (steps (alist-get 'steps draft)))
      (should (equal (walkthrough-validate
                      (walkthrough-test--draft
                       base head
                       :steps (vconcat steps (vector (walkthrough-test--design-step)))))
                     '("steps[2].kind: a design step must be the first step"))))
    (should (equal (walkthrough-validate
                    (walkthrough-test--draft
                     base head
                     :steps (vector (walkthrough-test--design-step :files ["b.el"])
                                    (walkthrough-test--step
                                     "All" [ "a.el" "b.el" "c.el" "img.bin"]))))
                   '("steps[0].files: a design step owns no files")))
    (should (equal (walkthrough-validate
                    (walkthrough-test--designed-draft base head "No diagram here."))
                   '("steps[0].explanation: a design step needs a diagram (a fenced block)")))
    (should (walkthrough-test--has-error
             (walkthrough-validate
              (walkthrough-test--draft
               base head
               :steps (vector (walkthrough-test--design-step :kind "overview")
                              (walkthrough-test--step
                               "All" ["a.el" "b.el" "c.el" "img.bin"]))))
             "^steps\\[0\\]\\.kind: must be design$"))))

(ert-deftest walkthrough-test-design-step-required ()
  "A branch walkthrough of four or more steps opens with a design step."
  (walkthrough-test--with-repo
    (let ((four (walkthrough-test--four-steps)))
      (should (equal (walkthrough-validate
                      (walkthrough-test--draft base head :steps (vconcat four)))
                     '("steps: a walkthrough of 4 or more steps needs a design step first")))
      (should (null (walkthrough-validate
                     (walkthrough-test--draft
                      base head
                      :steps (vconcat (list (walkthrough-test--design-step)) four)))))
      ;; Three steps need none.
      (should (null (walkthrough-validate
                     (walkthrough-test--draft
                      base head
                      :steps (vector (nth 0 four) (nth 1 four)
                                     (walkthrough-test--step
                                      "End and rest"
                                      [((file . "a.el") (ranges . [[150 250]]))
                                       "c.el" "img.bin"])))))))
    ;; Tours and audits never need one.
    (dolist (kind '("tour" "audit"))
      (should (null (walkthrough-validate
                     (walkthrough-test--code-draft
                      kind head
                      :steps (vconcat
                              (list `((title . "Overview")
                                      (explanation . ,walkthrough-test--diagram)))
                              (mapcar (lambda (title)
                                        (walkthrough-test--code-step title nil))
                                      '("One" "Two" "Three" "Four"))))))))))

(ert-deftest walkthrough-test-design-step-heading ()
  "A design step is headed \"Design\" and is not counted among the steps."
  (walkthrough-test--with-repo
    (walkthrough-test--with-renderer #'walkthrough-test--render-ok
      (with-current-buffer (walkthrough-test--open
                            (walkthrough-test--designed-draft base head))
        (let* ((steps (walkthrough-test--sections 'walkthrough-step))
               (headings (mapcar (lambda (section)
                                   (buffer-substring-no-properties
                                    (oref section start) (1- (oref section content))))
                                 steps)))
          (should (equal (length steps) 3))
          (should (equal (car headings) "Design"))
          ;; It owns no files, so it shows no diff.
          (should-not (oref (car steps) children))
          (should (string-prefix-p "Step 1/2  Core" (nth 1 headings)))
          (should (string-prefix-p "Step 2/2  Cleanup" (nth 2 headings)))
          (should (= (walkthrough-test--count "^Step [0-9]+/3") 0))
          (goto-char (oref (car steps) start))
          (should (equal (walkthrough-test--header-line)
                         "Walkthrough: Fixture change — Design"))
          (goto-char (oref (nth 1 steps) start))
          (should (string-suffix-p " — Step 1/2: Core · 2 findings"
                                   (walkthrough-test--header-line)))
          (goto-char (oref (nth 2 steps) start))
          (should (string-suffix-p " — Step 2/2: Cleanup · 0 findings"
                                   (walkthrough-test--header-line)))
          ;; The design step is a stop like any other step.
          (goto-char (point-min))
          (walkthrough-next-step)
          (should (= (point) (oref (car steps) start)))
          (walkthrough-next)
          (should (= (point) (oref (nth 1 steps) start))))))))

;;; Mermaid diagrams

(ert-deftest walkthrough-test-mermaid-render-failure ()
  "A Mermaid block that does not render fails the install; no renderer does not."
  (walkthrough-test--with-repo
    (let* ((walkthrough-open-after-install nil)
           (draft (walkthrough-test--draft base head))
           (file (walkthrough--file-for-branch "feat/x")))
      (setf (alist-get 'explanation (aref (alist-get 'steps draft) 1))
            walkthrough-test--mermaid)
      (walkthrough-test--with-renderer (lambda (_source _file) "Parse error on line 3")
        (should (equal (walkthrough-install (walkthrough-test--write-draft draft))
                       '(error "steps[1].explanation: mermaid diagram does not render: Parse error on line 3")))
        (should-not (file-exists-p file))
        (should-not (walkthrough-test--diagram-files)))
      (walkthrough-test--with-renderer
          (lambda (_source _file)
            (signal 'file-missing '("Searching for program" "No such file or directory" "mmdc")))
        (should (equal (walkthrough-install (walkthrough-test--write-draft draft))
                       (cons 'ok file)))
        (should (file-exists-p file))))))

(ert-deftest walkthrough-test-mermaid-render-once ()
  "Each distinct Mermaid source is rendered once, into the diagram cache."
  (walkthrough-test--with-repo
    (walkthrough-test--with-renderer #'walkthrough-test--render-ok
      (let* ((walkthrough-open-after-install nil)
             (other "Again.\n\n```mermaid\nsequenceDiagram\n  A->>B: hello\n```\n")
             (draft (walkthrough-test--designed-draft base head))
             (steps (alist-get 'steps draft)))
        ;; The first two steps share one source; the third has another.
        (setf (alist-get 'explanation (aref steps 1)) walkthrough-test--mermaid)
        (setf (alist-get 'explanation (aref steps 2)) other)
        (should (eq (car (walkthrough-install (walkthrough-test--write-draft draft))) 'ok))
        (should (equal (sort (copy-sequence walkthrough-test--rendered) #'string<)
                       '("flowchart LR\n  A --> B\n\n  B --> C\n"
                         "sequenceDiagram\n  A->>B: hello\n")))
        (let ((files (walkthrough-test--diagram-files)))
          (should (= (length files) 2))
          (dolist (name files)
            (should (string-match-p "\\`[0-9a-f]\\{64\\}\\.svg\\'" name))))
        ;; The cache answers a second install and an open.
        (setq walkthrough-test--rendered nil)
        (let ((result (walkthrough-install (walkthrough-test--write-draft draft))))
          (should (eq (car result) 'ok))
          (walkthrough-open (cdr result)))
        (should-not walkthrough-test--rendered)))))

(ert-deftest walkthrough-test-mermaid-width ()
  "The width limit holds for a text diagram and not for a Mermaid block."
  (walkthrough-test--with-repo
    (cl-flet ((tour (lang)
                (walkthrough-test--code-draft
                 "tour" head
                 :steps (vector `((title . "Overview")
                                  (explanation
                                   . ,(concat "Wide.\n\n```" lang "\nflowchart LR\n  A["
                                              (make-string 100 ?x) "]\n```\n")))))))
      (should (equal (walkthrough-validate (tour "text"))
                     '("steps[0].explanation line 5: diagram is 105 columns wide, at most 90")))
      ;; A Mermaid block is also the diagram a tour opens with.
      (should (null (walkthrough-validate (tour "mermaid")))))))

(defun walkthrough-test--diagram-pos ()
  "Return a position inside the first Mermaid block of the current buffer."
  (walkthrough-test--pos "flowchart LR"))

(ert-deftest walkthrough-test-mermaid-display ()
  "On a graphical frame a cached diagram is shown as an image; TAB toggles it."
  (walkthrough-test--with-repo
    (walkthrough-test--with-renderer #'walkthrough-test--render-ok
      (let ((draft (walkthrough-test--designed-draft base head)))
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
          (with-current-buffer (walkthrough-test--open draft)
            (let* ((pos (walkthrough-test--diagram-pos))
                   (image (get-text-property pos 'display)))
              (should (eq (car-safe image) 'image))
              (should (eq (plist-get (cdr image) :type) 'svg))
              (should (equal (file-name-nondirectory (plist-get (cdr image) :file))
                             (car (walkthrough-test--diagram-files))))
              (should (plist-get (cdr image) :max-width))
              ;; The whole block is the image, fences included, and no more.
              (let ((beg (walkthrough-test--pos walkthrough-test--mermaid-block))
                    (end (walkthrough-test--pos walkthrough-test--mermaid-block t)))
                (should (eq (get-text-property beg 'display) image))
                (should (eq (get-text-property (1- end) 'display) image))
                (should-not (get-text-property (1- beg) 'display))
                (should-not (get-text-property end 'display)))
              (should (eq (lookup-key (get-text-property pos 'keymap) (kbd "TAB"))
                          #'walkthrough-toggle-diagram))
              (goto-char pos)
              (walkthrough-toggle-diagram)
              (should-not (get-text-property pos 'display))
              (walkthrough-toggle-diagram)
              (should (eq (car-safe (get-text-property pos 'display)) 'image)))))
        ;; A frame that cannot show images shows the source.
        (cl-letf (((symbol-function 'display-graphic-p) #'ignore))
          (with-current-buffer (walkthrough-test--open draft)
            (should-not (get-text-property (walkthrough-test--diagram-pos) 'display))))))))


(ert-deftest walkthrough-test-mermaid-image-fits-column ()
  "A diagram's image is no wider than the walkthrough's text column.
The buffer is filled before it is shown in a window, and olivetti then
narrows the text to `walkthrough-body-width' columns, so the width of
the window the buffer was filled in is too wide."
  (let ((walkthrough-body-width 20))
    (walkthrough-test--with-repo
      (walkthrough-test--with-renderer #'walkthrough-test--render-ok
        (let ((draft (walkthrough-test--designed-draft base head)))
          (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
            (with-current-buffer (walkthrough-test--open draft)
              (let ((image (get-text-property (walkthrough-test--diagram-pos) 'display)))
                (should (eq (car-safe image) 'image))
                (should (<= (plist-get (cdr image) :max-width)
                            (* 20 (frame-char-width))))))))))))

(ert-deftest walkthrough-test-mermaid-display-survives-font-lock ()
  "A diagram keeps its image, or its source after TAB, when font-lock runs.
The global `font-lock-extra-managed-props' may hold `display', as
`svg-tag-mode-on' leaves it, and font-lock clears what that list names."
  (let ((font-lock-extra-managed-props '(display)))
    (walkthrough-test--with-repo
      (walkthrough-test--with-renderer #'walkthrough-test--render-ok
        (let ((draft (walkthrough-test--designed-draft base head)))
          (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
            (with-current-buffer (walkthrough-test--open draft)
              (let ((pos (walkthrough-test--diagram-pos)))
                ;; What jit-lock does before it fontifies; font-lock-mode
                ;; itself does not start in batch Emacs.
                (font-lock-unfontify-region (point-min) (point-max))
                (should (eq (car-safe (get-text-property pos 'display)) 'image))
                (goto-char pos)
                (walkthrough-toggle-diagram)
                (font-lock-unfontify-region (point-min) (point-max))
                (should-not (get-text-property pos 'display))
                (walkthrough-toggle-diagram)
                (font-lock-unfontify-region (point-min) (point-max))
                (should (eq (car-safe (get-text-property pos 'display)) 'image))))))))))

(ert-deftest walkthrough-test-mermaid-display-cache-miss ()
  "A diagram whose image is missing at open is rendered again and shown."
  (walkthrough-test--with-repo
    (walkthrough-test--with-renderer #'walkthrough-test--render-ok
      (let ((draft (walkthrough-test--designed-draft base head))
            (walkthrough-open-after-install nil))
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
          (let ((file (cdr (walkthrough-install (walkthrough-test--write-draft draft)))))
            (delete-directory (expand-file-name "diagrams" (walkthrough-directory)) t)
            (setq walkthrough-test--rendered nil)
            (with-current-buffer (walkthrough-open file)
              (should (equal walkthrough-test--rendered
                             '("flowchart LR\n  A --> B\n\n  B --> C\n")))
              (should (eq (car-safe (get-text-property (walkthrough-test--diagram-pos)
                                                       'display))
                          'image)))))))))

(ert-deftest walkthrough-test-mermaid-comment-target ()
  "A comment on a rendered diagram is about the whole block's source."
  (walkthrough-test--with-repo
    (walkthrough-test--with-renderer #'walkthrough-test--render-ok
      (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
        (with-current-buffer (walkthrough-test--open
                              (walkthrough-test--designed-draft base head))
          (let ((beg (walkthrough-test--pos walkthrough-test--mermaid-block)))
            (should (get-text-property beg 'display))
            ;; Anywhere in the block, its blank line included.
            (dolist (pos (list beg (walkthrough-test--diagram-pos)
                               (1- (walkthrough-test--pos "  B --> C"))))
              (goto-char pos)
              (should (equal (walkthrough-comment-target)
                             (list :step 1 :steps 3 :number nil :count 2
                                   :title "Design" :files nil
                                   :quote walkthrough-test--mermaid-block)))))
          ;; The prose around it is still split into paragraphs.
          (should (equal (plist-get (walkthrough-test--target-at "Flow.") :quote)
                         "Flow.")))))))

(ert-deftest walkthrough-test-comment-target-design-numbers ()
  "A comment target names its step as the buffer's headings number it.
A design step is not counted, so the steps after it have a number one
lower than their place among the steps, which :step still gives."
  (walkthrough-test--with-repo
    (walkthrough-test--with-renderer #'walkthrough-test--render-ok
      (let* ((where (walkthrough-test--label base head))
             (walkthrough-comments-function
              (walkthrough-test--comments
               (list (list :where where :step 3 :steps 3 :number 2 :count 2
                           :title "Gone" :files nil :quote nil
                           :text "Which step?" :sent nil)
                     (list :where where :step 1 :steps 3 :number nil :count 2
                           :title "Old design" :files nil :quote nil
                           :text "Why this shape?" :sent nil)))))
        (with-current-buffer (walkthrough-test--open
                              (walkthrough-test--designed-draft base head))
          (should (equal (walkthrough-test--target-at "Step 1/2")
                         '(:step 2 :steps 3 :number 1 :count 2 :title "Core"
                                 :files ("a.el" "b.el") :quote nil)))
          (should (equal (walkthrough-test--target-at "Step 2/2")
                         '(:step 3 :steps 3 :number 2 :count 2 :title "Cleanup"
                                 :files ("a.el" "c.el" "img.bin") :quote nil)))
          (goto-char (oref (car (walkthrough-test--sections 'walkthrough-step)) start))
          (should (equal (walkthrough-comment-target)
                         '(:step 1 :steps 3 :number nil :count 2 :title "Design"
                                 :files nil :quote nil)))
          ;; What is shown of a comment that lost its step counts the same way.
          (should (equal (substring-no-properties
                          (walkthrough-test--below "^Changes in .* steps\\.$"))
                         (concat "\n    ▶ Which step? (not placed: step 2, Gone)"
                                 "\n    ▶ Why this shape? (not placed: Design, Old design)"))))))))

;;; Reading

(defconst walkthrough-test--long-line
  (concat "    (" (string-join (make-list 22 "words") " ") " and the end)")
  "A code line of 149 columns, indented by four.
With the sign column in front it is a diff line of 150 columns.")

(defun walkthrough-test--commit-long-line ()
  "Commit b.el with `walkthrough-test--long-line' in it and return the new head."
  (walkthrough-test--write
   "b.el" (concat "new file\n" walkthrough-test--long-line "\nsecond line\n"))
  (walkthrough-test--git "commit" "--quiet" "-am" "long line")
  (walkthrough-test--git "rev-parse" "HEAD"))

(defun walkthrough-test--hunk-lines (hunk)
  "Return the start positions of the body lines of section HUNK."
  (let (lines)
    (save-excursion
      (goto-char (oref hunk content))
      (while (< (point) (oref hunk end))
        (push (point) lines)
        (forward-line 1)))
    (nreverse lines)))

(defun walkthrough-test--check-wrap-prefix (pos highlight)
  "Check the `wrap-prefix' of the hunk body line that starts at POS.
The line's diff face is the highlighted one when HIGHLIGHT is non-nil."
  (save-excursion
    (goto-char pos)
    (let* ((prefix (get-text-property pos 'wrap-prefix))
           (indentation (progn (forward-char 1)
                               (skip-chars-forward " " (line-end-position))
                               (- (point) pos 1)))
           (face (intern (format "magit-diff-%s%s"
                                 (pcase (char-after pos)
                                   (?+ "added") (?- "removed") (_ "context"))
                                 (if highlight "-highlight" "")))))
      (should (stringp prefix))
      ;; The whole line carries it, its newline included.
      (should-not (text-property-not-all pos (1+ (line-end-position))
                                         'wrap-prefix prefix))
      (should (string-prefix-p "↪" prefix))
      (should (= (length prefix) (+ 1 indentation 4)))
      (should (string-blank-p (substring prefix 1)))
      (should (memq 'shadow (ensure-list (get-text-property 0 'face prefix))))
      ;; The line's own face, so the background continues under the prefix.
      (dotimes (i (length prefix))
        (should (memq face (ensure-list (get-text-property i 'face prefix)))))
      ;; Magit paints a hunk only once it is highlighted or shown.
      (when-let* ((own (get-text-property pos 'font-lock-face)))
        (should (memq face (ensure-list own)))))))

(ert-deftest walkthrough-test-wrap-prefix ()
  "Every hunk body line of a step's diff says how its wrapped part starts."
  (walkthrough-test--with-repo
    (let ((head (walkthrough-test--commit-long-line)))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (let ((hunks (walkthrough-test--sections 'hunk))
              (signs nil))
          (should hunks)
          (dolist (hunk hunks)
            (should-not (get-text-property (oref hunk start) 'wrap-prefix))
            (dolist (pos (walkthrough-test--hunk-lines hunk))
              (cl-pushnew (char-after pos) signs)
              (walkthrough-test--check-wrap-prefix pos nil)))
          (should (equal (sort signs #'<) '(?\s ?+ ?-))))
        ;; The long line is indented by four: the mark, those four and four more.
        (should (= (length (get-text-property
                            (walkthrough-test--pos walkthrough-test--long-line)
                            'wrap-prefix))
                   9))
        (dolist (file (walkthrough-test--sections 'file))
          (should-not (text-property-not-all
                       (oref file start)
                       (or (oref file content) (oref file end))
                       'wrap-prefix nil)))
        (dolist (step (walkthrough-test--sections 'walkthrough-step))
          (should-not (get-text-property (oref step start) 'wrap-prefix)))
        ;; A finding keeps its bar, in its own section and below a line.
        (let* ((section (walkthrough-test--finding-section "s1-f2"))
               (prefix (get-text-property (oref section start) 'wrap-prefix)))
          (should (string-prefix-p "▎" prefix))
          (should-not (text-property-not-all (oref section start) (oref section end)
                                             'wrap-prefix prefix)))
        (let ((block (overlay-get (walkthrough-test--finding-overlay "s1-f1")
                                  'after-string)))
          (should (string-prefix-p "▎" (get-text-property 0 'wrap-prefix block))))))))

(ert-deftest walkthrough-test-wrap-prefix-excerpt ()
  "The lines of a code excerpt get the prefix of a context line."
  (walkthrough-test--with-repo
    (let ((head (walkthrough-test--commit-long-line)))
      (with-current-buffer
          (walkthrough-test--open
           (walkthrough-test--code-draft
            "tour" head
            :steps (vector `((title . "Overview")
                             (explanation . ,walkthrough-test--diagram))
                           (walkthrough-test--code-step
                            "Parts" [((file . "a.el") (ranges . [[5 9]]))
                                     ((file . "b.el") (ranges . [[1 3]]))]))))
        (let ((hunks (walkthrough-test--sections 'hunk)))
          (should (= (length hunks) 2))
          (dolist (hunk hunks)
            (should-not (get-text-property (oref hunk start) 'wrap-prefix))
            (dolist (pos (walkthrough-test--hunk-lines hunk))
              (should (eq (char-after pos) ?\s))
              (walkthrough-test--check-wrap-prefix pos nil))))
        (should (= (length (get-text-property
                            (walkthrough-test--pos walkthrough-test--long-line)
                            'wrap-prefix))
                   9))))))

(ert-deftest walkthrough-test-wrap-prefix-highlight ()
  "The prefixes of a highlighted hunk carry its highlighted faces.
Magit repaints the lines of the hunk that becomes current, and again
when it stops being current; the prefix follows both times."
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
      (let* ((magit-diff-highlight-hunk-body t)
             (hunk (car (walkthrough-test--sections 'hunk))))
        ;; The hook is what makes Magit look again at what is in focus.
        (run-hooks 'pre-command-hook)
        (goto-char (oref hunk start))
        (magit-section-update-highlight t)
        (should (eq (oref hunk painted) 'highlight))
        (dolist (pos (walkthrough-test--hunk-lines hunk))
          (should (get-text-property pos 'font-lock-face))
          (walkthrough-test--check-wrap-prefix pos t))
        (run-hooks 'pre-command-hook)
        (goto-char (point-min))
        (magit-section-update-highlight t)
        (should (eq (oref hunk painted) 'plain))
        (dolist (pos (walkthrough-test--hunk-lines hunk))
          (should (get-text-property pos 'font-lock-face))
          (walkthrough-test--check-wrap-prefix pos nil))))))

(ert-deftest walkthrough-test-body-width ()
  "A walkthrough buffer centres its text at `walkthrough-body-width'.
The width is set for that buffer alone, and nil leaves the buffer as wide
as its window."
  (skip-unless (locate-library "olivetti"))
  (walkthrough-test--with-repo
    (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
      (should (= walkthrough-body-width 120))
      (should (bound-and-true-p olivetti-mode))
      (should (local-variable-p 'olivetti-body-width))
      (should (= olivetti-body-width 120)))
    (should-not (eql (default-value 'olivetti-body-width) 120)))
  (walkthrough-test--with-repo
    (let ((walkthrough-body-width nil))
      (with-current-buffer (walkthrough-test--open (walkthrough-test--draft base head))
        (should-not (bound-and-true-p olivetti-mode))))))

(provide 'walkthrough-test)
;;; walkthrough-test.el ends here
