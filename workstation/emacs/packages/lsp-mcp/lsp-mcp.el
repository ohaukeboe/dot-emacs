;;; lsp-mcp.el --- LSP MCP server for Emacs -*- lexical-binding: t; -*-

;; Author: Oskar Haukebøe
;; Version: 0.1.0
;; Package-Requires: ((emacs "30.1") (lsp-mode "9.0") (mcp-server-lib "0.1"))
;; Emacs 30.1 for `derived-mode-all-parents', which `lsp-mcp-enabled-mode-p'
;; walks to find the mode whose hook starts a server.

;;; Commentary:
;; Exposes lsp-mode functionality as MCP tools so LLM agents can use the
;; same LSP capabilities configured in Emacs: go-to-definition, references,
;; hover, diagnostics, and symbol search.
;;
;; It also owns the life of the servers agents cause to start, for the tools
;; here and for the format-after-edit hook (workstation/agents/format-on-edit.el):
;;
;; - `lsp-mcp-project-root' decides which directory a file's server belongs
;;   to: the checkout top bounds it, the user's own lsp-mode session folder
;;   inside the checkout wins, then a `project-vc-extra-root-markers' marker.
;;   The user and the agents therefore land on the same server, and a
;;   worktree never shares one with the checkout its directory lies in.
;; - `lsp-mcp-start-server' is the only place that starts a server for an
;;   agent.  It starts nothing when the project already has one, ready or
;;   starting, or when an earlier start failed.
;; - A server started that way is stopped again once no agent has used it for
;;   `lsp-mcp-idle-shutdown-seconds', or when its checkout is gone.  Servers
;;   the user started are never stopped.
;;
;; See specs/023-single-lsp-per-project.

;;; Code:

(require 'lsp-mode)
(require 'mcp-server-lib)

(defconst lsp-mcp--server-id "lsp-mcp")

(defgroup lsp-mcp nil
  "Language servers for LLM agents, through MCP."
  :group 'lsp-mode
  :prefix "lsp-mcp-")

(defcustom lsp-mcp-idle-shutdown-seconds 900
  "Seconds after which an unused agent-started server is stopped.
Counted from the last MCP tool call or format-after-edit job that used the
server.  nil disables idle shutdown; a server whose checkout is gone is
stopped all the same."
  :type '(choice (const :tag "Never" nil) natnum)
  :group 'lsp-mcp)

(defcustom lsp-mcp-idle-check-interval 60
  "Seconds between two checks for agent-started servers to stop."
  :type 'natnum
  :group 'lsp-mcp)

(defconst lsp-mcp--symbol-kind-names
  '((1 . "File") (2 . "Module") (3 . "Namespace") (4 . "Package")
    (5 . "Class") (6 . "Method") (7 . "Property") (8 . "Field")
    (9 . "Constructor") (10 . "Enum") (11 . "Interface") (12 . "Function")
    (13 . "Variable") (14 . "Constant") (15 . "String") (16 . "Number")
    (17 . "Boolean") (18 . "Array") (19 . "Object") (20 . "Key")
    (21 . "Null") (22 . "EnumMember") (23 . "Struct") (24 . "Event")
    (25 . "Operator") (26 . "TypeParameter")))

(defconst lsp-mcp--diagnostic-severity-names
  '((1 . "error") (2 . "warning") (3 . "information") (4 . "hint")))

;;; LSP-enabled modes

(defun lsp-mcp-enabled-mode-p (&optional mode)
  "Return the LSP client MODE starts, or nil if MODE is not LSP-enabled.
MODE defaults to the current buffer's `major-mode'.  MODE is LSP-enabled
when its hook, or the hook of a mode it derives from, contains `lsp' or
`lsp-deferred' (returns `lsp-mode') or `eglot-ensure' (returns `eglot').
The nearest mode with such a hook decides."
  (cl-some (lambda (m)
             (let* ((hook (intern (format "%s-hook" m)))
                    (fns (and (boundp hook) (default-value hook))))
               (cond ((or (memq 'lsp fns) (memq 'lsp-deferred fns)) 'lsp-mode)
                     ((memq 'eglot-ensure fns) 'eglot))))
           (derived-mode-all-parents (or mode major-mode))))

;;; Projects
;;
;; A checkout is a main checkout or a worktree.  A submodule belongs to the
;; checkout around it, as with `project-vc-merge-submodules'.

(defvar project-vc-extra-root-markers)

(defun lsp-mcp--dir (dir)
  "DIR as an absolute directory name without a trailing slash."
  (directory-file-name (expand-file-name dir)))

(defun lsp-mcp--inside-p (name dir)
  "Non-nil when NAME is DIR or lies under it.  Both are absolute names."
  (let ((name (lsp-mcp--dir name))
        (dir (lsp-mcp--dir dir)))
    (or (string= name dir)
        (string-prefix-p (file-name-as-directory dir) name))))

(defun lsp-mcp--checkout-here-p (dir)
  "Non-nil when DIR is the top of a main checkout or of a worktree.
A `.git' directory marks a main checkout.  A `.git' file marks a worktree
when it points into a `worktrees' directory, and a submodule otherwise."
  (let ((git (expand-file-name ".git" dir)))
    (cond ((file-directory-p git) t)
          ((file-regular-p git)
           (ignore-errors
             (with-temp-buffer
               (insert-file-contents git nil 0 4096)
               (looking-at-p "gitdir:.*/worktrees/[^/\n]+/?$")))))))

(defun lsp-mcp--checkout-top (file)
  "The top directory of the checkout FILE is in, or nil.
Looks only at the file system: no subprocess, and nothing for remote files."
  (let ((file (expand-file-name file)))
    (unless (file-remote-p file)
      (when-let* ((dir (locate-dominating-file (file-name-directory file)
                                               #'lsp-mcp--checkout-here-p)))
        (lsp-mcp--dir dir)))))

(defun lsp-mcp--session-root (file top)
  "The longest lsp-mode session folder holding FILE inside checkout TOP."
  (let (best)
    (dolist (folder (lsp-session-folders (lsp-session)))
      (let ((dir (lsp-mcp--dir folder)))
        (when (and (lsp-mcp--inside-p dir top)
                   (lsp-mcp--inside-p file dir)
                   (or (null best) (> (length dir) (length best))))
          (setq best dir))))
    best))

(defun lsp-mcp--marker-root (file top)
  "The nearest directory above FILE, inside TOP, holding a project marker.
The markers are those of `project-vc-extra-root-markers'."
  (when-let* ((markers (bound-and-true-p project-vc-extra-root-markers))
              (dir (locate-dominating-file
                    (file-name-directory file)
                    (lambda (dir)
                      (seq-some (lambda (marker)
                                  (file-expand-wildcards
                                   (expand-file-name marker dir)))
                                markers))))
              (dir (lsp-mcp--dir dir)))
    (and (lsp-mcp--inside-p dir top) dir)))

(defun lsp-mcp-project-root (file)
  "The directory FILE's language servers belong to, or nil.
nil when FILE is in no checkout; no server is started for such a file.
Otherwise, in this order: the longest lsp-mode session folder that holds
FILE and lies inside FILE's checkout, which is the root the user already
picked; the nearest directory inside the checkout holding a marker from
`project-vc-extra-root-markers'; the checkout top.  The result has no
trailing slash and never lies outside the checkout.  Never prompts."
  (let ((file (expand-file-name file)))
    (when-let* ((top (lsp-mcp--checkout-top file)))
      (or (lsp-mcp--session-root file top)
          (lsp-mcp--marker-root file top)
          top))))

(defun lsp-mcp--filter-session-folder (orig session file-name)
  "Call ORIG with SESSION and FILE-NAME, dropping a folder of another checkout.
Around advice for `lsp-find-session-folder'.  A worktree usually lies
inside the main checkout's directory, so without this a file of the
worktree would attach to the main checkout's servers."
  (let ((folder (funcall orig session file-name)))
    (if (and folder
             (when-let* ((top (ignore-errors (lsp-mcp--checkout-top file-name))))
               (not (lsp-mcp--inside-p folder top))))
        nil
      folder)))

;; Always on once the package is loaded, not only while an agent session has
;; the tools registered: it is the user's own file opens that need it.
(advice-add 'lsp-find-session-folder :around #'lsp-mcp--filter-session-folder)

(defun lsp-mcp--session-folder (root)
  "The lsp-mode session folder equal to ROOT, as the session spells it."
  (seq-find (lambda (folder) (string= (lsp-mcp--dir folder) root))
            (lsp-session-folders (lsp-session))))

(defun lsp-mcp--all-workspaces ()
  "Every lsp-mode workspace of the session."
  (let (all)
    (maphash (lambda (_folder workspaces)
               (dolist (ws workspaces) (cl-pushnew ws all :test #'eq)))
             (lsp-session-folder->servers (lsp-session)))
    all))

(defun lsp-mcp--root-workspaces (root)
  "The lsp-mode workspaces serving folder ROOT."
  (let (found)
    (maphash (lambda (folder workspaces)
               (when (string= (lsp-mcp--dir folder) root)
                 (dolist (ws workspaces) (cl-pushnew ws found :test #'eq))))
             (lsp-session-folder->servers (lsp-session)))
    (nreverse found)))

;;; Helpers

;; mcp-server-lib has no async tools: a tool holds Emacs until it returns.
;; So tools never wait for a server to start, and requests time out fast.

(defconst lsp-mcp--response-timeout 3
  "Seconds a tool waits for an LSP response; binds `lsp-response-timeout'.")

(defvar-local lsp-mcp--own-buffer nil
  "Non-nil in a buffer lsp-mcp opened itself, where it may start a server.")
(put 'lsp-mcp--own-buffer 'permanent-local t)

(defun lsp-mcp--workspaces-ready-p ()
  "Return non-nil when all workspaces for current buffer are initialized."
  (when-let ((workspaces (and (bound-and-true-p lsp-mode) (lsp-workspaces))))
    (cl-every (lambda (ws) (eq (lsp--workspace-status ws) 'initialized))
              workspaces)))

;;; Agent-started servers
;;
;; A server `lsp-mcp-start-server' created is recorded here, with when an
;; agent last used it.  Only recorded servers are ever stopped for idleness.

(defvar lsp-mcp--agent-servers (make-hash-table :test #'eq :weakness 'key)
  "Servers started for an agent: lsp-mode workspace or eglot server to plist.
The plist holds :last-used (a float time), :root (the project root),
:client (`lsp-mode' or `eglot'), :agent-root (non-nil when the start also
added the root to the lsp-mode session) and :owned (nil when the start only
attached the root to a multi-root server that was already running).")

(defvar lsp-mcp--reap-timer nil
  "Timer of the idle check; runs only while a server is recorded.")

(declare-function eglot-current-server "eglot")
(declare-function eglot-shutdown "eglot")
(declare-function eglot--managed-buffers "eglot")
(declare-function eglot--project "eglot")
(declare-function eglot--guess-contact "eglot")
(declare-function eglot--connect "eglot")
(declare-function eglot--maybe-activate-editing-mode "eglot")
(declare-function jsonrpc-running-p "jsonrpc")
(declare-function project-root "project")
(defvar eglot-sync-connect)
(defvar eglot-connect-timeout)

(defun lsp-mcp--record (server root client agent-root owned)
  "Record SERVER as started for an agent, and keep the idle check running."
  (puthash server
           (list :last-used (float-time) :root root :client client
                 :agent-root agent-root :owned owned)
           lsp-mcp--agent-servers)
  (unless (timerp lsp-mcp--reap-timer)
    (setq lsp-mcp--reap-timer
          (run-at-time lsp-mcp-idle-check-interval lsp-mcp-idle-check-interval
                       #'lsp-mcp--reap-safely))))

(defun lsp-mcp--buffer-servers ()
  "The servers attached to the current buffer, of either client."
  (append (and (bound-and-true-p lsp-mode) (lsp-workspaces))
          (when-let* (((bound-and-true-p eglot--managed-mode))
                      (server (ignore-errors (eglot-current-server))))
            (list server))))

(defun lsp-mcp--touch-server (server)
  "Mark SERVER as used now, if it was started for an agent."
  (when-let* ((record (gethash server lsp-mcp--agent-servers)))
    (plist-put record :last-used (float-time))))

(defun lsp-mcp-touch ()
  "Mark the current buffer's servers as used by an agent now.
Does nothing for a server that was not started for an agent."
  (mapc #'lsp-mcp--touch-server (lsp-mcp--buffer-servers)))

(defun lsp-mcp--agent-buffer-p (buffer)
  "Non-nil when BUFFER is only there for an agent.
That is a buffer lsp-mcp opened which is not displayed and holds no unsaved
changes.  A buffer the user is looking at or has edited is theirs."
  (and (buffer-live-p buffer)
       (buffer-local-value 'lsp-mcp--own-buffer buffer)
       (not (buffer-modified-p buffer))
       (not (get-buffer-window-list buffer nil t))))

(defun lsp-mcp--server-buffers (server)
  "The live buffers attached to SERVER."
  (seq-filter #'buffer-live-p
              (if (lsp--workspace-p server)
                  (lsp--workspace-buffers server)
                (and (fboundp 'eglot--managed-buffers)
                     (eglot--managed-buffers server)))))

(defun lsp-mcp--server-live-p (server)
  "Non-nil while SERVER is still known to its client."
  (if (lsp--workspace-p server)
      (memq server (lsp-mcp--all-workspaces))
    (and (fboundp 'jsonrpc-running-p)
         (ignore-errors (jsonrpc-running-p server)))))

(defmacro lsp-mcp--unattended (&rest body)
  "Run BODY so that any yes-or-no question gets a \"no\"."
  (declare (indent 0) (debug t))
  `(cl-letf (((symbol-function 'y-or-n-p) #'ignore)
             ((symbol-function 'yes-or-no-p) #'ignore))
     ,@body))

(defun lsp-mcp--retire (server record)
  "Stop SERVER, recorded as RECORD, and forget what the agent left behind.
Buffers lsp-mcp opened for it are killed.  A root the agent added to the
lsp-mode session is removed once SERVER was the last one there.  A
multi-root server that still serves other folders only loses the folder,
and a server that was already running before the agent came is left alone."
  (remhash server lsp-mcp--agent-servers)
  (lsp-mcp--unattended
    (let ((kill-buffer-query-functions nil)
          ;; Closing the last buffer must not be what stops the server: the
          ;; code below decides that.
          (lsp-keep-workspace-alive t))
      (dolist (buffer (lsp-mcp--server-buffers server))
        (when (lsp-mcp--agent-buffer-p buffer)
          (kill-buffer buffer))))
    (if (not (lsp--workspace-p server))
        (when (fboundp 'eglot-shutdown)
          (eglot-shutdown server))
      (let* ((root (plist-get record :root))
             (folder (lsp-mcp--session-folder root))
             (others (remq server (lsp-mcp--root-workspaces root)))
             (shared (seq-some
                      (lambda (other-root)
                        (and (not (string= (lsp-mcp--dir other-root) root))
                             (memq server
                                   (lsp-mcp--root-workspaces
                                    (lsp-mcp--dir other-root)))))
                      (hash-table-keys
                       (lsp-session-folder->servers (lsp-session)))))
             (owned (plist-get record :owned)))
        (cond
         ;; Running before the agent came and now serving only this root:
         ;; not the agent's to stop.
         ((and (not owned) (not shared)) nil)
         ;; Also stops SERVER, unless it serves other folders too.
         ((and (plist-get record :agent-root) folder (null others))
          (lsp-workspace-folders-remove folder))
         ((and owned (not shared))
          (lsp-workspace-shutdown server)))))))

(defun lsp-mcp--reap ()
  "Stop the agent-started servers nobody needs any more.
A server goes when its project directory is gone, or when no agent has used
it for `lsp-mcp-idle-shutdown-seconds' and every buffer attached to it is
one lsp-mcp opened that the user neither displays nor has edited.  The
timer stops itself once no server is recorded."
  (let ((now (float-time))
        due)
    (maphash
     (lambda (server record)
       (cond
        ((not (lsp-mcp--server-live-p server))
         (push (cons server nil) due))
        ((or (not (file-directory-p (plist-get record :root)))
             (and lsp-mcp-idle-shutdown-seconds
                  (> (- now (plist-get record :last-used))
                     lsp-mcp-idle-shutdown-seconds)
                  (seq-every-p #'lsp-mcp--agent-buffer-p
                               (lsp-mcp--server-buffers server))))
         (push (cons server record) due))))
     lsp-mcp--agent-servers)
    (pcase-dolist (`(,server . ,record) due)
      (if record
          (lsp-mcp--retire server record)
        (remhash server lsp-mcp--agent-servers))))
  (when (and (zerop (hash-table-count lsp-mcp--agent-servers))
             (timerp lsp-mcp--reap-timer))
    (cancel-timer lsp-mcp--reap-timer)
    (setq lsp-mcp--reap-timer nil)))

(defun lsp-mcp--reap-safely ()
  "Run `lsp-mcp--reap' from a timer; an error is logged, not signalled."
  (condition-case err
      (lsp-mcp--reap)
    (error (message "lsp-mcp: idle check failed: %S" err))))

;;; Starting servers

(defvar lsp-mcp--failed-starts (make-hash-table :test #'equal)
  "Why a start failed: (ROOT CLIENT MAJOR-MODE) to the reason.
While an entry is there, files of that mode in that project report the
reason instead of starting the server again.  A restart request clears the
project's entries.")

(defun lsp-mcp--start-failure (root client)
  "Why starting CLIENT's server for the current mode in ROOT failed, or nil."
  (gethash (list root client major-mode) lsp-mcp--failed-starts))

(defun lsp-mcp--clear-start-failures (root)
  "Forget every failed start in project ROOT; return non-nil if there was one."
  (let (keys)
    (maphash (lambda (key _reason)
               (when (equal (car key) root) (push key keys)))
             lsp-mcp--failed-starts)
    (dolist (key keys) (remhash key lsp-mcp--failed-starts))
    keys))

(defun lsp-mcp--start-lsp-mode (root)
  "Start lsp-mode in the current buffer for project ROOT; return `lsp-mode'.
lsp-mode is handed ROOT instead of guessing one, so it finds the server
the project already has, ready or starting, and attaches to it.  Any
question it asks gets a \"no\".  File watchers stay off: the server learns
that at initialization, and a later registration would ask about watching
a big repository from a process filter, where no binding here applies.
`lsp-deferred' never fires in a buffer nobody displays, hence the explicit
start.  A workspace this creates is recorded as agent-started."
  (let ((all (lsp-mcp--all-workspaces))
        (before (lsp-mcp--root-workspaces root))
        (known (lsp-mcp--session-folder root))
        (lsp-auto-guess-root t)
        (lsp-restart 'ignore)
        (lsp-enable-file-watchers nil))
    (lsp-mcp--unattended
      (cl-letf (((symbol-function 'lsp--suggest-project-root)
                 (lambda () root)))
        (lsp)))
    (dolist (ws (lsp-mcp--root-workspaces root))
      (unless (memq ws before)
        (lsp-mcp--record ws root 'lsp-mode (not known) (not (memq ws all))))))
  (bound-and-true-p lsp-mode))

(defvar lsp-mcp--pending-eglot (make-hash-table :test #'equal)
  "Eglot connections in flight: (ROOT . MAJOR-MODE) to t.
Eglot lists a server only once it has answered `initialize', so until then
this is what stops a second file of the project from starting another.")

(defun lsp-mcp--start-eglot (root)
  "Start or attach to an eglot server for the current buffer in ROOT.
Return non-nil when the buffer has a server or one is on its way."
  (let ((key (cons root major-mode)))
    (cond
     ((not (and (fboundp 'eglot-current-server)
                (fboundp 'eglot--guess-contact)
                (fboundp 'eglot--connect)))
      nil)
     ((eglot-current-server)
      (when (fboundp 'eglot--maybe-activate-editing-mode)
        (eglot--maybe-activate-editing-mode))
      t)
     ((gethash key lsp-mcp--pending-eglot) t)
     (t
      (puthash key t lsp-mcp--pending-eglot)
      ;; A connection that never completes must not block the project forever.
      (run-at-time (or (bound-and-true-p eglot-connect-timeout) 30) nil
                   (lambda () (remhash key lsp-mcp--pending-eglot)))
      (condition-case err
          ;; The default is to block for a few seconds on the connection.
          (let ((eglot-sync-connect nil))
            (apply #'eglot--connect (eglot--guess-contact))
            t)
        (error
         (remhash key lsp-mcp--pending-eglot)
         (signal (car err) (cdr err))))))))

(defun lsp-mcp--eglot-connected (server)
  "Note that eglot SERVER is up: its pending starts are over.
On `eglot-connect-hook'.  A server lsp-mcp was waiting for is recorded as
agent-started."
  (when-let* ((root (ignore-errors
                      (lsp-mcp--dir (project-root (eglot--project server))))))
    (let (keys)
      (maphash (lambda (key _)
                 (when (or (lsp-mcp--inside-p (car key) root)
                           (lsp-mcp--inside-p root (car key)))
                   (push key keys)))
               lsp-mcp--pending-eglot)
      (when keys
        (dolist (key keys) (remhash key lsp-mcp--pending-eglot))
        (lsp-mcp--record server root 'eglot nil t)))))

(add-hook 'eglot-connect-hook #'lsp-mcp--eglot-connected)

(defun lsp-mcp-start-server (&optional client)
  "Start, or attach to, the language server for the current buffer.
CLIENT is `lsp-mode' or `eglot' and defaults to what the buffer's mode
uses (`lsp-mcp-enabled-mode-p').  Never waits for the server and never
prompts.  Return non-nil when the buffer has a server or one is starting
for its project.

Nothing is started, and nil returned, when the file is in no checkout
(`lsp-mcp-project-root'), when its mode is not LSP-enabled, or when an
earlier start for this mode in this project failed.  A failure here is
remembered the same way and logged, not signalled.  The MCP tools and the
format-after-edit hook both start servers only through this function."
  (when-let* ((file buffer-file-name)
              (root (lsp-mcp-project-root file))
              (client (or client (lsp-mcp-enabled-mode-p))))
    (unless (lsp-mcp--start-failure root client)
      (let ((failure
             (condition-case err
                 (unless (pcase client
                           ('lsp-mode (lsp-mcp--start-lsp-mode root))
                           ('eglot (lsp-mcp--start-eglot root)))
                   "no language server could be started for it")
               (error (format "%S" err)))))
        (when failure
          (puthash (list root client major-mode) failure lsp-mcp--failed-starts)
          (message "lsp-mcp: starting a server in %s failed: %s"
                   (buffer-name) failure))
        (not failure)))))

(defun lsp-mcp--start-server (buf)
  "Start lsp-mode in BUF unless it is dead or already has it.
Run from a timer; `lsp-mcp-start-server' keeps a failure from escaping."
  (when (buffer-live-p buf)
    (with-current-buffer buf
      (unless (bound-and-true-p lsp-mode)
        (lsp-mcp-start-server 'lsp-mode)))))

(defun lsp-mcp--ensure-lsp-buffer (file-path)
  "Return a buffer visiting FILE-PATH with an initialized lsp-mode server.
Never waits for a server.  Throws an MCP tool error if the file is
missing, its mode is not an LSP-enabled mode using lsp-mode, the user
already had it open without lsp-mode, it is in no checkout, or a server
start for its mode failed in its project.  If the server is not ready yet,
schedules its start (only in a buffer lsp-mcp opened) and throws an error
asking the agent to retry.  An unmodified buffer is first reverted if the
file changed on disk, say through sed."
  (unless (file-exists-p file-path)
    (mcp-server-lib-tool-throw (format "File not found: %s" file-path)))
  (let* ((abs (expand-file-name file-path))
         (existing (find-buffer-visiting abs))
         ;; Nobody is there to approve unsafe file-local variables.
         (enable-local-variables :safe)
         (buf (or existing
                  (with-current-buffer (find-file-noselect abs)
                    (setq lsp-mcp--own-buffer t)
                    (current-buffer)))))
    (with-current-buffer buf
      (unless (or (buffer-modified-p) (verify-visited-file-modtime))
        (revert-buffer :ignore-auto :noconfirm :preserve-modes))
      (let ((root (lsp-mcp-project-root abs)))
        (cond
         ((lsp-mcp--workspaces-ready-p)
          (lsp-mcp-touch)
          buf)
         ((or (not (eq (lsp-mcp-enabled-mode-p) 'lsp-mode))
              (and (not lsp-mcp--own-buffer)
                   (not (bound-and-true-p lsp-mode))))
          (mcp-server-lib-tool-throw
           (format "lsp-mode is not active in %s (major-mode: %s)"
                   file-path major-mode)))
         ((not root)
          (mcp-server-lib-tool-throw
           (format "No language server for %s: it is not inside a repository."
                   file-path)))
         ((and (lsp-mcp--start-failure root 'lsp-mode)
               (not (bound-and-true-p lsp-mode)))
          (mcp-server-lib-tool-throw
           (format (concat "lsp-mode is not active in %s: %s.  Once the server "
                           "is installed, call lsp-restart-workspace for it.")
                   file-path (lsp-mcp--start-failure root 'lsp-mode))))
         (t
          (unless (bound-and-true-p lsp-mode)
            (run-at-time 0 nil #'lsp-mcp--start-server buf))
          (mcp-server-lib-tool-throw
           (format "LSP server for %s is starting; retry in a few seconds."
                   file-path))))))))

(defun lsp-mcp--timeout-error-p (err)
  "Return non-nil if ERR is lsp-mode giving up waiting for a response."
  (or (eq (car err) 'lsp-timed-out-error)
      (string-prefix-p "Timeout while waiting for response"
                       (error-message-string err))))

(defmacro lsp-mcp--with-tool-handling (&rest body)
  "Run tool BODY with a short LSP timeout, turning errors into tool errors.
Tool errors pass through unchanged, a timed-out request asks the agent to
retry, and any other error is reported with its data."
  (declare (indent 0) (debug t))
  `(condition-case err
       (let ((lsp-response-timeout lsp-mcp--response-timeout))
         ,@body)
     (mcp-server-lib-tool-error (signal (car err) (cdr err)))
     (error
      (mcp-server-lib-tool-throw
       (if (lsp-mcp--timeout-error-p err)
           "LSP request timed out; retry"
         (format "Error: %S" err))))))

(defun lsp-mcp--position-params (file-path line column)
  "LSP TextDocumentPositionParams for FILE-PATH at LINE (1-indexed) COLUMN (0-indexed)."
  (list :textDocument (list :uri (lsp--path-to-uri (expand-file-name file-path)))
        :position (list :line (1- line) :character column)))

(defun lsp-mcp--location-to-alist (loc)
  "Convert LSP Location LOC (plist or hash-table) to an alist."
  (let* ((uri (lsp-get loc :uri))
         (start (lsp-get (lsp-get loc :range) :start)))
    `((file . ,(lsp--uri-to-path uri))
      (line . ,(1+ (lsp-get start :line)))
      (column . ,(lsp-get start :character)))))

(defun lsp-mcp--location-link-to-alist (loc-link)
  "Convert LSP LocationLink LOC-LINK (plist or hash-table) to an alist."
  (let* ((uri (lsp-get loc-link :targetUri))
         (start (lsp-get (lsp-get loc-link :targetRange) :start)))
    `((file . ,(lsp--uri-to-path uri))
      (line . ,(1+ (lsp-get start :line)))
      (column . ,(lsp-get start :character)))))

(defun lsp-mcp--location-p (obj)
  "Return non-nil if OBJ is a Location (has :uri), else nil for LocationLink."
  (lsp-get obj :uri))

(defun lsp-mcp--normalize-locations (response)
  "Convert a definition/references RESPONSE to a list of location alists.
Handles: null, single Location, Location[], LocationLink[]."
  (cond
   ((null response) nil)
   ((vectorp response)
    (if (= (length response) 0)
        nil
      (let ((items (append response nil)))
        (if (lsp-mcp--location-p (car items))
            (mapcar #'lsp-mcp--location-to-alist items)
          (mapcar #'lsp-mcp--location-link-to-alist items)))))
   (t
    (if (lsp-mcp--location-p response)
        (list (lsp-mcp--location-to-alist response))
      (list (lsp-mcp--location-link-to-alist response))))))

(defun lsp-mcp--symbol-kind-name (kind)
  "Return string name for LSP SymbolKind integer KIND."
  (or (cdr (assq kind lsp-mcp--symbol-kind-names))
      (number-to-string kind)))

(defun lsp-mcp--any-lsp-buffer ()
  "Return the first buffer with lsp-mode active, or nil."
  (cl-find-if (lambda (buf)
                (with-current-buffer buf
                  (bound-and-true-p lsp-mode)))
              (buffer-list)))

(defun lsp-mcp--parse-int (val)
  "Parse VAL as an integer, accepting both string and number input."
  (if (stringp val) (string-to-number val) val))

;;; Tool handlers

(defun lsp-mcp--find-definitions (file line column)
  "Find definitions of the symbol at FILE LINE COLUMN via LSP.

MCP Parameters:
  file   - Absolute path to the file
  line   - Line number (1-indexed)
  column - Column number (0-indexed)"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file))
          (params (lsp-mcp--position-params file
                                            (lsp-mcp--parse-int line)
                                            (lsp-mcp--parse-int column))))
      (with-current-buffer buf
        (json-encode (lsp-mcp--normalize-locations
                      (lsp-request "textDocument/definition" params)))))))

(defun lsp-mcp--find-references (file line column)
  "Find all references to the symbol at FILE LINE COLUMN via LSP.

MCP Parameters:
  file   - Absolute path to the file
  line   - Line number (1-indexed)
  column - Column number (0-indexed)"
  (lsp-mcp--with-tool-handling
    (let* ((buf (lsp-mcp--ensure-lsp-buffer file))
           (params (append (lsp-mcp--position-params file
                                                     (lsp-mcp--parse-int line)
                                                     (lsp-mcp--parse-int column))
                           (list :context (list :includeDeclaration t)))))
      (with-current-buffer buf
        (json-encode (lsp-mcp--normalize-locations
                      (lsp-request "textDocument/references" params)))))))

(defun lsp-mcp--hover (file line column)
  "Get hover documentation for the symbol at FILE LINE COLUMN via LSP.

MCP Parameters:
  file   - Absolute path to the file
  line   - Line number (1-indexed)
  column - Column number (0-indexed)"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file))
          (params (lsp-mcp--position-params file
                                            (lsp-mcp--parse-int line)
                                            (lsp-mcp--parse-int column))))
      (with-current-buffer buf
        (let ((response (lsp-request "textDocument/hover" params)))
          (if (null response)
              ""
            (let ((contents (lsp-get response :contents)))
              (cond
               ((null contents) "")
               ((stringp contents) contents)
               ;; Array of MarkedString
               ((vectorp contents)
                (mapconcat (lambda (item)
                             (if (stringp item) item
                               (or (lsp-get item :value) "")))
                           (append contents nil)
                           "\n"))
               ;; MarkupContent { kind, value } as plist or hash
               (t (or (lsp-get contents :value)
                      (format "%s" contents)))))))))))

(defun lsp-mcp--get-diagnostics (file)
  "Get LSP diagnostics for FILE.

MCP Parameters:
  file - Absolute path to the file"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file)))
      (with-current-buffer buf
        (let* ((path (expand-file-name file))
               (diags (gethash path (lsp-diagnostics))))
          (if (null diags)
              "[]"
            (json-encode
             (mapcar (lambda (diag)
                       (let* ((start (lsp-get (lsp-get diag :range) :start))
                              (sev (lsp-get diag :severity))
                              (code (lsp-get diag :code)))
                         `((severity . ,(if sev
                                            (or (cdr (assq sev lsp-mcp--diagnostic-severity-names))
                                                (number-to-string sev))
                                          "unknown"))
                           (line . ,(1+ (lsp-get start :line)))
                           (column . ,(lsp-get start :character))
                           (message . ,(lsp-get diag :message))
                           ,@(when code `((code . ,code))))))
                     diags))))))))

(defun lsp-mcp--workspace-symbols (query)
  "Search workspace symbols matching QUERY via LSP.

MCP Parameters:
  query - Search string for symbol names (empty string returns all symbols)"
  (lsp-mcp--with-tool-handling
    (let ((any-buf (lsp-mcp--any-lsp-buffer)))
      (unless any-buf
        (mcp-server-lib-tool-throw "No active LSP buffers found"))
      (with-current-buffer any-buf
        (lsp-mcp-touch)
        (let ((response (lsp-request "workspace/symbol" (list :query query))))
          (if (or (null response) (= (length response) 0))
              "[]"
            (json-encode
             (mapcar (lambda (sym)
                       (let* ((loc (lsp-get sym :location))
                              (kind (lsp-get sym :kind))
                              (name (lsp-get sym :name))
                              (range (lsp-get loc :range)))
                         ;; loc can be a Location {uri, range} or just {uri} (WorkspaceSymbol)
                         (if range
                             (let* ((start (lsp-get range :start)))
                               `((name . ,name)
                                 (kind . ,(lsp-mcp--symbol-kind-name kind))
                                 (file . ,(lsp--uri-to-path (lsp-get loc :uri)))
                                 (line . ,(1+ (lsp-get start :line)))
                                 (column . ,(lsp-get start :character))))
                           `((name . ,name)
                             (kind . ,(lsp-mcp--symbol-kind-name kind))
                             (file . ,(lsp--uri-to-path (lsp-get loc :uri)))))))
                     (append response nil)))))))))

(defun lsp-mcp--document-symbols-flatten (syms &optional parent-name)
  "Flatten DocumentSymbol tree SYMS into a list of alists.
PARENT-NAME provides the breadcrumb prefix for nested symbols.
Parents appear before their children in the returned list."
  (let (result)
    (dolist (sym (append syms nil))
      (let* ((name (lsp-get sym :name))
             (kind (lsp-get sym :kind))
             (detail (or (lsp-get sym :detail) ""))
             (start (lsp-get (lsp-get sym :selectionRange) :start))
             (children (lsp-get sym :children))
             (full-name (if parent-name (concat parent-name "." name) name)))
        (push `((name . ,full-name)
                (kind . ,(lsp-mcp--symbol-kind-name kind))
                (line . ,(1+ (lsp-get start :line)))
                (column . ,(lsp-get start :character))
                ,@(when (and detail (not (string-empty-p detail)))
                    `((detail . ,detail))))
              result)
        (when (and children (> (length children) 0))
          (dolist (child (lsp-mcp--document-symbols-flatten
                          children full-name))
            (push child result)))))
    (nreverse result)))

(defun lsp-mcp--document-symbols (file)
  "Get all symbols defined in FILE via LSP.

MCP Parameters:
  file - Absolute path to the file"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file)))
      (with-current-buffer buf
        (let* ((params (list :textDocument
                             (list :uri (lsp--path-to-uri (expand-file-name file)))))
               (response (lsp-request "textDocument/documentSymbol" params)))
          (if (or (null response) (= (length response) 0))
              "[]"
            (let ((items (append response nil)))
              (json-encode
               (if (lsp-get (car items) :selectionRange)
                   ;; DocumentSymbol[] (hierarchical) — has selectionRange
                   (lsp-mcp--document-symbols-flatten items)
                 ;; SymbolInformation[] (flat) — has location
                 (mapcar (lambda (sym)
                           (let* ((loc (lsp-get sym :location))
                                  (start (lsp-get (lsp-get loc :range) :start))
                                  (kind (lsp-get sym :kind)))
                             `((name . ,(lsp-get sym :name))
                               (kind . ,(lsp-mcp--symbol-kind-name kind))
                               (line . ,(1+ (lsp-get start :line)))
                               (column . ,(lsp-get start :character)))))
                         items))))))))))

;;; New navigation tools

(defun lsp-mcp--find-implementations (file line column)
  "Find implementations of the interface/abstract symbol at FILE LINE COLUMN.

MCP Parameters:
  file   - Absolute path to the file
  line   - Line number (1-indexed)
  column - Column number (0-indexed)"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file))
          (params (lsp-mcp--position-params file
                                            (lsp-mcp--parse-int line)
                                            (lsp-mcp--parse-int column))))
      (with-current-buffer buf
        (json-encode (lsp-mcp--normalize-locations
                      (lsp-request "textDocument/implementation" params)))))))

(defun lsp-mcp--find-type-definition (file line column)
  "Find the type definition of the symbol at FILE LINE COLUMN.

MCP Parameters:
  file   - Absolute path to the file
  line   - Line number (1-indexed)
  column - Column number (0-indexed)"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file))
          (params (lsp-mcp--position-params file
                                            (lsp-mcp--parse-int line)
                                            (lsp-mcp--parse-int column))))
      (with-current-buffer buf
        (json-encode (lsp-mcp--normalize-locations
                      (lsp-request "textDocument/typeDefinition" params)))))))

(defun lsp-mcp--call-hierarchy-item-to-alist (item)
  "Convert a CallHierarchyItem ITEM to an alist."
  (let* ((uri  (lsp-get item :uri))
         (kind (lsp-get item :kind))
         (start (lsp-get (lsp-get item :range) :start)))
    `((name . ,(lsp-get item :name))
      (kind . ,(lsp-mcp--symbol-kind-name kind))
      (file . ,(lsp--uri-to-path uri))
      (line . ,(1+ (lsp-get start :line)))
      (column . ,(lsp-get start :character)))))

(defun lsp-mcp--call-hierarchy (file line column direction)
  "Get call hierarchy for the symbol at FILE LINE COLUMN.
DIRECTION is either \"incoming\" (callers) or \"outgoing\" (callees).

MCP Parameters:
  file      - Absolute path to the file
  line      - Line number (1-indexed)
  column    - Column number (0-indexed)
  direction - \"incoming\" for callers, \"outgoing\" for callees"
  (lsp-mcp--with-tool-handling
    (let* ((buf (lsp-mcp--ensure-lsp-buffer file))
           (params (lsp-mcp--position-params file
                                             (lsp-mcp--parse-int line)
                                             (lsp-mcp--parse-int column)))
           (method (if (string= direction "outgoing")
                       "callHierarchy/outgoingCalls"
                     "callHierarchy/incomingCalls")))
      (with-current-buffer buf
        (let ((items (lsp-request "textDocument/prepareCallHierarchy" params)))
          (if (or (null items) (= (length items) 0))
              "[]"
            (let* ((item (aref items 0))
                   (calls (lsp-request method (list :item item))))
              (if (or (null calls) (= (length calls) 0))
                  "[]"
                (json-encode
                 (mapcar (lambda (call)
                           (let* ((other-key (if (string= direction "outgoing") :to :from))
                                  (other (lsp-get call other-key))
                                  (ranges (lsp-get call :fromRanges))
                                  (sites (when (and ranges (> (length ranges) 0))
                                           (mapcar (lambda (r)
                                                     (lsp-get (lsp-get r :start) :line))
                                                   (append ranges nil)))))
                             (append
                              (lsp-mcp--call-hierarchy-item-to-alist other)
                              (when sites
                                `((call-sites . ,(vconcat (mapcar #'1+ sites))))))))
                         (append calls nil)))))))))))

(defun lsp-mcp--signature-help (file line column)
  "Get signature help for the call at FILE LINE COLUMN via LSP.

MCP Parameters:
  file   - Absolute path to the file
  line   - Line number (1-indexed)
  column - Column number (0-indexed)"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file))
          (params (lsp-mcp--position-params file
                                            (lsp-mcp--parse-int line)
                                            (lsp-mcp--parse-int column))))
      (with-current-buffer buf
        (let ((response (lsp-request "textDocument/signatureHelp" params)))
          (if (null response)
              "[]"
            (let* ((sigs (lsp-get response :signatures))
                   (active-sig (or (lsp-get response :activeSignature) 0))
                   (active-param (lsp-get response :activeParameter)))
              (if (or (null sigs) (= (length sigs) 0))
                  "[]"
                (json-encode
                 (mapcar (lambda (sig)
                           (let* ((label (lsp-get sig :label))
                                  (doc   (lsp-get sig :documentation))
                                  (doc-str (cond
                                            ((null doc) nil)
                                            ((stringp doc) doc)
                                            (t (lsp-get doc :value))))
                                  (params-raw (lsp-get sig :parameters))
                                  (params-list
                                   (when (and params-raw (> (length params-raw) 0))
                                     (mapcar (lambda (p)
                                               (let* ((plabel (lsp-get p :label))
                                                      (pdoc   (lsp-get p :documentation))
                                                      (pdoc-str (cond
                                                                 ((null pdoc) nil)
                                                                 ((stringp pdoc) pdoc)
                                                                 (t (lsp-get pdoc :value)))))
                                                 (append
                                                  `((label . ,(if (vectorp plabel)
                                                                  (substring label
                                                                             (aref plabel 0)
                                                                             (aref plabel 1))
                                                                plabel)))
                                                  (when pdoc-str `((documentation . ,pdoc-str))))))
                                             (append params-raw nil)))))
                             (append
                              `((label . ,label))
                              (when doc-str `((documentation . ,doc-str)))
                              (when params-list `((parameters . ,(vconcat params-list))))
                              `((active . ,(= (cl-position sig (append sigs nil)) active-sig)))
                              (when active-param `((activeParameter . ,active-param))))))
                         (append sigs nil)))))))))))

(defun lsp-mcp--inlay-hints (file)
  "Get inlay hints (inferred types, parameter names) for FILE via LSP.

MCP Parameters:
  file - Absolute path to the file"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file)))
      (with-current-buffer buf
        (let* ((params
                (list :textDocument
                      (list :uri (lsp--path-to-uri (expand-file-name file)))
                      :range
                      (list :start (list :line 0 :character 0)
                            :end   (list :line most-positive-fixnum :character 0))))
               (response (lsp-request "textDocument/inlayHint" params)))
          (if (or (null response) (= (length response) 0))
              "[]"
            (json-encode
             (mapcar (lambda (hint)
                       (let* ((pos  (lsp-get hint :position))
                              (kind (lsp-get hint :kind))
                              (kind-str (cond ((eq kind 1) "type")
                                              ((eq kind 2) "parameter")
                                              (t "other")))
                              (label (lsp-get hint :label))
                              (label-str (cond
                                          ((stringp label) label)
                                          ((vectorp label)
                                           (mapconcat (lambda (part)
                                                        (lsp-get part :value))
                                                      (append label nil)
                                                      ""))
                                          (t (format "%s" label)))))
                         `((line   . ,(1+ (lsp-get pos :line)))
                           (column . ,(lsp-get pos :character))
                           (kind   . ,kind-str)
                           (label  . ,label-str))))
                     (append response nil)))))))))

(defun lsp-mcp--document-highlight (file line column)
  "Get read/write highlights for the symbol at FILE LINE COLUMN.

MCP Parameters:
  file   - Absolute path to the file
  line   - Line number (1-indexed)
  column - Column number (0-indexed)"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file))
          (params (lsp-mcp--position-params file
                                            (lsp-mcp--parse-int line)
                                            (lsp-mcp--parse-int column))))
      (with-current-buffer buf
        (let ((response (lsp-request "textDocument/documentHighlight" params)))
          (if (or (null response) (= (length response) 0))
              "[]"
            (json-encode
             (mapcar (lambda (hl)
                       (let* ((start (lsp-get (lsp-get hl :range) :start))
                              (end   (lsp-get (lsp-get hl :range) :end))
                              (kind  (or (lsp-get hl :kind) 1))
                              (kind-str (cond ((eq kind 1) "text")
                                              ((eq kind 2) "read")
                                              ((eq kind 3) "write")
                                              (t "text"))))
                         `((kind        . ,kind-str)
                           (line        . ,(1+ (lsp-get start :line)))
                           (column      . ,(lsp-get start :character))
                           (end-line    . ,(1+ (lsp-get end :line)))
                           (end-column  . ,(lsp-get end :character)))))
                     (append response nil)))))))))

;;; Formatting tools

(defun lsp-mcp--line-col-to-pos (line column)
  "Return buffer position for LINE (1-indexed) and COLUMN (0-indexed)."
  (save-excursion
    (goto-char (point-min))
    (forward-line (1- line))
    (move-to-column column)
    (point)))

(defun lsp-mcp--format-buffer (file)
  "Format FILE using the LSP server and save it.
Skips formatting if `lsp-format-buffer-on-save' is nil in the buffer.

MCP Parameters:
  file - Absolute path to the file"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file)))
      (with-current-buffer buf
        (if lsp-format-buffer-on-save
            (progn (lsp-format-buffer) (save-buffer) "formatted")
          "skipped (lsp-format-buffer-on-save is nil)")))))

(defun lsp-mcp--format-region (file start-line start-column end-line end-column)
  "Format a region of FILE using the LSP server and save it.
Skips formatting if `lsp-format-buffer-on-save' is nil in the buffer.

MCP Parameters:
  file         - Absolute path to the file
  start-line   - Start line (1-indexed)
  start-column - Start column (0-indexed)
  end-line     - End line (1-indexed)
  end-column   - End column (0-indexed)"
  (lsp-mcp--with-tool-handling
    (let ((buf (lsp-mcp--ensure-lsp-buffer file)))
      (with-current-buffer buf
        (if lsp-format-buffer-on-save
            (let ((s (lsp-mcp--line-col-to-pos (lsp-mcp--parse-int start-line)
                                               (lsp-mcp--parse-int start-column)))
                  (e (lsp-mcp--line-col-to-pos (lsp-mcp--parse-int end-line)
                                               (lsp-mcp--parse-int end-column))))
              (lsp-format-region s e)
              (save-buffer)
              "formatted")
          "skipped (lsp-format-buffer-on-save is nil)")))))

;;; Restarting servers

;; eglot is optional: lsp-mcp loads without it and restarts its servers
;; only when it is loaded.
;; eglot has no public way to list every server of a project:
;; `eglot-current-server' finds only the one managing the current buffer's
;; major mode, while a manifest edit should restart them all.
(defvar eglot--servers-by-project)
(defvar eglot-sync-connect)
(declare-function eglot-reconnect "eglot" (server &optional interactive))
(declare-function eglot--server-info "eglot" (server))
(declare-function jsonrpc-name "jsonrpc" (connection))

(defun lsp-mcp--restart-lsp-mode (file)
  "Restart the lsp-mode workspaces of FILE's project.
Return (RESTARTED . STARTING), two lists of server names.  A workspace
that is still starting is left alone: restarting it could leave two.  The
project is that of `lsp-mcp-project-root', so a worktree file never
restarts the servers of the checkout its directory lies in; outside a
checkout it is the session folder holding FILE."
  (let ((root (or (lsp-mcp-project-root file)
                  (when-let* ((folder (lsp-find-session-folder (lsp-session) file)))
                    (lsp-mcp--dir folder))))
        restarted starting)
    (when root
      (dolist (ws (lsp-mcp--root-workspaces root))
        (let ((name (symbol-name (lsp--workspace-server-id ws))))
          (if (eq (lsp--workspace-status ws) 'starting)
              (push name starting)
            (lsp-workspace-restart ws)
            (lsp-mcp--touch-server ws)
            (push name restarted)))))
    (cons (nreverse restarted) (nreverse starting))))

(defun lsp-mcp--restart-eglot (file)
  "Reconnect the eglot servers of FILE's project; return their names.
Does not wait for the servers to come back up."
  (when-let* (((featurep 'eglot))
              (project (project-current nil (file-name-directory file))))
    (mapcar (lambda (server)
              (let ((eglot-sync-connect nil))
                (eglot-reconnect server))
              (or (plist-get (eglot--server-info server) :name)
                  (jsonrpc-name server)))
            (gethash project eglot--servers-by-project))))

(defun lsp-mcp--restart-workspace (file)
  "Restart the language servers of FILE's project.

MCP Parameters:
  file - Absolute path to a file in the project"
  (lsp-mcp--with-tool-handling
    (let* ((abs (expand-file-name file))
           (lsp-mode-names (lsp-mcp--restart-lsp-mode abs))
           (restarted (append (car lsp-mode-names)
                              (lsp-mcp--restart-eglot abs)))
           (starting (cdr lsp-mode-names))
           (root (lsp-mcp-project-root abs))
           ;; A failed start is retried once asked, the server now installed.
           (failed (and root (lsp-mcp--clear-start-failures root))))
      (cond ((or restarted starting)
             (string-join
              (delq nil
                    (list (and restarted
                               (concat "Restarted: "
                                       (string-join restarted ", ")))
                          (and starting
                               (concat (string-join starting ", ")
                                       " still starting; retry in a few seconds."))))
              "\n"))
            (failed "no server running; the next request starts one")
            (t "no server running")))))

;;; Enable / Disable

;;;###autoload
(defun lsp-mcp-enable ()
  "Register LSP MCP tools with mcp-server-lib."
  (interactive)
  (mcp-server-lib-register-tool
   #'lsp-mcp--find-definitions
   :id "lsp-find-definitions"
   :server-id lsp-mcp--server-id
   :description "Find definitions of the symbol at file:line:column via LSP. Returns JSON array of {file, line, column}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--find-references
   :id "lsp-find-references"
   :server-id lsp-mcp--server-id
   :description "Find all references to the symbol at file:line:column via LSP. Returns JSON array of {file, line, column}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--hover
   :id "lsp-hover"
   :server-id lsp-mcp--server-id
   :description "Get hover documentation for the symbol at file:line:column via LSP. Returns markdown or plain text."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--get-diagnostics
   :id "lsp-get-diagnostics"
   :server-id lsp-mcp--server-id
   :description "Get LSP diagnostics (errors, warnings) for a file. Returns JSON array of {severity, line, column, message, code?}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--workspace-symbols
   :id "lsp-workspace-symbols"
   :server-id lsp-mcp--server-id
   :description "Search symbols across the entire LSP workspace by query string. Returns JSON array of {name, kind, file, line, column}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--document-symbols
   :id "lsp-document-symbols"
   :server-id lsp-mcp--server-id
   :description "Get all symbols defined in a file via LSP. Returns JSON array of {name, kind, line, column, detail?}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--find-implementations
   :id "lsp-find-implementations"
   :server-id lsp-mcp--server-id
   :description "Find concrete implementations of an interface or abstract method at file:line:column. Returns JSON array of {file, line, column}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--find-type-definition
   :id "lsp-find-type-definition"
   :server-id lsp-mcp--server-id
   :description "Find the type definition of the symbol at file:line:column (e.g. the struct a function returns). Returns JSON array of {file, line, column}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--call-hierarchy
   :id "lsp-call-hierarchy"
   :server-id lsp-mcp--server-id
   :description "Get callers or callees of the function at file:line:column. direction=\"incoming\" for callers, \"outgoing\" for callees. Returns JSON array of {name, kind, file, line, column, call-sites?}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--signature-help
   :id "lsp-signature-help"
   :server-id lsp-mcp--server-id
   :description "Get function signature(s) at a call site at file:line:column. Returns JSON array of {label, documentation?, parameters?, active, activeParameter?}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--inlay-hints
   :id "lsp-inlay-hints"
   :server-id lsp-mcp--server-id
   :description "Get inlay hints (inferred types, parameter names) for a file. Returns JSON array of {line, column, kind, label}."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--document-highlight
   :id "lsp-document-highlight"
   :server-id lsp-mcp--server-id
   :description "Get read/write highlights for the symbol at file:line:column within the same file. Returns JSON array of {kind, line, column, end-line, end-column}. kind is \"read\", \"write\", or \"text\"."
   :read-only t)
  (mcp-server-lib-register-tool
   #'lsp-mcp--format-buffer
   :id "lsp-format-buffer"
   :server-id lsp-mcp--server-id
   :description "Format an entire file using the LSP server and save it. Returns \"formatted\".")
  (mcp-server-lib-register-tool
   #'lsp-mcp--format-region
   :id "lsp-format-region"
   :server-id lsp-mcp--server-id
   :description "Format a region of a file using the LSP server and save it. start-line/end-line are 1-indexed, start-column/end-column are 0-indexed. Returns \"formatted\".")
  (mcp-server-lib-register-tool
   #'lsp-mcp--restart-workspace
   :id "lsp-restart-workspace"
   :server-id lsp-mcp--server-id
   :description "Restart the language servers (lsp-mode or eglot) for the project containing file. Call it yourself, without asking the user, after changing dependencies (once they are installed), build configuration or generated code, so diagnostics and navigation are not stale. Returns at once without waiting for the servers to come back: \"Restarted: <server names>\", \"<server names> still starting; retry in a few seconds.\" or \"no server running\"."))

;;;###autoload
(defun lsp-mcp-disable ()
  "Unregister LSP MCP tools from mcp-server-lib."
  (interactive)
  (dolist (id '("lsp-find-definitions" "lsp-find-references" "lsp-hover"
                "lsp-get-diagnostics" "lsp-workspace-symbols" "lsp-document-symbols"
                "lsp-find-implementations" "lsp-find-type-definition" "lsp-call-hierarchy"
                "lsp-signature-help" "lsp-inlay-hints" "lsp-document-highlight"
                "lsp-format-buffer" "lsp-format-region" "lsp-restart-workspace"))
    (mcp-server-lib-unregister-tool id lsp-mcp--server-id)))

(defun lsp-mcp-unload-function ()
  "Undo what loading lsp-mcp installed; for `unload-feature'."
  (advice-remove 'lsp-find-session-folder #'lsp-mcp--filter-session-folder)
  (remove-hook 'eglot-connect-hook #'lsp-mcp--eglot-connected)
  (when (timerp lsp-mcp--reap-timer)
    (cancel-timer lsp-mcp--reap-timer)
    (setq lsp-mcp--reap-timer nil))
  nil)

(provide 'lsp-mcp)

;;; lsp-mcp.el ends here
