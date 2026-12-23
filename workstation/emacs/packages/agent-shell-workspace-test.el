;;; agent-shell-workspace-test.el --- ERT suite for agent-shell-workspace.el -*- lexical-binding: t; -*-

;;; Commentary:

;; Run with `nix build .#test-agent-shell-workspace -L'
;; (tests/agent-shell-workspace.nix).
;;
;; The suite's Emacs has the real agent-shell.  The shells are fake: buffers
;; with agent-shell's own state structure and a `cat' process, but no agent.
;; Keys go through `execute-kbd-macro', so the tests see what a user gets.
;;
;; The tests of the workspace's own frame need a terminal, because batch Emacs
;; cannot make frames.  `agent-shell-workspace-test-run-frames' runs them.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'agent-shell-workspace)

;;;; Fixture

(defun agent-shell-workspace-test--shell (name &optional directory)
  "Return a fake idle shell named after NAME, in DIRECTORY."
  (with-current-buffer (generate-new-buffer (concat "Claude Agent @ " name))
    (setq major-mode 'agent-shell-mode)
    (setq default-directory (or directory temporary-file-directory))
    (setq-local shell-maker--config (agent-shell--make-shell-maker-config))
    (setq-local agent-shell--state
                (agent-shell--make-state
                 :agent-config '((:buffer-name . "Claude"))
                 :buffer (current-buffer)))
    (setf (map-elt agent-shell--state :session) '((:id . "session")))
    (set-process-query-on-exit-flag
     (make-process :name "fake-shell" :buffer (current-buffer)
                   :command '("cat") :connection-type 'pipe)
     nil)
    (current-buffer)))

(defun agent-shell-workspace-test--reset ()
  "Remove the tabs, the shells and the sidebar."
  (tab-bar-close-other-tabs)
  ;; Forget the name and the project of the tab that is left.
  (set-frame-parameter nil 'tabs nil)
  (let ((ignore-window-parameters t))
    (delete-other-windows))
  (set-window-dedicated-p nil nil)
  (mapc #'kill-buffer (agent-shell-buffers))
  (when (get-buffer agent-shell-workspace--sidebar-name)
    (kill-buffer agent-shell-workspace--sidebar-name))
  (clrhash agent-shell-workspace--last-status)
  (switch-to-buffer "*scratch*"))

(defmacro agent-shell-workspace-test--with (names &rest body)
  "Run BODY in the sidebar, with fake shells bound to the symbols NAMES."
  (declare (indent 1))
  `(let (,@(mapcar (lambda (name)
                     `(,name (agent-shell-workspace-test--shell
                              ,(symbol-name name))))
                   names))
     (ignore ,@names)
     (set-frame-size nil 200 60)
     (unwind-protect
         (cl-letf (((symbol-function 'agent-shell--config-icon) #'ignore)
                   ((symbol-function 'yes-or-no-p) #'always))
           (agent-shell-workspace-toggle)
           ,@body)
       (agent-shell-workspace-test--reset))))

(defun agent-shell-workspace-test--keys (keys)
  "Type KEYS in the selected window."
  (set-buffer (window-buffer))
  (execute-kbd-macro (kbd keys))
  (set-buffer (window-buffer)))

(defun agent-shell-workspace-test--to (buffer)
  "Select the sidebar and move to the line of BUFFER with the keyboard."
  (select-window (get-buffer-window agent-shell-workspace--sidebar-name))
  (goto-char (point-min))
  (while (not (eq (agent-shell-workspace--buffer-at (point)) buffer))
    (agent-shell-workspace-test--keys "n")))

(defun agent-shell-workspace-test--in-sidebar-p ()
  "Return non-nil if the sidebar is selected."
  (equal (buffer-name (window-buffer)) agent-shell-workspace--sidebar-name))

(defun agent-shell-workspace-test--set-state (buffer key value)
  "Set KEY of the state of the shell BUFFER to VALUE."
  (with-current-buffer buffer
    (setf (map-elt agent-shell--state key) value)))

(defun agent-shell-workspace-test--set-busy (buffer busy)
  "Set whether the shell BUFFER is BUSY."
  (with-current-buffer buffer
    (setq-local shell-maker--busy busy)))

;;;; Tab

(ert-deftest agent-shell-workspace-test-toggle ()
  "The toggle goes to the sidebar, back, and to the sidebar again."
  (agent-shell-workspace-test--with (one)
    (should (agent-shell-workspace--in-tab-p))
    (should (agent-shell-workspace-test--in-sidebar-p))
    (should (equal (agent-shell-workspace--shown) (list one)))
    (agent-shell-workspace-toggle)
    (should-not (agent-shell-workspace--in-tab-p))
    (should (equal (buffer-name (window-buffer)) "*scratch*"))
    (agent-shell-workspace-toggle)
    (should (agent-shell-workspace-test--in-sidebar-p))
    (should (length= (tab-bar-tabs) 2))))

(ert-deftest agent-shell-workspace-test-toggle-after-closed-tab ()
  "Leaving does not create a tab when the previous one was closed."
  (agent-shell-workspace-test--with (one)
    (agent-shell-workspace-toggle)
    (tab-bar-new-tab)
    (tab-bar-rename-tab "gone")
    (agent-shell-workspace-toggle)
    (tab-bar-close-tab-by-name "gone")
    (agent-shell-workspace-toggle)
    (should-not (agent-shell-workspace--in-tab-p))
    (should (length= (tab-bar-tabs) 2))))

(ert-deftest agent-shell-workspace-test-toggle-reopens-sidebar ()
  "After `q' the next visit shows the sidebar again."
  (agent-shell-workspace-test--with (one)
    (agent-shell-workspace-test--keys "q")
    (should-not (get-buffer-window agent-shell-workspace--sidebar-name))
    (agent-shell-workspace-toggle)
    (agent-shell-workspace-toggle)
    (should (agent-shell-workspace-test--in-sidebar-p))))

(ert-deftest agent-shell-workspace-test-toggle-without-shells ()
  "Without shells, the toggle starts one in the main area."
  (let (started)
    (cl-letf (((symbol-function 'agent-shell)
               (lambda (&rest _)
                 (setq started (agent-shell-workspace-test--shell "new"))
                 (agent-shell--display-buffer started))))
      (agent-shell-workspace-test--with ()
        (should (equal (agent-shell-workspace--shown) (list started)))
        (should (length= (agent-shell-workspace--main-windows) 1))
        (should (agent-shell-workspace-test--in-sidebar-p))))))

(ert-deftest agent-shell-workspace-test-tab-stays-first ()
  "The Agents tab is first, also after other tabs are put before it."
  (cl-flet ((names () (mapcar (lambda (tab) (alist-get 'name tab))
                              (tab-bar-tabs))))
    (agent-shell-workspace-test--with (one)
      (should (equal (car (names)) "Agents"))
      (agent-shell-workspace-toggle)
      (should-not (agent-shell-workspace--in-tab-p))
      (tab-bar-move-tab-to 1)
      (should (equal (car (names)) "Agents"))
      (let ((tab-bar-new-tab-to 'leftmost))
        (tab-bar-new-tab))
      (tab-bar-rename-tab "other")
      (should (equal (names) '("Agents" "other" "*scratch*")))
      (tab-bar-close-tab)
      (setf (alist-get 'index (car tab-bar-closed-tabs)) 0)
      (tab-bar-undo-close-tab)
      (should (equal (car (names)) "Agents"))
      (should (equal (alist-get 'name (tab-bar--current-tab)) "other")))))

;;;; Selecting with the keyboard

(ert-deftest agent-shell-workspace-test-select-with-keys ()
  "The keys n and p move between shells and RET goes to the one at point."
  (agent-shell-workspace-test--with (one three two)
    (goto-char (point-min))
    (agent-shell-workspace-test--keys "n n p RET")
    (should (eq (window-buffer) three))
    (should (equal (agent-shell-workspace--shown) (list three)))))

(ert-deftest agent-shell-workspace-test-line-at-point-is-visible ()
  "The sidebar highlights the line at point, also after a refresh."
  (agent-shell-workspace-test--with (one two)
    (agent-shell-workspace-test--to two)
    (dotimes (_ 2)
      (should (seq-some (lambda (overlay)
                          (eq (overlay-get overlay 'face)
                              'agent-shell-workspace-current))
                        (overlays-at (point))))
      (agent-shell-workspace-sidebar-refresh))))

(ert-deftest agent-shell-workspace-test-every-line-has-a-shell ()
  "The end of the sidebar is on the last shell, not on an empty line."
  (agent-shell-workspace-test--with (one two)
    (goto-char (point-max))
    (agent-shell-workspace-test--keys "RET")
    (should (eq (window-buffer) two))))

(ert-deftest agent-shell-workspace-test-refresh-keeps-shell-at-point ()
  "Point stays on its shell when another shell appears above it."
  (agent-shell-workspace-test--with (one two)
    (agent-shell-workspace-test--to two)
    (agent-shell-workspace-test--shell "above")
    (agent-shell-workspace-sidebar-refresh)
    (should (eq (agent-shell-workspace--at-point) two))))

(ert-deftest agent-shell-workspace-test-refresh-keeps-point-of-other-window ()
  "A refresh keeps point when the sidebar is not selected."
  (agent-shell-workspace-test--with (one two)
    (agent-shell-workspace-test--to two)
    (let ((sidebar (selected-window)))
      (select-window (car (agent-shell-workspace--main-windows)))
      (agent-shell-workspace-sidebar-refresh)
      (select-window sidebar)
      (should (eq (agent-shell-workspace--at-point) two)))))

(ert-deftest agent-shell-workspace-test-quick-switch ()
  "Quick switch shows the shell at point and keeps focus in the sidebar."
  (agent-shell-workspace-test--with (one two)
    (agent-shell-workspace-test--to one)
    (agent-shell-workspace-test--keys "RET")
    (agent-shell-workspace-test--to one)
    (agent-shell-workspace-test--keys "s n")
    (should (equal (agent-shell-workspace--shown) (list two)))
    (should (agent-shell-workspace-test--in-sidebar-p))
    (agent-shell-workspace-test--keys "s p")
    (should (equal (agent-shell-workspace--shown) (list two)))))

(ert-deftest agent-shell-workspace-test-quick-switch-keeps-tiles ()
  "Quick switch does not end the tiling."
  (agent-shell-workspace-test--with (one three two)
    (agent-shell-workspace--tile (list one two))
    (agent-shell-workspace-test--to one)
    (agent-shell-workspace-test--keys "s n")
    (should (equal (agent-shell-workspace--shown) (list one two)))))

;;;; Tiling

(ert-deftest agent-shell-workspace-test-tile-toggle ()
  "The key t tiles all shells, and then shows only the one at point."
  (agent-shell-workspace-test--with (one three two)
    (agent-shell-workspace-test--to two)
    (agent-shell-workspace-test--keys "t")
    (should (equal (agent-shell-workspace--shown) (list one three two)))
    (should (agent-shell-workspace-test--in-sidebar-p))
    (agent-shell-workspace-test--keys "t")
    (should (equal (agent-shell-workspace--shown) (list two)))
    (should (agent-shell-workspace-test--in-sidebar-p))))

(ert-deftest agent-shell-workspace-test-tile-toggle-needs-two ()
  "The key t says why it does nothing with one shell."
  (agent-shell-workspace-test--with (one)
    (should-error (agent-shell-workspace-tile-toggle) :type 'user-error)))

(ert-deftest agent-shell-workspace-test-tile-add-and-remove ()
  "The first a already tiles, x removes, and errors change nothing."
  (agent-shell-workspace-test--with (one three two)
    (agent-shell-workspace--show one)
    (agent-shell-workspace-test--to two)
    (agent-shell-workspace-test--keys "a")
    (should (equal (agent-shell-workspace--shown) (list one two)))
    (should-error (agent-shell-workspace-tile-add) :type 'user-error)
    (agent-shell-workspace-test--to three)
    (should-error (agent-shell-workspace-tile-remove) :type 'user-error)
    (agent-shell-workspace-test--keys "a")
    (should (equal (agent-shell-workspace--shown) (list one two three)))
    (agent-shell-workspace-test--to one)
    (agent-shell-workspace-test--keys "x")
    (should (equal (agent-shell-workspace--shown) (list two three)))
    (agent-shell-workspace-test--to two)
    (agent-shell-workspace-test--keys "x")
    (should (equal (agent-shell-workspace--shown) (list three)))
    (should-error (agent-shell-workspace-tile-remove) :type 'user-error)))

(ert-deftest agent-shell-workspace-test-tile-grid ()
  "Two to eight shells fill a grid, and tiles of a row are equally wide."
  (agent-shell-workspace-test--with (a b c d e f g h)
    (let ((shells (list a b c d e f g h)))
      (pcase-dolist (`(,count ,columns ,rows)
                     '((2 2 1) (3 2 2) (4 2 2) (5 3 2) (6 3 2) (7 4 2) (8 4 2)))
        (agent-shell-workspace--tile (take count shells))
        (let* ((windows (agent-shell-workspace--main-windows))
               (first-row (seq-filter
                           (lambda (window)
                             (= (window-top-line window)
                                (window-top-line (car windows))))
                           windows))
               (widths (mapcar #'window-total-width first-row)))
          (should (equal (mapcar #'window-buffer windows) (take count shells)))
          (should (length= first-row columns))
          (should (length= (seq-uniq (mapcar #'window-top-line windows)) rows))
          (should (<= (- (apply #'max widths) (apply #'min widths)) 1)))))))

(ert-deftest agent-shell-workspace-test-tile-limit ()
  "With nine shells, t tiles eight and a refuses the ninth."
  (agent-shell-workspace-test--with (a b c d e f g h i)
    (agent-shell-workspace-test--keys "t")
    (should (equal (agent-shell-workspace--shown) (list a b c d e f g h)))
    (agent-shell-workspace-test--to i)
    (should-error (agent-shell-workspace-tile-add) :type 'user-error)))

(ert-deftest agent-shell-workspace-test-tile-small-frame ()
  "If the tiles do not fit, the layout stays as it was."
  (agent-shell-workspace-test--with (a b c d e f g h)
    (set-frame-size nil 60 12)
    (let ((shown (agent-shell-workspace--shown)))
      (should-error (agent-shell-workspace-tile-toggle) :type 'user-error)
      (should (equal (agent-shell-workspace--shown) shown))
      (should (length= (agent-shell-workspace--main-windows) 1)))))

(ert-deftest agent-shell-workspace-test-goto-tiled ()
  "RET selects the tile of a tiled shell; another shell ends the tiling."
  (agent-shell-workspace-test--with (one three two)
    (agent-shell-workspace--tile (list one two))
    (agent-shell-workspace-test--to two)
    (agent-shell-workspace-test--keys "RET")
    (should (eq (window-buffer) two))
    (should (equal (agent-shell-workspace--shown) (list one two)))
    (agent-shell-workspace-test--to three)
    (agent-shell-workspace-test--keys "RET")
    (should (equal (agent-shell-workspace--shown) (list three)))))

(ert-deftest agent-shell-workspace-test-marks-shown-shells ()
  "The sidebar marks the shells in the main area."
  (agent-shell-workspace-test--with (one three two)
    (agent-shell-workspace--tile (list one two))
    (agent-shell-workspace-sidebar-refresh)
    (should (equal (mapcar (lambda (line) (substring line 0 1))
                           (split-string (buffer-string) "\n"))
                   '("▸" " " "▸")))))

;;;; Status

(ert-deftest agent-shell-workspace-test-status ()
  "Each state of a shell has its status."
  (agent-shell-workspace-test--with (one)
    (cl-flet ((status () (agent-shell-workspace--raw-status one)))
      (should (eq (status) 'ready))
      ;; Tool calls of an earlier turn do not make the shell busy.
      (agent-shell-workspace-test--set-state
       one :tool-calls '(("id" (:status . "completed"))))
      (should (eq (status) 'ready))
      (agent-shell-workspace-test--set-busy one t)
      (should (eq (status) 'busy))
      (agent-shell-workspace-test--set-state
       one :tool-calls '(("id" (:permission-request-id . 1))))
      (should (eq (status) 'blocked))
      (agent-shell-workspace-test--set-busy one nil)
      (agent-shell-workspace-test--set-state one :session nil)
      (should (eq (status) 'starting))
      (agent-shell-workspace-test--set-state one :failure "reason")
      (should (eq (status) 'failed))
      (delete-process (get-buffer-process one))
      (should (eq (status) 'killed)))))

(ert-deftest agent-shell-workspace-test-status-dead-agent ()
  "A shell whose agent process ended is killed."
  (agent-shell-workspace-test--with (one)
    (let ((agent (make-process :name "fake-agent" :command '("cat"))))
      (agent-shell-workspace-test--set-state one :client `((:process . ,agent)))
      (should (eq (agent-shell-workspace--raw-status one) 'ready))
      (delete-process agent)
      (should (eq (agent-shell-workspace--raw-status one) 'killed)))))

(ert-deftest agent-shell-workspace-test-status-finished ()
  "A shell is finished from the end of its turn until the user selects it."
  (agent-shell-workspace-test--with (one)
    (let ((focus t))
      (cl-letf (((symbol-function 'frame-focus-state) (lambda (&rest _) focus)))
        (cl-flet ((status () (agent-shell-workspace--status one)))
          (should (eq (status) 'ready))
          (agent-shell-workspace-test--set-busy one t)
          (should (eq (status) 'busy))
          (agent-shell-workspace-test--set-busy one nil)
          (should (eq (status) 'finished))
          (should (eq (status) 'finished))
          (agent-shell-workspace-test--to one)
          (agent-shell-workspace-test--keys "RET")
          (should (eq (status) 'ready))
          ;; The turn ends while the user is in another frame.
          (agent-shell-workspace-test--set-busy one t)
          (should (eq (status) 'busy))
          (setq focus nil)
          (agent-shell-workspace-test--set-busy one nil)
          (should (eq (status) 'finished))
          (setq focus t)
          (should (eq (status) 'ready))
          (agent-shell-workspace-test--to one)
          (should (eq (status) 'ready)))))))

(ert-deftest agent-shell-workspace-test-lines-fit ()
  "Long names are cut to the width of the sidebar."
  (agent-shell-workspace-test--with (one)
    (agent-shell-workspace-test--to one)
    (with-current-buffer one
      (rename-buffer (concat "Claude Agent @ " (make-string 80 ?x))))
    (agent-shell-workspace-sidebar-refresh)
    (should (string-suffix-p "…" (buffer-string)))
    (should (<= (string-width (buffer-string)) (window-body-width)))))

;;;; Commands on shells

(ert-deftest agent-shell-workspace-test-new ()
  "The key c starts a new shell in the project at point, as a new tile."
  (agent-shell-workspace-test--with (one)
    (with-current-buffer one (setq default-directory "/"))
    (let (directory started)
      (cl-letf (((symbol-function 'agent-shell--start)
                 (lambda (&rest _)
                   (setq directory default-directory
                         started (agent-shell-workspace-test--shell "new"))
                   (agent-shell--display-buffer started)
                   started))
                ((symbol-function 'agent-shell--auto-preferred-config)
                 (lambda (&rest _) '((:buffer-name . "Claude")))))
        (agent-shell-workspace-test--keys "c"))
      (should (equal directory "/"))
      (should (equal (agent-shell-workspace--shown) (list one started)))
      (should (eq (window-buffer) started)))))

(ert-deftest agent-shell-workspace-test-display-tile ()
  "A displayed shell becomes a tile, and a shell that is a tile stays there."
  (agent-shell-workspace-test--with (a b c d e f g h i)
    (let ((agent-shell-display-action '(agent-shell-workspace-display-tile)))
      (agent-shell-workspace--tile (list a))
      (dolist (shell (list b c a d e f g h))
        (agent-shell--display-buffer shell)
        (should (eq (window-buffer) shell)))
      (should (equal (agent-shell-workspace--shown) (list a b c d e f g h)))
      ;; There is no room for a ninth tile.
      (agent-shell--display-buffer i)
      (should (equal (agent-shell-workspace--shown) (list a b c d e f g i))))))

(ert-deftest agent-shell-workspace-test-display-tile-small-frame ()
  "If another tile does not fit, only the displayed shell shows."
  (agent-shell-workspace-test--with (one two)
    (agent-shell-workspace--tile (list one))
    (set-frame-size nil 45 8)
    (agent-shell-workspace-display-tile two nil)
    (should (equal (agent-shell-workspace--shown) (list two)))))

(ert-deftest agent-shell-workspace-test-display-tile-other-tab ()
  "In other tabs the next display action runs."
  (agent-shell-workspace-test--with (one)
    (agent-shell-workspace-toggle)
    (should-not (agent-shell-workspace-display-tile one nil))
    (should-not (get-buffer-window one))))

(ert-deftest agent-shell-workspace-test-kill ()
  "The key k kills the buffer, closes its tile and shows another shell."
  (agent-shell-workspace-test--with (one three two)
    (agent-shell-workspace--tile (list one two))
    (agent-shell-workspace-test--to one)
    (agent-shell-workspace-test--keys "k")
    (should-not (buffer-live-p one))
    (should (equal (agent-shell-workspace--shown) (list two)))
    (should (length= (agent-shell-workspace--main-windows) 1))
    (agent-shell-workspace-test--to two)
    (agent-shell-workspace-test--keys "k")
    (should (equal (agent-shell-workspace--shown) (list three)))
    (should (agent-shell-workspace-test--in-sidebar-p))))

(ert-deftest agent-shell-workspace-test-kill-declined ()
  "The key k kills nothing if the user says no."
  (agent-shell-workspace-test--with (one)
    (cl-letf (((symbol-function 'yes-or-no-p) #'ignore))
      (agent-shell-workspace-test--keys "k"))
    (should (buffer-live-p one))))

(ert-deftest agent-shell-workspace-test-delete-killed ()
  "The key d kills only the shells whose process ended."
  (agent-shell-workspace-test--with (one two)
    (delete-process (get-buffer-process one))
    (agent-shell-workspace-test--keys "d")
    (should-not (buffer-live-p one))
    (should (buffer-live-p two))))

(ert-deftest agent-shell-workspace-test-restart ()
  "The key r restarts the shell in its own directory and window."
  (agent-shell-workspace-test--with (one two)
    (with-current-buffer two (setq default-directory "/"))
    (agent-shell-workspace--tile (list one two))
    (agent-shell-workspace-test--to two)
    (let (directory started)
      (cl-letf (((symbol-function 'agent-shell--start)
                 (lambda (&rest _)
                   (setq directory default-directory
                         started (agent-shell-workspace-test--shell "two")))))
        (agent-shell-workspace-test--keys "r"))
      (should-not (buffer-live-p two))
      (should (equal directory "/"))
      (should (equal (agent-shell-workspace--shown) (list one started))))))

(ert-deftest agent-shell-workspace-test-rename ()
  "Renaming keeps the agent prefix, also if the name contains an @."
  (agent-shell-workspace-test--with (one)
    (dolist (name '("a @ b" "c"))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) name)))
        (agent-shell-workspace-test--keys "R"))
      (should (equal (buffer-name one) (concat "Claude Agent @ " name))))
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) " ")))
      (should-error (agent-shell-workspace-sidebar-rename) :type 'user-error))))

(ert-deftest agent-shell-workspace-test-commands-run-in-the-shell ()
  "The mode and interrupt keys act on the shell at point."
  (agent-shell-workspace-test--with (one two)
    (agent-shell-workspace-test--to two)
    (pcase-dolist (`(,key ,function)
                   '(("m" agent-shell-set-session-mode)
                     ("M" agent-shell-cycle-session-mode)
                     ("C-c C-c" agent-shell-interrupt)))
      (let (target)
        (cl-letf (((symbol-function function)
                   (lambda (&rest _) (setq target (current-buffer)))))
          (agent-shell-workspace-test--keys key))
        (should (eq target two))))))

;;;; Isolation

(ert-deftest agent-shell-workspace-test-other-buffers-leave-the-tab ()
  "A buffer that is not a shell opens in another tab."
  (dolist (open (list #'switch-to-buffer #'pop-to-buffer #'display-buffer))
    (agent-shell-workspace-test--with (one)
      (funcall open (get-buffer-create "notes"))
      (should-not (agent-shell-workspace--in-tab-p))
      (should (get-buffer-window "notes")))))

(ert-deftest agent-shell-workspace-test-shells-stay-in-the-tab ()
  "Shells and popups open in the Agents tab."
  (agent-shell-workspace-test--with (one two)
    (dolist (buffer (list two (get-buffer-create " *popup*")))
      (display-buffer buffer)
      (should (agent-shell-workspace--in-tab-p)))
    (dolist (mode '(agent-shell-viewport-view-mode
                    agent-shell-viewport-edit-mode
                    agent-shell-diff-mode))
      (should (fboundp mode))
      (with-temp-buffer
        (rename-buffer "viewport")
        (setq major-mode mode)
        (should-not (agent-shell-workspace--foreign-p (current-buffer)))))))

(ert-deftest agent-shell-workspace-test-prompts-stay-in-the-tab ()
  "A buffer shown during a prompt, such as completions, does not leave."
  (agent-shell-workspace-test--with (one)
    (cl-letf (((symbol-function 'active-minibuffer-window)
               #'minibuffer-window))
      (should-not (agent-shell-workspace--foreign-p "*Completions*")))
    (should (agent-shell-workspace--foreign-p "*Completions*"))))

(ert-deftest agent-shell-workspace-test-no-isolation-in-other-tabs ()
  "Other tabs open buffers as usual."
  (agent-shell-workspace-test--with (one)
    (agent-shell-workspace-toggle)
    (switch-to-buffer "notes")
    (should (equal (buffer-name (window-buffer)) "notes"))
    (should (length= (tab-bar-tabs) 2))))

;;;; Project tabs

(defmacro agent-shell-workspace-test--with-repos (&rest body)
  "Run BODY with repositories `a' and `b', and worktrees of `a'.
Bind them to A and B, and the worktrees to WT and RELATIVE.  The .git file
of RELATIVE has a relative path."
  (declare (indent 0))
  `(let* ((base (file-name-as-directory
                 (file-truename (make-temp-file "repos" t))))
          (a (concat base "a/"))
          (b (concat base "b/"))
          (wt (concat a ".claude/worktrees/wt/"))
          (relative (concat base "relative/")))
     (ignore b wt relative)
     (dolist (directory (list (concat a ".git/") (concat b ".git/")
                              wt relative))
       (make-directory directory t))
     (write-region (format "gitdir: %s.git/worktrees/wt\n" a) nil
                   (concat wt ".git"))
     (write-region "gitdir: ../a/.git/worktrees/relative\n" nil
                   (concat relative ".git"))
     (unwind-protect
         (progn ,@body)
       (dolist (buffer (buffer-list))
         (when (string-prefix-p
                base (or (buffer-local-value 'default-directory buffer) ""))
           (kill-buffer buffer)))
       (delete-directory base t))))

(defun agent-shell-workspace-test--shell-in (directory)
  "Show a new shell in DIRECTORY in the sidebar and move to it."
  (let ((shell (agent-shell-workspace-test--shell
                (file-name-nondirectory (directory-file-name directory))
                directory)))
    (unless (agent-shell-workspace--in-tab-p)
      (agent-shell-workspace-toggle))
    (agent-shell-workspace-sidebar-refresh)
    (agent-shell-workspace-test--to shell)
    shell))

(ert-deftest agent-shell-workspace-test-main-root ()
  "Worktrees have the root of their main checkout, also after removal."
  (agent-shell-workspace-test--with-repos
    (dolist (directory (list a wt relative (concat a "gone/")
                             (concat a ".claude/worktrees/gone/")))
      (should (equal (agent-shell-workspace--main-root directory) a)))
    (should (equal (agent-shell-workspace--main-root b) b))
    (write-region "gitdir: ../a/.git/modules/b\n" nil (concat relative ".git"))
    (should (equal (agent-shell-workspace--main-root relative) relative))))

(ert-deftest agent-shell-workspace-test-open-project ()
  "`o' makes one tab for each repository and finds it again."
  (agent-shell-workspace-test--with-repos
    (agent-shell-workspace-test--with (spare)
      (cl-flet ((open-in (directory)
                  (agent-shell-workspace-test--shell-in directory)
                  (agent-shell-workspace-test--keys "o")
                  (should-not (agent-shell-workspace--in-tab-p))
                  (list (length (tab-bar-tabs)) default-directory)))
        ;; The first tab, the Agents tab and the tab of `a'.
        (should (equal (open-in a) (list 3 a)))
        (should (length= (window-list) 1))
        (should (equal (open-in b) (list 4 b)))
        ;; The worktree opens in the tab of its repository.
        (should (equal (open-in wt) (list 4 wt)))
        (should (equal (open-in a) (list 4 a)))
        ;; The tab keeps its project when it shows something else.
        (switch-to-buffer "*scratch*")
        (should (equal (open-in a) (list 4 a)))
        ;; A tab that shows the checkout keeps its buffer.
        (find-file (concat a "file"))
        (open-in a)
        (should (equal (buffer-name) "file"))))))

(ert-deftest agent-shell-workspace-test-open-project-uses-your-tab ()
  "A tab that you made for the project is used."
  (agent-shell-workspace-test--with-repos
    (agent-shell-workspace-test--with (spare)
      (agent-shell-workspace-toggle)
      (find-file (concat a "file"))
      (tab-bar-new-tab)
      (switch-to-buffer "*scratch*")
      (agent-shell-workspace-test--shell-in a)
      (agent-shell-workspace-test--keys "o")
      (should (length= (tab-bar-tabs) 3))
      (should (equal (buffer-name) "file")))))

(ert-deftest agent-shell-workspace-test-other-buffers-go-to-the-project ()
  "Other buffers open in the project tab, not in the most recent tab."
  (dolist (open (list #'switch-to-buffer #'pop-to-buffer #'display-buffer))
    (agent-shell-workspace-test--with-repos
      (agent-shell-workspace-test--with (spare)
        (cl-flet ((project ()
                    (alist-get 'agent-shell-workspace-project
                               (tab-bar--current-tab-find))))
          (let ((shell (agent-shell-workspace-test--shell-in a)))
            (agent-shell-workspace-test--keys "o")
            (agent-shell-workspace-test--shell-in b)
            (agent-shell-workspace-test--keys "o")
            ;; From the sidebar.
            (agent-shell-workspace-toggle)
            (agent-shell-workspace-test--to shell)
            (funcall open (get-buffer-create "notes"))
            (should (equal (project) a))
            (should (get-buffer-window "notes"))
            ;; From the shell itself.
            (agent-shell-workspace-test--shell-in b)
            (agent-shell-workspace-test--to shell)
            (agent-shell-workspace-test--keys "RET")
            (funcall open (get-buffer-create "more"))
            (should (equal (project) a))
            (should (get-buffer-window "more"))))))))

;;;; Timer

(ert-deftest agent-shell-workspace-test-timer ()
  "There is one refresh timer, and it stops with the sidebar."
  (cl-flet ((timers ()
              (seq-count (lambda (timer)
                           (eq (timer--function timer)
                               #'agent-shell-workspace-sidebar-refresh))
                         timer-list)))
    (agent-shell-workspace-test--with (one)
      (should (= (timers) 1))
      (agent-shell-workspace-sidebar-mode)
      (should (= (timers) 1)))
    (should (= (timers) 0))))

;;;; A frame of its own

(defmacro agent-shell-workspace-test--with-frame (names &rest body)
  "Run BODY in the workspace's own frame, with fake shells NAMES.
Bind MAIN to the frame that was there before."
  (declare (indent 1))
  `(progn
     (skip-when noninteractive)
     (let ((main (selected-frame)))
       (agent-shell-workspace-test--with ,names
         ;; The fixture opened the tab.
         (unwind-protect
             (progn (agent-shell-workspace-toggle-frame)
                    ,@body)
           (select-frame main)
           (delete-other-frames main))))))

(ert-deftest agent-shell-workspace-test-frame-toggle ()
  "The Agents tab moves to a new frame, and both toggles go there and back."
  (agent-shell-workspace-test--with-frame (one two)
    (should-not (eq (selected-frame) main))
    (should (agent-shell-workspace--in-tab-p))
    (should (agent-shell-workspace-test--in-sidebar-p))
    (should (length= (tab-bar-tabs) 1))
    (should-not (seq-some (lambda (tab) (equal (alist-get 'name tab) "Agents"))
                          (tab-bar-tabs main)))
    (let ((frame (selected-frame)))
      (dolist (toggle '(agent-shell-workspace-toggle
                        agent-shell-workspace-toggle-frame))
        (funcall toggle)
        (should (eq (selected-frame) main))
        (funcall toggle)
        (should (eq (selected-frame) frame))
        (should (agent-shell-workspace-test--in-sidebar-p))))
    (should (length= (frame-list) 2))))

(ert-deftest agent-shell-workspace-test-frame-keeps-tiles ()
  "The tiles move to the new frame."
  (skip-when noninteractive)
  (let ((main (selected-frame)))
    (agent-shell-workspace-test--with (one two three)
      (agent-shell-workspace--tile (list one two))
      (agent-shell-workspace-toggle)
      (unwind-protect
          (progn
            (agent-shell-workspace-toggle-frame)
            (should-not (eq (selected-frame) main))
            (should (equal (agent-shell-workspace--shown) (list one two))))
        (select-frame main)
        (delete-other-frames main)))))

(ert-deftest agent-shell-workspace-test-frame-other-buffers ()
  "Other buffers open in the project tab of the other frame."
  (dolist (open (list #'switch-to-buffer #'pop-to-buffer #'display-buffer))
    (agent-shell-workspace-test--with-repos
      (agent-shell-workspace-test--with-frame (spare)
        (agent-shell-workspace-test--shell-in a)
        (funcall open (get-buffer-create "notes"))
        (should (eq (selected-frame) main))
        (should (get-buffer-window "notes" main))
        (should (equal (alist-get 'agent-shell-workspace-project
                                  (tab-bar--current-tab-find))
                       a))
        (agent-shell-workspace-toggle)
        (should-not (eq (selected-frame) main))
        (should (length= (tab-bar-tabs) 1))
        (agent-shell-workspace-test--keys "o")
        (should (eq (selected-frame) main))))))

(ert-deftest agent-shell-workspace-test-frame-is-the-only-one ()
  "Without another frame, other buffers open in a new tab."
  (agent-shell-workspace-test--with-frame (one)
    (cl-letf (((symbol-function 'frame-list)
               (let ((frame (selected-frame))) (lambda () (list frame)))))
      (switch-to-buffer "notes")
      (should-not (agent-shell-workspace--in-tab-p))
      (should (length= (tab-bar-tabs) 2)))))

(defun agent-shell-workspace-test-run-frames (report)
  "Run the frame tests, write the results to the file REPORT and exit."
  (let ((stats (ert-run-tests-interactively
                "\\`agent-shell-workspace-test-frame-")))
    (with-current-buffer "*ert*"
      (write-region nil nil report))
    (kill-emacs (if (and (> (ert-stats-total stats) 0)
                         (= (ert-stats-completed-expected stats)
                            (ert-stats-total stats))
                         (= (ert-stats-skipped stats) 0))
                    0 1))))

(provide 'agent-shell-workspace-test)

;;; agent-shell-workspace-test.el ends here
