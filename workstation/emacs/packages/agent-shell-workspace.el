;;; agent-shell-workspace.el --- A tab with a sidebar for agent-shell -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Gabor Veres
;; Copyright (C) 2026 Oskar Haukebøe

;; Author: Gabor Veres <gabor.veres@gmail.com>
;; Package-Requires: ((emacs "30.1") (agent-shell "0.24.2"))
;; Keywords: convenience, tools

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; `agent-shell-workspace-toggle' goes to a tab named "Agents", or back.
;; The tab has a sidebar with every agent shell and its status, and a main
;; area that shows one shell or several as tiles.  Other buffers opened in
;; the tab go to the tab of the shell's project.  The Agents tab is always
;; the first one.
;;
;; `agent-shell-workspace-toggle-frame' does the same with a frame of its own.
;; Other buffers then go to the frame that was used last.
;;
;; Each project has one tab, which its worktrees share.  The project is stored
;; on the tab the first time a shell needs it: on the tab whose current buffer
;; is in the project, or else on a new tab.
;;
;; This is a modified copy (December 2026) of
;; https://github.com/gveres/agent-shell-workspace at commit b72ccdb.
;; The package stays under the GPL, unlike the rest of this repository.
;;
;; Which shells are tiled is not stored: it is what the windows of the main
;; area show, so it stays right when you delete a window or kill a buffer.
;;
;; The suite is agent-shell-workspace-test.el:
;;   nix build .#test-agent-shell-workspace -L

;;; Code:

(require 'agent-shell)
(require 'hl-line)
(require 'map)
(require 'project)
(require 'seq)
(require 'tab-bar)

(defgroup agent-shell-workspace nil
  "Dedicated tab-bar workspace for agent-shell."
  :group 'agent-shell)

(defcustom agent-shell-workspace-sidebar-width 32
  "Width of the sidebar window in columns."
  :type 'natnum)

(defface agent-shell-workspace-current
  '((t :inherit region :extend t))
  "Face for the line at point in the sidebar.")

(defface agent-shell-workspace-finished
  '((t :foreground "cyan" :weight bold))
  "Face for agents that finished their turn.")

(defface agent-shell-workspace-blocked
  '((t :foreground "red" :weight bold))
  "Face for agents that wait for an answer from the user.")

(defconst agent-shell-workspace--tab-name "Agents"
  "Name of the dedicated tab.")

(defconst agent-shell-workspace--sidebar-name "*Agent Sidebar*"
  "Name of the sidebar buffer.")

(defconst agent-shell-workspace--max-tiles 8
  "Largest number of shells to tile.")

;;; Shells

(defvar agent-shell-workspace--last-status
  (make-hash-table :test #'eq :weakness 'key)
  "The status last shown for each shell buffer.")

(defun agent-shell-workspace--short-name (buffer)
  "Return the name of BUFFER without its agent prefix."
  (let ((name (buffer-name buffer)))
    (if (string-match " @ " name)
        (substring name (match-end 0))
      name)))

(defun agent-shell-workspace--buffers ()
  "Return the agent shells in the order of the sidebar."
  (sort (agent-shell-buffers)
        :key (lambda (buffer)
               (list (agent-shell-workspace--short-name buffer)
                     (buffer-name buffer)))))

(defun agent-shell-workspace--raw-status (buffer)
  "Return the status of the shell BUFFER now.
One of the symbols of `agent-shell-status', or `killed' or `starting'."
  (with-current-buffer buffer
    (let ((client (map-nested-elt agent-shell--state '(:client :process)))
          (status (agent-shell-status)))
      (cond
       ((or (not (process-live-p (get-buffer-process buffer)))
            (and client (not (process-live-p client))))
        'killed)
       ((and (eq status 'ready)
             (not (map-nested-elt agent-shell--state '(:session :id))))
        'starting)
       (t status)))))

(defun agent-shell-workspace--status (buffer)
  "Return the status to show for the shell BUFFER.
This is `finished' from the end of a turn until the user selects BUFFER."
  (let ((status (agent-shell-workspace--raw-status buffer)))
    (when (and (eq status 'ready)
               (memq (gethash buffer agent-shell-workspace--last-status)
                     '(busy blocked finished))
               ;; In a frame of its own, the sidebar also shows while the
               ;; user is in another frame.
               (not (and (eq buffer (window-buffer)) (frame-focus-state))))
      (setq status 'finished))
    (puthash buffer status agent-shell-workspace--last-status)))

(defun agent-shell-workspace--status-look (status)
  "Return the icon and the face of STATUS as a cons cell."
  (pcase status
    ('ready '("●" . success))
    ('finished '("✔" . agent-shell-workspace-finished))
    ('busy '("◐" . warning))
    ('blocked '("!" . agent-shell-workspace-blocked))
    ('starting '("○" . shadow))
    (_ '("✕" . error))))

;;; Windows

(defun agent-shell-workspace--main-windows ()
  "Return the windows of the main area, the top left one first."
  (seq-remove (lambda (window) (window-parameter window 'window-side))
              (window-list nil 'nomini (frame-first-window))))

(defun agent-shell-workspace--shown ()
  "Return the agent shells that the main area shows."
  (let ((shells (agent-shell-buffers)))
    (seq-filter (lambda (buffer) (memq buffer shells))
                (seq-uniq (mapcar #'window-buffer
                                  (agent-shell-workspace--main-windows))))))

(defun agent-shell-workspace--tile (buffers)
  "Show exactly BUFFERS in the main area, in a grid.
Keep the selected window if it is outside the main area."
  (let* ((count (length buffers))
         (columns (cond ((= count 1) 1) ((<= count 4) 2) ((<= count 6) 3) (t 4)))
         (layout (current-window-configuration))
         ;; Give the windows of a row or a column equal shares.
         (window-combination-resize t))
    (condition-case nil
        (save-selected-window
          (let* ((windows (agent-shell-workspace--main-windows))
                 (last-row (car windows))
                 (rows (seq-partition buffers columns)))
            (mapc #'delete-window (cdr windows))
            (while rows
              (let ((window last-row)
                    (row (pop rows)))
                ;; Split off the next row before this one gets columns.
                (when rows
                  (setq last-row (split-window window nil 'below)))
                (set-window-buffer window (car row))
                (dolist (buffer (cdr row))
                  (setq window (split-window window nil 'right))
                  (set-window-buffer window buffer))))
            (when (cdr buffers)
              (balance-windows (window-main-window)))))
      (error
       (set-window-configuration layout)
       (user-error "The frame is too small for %d tiles" count)))))

(defun agent-shell-workspace--show (buffer)
  "Show BUFFER in the main area and return its window.
End the tiling if BUFFER is not one of the tiles."
  (let ((find (lambda ()
                (seq-find (lambda (window) (eq (window-buffer window) buffer))
                          (agent-shell-workspace--main-windows)))))
    (or (funcall find)
        (progn (agent-shell-workspace--tile (list buffer))
               (funcall find)))))

;;;###autoload
(defun agent-shell-workspace-display-tile (buffer _alist)
  "Display action that adds BUFFER to the tiles of the Agents tab.
With the largest number of tiles, BUFFER replaces the last one.  If the
frame is too small for another tile, show only BUFFER.
In other tabs, return nil, so that the next action runs."
  (when (agent-shell-workspace--in-tab-p)
    (let ((shown (agent-shell-workspace--shown)))
      (unless (memq buffer shown)
        (condition-case nil
            (agent-shell-workspace--tile
             (append (take (1- agent-shell-workspace--max-tiles) shown)
                     (list buffer)))
          (user-error nil))))
    (agent-shell-workspace--show buffer)))

;;; Rendering

(defvar agent-shell-workspace--icons (make-hash-table :test #'equal)
  "Icons by agent name, so that a refresh does not load them again.")

(defun agent-shell-workspace--icon (buffer)
  "Return the icon of the agent in BUFFER, or the first letter of its name."
  (let* ((config (agent-shell-get-config buffer))
         (name (or (map-elt config :buffer-name) "?"))
         (icon (with-memoization (gethash name agent-shell-workspace--icons)
                 (or (and agent-shell-show-config-icons
                          (agent-shell--config-icon :config config))
                     name)))
         (image (get-text-property 0 'display icon)))
    ;; Only the image: `insert-image' also adds a keymap.
    (if image (propertize " " 'display image) (substring icon 0 1))))

(defun agent-shell-workspace--line (buffer shown width)
  "Return the sidebar line of BUFFER, at most WIDTH columns wide.
SHOWN is the list of shells in the main area."
  (pcase-let* ((`(,status-icon . ,face) (agent-shell-workspace--status-look
                                         (agent-shell-workspace--status buffer)))
               (name (agent-shell-workspace--short-name buffer)))
    (propertize
     (concat (if (memq buffer shown) "▸" " ")
             (propertize status-icon 'face face)
             " " (agent-shell-workspace--icon buffer) " "
             (propertize (truncate-string-to-width name (max 1 (- width 6))
                                                   nil nil "…")
                         'face face))
     'help-echo (buffer-name buffer)
     'agent-shell-workspace-buffer buffer)))

(defun agent-shell-workspace--buffer-at (position)
  "Return the shell on the sidebar line at POSITION, or nil."
  (save-excursion
    (goto-char position)
    (get-text-property (pos-bol) 'agent-shell-workspace-buffer)))

(defun agent-shell-workspace--position (buffer line)
  "Return the start of the line of BUFFER, or of LINE if it has none."
  (save-excursion
    (goto-char (point-min))
    (let ((match (and buffer
                      (text-property-search-forward
                       'agent-shell-workspace-buffer buffer #'eq))))
      (if match
          (prop-match-beginning match)
        (goto-char (point-min))
        (forward-line (1- line))
        (pos-bol)))))

(defun agent-shell-workspace--render ()
  "Draw the sidebar in the current buffer.
Keep point on the same shell in the buffer and in each of its windows."
  (let* ((windows (get-buffer-window-list nil nil t))
         (place (lambda (position)
                  (list (agent-shell-workspace--buffer-at position)
                        (line-number-at-pos position))))
         (point-place (funcall place (point)))
         (window-places (mapcar (lambda (window)
                                  (funcall place (window-point window)))
                                windows))
         (shown (agent-shell-workspace--shown))
         (width (if windows
                    (window-body-width (car windows))
                  agent-shell-workspace-sidebar-width))
         (inhibit-read-only t))
    (erase-buffer)
    (insert
     (or (mapconcat (lambda (buffer)
                      (agent-shell-workspace--line buffer shown width))
                    (agent-shell-workspace--buffers) "\n")))
    (when (bobp)
      (insert (propertize " No agent shells" 'face 'shadow)))
    (goto-char (apply #'agent-shell-workspace--position point-place))
    (seq-mapn (lambda (window place)
                (set-window-point
                 window (apply #'agent-shell-workspace--position place)))
              windows window-places)
    (hl-line-highlight)))

(defun agent-shell-workspace-sidebar-refresh ()
  "Draw the sidebar again if a window shows it."
  (interactive)
  (when-let* ((window (get-buffer-window agent-shell-workspace--sidebar-name
                                         'visible)))
    ;; The marks are about the windows of the sidebar's frame.
    (with-selected-frame (window-frame window)
      (with-current-buffer (window-buffer window)
        (agent-shell-workspace--render)))))

;;; Sidebar

(defvar-keymap agent-shell-workspace-sidebar-mode-map
  :doc "Keymap for `agent-shell-workspace-sidebar-mode'."
  "RET" #'agent-shell-workspace-sidebar-goto
  "<mouse-1>" #'agent-shell-workspace-sidebar-click
  "n" #'next-line
  "p" #'previous-line
  "g" #'agent-shell-workspace-sidebar-refresh
  "c" #'agent-shell-workspace-sidebar-new
  "k" #'agent-shell-workspace-sidebar-kill
  "r" #'agent-shell-workspace-sidebar-restart
  "d" #'agent-shell-workspace-sidebar-delete-killed
  "m" #'agent-shell-workspace-sidebar-set-mode
  "M" #'agent-shell-workspace-sidebar-cycle-mode
  "C-c C-c" #'agent-shell-workspace-sidebar-interrupt
  "t" #'agent-shell-workspace-tile-toggle
  "a" #'agent-shell-workspace-tile-add
  "x" #'agent-shell-workspace-tile-remove
  "R" #'agent-shell-workspace-sidebar-rename
  "s" #'agent-shell-workspace-quick-switch-mode
  "o" #'agent-shell-workspace-open-project)

(defvar agent-shell-workspace--timer nil
  "Timer that refreshes the sidebar.")

(defun agent-shell-workspace--stop-timer ()
  "Stop the refresh of the sidebar."
  (when agent-shell-workspace--timer
    (cancel-timer agent-shell-workspace--timer)
    (setq agent-shell-workspace--timer nil)))

(define-derived-mode agent-shell-workspace-sidebar-mode special-mode "AgentNav"
  "Major mode for the list of agent shells.

\\{agent-shell-workspace-sidebar-mode-map}"
  (setq truncate-lines t
        cursor-type nil)
  (setq-local hl-line-face 'agent-shell-workspace-current
              hl-line-sticky-flag t)
  (hl-line-mode)
  (agent-shell-workspace--stop-timer)
  (setq agent-shell-workspace--timer
        (run-with-timer 2 2 #'agent-shell-workspace-sidebar-refresh))
  (add-hook 'kill-buffer-hook #'agent-shell-workspace--stop-timer nil t))

(defun agent-shell-workspace--open-sidebar ()
  "Show the sidebar in the current tab and select it."
  (let ((buffer (get-buffer-create agent-shell-workspace--sidebar-name)))
    (with-current-buffer buffer
      (unless (derived-mode-p 'agent-shell-workspace-sidebar-mode)
        (agent-shell-workspace-sidebar-mode)))
    (select-window
     (or (get-buffer-window buffer)
         (display-buffer-in-side-window
          buffer
          `((side . left)
            (window-width . ,agent-shell-workspace-sidebar-width)
            (preserve-size . (t . nil))
            (dedicated . t)
            (window-parameters . ((no-delete-other-windows . t)))))))
    (agent-shell-workspace--render)))

(defun agent-shell-workspace--at-point ()
  "Return the shell on the current line, or signal an error."
  (let ((buffer (agent-shell-workspace--buffer-at (point))))
    (unless (buffer-live-p buffer)
      (user-error "No agent shell on this line"))
    buffer))

(defun agent-shell-workspace-sidebar-goto ()
  "Go to the shell at point."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (select-window (agent-shell-workspace--show (agent-shell-workspace--at-point)))
  (agent-shell-workspace-sidebar-refresh))

(defun agent-shell-workspace-sidebar-click (event)
  "Go to the shell at the mouse EVENT."
  (interactive "e" agent-shell-workspace-sidebar-mode)
  (mouse-set-point event)
  (agent-shell-workspace-sidebar-goto))

(define-minor-mode agent-shell-workspace-quick-switch-mode
  "Show the shell at point in the main area when point moves.
This does nothing while shells are tiled."
  :lighter " Quick"
  :interactive (agent-shell-workspace-sidebar-mode)
  (if agent-shell-workspace-quick-switch-mode
      (add-hook 'post-command-hook #'agent-shell-workspace--quick-switch nil t)
    (remove-hook 'post-command-hook #'agent-shell-workspace--quick-switch t)))

(defun agent-shell-workspace--quick-switch ()
  "Show the shell at point in the main area, unless shells are tiled."
  (let ((buffer (agent-shell-workspace--buffer-at (point)))
        (shown (agent-shell-workspace--shown)))
    (when (and (buffer-live-p buffer)
               (not (cdr shown))
               (not (memq buffer shown)))
      (agent-shell-workspace--show buffer)
      (agent-shell-workspace--render))))

;;; Commands on shells

(defun agent-shell-workspace-sidebar-new ()
  "Start a new shell in the directory of the shell at point."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (let* ((buffer (agent-shell-workspace--buffer-at (point)))
         (default-directory (if (buffer-live-p buffer)
                                (buffer-local-value 'default-directory buffer)
                              default-directory))
         (agent-shell-display-action '(agent-shell-workspace-display-tile)))
    (agent-shell-new-shell)
    (agent-shell-workspace-sidebar-refresh)))

(defun agent-shell-workspace--kill (buffers)
  "Kill BUFFERS and close their tiles.
The main area shows another shell when none of its shells is left."
  (let ((shown (agent-shell-workspace--shown)))
    (mapc #'kill-buffer buffers)
    (when (seq-intersection shown buffers)
      (when-let* ((rest (or (seq-filter #'buffer-live-p shown)
                            (take 1 (agent-shell-buffers)))))
        (agent-shell-workspace--tile rest)))
    (agent-shell-workspace-sidebar-refresh)))

(defun agent-shell-workspace-sidebar-kill ()
  "Kill the shell at point and its agent."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (let ((buffer (agent-shell-workspace--at-point)))
    (when (yes-or-no-p (format "Kill %s? " (buffer-name buffer)))
      (agent-shell-workspace--kill (list buffer)))))

(defun agent-shell-workspace-sidebar-delete-killed ()
  "Kill the buffers of all shells whose process ended."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (let ((killed (seq-filter
                 (lambda (buffer)
                   (eq (agent-shell-workspace--raw-status buffer) 'killed))
                 (agent-shell-buffers))))
    (cond
     ((null killed) (message "No killed shells"))
     ((yes-or-no-p (format "Delete %d killed shell(s)? " (length killed)))
      (agent-shell-workspace--kill killed)))))

(defun agent-shell-workspace-sidebar-restart ()
  "Restart the shell at point with a new session in the same directory."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (let ((buffer (agent-shell-workspace--at-point))
        (agent-shell-display-action '(agent-shell-workspace-display-tile)))
    (when (yes-or-no-p (format "Restart %s? " (buffer-name buffer)))
      (with-current-buffer buffer
        (agent-shell-restart))
      (agent-shell-workspace-sidebar-refresh))))

(defun agent-shell-workspace-sidebar-set-mode ()
  "Set the session mode of the shell at point."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (with-current-buffer (agent-shell-workspace--at-point)
    (agent-shell-set-session-mode)))

(defun agent-shell-workspace-sidebar-cycle-mode ()
  "Go to the next session mode of the shell at point."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (with-current-buffer (agent-shell-workspace--at-point)
    (agent-shell-cycle-session-mode)))

(defun agent-shell-workspace-sidebar-interrupt ()
  "Interrupt the agent of the shell at point."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (with-current-buffer (agent-shell-workspace--at-point)
    (agent-shell-interrupt)))

(defun agent-shell-workspace-sidebar-rename ()
  "Rename the shell at point, but keep its agent prefix."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (let* ((buffer (agent-shell-workspace--at-point))
         (old (agent-shell-workspace--short-name buffer))
         (new (read-string (format "Rename '%s' to: " old) old)))
    (when (string-blank-p new)
      (user-error "The name cannot be empty"))
    (with-current-buffer buffer
      (rename-buffer (concat (string-remove-suffix old (buffer-name)) new) t))
    (agent-shell-workspace-sidebar-refresh)))

;;; Tiling commands

(defun agent-shell-workspace-tile-toggle ()
  "Tile all shells, or show only the shell at point if shells are tiled."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (let ((shells (agent-shell-workspace--buffers)))
    (cond
     ((cdr (agent-shell-workspace--shown))
      (agent-shell-workspace--tile (list (agent-shell-workspace--at-point))))
     ((cdr shells)
      (when (length> shells agent-shell-workspace--max-tiles)
        (message "Only the first %d shells are tiled"
                 agent-shell-workspace--max-tiles))
      (agent-shell-workspace--tile
       (take agent-shell-workspace--max-tiles shells)))
     (t (user-error "Tiling needs at least two agent shells"))))
  (agent-shell-workspace-sidebar-refresh))

(defun agent-shell-workspace-tile-add ()
  "Show the shell at point next to the shells in the main area."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (let ((buffer (agent-shell-workspace--at-point))
        (shown (agent-shell-workspace--shown)))
    (cond
     ((memq buffer shown)
      (user-error (if agent-shell-workspace-quick-switch-mode
                      "Already shown; turn off quick switch to add another shell"
                    "Already shown; move to another shell to add it")))
     ((length= shown agent-shell-workspace--max-tiles)
      (user-error "At most %d shells can be tiled"
                  agent-shell-workspace--max-tiles)))
    (agent-shell-workspace--tile (append shown (list buffer)))
    (agent-shell-workspace-sidebar-refresh)))

(defun agent-shell-workspace-tile-remove ()
  "Remove the shell at point from the tiles."
  (interactive nil agent-shell-workspace-sidebar-mode)
  (let ((buffer (agent-shell-workspace--at-point))
        (shown (agent-shell-workspace--shown)))
    (unless (and (cdr shown) (memq buffer shown))
      (user-error "This shell is not tiled"))
    (agent-shell-workspace--tile (remq buffer shown))
    (agent-shell-workspace-sidebar-refresh)))

;;; Project tabs

(defun agent-shell-workspace--root (directory)
  "Return the root of the project of DIRECTORY, or DIRECTORY without one.
A worktree has its own root."
  (let ((project (project-current nil directory)))
    (file-name-as-directory
     (file-truename (if project (project-root project) directory)))))

(defun agent-shell-workspace--main-root (directory)
  "Return the root for DIRECTORY that all worktrees of its project share."
  (let* ((root (agent-shell-workspace--root directory))
         (top (locate-dominating-file root ".git"))
         (git (and top (expand-file-name ".git" top))))
    (or (when (and git (file-regular-p git))
          (with-temp-buffer
            (insert-file-contents git)
            ;; The .git file of a submodule does not match.
            (when (looking-at "gitdir: \\(.*?\\)\\(?:/\\.git\\)?/worktrees/[^/\n]+/?$")
              (let ((main (match-string 1)))
                (file-name-as-directory
                 (file-truename
                  (expand-file-name
                   (file-relative-name root top)
                   (if (file-name-absolute-p main)
                       (concat (file-remote-p root) main)
                     (expand-file-name main top)))))))))
        root)))

(defun agent-shell-workspace--directory ()
  "Return the directory of the shell at point or in the selected window.
Return nil on a line of the sidebar without a shell."
  (with-current-buffer (window-buffer)
    (if (derived-mode-p 'agent-shell-workspace-sidebar-mode)
        (when-let* ((buffer (agent-shell-workspace--buffer-at (point)))
                    ((buffer-live-p buffer)))
          (buffer-local-value 'default-directory buffer))
      default-directory)))

(defun agent-shell-workspace--shows-project-p (tab project)
  "Return non-nil if the current buffer of TAB is in PROJECT.
TAB must have no project of its own, and must not be the Agents tab."
  (when-let* (((not (alist-get 'agent-shell-workspace-project tab)))
              ((not (equal (alist-get 'name tab)
                           agent-shell-workspace--tab-name)))
              (buffer (if (eq (car tab) 'current-tab)
                          (window-buffer)
                        (seq-find (lambda (buffer)
                                    (and (buffer-live-p buffer)
                                         (not (string-prefix-p
                                               " " (buffer-name buffer)))))
                                  (alist-get 'wc-bl tab))))
              (directory (buffer-local-value 'default-directory buffer))
              ;; Do not connect to the hosts of other tabs.
              ((equal (file-remote-p directory) (file-remote-p project))))
    (equal (agent-shell-workspace--main-root directory) project)))

(defun agent-shell-workspace--select-project-tab (directory)
  "Go to the tab of the project of DIRECTORY, or make one."
  (agent-shell-workspace--leave-frame)
  (let* ((project (agent-shell-workspace--main-root directory))
         (tabs (tab-bar-tabs))
         (tab (or (seq-find (lambda (tab)
                              (equal (alist-get 'agent-shell-workspace-project
                                                tab)
                                     project))
                            tabs)
                  (seq-find (lambda (tab)
                              (agent-shell-workspace--shows-project-p
                               tab project))
                            tabs))))
    (if tab
        (tab-bar-select-tab (1+ (seq-position tabs tab #'eq)))
      (tab-bar-new-tab)
      (dired project))
    (setf (alist-get 'agent-shell-workspace-project
                     (cdr (tab-bar--current-tab-find)))
          project)))

;;;###autoload
(defun agent-shell-workspace-open-project ()
  "Go to the project tab of the shell at point or in the selected window.
If no window there shows a buffer from the checkout of the shell, which
can be a worktree, open the directory of that checkout."
  (interactive)
  (let* ((directory (or (agent-shell-workspace--directory)
                        (user-error "No agent shell on this line")))
         (root (agent-shell-workspace--root directory)))
    (agent-shell-workspace--select-project-tab directory)
    (unless (seq-some (lambda (window)
                        (equal (agent-shell-workspace--root
                                (buffer-local-value 'default-directory
                                                    (window-buffer window)))
                               root))
                      (window-list))
      (dired root))))

;;; A frame of its own

(defun agent-shell-workspace--frame ()
  "Return the frame that was made for the Agents tab, or nil."
  (seq-find (lambda (frame) (frame-parameter frame 'agent-shell-workspace))
            (frame-list)))

(defun agent-shell-workspace--leave-frame ()
  "Go from the Agents tab in its own frame to the frame used last.
Return nil if the Agents tab is not in its own frame, or if there is no
other frame."
  (when-let* (((agent-shell-workspace--in-tab-p))
              ((eq (selected-frame) (agent-shell-workspace--frame)))
              (frames (seq-remove
                       (lambda (frame)
                         (or (eq frame (selected-frame))
                             (frame-parameter frame 'parent-frame)
                             ;; The frame that a daemon starts with.
                             (equal (terminal-name frame) "initial_terminal")))
                       (frame-list))))
    (select-frame-set-input-focus
     (car (sort frames
                :key (lambda (frame)
                       (window-use-time (frame-selected-window frame)))
                :reverse t)))
    t))

;;; Isolation: other buffers do not open in the Agents tab

(defun agent-shell-workspace--in-tab-p ()
  "Return non-nil if the Agents tab is current."
  (equal (alist-get 'name (tab-bar--current-tab))
         agent-shell-workspace--tab-name))

(defun agent-shell-workspace--foreign-p (buffer-or-name &rest _)
  "Return non-nil if BUFFER-OR-NAME must not open in the current tab.
Buffers that belong to a prompt or a popup may open: their names start
with a space, or a minibuffer is active."
  (and (agent-shell-workspace--in-tab-p)
       (not (active-minibuffer-window))
       (let ((buffer (get-buffer buffer-or-name)))
         (not (or (string-prefix-p " " (if buffer
                                           (buffer-name buffer)
                                         buffer-or-name))
                  (and buffer
                       (with-current-buffer buffer
                         (or (derived-mode-p
                              'agent-shell-mode
                              'agent-shell-viewport-view-mode
                              'agent-shell-viewport-edit-mode
                              'agent-shell-diff-mode
                              'agent-shell-workspace-sidebar-mode)
                             (string-match-p "\\*agent-shell.*\\(traffic\\|log\\)"
                                             (buffer-name))))))))))

(defun agent-shell-workspace--leave ()
  "Go to the tab or the frame used before the Agents tab."
  (or (agent-shell-workspace--leave-frame)
      (tab-bar-switch-to-recent-tab)))

(defun agent-shell-workspace--leave-to-project (&rest _)
  "Go to the project tab of the shell at point or in the selected window.
Without a shell, go to the tab used before the Agents tab.
Return nil, so that as a display action it lets the next one run."
  (if-let* ((directory (agent-shell-workspace--directory)))
      (agent-shell-workspace--select-project-tab directory)
    (agent-shell-workspace--leave))
  nil)

(defun agent-shell-workspace--before-switch-to-buffer (buffer-or-name &rest _)
  "Leave the Agents tab if BUFFER-OR-NAME must not open in it."
  (when (and buffer-or-name
             (agent-shell-workspace--foreign-p buffer-or-name))
    (agent-shell-workspace--leave-to-project)))

(defun agent-shell-workspace--isolate ()
  "Keep other buffers out of the Agents tab."
  (add-to-list 'display-buffer-alist
               '(agent-shell-workspace--foreign-p
                 (agent-shell-workspace--leave-to-project)))
  (advice-add 'switch-to-buffer :before
              #'agent-shell-workspace--before-switch-to-buffer))

;;; Position: the Agents tab is the first tab

(defun agent-shell-workspace--pin-tab (&rest _)
  "Make the Agents tab the first tab of every frame that has one."
  (dolist (frame (frame-list))
    (let* ((tabs (frame-parameter frame 'tabs))
           (agents (seq-find (lambda (tab)
                               (equal (alist-get 'name tab)
                                      agent-shell-workspace--tab-name))
                             tabs)))
      (when (and agents (not (eq agents (car tabs))))
        (tab-bar-tabs-set (cons agents (remq agents tabs)) frame)
        (force-mode-line-update t)))))

(defun agent-shell-workspace--keep-first ()
  "Keep the Agents tab first when tabs are opened, moved or restored."
  (agent-shell-workspace--pin-tab)
  (dolist (command '(tab-bar-new-tab-to
                     tab-bar-move-tab-to
                     tab-bar-move-tab-to-frame
                     tab-bar-undo-close-tab))
    (advice-add command :after #'agent-shell-workspace--pin-tab)))

;;; Toggle

;;;###autoload
(defun agent-shell-workspace-toggle ()
  "Go to the sidebar in the Agents tab, or back to the previous tab.
If the Agents tab has its own frame, go to that frame, or back."
  (interactive)
  (if (agent-shell-workspace--in-tab-p)
      (agent-shell-workspace--leave)
    (when-let* ((frame (agent-shell-workspace--frame)))
      (select-frame-set-input-focus frame))
    (if-let* ((index (tab-bar--tab-index-by-name
                      agent-shell-workspace--tab-name)))
        (tab-bar-select-tab (1+ index))
      (tab-bar-new-tab)
      (agent-shell-workspace--fill-tab))
    (agent-shell-workspace--open-sidebar)))

(defun agent-shell-workspace--fill-tab ()
  "Make the current tab the Agents tab and show a shell in it."
  (tab-bar-rename-tab agent-shell-workspace--tab-name)
  (agent-shell-workspace--keep-first)
  (agent-shell-workspace--isolate)
  (if-let* ((shells (agent-shell-buffers)))
      (switch-to-buffer (car shells))
    (let ((agent-shell-display-action '(agent-shell-workspace-display-tile)))
      (agent-shell))))

;;;###autoload
(defun agent-shell-workspace-toggle-frame ()
  "Go to the Agents tab in a frame of its own, or back.
Make the frame if there is none.  If this frame has the Agents tab, the
tab moves to the new frame with its tiles."
  (interactive)
  (if (agent-shell-workspace--frame)
      (agent-shell-workspace-toggle)
    (let (shown)
      (when-let* ((index (tab-bar--tab-index-by-name
                          agent-shell-workspace--tab-name)))
        (tab-bar-select-tab (1+ index))
        (setq shown (agent-shell-workspace--shown))
        (tab-bar-close-tab))
      (select-frame-set-input-focus
       (make-frame '((agent-shell-workspace . t))))
      (agent-shell-workspace--fill-tab)
      (when shown
        (agent-shell-workspace--tile shown))
      (agent-shell-workspace--open-sidebar))))

(provide 'agent-shell-workspace)

;;; agent-shell-workspace.el ends here
