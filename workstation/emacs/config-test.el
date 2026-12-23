;;; config-test.el --- Tests for config.org itself -*- lexical-binding: t; -*-

;;; Commentary:
;; ERT tests for the few pieces of config.org whose breakage is silent and
;; expensive.  They read the literate configuration rather than loading it:
;; loading config.el in batch would drag in every package.
;;
;; Run from this directory with:
;;   emacs -batch -l config-test.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'subr-x)
(require 'cl-lib)

(defvar config-test-file
  (expand-file-name "config.org"
                    (file-name-directory (or load-file-name buffer-file-name)))
  "The literate configuration under test.")

(defun config-test--contents ()
  (with-temp-buffer
    (insert-file-contents config-test-file)
    (buffer-string)))

(defun config-test--read-defun (name)
  "Return the source form of the defun NAME in config.org."
  (with-temp-buffer
    (insert-file-contents config-test-file)
    (goto-char (point-min))
    (unless (re-search-forward (format "^ *(defun %s " (regexp-quote name)) nil t)
      (error "config.org defines no %s" name))
    (goto-char (match-beginning 0))
    (read (current-buffer))))

;;;; diff-hl must not touch buffers that do not use it

;; `diff-hl-update' updates whatever buffer is current.  With
;; `diff-hl-update-async' set to `thread' it spawns a thread that makes that
;; buffer current and walks it with `widen', `goto-char' and `forward-line'.
;; Point belongs to the buffer, not to the thread, so running it in a Magit
;; status buffer moves the insertion point of a refresh in progress and
;; leaves the buffer rotated (dot-emacs-l3y).

(ert-deftest config-test-diff-hl-window-hook-is-guarded ()
  "`window-state-change' runs the guard, not a bare `diff-hl-update'."
  (let ((contents (config-test--contents)))
    (should (string-search "(window-state-change . my/diff-hl-update-if-enabled)"
                           contents))
    (should-not (string-search "(window-state-change . (lambda () (diff-hl-update)))"
                               contents))))

(ert-deftest config-test-diff-hl-guard-skips-foreign-buffers ()
  "The guard updates a buffer with `diff-hl-mode' on, and only such a buffer."
  (eval (config-test--read-defun "my/diff-hl-update-if-enabled") t)
  (let ((calls 0))
    (cl-letf (((symbol-function 'diff-hl-update) (lambda () (cl-incf calls))))
      (with-temp-buffer
        ;; A Magit status buffer, or any other buffer diff-hl knows nothing
        ;; about, has no `diff-hl-mode' binding at all.
        (my/diff-hl-update-if-enabled)
        (should (equal calls 0))
        (setq-local diff-hl-mode nil)
        (my/diff-hl-update-if-enabled)
        (should (equal calls 0))
        (setq-local diff-hl-mode t)
        (my/diff-hl-update-if-enabled)
        (should (equal calls 1))))))

;;;; Org document look (specs/025-org-document-look)

(defun config-test--org-section (heading)
  "Return the text of the level-3 Org HEADING in config.org, up to the next heading."
  (let ((text (config-test--contents)))
    (unless (string-match (format "^\\*\\*\\* %s\n" (regexp-quote heading)) text)
      (error "config.org has no heading %s" heading))
    (let ((beg (match-end 0)))
      (substring text beg (and (string-match "^\\*\\{1,3\\} " text beg)
                               (match-beginning 0))))))

(ert-deftest config-test-org-document-look-hook ()
  "Every Org buffer opens in the document look, through one minor mode."
  (let ((text (config-test--contents)))
    (should (string-match-p "(define-minor-mode my/org-document-look-mode" text))
    (should (string-match-p "(add-hook 'org-mode-hook #'my/org-document-look-mode)" text))
    ;; The sub-modes are switched by the document look, not by their own hooks.
    (should-not (string-match-p "(org-mode \\. org-modern-mode)" text))
    (should-not (string-match-p "(org-mode \\. svg-tag-mode)" text))))

(ert-deftest config-test-org-no-indent ()
  "org-indent stays off: while it is on, org-modern disables star hiding."
  (let ((text (config-test--contents)))
    (should (string-match-p "(org-startup-indented nil)" text))
    (should-not (string-match-p "org-indent-indentation-per-level" text))))

(ert-deftest config-test-org-level-faces ()
  "Headings differ by size and weight only, in the default colour."
  (let ((text (config-test--contents))
        (heights '((1 . "1.4") (2 . "1.15") (3 . "1.0") (8 . "1.0"))))
    (should-not (string-match-p "(org-level-[1-8] ((t (:inherit outline" text))
    (dolist (h heights)
      (should (string-match-p
               (format "(org-level-%d ((t (:inherit bold :height %s))))"
                       (car h) (regexp-quote (cdr h)))
               text)))))

(ert-deftest config-test-org-document-look-no-literal-colours ()
  "The document look takes every colour from the theme (FR-016)."
  (should-not (string-match-p "#[0-9a-fA-F]\\{6\\}"
                              (config-test--org-section "Document look"))))

(ert-deftest config-test-mixed-pitch-keeps-org-mono ()
  "Tables, blocks and inline code stay monospace: the configuration only
adds to mixed-pitch's fixed-pitch faces, never replaces or trims them."
  (let ((section (config-test--org-section "Document look")))
    (should (string-match-p "mixed-pitch-fixed-pitch-faces" section))
    (should-not (string-match-p "(setq mixed-pitch-fixed-pitch-faces" section))
    (should-not (string-match-p "(mixed-pitch-fixed-pitch-faces " section))
    (should-not (string-match-p
                 "(\\(delete\\|delq\\|remove\\|remq\\) '?org-\\(table\\|block\\|code\\|verbatim\\)"
                 section))))

(ert-deftest config-test-visual-wrap-prefix-function-pinned ()
  "The document look advises `visual-wrap-prefix-function'.
Fail when Emacs renames it or changes its arguments, instead of headings,
tables and list items silently misaligning again."
  (require 'visual-wrap)
  (should (fboundp 'visual-wrap-prefix-function))
  (should (equal (help-function-arglist 'visual-wrap-prefix-function t)
                 '(beg end)))
  (should (string-match-p
           "(advice-add 'visual-wrap-prefix-function"
           (config-test--org-section "Document look"))))

;;;; Org detail polish (specs/026-org-detail-polish)

(ert-deftest config-test-document-look-no-min-width ()
  "List items are padded with `:align-to', not `min-width'.
`min-width' padding takes the face of the text after it, so a list item
that starts with a link was underlined from the bullet on."
  (should-not (string-match-p "(min-width" (config-test--org-section "Document look"))))

(ert-deftest config-test-org-fixed-width-syntax-pinned ()
  "Colon blocks are Org `fixed-width' elements, with or without text after
the colon.  The document look draws their colon as a bar only there."
  (require 'org)
  (require 'org-element)
  (with-temp-buffer
    (let ((org-mode-hook nil))
      (org-mode))
    (insert ": 01 0761234567890\n:\n")
    (goto-char (point-min))
    (should (eq (org-element-type (org-element-at-point)) 'fixed-width))
    (forward-line 1)
    (should (eq (org-element-type (org-element-at-point)) 'fixed-width))))

(ert-deftest config-test-org-modern-tag-off ()
  "The document look draws tags itself, as text and icons, not as boxes."
  (should (string-match-p "(org-modern-tag nil)" (config-test--org-section "Org-modern")))
  (let ((section (config-test--org-section "Document look")))
    (should (string-match-p "(defvar my/org-document-look-tag-icons" section))
    (should (string-match-p "\"ATTACH\"" section))
    (should (string-match-p "\"ARCHIVE\"" section))))

(ert-deftest config-test-org-tag-line-re-pinned ()
  "`org-tag-line-re' keeps the tag group in groups 1 and 2, which the
document look replaces with its own display."
  (require 'org)
  (let ((line "* Head :a:b:"))
    (should (string-match org-tag-line-re line))
    (should (equal (match-string 1 line) ":a:b:"))
    (should (equal (match-string 2 line) "a:b"))))

(ert-deftest config-test-org-modern-internal-target-off ()
  "The document look folds link targets itself, so org-modern must not box them."
  (should (string-match-p "(org-modern-internal-target nil)"
                          (config-test--org-section "Org-modern"))))

;;;; Pasting images in Markdown

(defclass config-test--repo ()
  ((githost :initarg :githost) (owner :initform "o") (name :initform "n")))

(defmacro config-test--with-markdown (&rest body)
  "Run BODY in a Markdown buffer that visits DIR/note.md.
The paste code is that of config.org, and `gh' is a script that writes its
arguments to DIR/calls and copies the file it gets to DIR/sent."
  (declare (indent 0))
  `(progn
     (skip-unless (require 'markdown-mode nil t))
     (dolist (name '("oh/image-dir" "my/gh-api" "my/forge-upload-image"
                     "my/forge-upload-images"
                     "my/markdown-paste-image" "my/markdown-yank"))
       (eval (config-test--read-defun name) t))
     (let* ((dir (file-name-as-directory (make-temp-file "markdown" t)))
            (exec-path (cons dir exec-path))
            (data (unibyte-string #x89 ?P ?N ?G 13 10 0 255 128)))
       (with-temp-file (concat dir "gh")
         (insert "#!/bin/sh\necho \"$@\" >> " dir "calls\n"
                 "case \"$2\" in\n"
                 "  repos/*) echo 42 ;;\n"
                 "  *) [ -f " dir "fail ] && { echo 'HTTP 404'; exit 1; }\n"
                 "     while [ \"$1\" != --input ]; do shift; done\n"
                 "     cp \"$2\" " dir "sent; echo https://example.com/a ;;\n"
                 "esac\n"))
       (set-file-modes (concat dir "gh") #o755)
       (unwind-protect
           (with-temp-buffer
             (markdown-mode)
             (setq default-directory dir
                   buffer-file-name (concat dir "note.md"))
             ,@body
             (set-buffer-modified-p nil))
         (delete-directory dir t)))))

(defun config-test--bytes (file)
  "Return the bytes of FILE."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (buffer-string)))

(ert-deftest config-test-markdown-paste-image ()
  "A pasted image is saved beside the Markdown file and linked."
  (config-test--with-markdown
    (my/markdown-paste-image 'image/png data)
    (should (string-match "\\`!\\[image\\](\\(images/note/clipboard-.*\\.png\\))\\'"
                          (buffer-string)))
    (should (equal (config-test--bytes (match-string 1 (buffer-string))) data))
    (setq buffer-file-name nil)
    (should-error (my/markdown-paste-image 'image/png data) :type 'user-error)))

(ert-deftest config-test-forge-upload-images ()
  "Submitting a Forge post uploads the pasted images that it links to."
  (config-test--with-markdown
    (let ((repo (config-test--repo :githost "github.com"))
          (calls (concat dir "calls")))
      (defvar forge--buffer-post-object)
      (setq-local forge--buffer-post-object nil)
      (cl-letf (((symbol-function 'forge-get-repository) (lambda (&rest _) repo)))
        (my/markdown-paste-image 'image/png data)
        (should-not (file-exists-p calls))
        (insert "\n![twice](" (file-relative-name
                               (car (directory-files (oh/image-dir) t "png"))
                               dir)
                ")\n![other](images/other.png) ![web](https://example.com/b)")
        ;; A failed upload changes nothing.
        (let ((text (buffer-string)))
          (write-region "" nil (concat dir "fail"))
          (should-error (my/forge-upload-images) :type 'user-error)
          (delete-file (concat dir "fail"))
          (setq repo (config-test--repo :githost "gitlab.com"))
          (should-error (my/forge-upload-images) :type 'user-error)
          (setq repo (config-test--repo :githost "github.com"))
          (should (equal (buffer-string) text))
          (delete-file calls))
        (my/forge-upload-images)
        (should (equal (buffer-string)
                       (concat "![image](https://example.com/a)\n"
                               "![twice](https://example.com/a)\n"
                               "![other](images/other.png) "
                               "![web](https://example.com/b)\n")))
        (should (equal (config-test--bytes (concat dir "sent")) data))
        (should (string-match-p
                 "user-attachments/assets\\?name=clipboard-.*\\.png&content_type=image/png&repository_id=42 "
                 (config-test--bytes calls)))
        ;; A second try uploads nothing again.
        (delete-file calls)
        (my/forge-upload-images)
        (should-not (file-exists-p calls))))))

(ert-deftest config-test-markdown-yank ()
  "`C-y' pastes an image if there is one, and text with a prefix argument."
  (config-test--with-markdown
    (let ((image t) (kill-ring '("text")) (interprogram-paste-function nil) pasted)
      (cl-letf (((symbol-function 'oh/clipboard-image-type) (lambda () image))
                ((symbol-function 'yank-media) (lambda (&rest _) (setq pasted t))))
        (my/markdown-yank)
        (should pasted)
        (should (equal (buffer-string) ""))
        (my/markdown-yank '(4))
        (setq image nil)
        (my/markdown-yank)
        (should (equal (buffer-string) "texttext"))))))

;;;; agent-shell sidebar

(defun config-test--load-agent-shell-sidebar ()
  "Evaluate the sidebar code of config.org, from its variable to its advice."
  (with-temp-buffer
    (insert-file-contents config-test-file)
    (search-forward "(defvar my/agent-shell-sidebar-action")
    (goto-char (match-beginning 0))
    (let (form)
      (while (not (eq (car form) 'define-advice))
        (setq form (read (current-buffer)))
        (eval form t)))))

(ert-deftest config-test-agent-shell-sidebar ()
  "The sidebar keeps its width and its shell, and the shell moves out and in."
  (skip-unless (require 'agent-shell nil t))
  (config-test--load-agent-shell-sidebar)
  (let* ((agent-shell-display-action '(display-buffer-pop-up-window))
         (shell (generate-new-buffer "shell"))
         (new (generate-new-buffer "new"))
         (width (lambda () (window-body-width (my/agent-shell--sidebar-window)))))
    (dolist (buffer (list shell new))
      (with-current-buffer buffer (setq major-mode 'agent-shell-mode)))
    (cl-letf (((symbol-function 'agent-shell--shell-buffer) (lambda (&rest _) shell))
              ((symbol-function 'agent-shell--current-shell) #'ignore)
              ((symbol-function 'agent-shell)
               (lambda (&rest _) (agent-shell--display-buffer new))))
      (set-frame-size nil 200 60)
      (switch-to-buffer "*scratch*")
      (my/agent-shell-sidebar-toggle)
      (should (eq (window-buffer) shell))
      (should (= (funcall width) 42))
      ;; The width survives other windows and frame sizes.
      (select-window (window-main-window))
      (split-window-right)
      (balance-windows)
      (should (= (funcall width) 42))
      (dolist (columns '(120 250 60 200))
        (set-frame-size nil columns 60)
        (should (= (funcall width) 42)))
      (delete-other-windows)
      (should (my/agent-shell--sidebar-window shell))
      ;; Out, and back in.
      (my/agent-shell-sidebar-move)
      (should-not (my/agent-shell--sidebar-window))
      (should (eq (window-buffer) shell))
      (should (length= (window-list) 2))
      (my/agent-shell-sidebar-move)
      (should (my/agent-shell--sidebar-window shell))
      (should (length= (get-buffer-window-list shell) 1))
      (should (length= (window-list) 2))
      ;; A new shell replaces the one in the sidebar.
      (my/agent-shell-sidebar-toggle '(4))
      (should (my/agent-shell--sidebar-window new))
      (should (length= (window-list) 2))
      (should (= (funcall width) 42))
      ;; Hide.
      (my/agent-shell-sidebar-toggle)
      (should (length= (window-list) 1))
      ;; A restart stays in the sidebar.
      (my/agent-shell-sidebar-toggle)
      (with-current-buffer shell
        (agent-shell-restart@my/keep-sidebar
         (lambda ()
           (kill-buffer shell)
           (agent-shell--display-buffer new))))
      (should (my/agent-shell--sidebar-window new)))))

(provide 'config-test)

;;; config-test.el ends here
