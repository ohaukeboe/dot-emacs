;;; claude-remote.el --- Claude instances in Rex tabs, served by one owner Emacs -*- lexical-binding: t; -*-

;; Package-Requires: ((emacs "30.1"))

;;; Commentary:

;; Every Claude instance started through claude-code-ide runs in a Rex
;; tab (rexel) on the machine of its project: the local machine for a
;; local directory, the remote machine for a directory under a TRAMP
;; prefix.  The tab outlives the Emacs that started it, so Claude keeps
;; working while that Emacs is closed or its machine is away.
;;
;; Each instance leaves an *instance record* on its machine, a JSON file
;; in the state directory (the one Nix publishes in
;; `~/.config/claude-rex/state-dir', else `$XDG_STATE_HOME/claude-rex/'),
;; named after the instance's
;; session id.  It holds the instance's four fixed ports (the IDE
;; proxy's, the owner's IDE server's, Emacs tools, Emacs server), the
;; Rex session and block that run it, and its *owner*.  A launcher there
;; writes Claude's lockfile, starts `claude-ide-proxy' beside Claude,
;; which keeps Claude's IDE connection while no Emacs owns it, and execs
;; Claude.
;;
;; The owner is the one Emacs that has taken the instance up and answers
;; its requests: the IDE connection, the Emacs tools, the commit review
;; and `EDITOR'.  Any other Emacs that reaches the machine can take the
;; instance up after the owner released it, or take it over.
;;
;; Two Emacs sessions serve an instance (design decision D1):
;;
;; - the *UI Emacs*, the one the user looks at, which is the owner and
;;   gets every user-facing channel;
;; - the *host Emacs*, the daemon on the instance's machine, which keeps
;;   what is about that machine's files: code navigation, diagnostics
;;   and format on edit.
;;
;; Paths are mapped between the two views of a file: Claude names files
;; as its machine does, the owner reaches them under a TRAMP prefix.
;;
;; The design is docs/design/remote-claude-sessions/design.org, the
;; specification specs/028-remote-claude-sessions/, and the decision
;; docs/adr/0014-claude-instances-run-in-rex-tabs.md.  The suite runs
;; with `nix build .#test-claude-remote -L' (tests/claude-remote.nix).
;;
;; claude-code-ide and rexel are required only inside the functions that
;; need them, so the package loads without either.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'json)
(require 'seq)

(declare-function claude-code-ide-mcp-session-session-id "claude-code-ide-mcp")
(declare-function claude-code-ide-mcp-session-project-dir "claude-code-ide-mcp")

(defgroup claude-remote nil
  "Claude instances in Rex tabs, served by one owner Emacs."
  :group 'tools
  :prefix "claude-remote-")

;;;; Internals of claude-code-ide and rexel

;; The package calls these and no other internals of the two packages
;; (research R2 of specs/028-remote-claude-sessions).  Adding one means
;; adding it here and to research R2.  The suite checks the
;; claude-code-ide list at build time; rexel is not in the suite's Emacs,
;; so its list is checked when `claude-remote-mode' is switched on.

(defconst claude-remote--claude-code-ide-internals
  '((claude-code-ide--create-terminal-session . function)
    (claude-code-ide--build-claude-command . function)
    (claude-code-ide-mcp--handle-tools-call . function)
    (claude-code-ide-mcp--send-notification . function)
    (claude-code-ide-mcp-http-server--handle-tools-call . function)
    (claude-code-ide-mcp--create-lockfile . function)
    (claude-code-ide-mcp--remove-lockfile . function)
    (claude-code-ide-mcp-server-get-port . function)
    (claude-code-ide-mcp-port-range . variable)
    (claude-code-ide-mcp-session-session-id . function)
    (claude-code-ide-mcp-session-instance-name . function)
    (claude-code-ide-mcp-session-buffer . function)
    (claude-code-ide-mcp-session-process . function)
    (claude-code-ide-mcp-session-project-dir . function)
    (claude-code-ide-mcp-session-port . function)
    (claude-code-ide-mcp-session-auth-token . function)
    (claude-code-ide-mcp-session-server . function)
    (claude-code-ide-mcp--find-free-port . function)
    (claude-code-ide-mcp-server--current-session-id . variable)
    (claude-code-ide--parse-command-string . function)
    (claude-code-ide--cleanup-session . function)
    (claude-code-ide--start-session . function)
    (claude-code-ide--generate-session-id . function)
    (claude-code-ide--read-instance-name . function)
    (claude-code-ide--disable-ghostel-title-tracking . function)
    (claude-code-ide--apply-ghostel-evil-escape . function))
  "Internals of claude-code-ide the package calls, with their kind.")

(defconst claude-remote--rexel-internals
  '((rexel--open-session . function)
    (rexel--forwards . variable)
    (rexel--forward-reverse . function)
    (rexel--forward-port . function)
    (rexel--forward-listen-port . function)
    (rexel--forward-block . function)
    (rexel--forward-buffer . function)
    (rexel--request . function)
    (rexel--conn . variable)
    (rexel--forward-block-closed . function)
    (rexel--connect-directory . function)
    (rexel--attach . function)
    (rexel-port-forward-reverse . function)
    (rexel-port-forward-close . function))
  "Internals of rexel the package calls, with their kind.")

(defun claude-remote--missing-internals (internals)
  "Return the names in INTERNALS that are not defined, in order.
INTERNALS is a list of (NAME . KIND), KIND `function' or `variable'."
  (cl-loop for (name . kind) in internals
           unless (if (eq kind 'function) (fboundp name) (boundp name))
           collect name))

(defun claude-remote-check-internals ()
  "Signal a `user-error' naming the first internal that is missing.
Checks the internals of claude-code-ide and rexel the package calls
\(`claude-remote--claude-code-ide-internals',
`claude-remote--rexel-internals') after loading both packages."
  (require 'claude-code-ide nil t)
  ;; Loaded by claude-code-ide only once its tools server starts.
  (require 'claude-code-ide-mcp-http-server nil t)
  (require 'rexel nil t)
  (when-let* ((missing
               (car (claude-remote--missing-internals
                     (append claude-remote--claude-code-ide-internals
                             claude-remote--rexel-internals)))))
    (user-error "claude-remote: `%s' is not defined; claude-code-ide or rexel \
changed (see research R2 of specs/028-remote-claude-sessions)"
                missing)))

;;;; The remote side of a session

(cl-defstruct (claude-remote--side (:constructor claude-remote--make-side)
                                   (:copier nil))
  "What this Emacs holds for an instance beside claude-code-ide's session.
PREFIX is the TRAMP prefix of the instance's machine as this Emacs
reaches it, nil for this machine.  RECORD is the instance record as last
read or written, FORWARDS the reverse forwards, RELAYS the listeners on
the tools and Emacs server ports, and STATE `starting', `owned',
`released' or `taken-over'.  DIR is the project directory as this Emacs
reaches it, TOKEN the instance's IDE token, SESSION claude-code-ide's
session, BUFFER the block buffer running Claude and STAND-IN the process
claude-code-ide watches in place of Claude's.  ADOPT is non-nil while the
instance is being taken up rather than started; RESTART holds the Rex
session label and the conversation id of a restart.  LOST holds the
port keys whose forward could not be restored; the watcher leaves them
until a restart."
  prefix record forwards relays state dir token session buffer stand-in
  adopt restart lost)

(defvar claude-remote--sides (make-hash-table :test #'equal)
  "The remote side of each session this Emacs knows, by session id.")

(defun claude-remote--session-id (session)
  "Return the id of SESSION, a claude-code-ide session or an id."
  (if (stringp session) session
    (claude-code-ide-mcp-session-session-id session)))

(defun claude-remote--session-prefix (session)
  "Return the TRAMP prefix of SESSION's machine, or nil for this machine.
SESSION is a claude-code-ide session or its id.  The prefix is that of
the session's remote side, else that of its project directory."
  (let ((side (gethash (claude-remote--session-id session) claude-remote--sides)))
    (cond (side (claude-remote--side-prefix side))
          ((stringp session) nil)
          (t (file-remote-p (claude-code-ide-mcp-session-project-dir session))))))

(defun claude-remote--prefix (where)
  "Return the TRAMP prefix of the machine WHERE names, or nil for this one.
WHERE is a directory, a remote side, or a claude-code-ide session."
  (cond ((stringp where) (file-remote-p where))
        ((claude-remote--side-p where) (claude-remote--side-prefix where))
        (t (claude-remote--session-prefix where))))

;;;; Files of the instance's machine

(defvar claude-remote--machine-env (make-hash-table :test #'equal)
  "Environment of each remote machine, by TRAMP prefix.
Each value is an alist with HOME, XDG_STATE_HOME, XDG_CONFIG_HOME,
CLAUDE_CONFIG_DIR and CLAUDE_REX_STATE_DIR, in the machine's own form; an
unset variable is absent.  CLAUDE_REX_STATE_DIR is not an environment
variable but the content of `claude-remote--state-dir-file' there.")

(defconst claude-remote--state-dir-file ".config/claude-rex/state-dir"
  "File, relative to a machine's HOME, naming its state directory.
Home Manager writes it from `agents.remoteSessions.stateDir'
(workstation/agents/remote-sessions.nix), so the directory is named once,
in Nix.  It sits under HOME, not `$XDG_CONFIG_HOME', so that it is found
whatever environment the shell TRAMP starts there has.")

(defun claude-remote--read-state-dir-file (file)
  "Return the absolute directory named in FILE, or nil.
Nil when FILE is missing, unreadable or does not hold an absolute name."
  (when (file-readable-p file)
    (let ((dir (string-trim (with-temp-buffer
                              (insert-file-contents file)
                              (buffer-string)))))
      (and (file-name-absolute-p dir)
           (not (string-prefix-p "~" dir))
           dir))))

(defun claude-remote--env (where variable)
  "Return VARIABLE of the environment of the machine WHERE names, or nil.
VARIABLE is one of \"HOME\", \"XDG_STATE_HOME\", \"XDG_CONFIG_HOME\",
\"CLAUDE_CONFIG_DIR\" and \"CLAUDE_REX_STATE_DIR\" (see
`claude-remote--machine-env').
A remote machine is asked once per prefix; an empty value is nil."
  (let ((prefix (claude-remote--prefix where)))
    (cond
     ((and (not prefix) (equal variable "CLAUDE_REX_STATE_DIR"))
      (claude-remote--read-state-dir-file
       (expand-file-name claude-remote--state-dir-file "~")))
     ((not prefix)
        (let ((value (getenv variable)))
          (and value (not (string-empty-p value)) value)))
     (t
      (let ((env (or (gethash prefix claude-remote--machine-env)
                     (puthash prefix (claude-remote--read-env prefix)
                              claude-remote--machine-env))))
        (cdr (assoc variable env)))))))

(defun claude-remote--read-env (prefix)
  "Read the variables of `claude-remote--env' on the machine of PREFIX."
  (let ((default-directory (concat prefix "/"))
        (names '("HOME" "XDG_STATE_HOME" "XDG_CONFIG_HOME" "CLAUDE_CONFIG_DIR")))
    (with-temp-buffer
      (unless (eql 0 (process-file
                      "sh" nil t nil "-c"
                      "printf '%s\\0%s\\0%s\\0%s' \"$HOME\" \"$XDG_STATE_HOME\" \"$XDG_CONFIG_HOME\" \"$CLAUDE_CONFIG_DIR\""))
        (error "claude-remote: cannot read the environment on %s: %s"
               prefix (buffer-string)))
      (let* ((env (cl-loop for name in names
                           for value in (split-string (buffer-string) "\0")
                           unless (string-empty-p value)
                           collect (cons name value)))
             (home (cdr (assoc "HOME" env)))
             (state (and home
                         (claude-remote--read-state-dir-file
                          (concat prefix (file-name-as-directory home)
                                  claude-remote--state-dir-file)))))
        (if state
            (cons (cons "CLAUDE_REX_STATE_DIR" state) env)
          env)))))

(defun claude-remote-host-file (session-or-directory file)
  "Return FILE of the instance's machine as this Emacs reaches it.
FILE may begin with ~, which is that machine's home.  SESSION-OR-DIRECTORY
names the machine: a claude-code-ide session, or a directory, local or
under a TRAMP prefix.  For this machine FILE is only expanded."
  (let ((prefix (claude-remote--prefix session-or-directory)))
    (if (not prefix)
        (expand-file-name file)
      (when (string-match "\\`~\\(/\\|\\'\\)" file)
        (let ((rest (substring file (match-end 0)))
              (home (or (claude-remote--env prefix "HOME")
                        (error "claude-remote: no HOME on %s" prefix))))
          (setq file (concat (directory-file-name home) "/" rest))))
      (unless (file-name-absolute-p file)
        (error "claude-remote: %s is not an absolute file name" file))
      (concat prefix file))))

(defun claude-remote--state-dir (where)
  "Return the state directory of the machine WHERE names, as reached here.
It is the directory Nix publishes there in `claude-remote--state-dir-file'
(`agents.remoteSessions.stateDir'); without that file it is
`$XDG_STATE_HOME/claude-rex', or `~/.local/state/claude-rex' when the
variable is unset.  It is created with mode 0700."
  (let* ((published (claude-remote--env where "CLAUDE_REX_STATE_DIR"))
         (state (or (claude-remote--env where "XDG_STATE_HOME") "~/.local/state"))
         (dir (claude-remote-host-file
               where (or published
                         (concat (file-name-as-directory state) "claude-rex")))))
    (unless (file-directory-p dir)
      (with-file-modes #o700 (make-directory dir t)))
    (set-file-modes dir #o700)
    dir))

(defun claude-remote--claude-config-dir (where)
  "Return Claude Code's configuration directory on the machine WHERE names.
It is `$CLAUDE_CONFIG_DIR' there, or `~/.claude', as reached here."
  (claude-remote-host-file where (or (claude-remote--env where "CLAUDE_CONFIG_DIR")
                                     "~/.claude")))

(defun claude-remote-claude-file (session-or-directory file)
  "Return FILE of Claude Code's configuration on the instance's machine.
FILE is relative to that machine's `$CLAUDE_CONFIG_DIR' or `~/.claude',
as \"sessions/42.json\" is.  SESSION-OR-DIRECTORY names the machine as
for `claude-remote-host-file'."
  (concat (file-name-as-directory (claude-remote--claude-config-dir session-or-directory))
          file))

(defun claude-remote-host-config-file (session-or-directory file)
  "Return FILE of the user configuration on the instance's machine.
FILE is relative to that machine's `$XDG_CONFIG_HOME' or `~/.config'.
SESSION-OR-DIRECTORY names the machine as for `claude-remote-host-file'."
  (claude-remote-host-file
   session-or-directory
   (concat (file-name-as-directory
            (or (claude-remote--env session-or-directory "XDG_CONFIG_HOME") "~/.config"))
           file)))

;;;; The instance record

(defconst claude-remote--record-version 1
  "Format version of the instance records this package writes and reads.")

(defconst claude-remote--port-keys
  '(idePort ideUpstreamPort toolsPort emacsServerPort)
  "The record's fields of an instance's four fixed ports (research R5).")

(defvar claude-remote--owner-token nil
  "Random token of this Emacs as an owner, made on first need.")

(defun claude-remote--owner (prefix)
  "Return the record's owner object for this Emacs.
PREFIX is the TRAMP prefix under which this Emacs reaches the instance's
machine, nil when it runs there."
  (unless claude-remote--owner-token
    (setq claude-remote--owner-token
          (format "%08x%08x" (random #x100000000) (random #x100000000))))
  `((host . ,(system-name))
    (pid . ,(emacs-pid))
    (token . ,claude-remote--owner-token)
    (prefix . ,(or prefix :null))
    (since . ,(format-time-string "%FT%TZ" nil t))))

(defun claude-remote--record-file (where session-id)
  "Return the record file of SESSION-ID on the machine WHERE names."
  (concat (file-name-as-directory (claude-remote--state-dir where))
          session-id ".json"))

(defun claude-remote--check-record (record)
  "Signal an error unless RECORD satisfies the rules of the data model."
  (let ((id (alist-get 'sessionId record))
        (ports (mapcar (lambda (key) (alist-get key record))
                       claude-remote--port-keys)))
    (unless (and (stringp id) (not (string-empty-p id))
                 (not (string-match-p "[/\0]" id)))
      (error "claude-remote: record without a usable sessionId: %S" id))
    (unless (cl-every (lambda (p) (and (natnump p) (< 0 p 65536))) ports)
      (error "claude-remote: record %s has ports that are not ports: %S" id ports))
    (unless (= (length (delete-dups (copy-sequence ports))) (length ports))
      (error "claude-remote: record %s: the four ports are distinct, not %S"
             id ports))))

(defun claude-remote--read-json-file (file)
  "Return the JSON object in FILE as an alist, or signal."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8))
      (insert-file-contents file))
    (goto-char (point-min))
    (let ((value (json-parse-buffer :object-type 'alist :null-object :null
                                    :false-object :false)))
      (unless (and (listp value) (consp (car-safe value)))
        (error "Not a JSON object"))
      value)))

(defun claude-remote--write-record (where record)
  "Write RECORD, an alist, as its instance record on the machine WHERE names.
Fields of an existing record that RECORD lacks are kept.  The file is
written to a temporary file in the same directory and renamed over the
record, so a reader never sees half of it.  Return the record written."
  (claude-remote--check-record record)
  (let* ((file (claude-remote--record-file where (alist-get 'sessionId record)))
         (old (and (file-exists-p file)
                   (ignore-errors (claude-remote--read-json-file file))))
         (merged (append (copy-alist record)
                         (cl-remove-if (lambda (field) (assq (car field) record))
                                       old)))
         (tmp (format "%s.%08x.tmp" file (random #x100000000))))
    (unless (assq 'version merged)
      (push (cons 'version claude-remote--record-version) merged))
    (with-temp-buffer
      (json-insert merged :null-object :null :false-object :false)
      (insert "\n")
      (let ((coding-system-for-write 'utf-8-unix))
        (write-region nil nil tmp nil 'silent)))
    (condition-case err
        (rename-file tmp file t)
      (error (ignore-errors (delete-file tmp))
             (signal (car err) (cdr err))))
    merged))

(defun claude-remote--read-record (where session-id)
  "Return the record of SESSION-ID on the machine WHERE names, or nil.
A record that cannot be read or has a later format is nil, with a message."
  (claude-remote--read-record-file (claude-remote--record-file where session-id)))

(defun claude-remote--read-record-file (file)
  "Return the instance record in FILE, or nil with a message why not."
  (when (file-exists-p file)
    (condition-case err
        (let* ((record (claude-remote--read-json-file file))
               (version (alist-get 'version record)))
          (if (and (integerp version) (> version claude-remote--record-version))
              (progn
                (message "Claude instance record %s has format version %d; \
this Emacs reads version %d and leaves it alone"
                         file version claude-remote--record-version)
                nil)
            record))
      (error (message "Claude instance record %s cannot be read: %s"
                      file (error-message-string err))
             nil))))

(defun claude-remote--read-records (where)
  "Return the instance records on the machine WHERE names.
Records that cannot be read or have a later format are skipped with a
message."
  (delq nil (mapcar #'claude-remote--read-record-file
                    (directory-files (claude-remote--state-dir where) t
                                     "\\`[^.].*\\.json\\'"))))

;;;; Port relay

;; A relay listens on a fixed port on this machine's loopback and pipes
;; each connection to a target port there: the tools server and the
;; Emacs server are one per Emacs, while each instance has ports of its
;; own (research R5).

(defun claude-remote--free-port-p (port)
  "Return non-nil when nothing listens on PORT of 127.0.0.1 here."
  (condition-case nil
      (progn (delete-process
              (make-network-process :name "claude-remote-probe" :server t
                                    :host "127.0.0.1" :service port
                                    :family 'ipv4 :noquery t))
             t)
    (file-error nil)))

(defun claude-remote--relay-open (port target-port)
  "Listen on PORT of 127.0.0.1 and relay each connection to TARGET-PORT.
Bytes pass unchanged both ways; closing either end closes the other.
Signal an error when PORT is in use.  Return the listening process."
  (let ((server (make-network-process
                 :name (format "claude-remote-relay-%d" port)
                 :server t :host "127.0.0.1" :service port :family 'ipv4
                 :coding 'binary :noquery t
                 :filter #'claude-remote--relay-filter
                 :sentinel #'claude-remote--relay-sentinel
                 :log #'claude-remote--relay-accept)))
    (process-put server 'claude-remote-target target-port)
    server))

(defun claude-remote--relay-accept (server client _message)
  "Connect CLIENT, just accepted by the relay SERVER, to its target."
  (set-process-coding-system client 'binary 'binary)
  (set-process-query-on-exit-flag client nil)
  (let ((out (condition-case nil
                 (make-network-process
                  :name (format "%s-out" (process-name client))
                  :host "127.0.0.1" :service (process-get server 'claude-remote-target)
                  :family 'ipv4 :coding 'binary :noquery t :nowait t
                  :filter #'claude-remote--relay-filter
                  :sentinel #'claude-remote--relay-sentinel)
               (file-error nil))))
    (if (not out)
        (delete-process client)
      (process-put client 'claude-remote-peer out)
      (process-put out 'claude-remote-peer client)
      (process-put server 'claude-remote-connections
                   (append (list client out)
                           (cl-remove-if-not
                            #'process-live-p
                            (process-get server 'claude-remote-connections)))))))

(defun claude-remote--relay-filter (proc string)
  "Pass STRING, received on PROC, to its peer, or queue it there."
  (when-let* ((peer (process-get proc 'claude-remote-peer)))
    (if (eq (process-status peer) 'open)
        (process-send-string peer string)
      (process-put peer 'claude-remote-queue
                   (concat (process-get peer 'claude-remote-queue) string)))))

(defun claude-remote--relay-sentinel (proc _event)
  "Flush PROC's queue once it is open; close its peer once it is not."
  (if (eq (process-status proc) 'open)
      (when-let* ((queue (process-get proc 'claude-remote-queue)))
        (process-put proc 'claude-remote-queue nil)
        (process-send-string proc queue))
    (when-let* ((peer (process-get proc 'claude-remote-peer)))
      (process-put proc 'claude-remote-peer nil)
      (process-put peer 'claude-remote-peer nil)
      (when (process-live-p peer)
        (delete-process peer)))))

(defun claude-remote--relay-close (relay)
  "Stop the listener RELAY and close the connections it relays."
  (dolist (proc (process-get relay 'claude-remote-connections))
    (when (process-live-p proc)
      (delete-process proc)))
  (process-put relay 'claude-remote-connections nil)
  (when (process-live-p relay)
    (delete-process relay)))

;;;; Options

(defcustom claude-remote-ide-proxy-program "claude-ide-proxy"
  "The IDE proxy the launcher starts beside Claude (research R17).
A command name looked up in the PATH of the instance's machine, where
`agents.remoteSessions' installs it."
  :type 'string)

(defcustom claude-remote-take-over t
  "Whether taking up an instance another Emacs holds may take it over.
Non-nil asks once per owner and then closes that Emacs's tunnels, which
works since an attached Rex client may close another's tunnel block
\(verified V4 of specs/028-remote-claude-sessions).  nil refuses and
names the Emacs to release the instance in."
  :type '(choice (const :tag "Ask, then take over" t)
                 (const :tag "Refuse; release there first" nil)))

(defcustom claude-remote-open-tab-function 'my/rexel-open-tab
  "Function that opens a Rex tab and returns its block buffer.
Called with the Rex session label, the tab's label and the command the
tab's block runs instead of an interactive shell (a program and its
arguments), in the project directory as `default-directory'."
  :type 'function)

(defcustom claude-remote-session-label-function 'my/rexel-session-label
  "Function of no arguments returning the Rex session label of `default-directory'."
  :type 'function)

(defcustom claude-remote-extra-flags-function nil
  "Function returning Claude's extra flags for an instance, or nil.
Called with the project directory as this Emacs reaches it; files it
names must be in the instance machine's own form (see
`claude-remote-host-file').  Its value replaces
`claude-code-ide-cli-extra-flags' in the launcher."
  :type '(choice (const nil) function))

(defcustom claude-remote-forward-timeout 10
  "Seconds to wait for the Rex server to listen on a forwarded port."
  :type 'number)

(defcustom claude-remote-release-timeout 3
  "Seconds releasing the instances of one machine may take on Emacs exit."
  :type 'number)

(defcustom claude-remote-attach-timeout 10
  "Seconds to wait for the Rex session of a project's running instance to attach."
  :type 'number)

(defvar claude-remote-mode)
(defvar claude-code-ide-mcp-port-range)
(defvar claude-code-ide-mcp-server--current-session-id)
(defvar claude-code-ide-mcp-server-tools)
(defvar claude-code-ide-cli-extra-flags)
(defvar claude-code-ide-no-flicker)
(defvar claude-code-ide-cli-path)
(defvar ghostel-kill-buffer-on-exit)
(defvar rexel--forwards)
(defvar rexel--conn)
(defvar server-name)
(defvar server-use-tcp)
(defvar server-host)
(defvar server-port)
(defvar server-process)
(defvar server-clients)
(declare-function claude-code-ide-mcp-session-instance-name "claude-code-ide-mcp")
(declare-function claude-code-ide-mcp-session-buffer "claude-code-ide-mcp")
(declare-function claude-code-ide-mcp-session-auth-token "claude-code-ide-mcp")
(declare-function claude-code-ide-mcp-session-server "claude-code-ide-mcp")
(declare-function claude-code-ide-mcp-session-port "claude-code-ide-mcp")
(declare-function claude-code-ide-mcp--find-free-port "claude-code-ide-mcp")
(declare-function claude-code-ide-mcp-server-ensure-server "claude-code-ide-mcp-server")
(declare-function claude-code-ide--build-claude-command "claude-code-ide")
(declare-function claude-code-ide--parse-command-string "claude-code-ide")
(declare-function claude-code-ide--cleanup-session "claude-code-ide")
(declare-function claude-code-ide--start-session "claude-code-ide")
(declare-function websocket-server-close "websocket")
(declare-function ghostel-send-string "ghostel")
(declare-function ghostel-send-key "ghostel")
(declare-function rexel-port-forward-reverse "rexel-port-forward")
(declare-function rexel-port-forward-close "rexel-port-forward")
(declare-function rexel--forward-buffer "rexel-port-forward")
(declare-function rexel--forward-reverse "rexel-port-forward")
(declare-function rexel--forward-port "rexel-port-forward")
(declare-function rexel--forward-listen-port "rexel-port-forward")
(declare-function rexel--forward-block "rexel-port-forward")
(declare-function rexel--request "rexel")
(declare-function rexel--connect-directory "rexel")
(declare-function rexel--attach "rexel")
(declare-function rexel-block-id "rexel")
(declare-function rexel-block-p "rexel")
(declare-function rexel-block-buffer "rexel")
(declare-function rexel-block-buffers "rexel")
(declare-function rexel-block-live-p "rexel")
(declare-function rexel-session-id "rexel")
(declare-function rexel-session-label "rexel")

;;;; Path mapping (research R7)

(defun claude-remote--id-prefix (session-id)
  "Return the TRAMP prefix of the instance SESSION-ID, or nil."
  (when-let* ((side (and session-id (gethash session-id claude-remote--sides))))
    (claude-remote--side-prefix side)))

(defun claude-remote-to-emacs (session path)
  "Return PATH, as Claude of SESSION names it, as this Emacs reaches it.
A relative PATH, and any PATH of a local instance, is returned unchanged.
A `file://' URI keeps its scheme.  SESSION is a claude-code-ide session
or its id."
  (let ((prefix (and (stringp path) (claude-remote--session-prefix session))))
    (cond ((not prefix) path)
          ((string-prefix-p "file://" path)
           (concat "file://" (claude-remote-to-emacs session (substring path 7))))
          ((and (string-prefix-p "/" path) (not (string-prefix-p prefix path)))
           (concat prefix path))
          (t path))))

(defun claude-remote-to-claude (session string)
  "Return STRING with the TRAMP prefix of SESSION's machine removed.
STRING may be a file name or any text that contains file names."
  (let ((prefix (and (stringp string) (claude-remote--session-prefix session))))
    (if prefix (string-replace prefix "" string) string)))

(defun claude-remote--path-name-p (name)
  "Return non-nil when the argument NAME names a file by the rule of R7."
  (let ((name (if (symbolp name) (symbol-name name) name)))
    (and (stringp name)
         (or (member name '("path" "file" "uri" "directory" "cwd"))
             (string-match-p "\\(?:Path\\|_path\\|File\\|_file\\|Dir\\|_dir\\)\\'" name)))))

(defun claude-remote--map-arguments (session arguments &optional path-names)
  "Return ARGUMENTS, an alist, with the file names of SESSION mapped.
A value is mapped when its name is a path name (`claude-remote--path-name-p')
or one of PATH-NAMES; a vector or list of strings is mapped element by
element.  Every other value is left as it is."
  (if (not (claude-remote--session-prefix session))
      arguments
    (mapcar
     (lambda (field)
       (if (and (consp field)
                (or (claude-remote--path-name-p (car field))
                    (member (format "%s" (car field)) path-names)))
           (let ((value (cdr field))
                 (map (lambda (v) (claude-remote-to-emacs session v))))
             (cons (car field)
                   (cond ((stringp value) (funcall map value))
                         ((vectorp value) (cl-map 'vector map value))
                         ((and (listp value) (cl-every #'stringp value))
                          (mapcar map value))
                         (t value))))
         field))
     arguments)))

(defun claude-remote--map-result (session value)
  "Return VALUE with every string at any depth mapped for Claude of SESSION."
  (cond ((not (claude-remote--session-prefix session)) value)
        ((stringp value) (claude-remote-to-claude session value))
        ((consp value) (cons (claude-remote--map-result session (car value))
                             (claude-remote--map-result session (cdr value))))
        ((vectorp value) (cl-map 'vector (lambda (v) (claude-remote--map-result session v))
                                 value))
        (t value)))

(defun claude-remote--refusal (session)
  "Return why this Emacs does not serve SESSION's requests, or nil."
  (when-let* ((side (gethash (claude-remote--session-id session) claude-remote--sides)))
    (unless (memq (claude-remote--side-state side) '(owned starting))
      (format "Emacs on %s does not hold this Claude instance (%s)"
              (system-name) (claude-remote--side-state side)))))

(defun claude-remote--ide-tools-call (orig id params &optional session ws)
  "Around advice for the IDE server's tools/call: map paths for SESSION.
ORIG is called with ID, PARAMS, SESSION and WS."
  (let ((refusal (and session (claude-remote--refusal session))))
    (cond (refusal
           `((jsonrpc . "2.0") (id . ,id)
             (error . ((code . -32603) (message . ,refusal)))))
          ((not (and session (claude-remote--session-prefix session)))
           (funcall orig id params session ws))
          (t
           (let ((params (cons (cons 'arguments
                                     (claude-remote--map-arguments
                                      session (alist-get 'arguments params)))
                               (assq-delete-all 'arguments (copy-alist params)))))
             (claude-remote--map-result session (funcall orig id params session ws)))))))

(defun claude-remote--notification (args)
  "Filter ARGS of `claude-code-ide-mcp--send-notification' for Claude."
  (pcase-let ((`(,method ,params ,session) args))
    (if session
        (list method (claude-remote--map-result session params) session)
      args)))

(defun claude-remote--tool-path-names (tool-name)
  "Return the argument names of TOOL-NAME declared with `:path t'."
  (when-let* ((spec (cl-find-if (lambda (spec)
                                  (and (keywordp (car-safe spec))
                                       (equal (plist-get spec :name) tool-name)))
                                claude-code-ide-mcp-server-tools)))
    (cl-loop for arg in (plist-get spec :args)
             when (plist-get arg :path) collect (plist-get arg :name))))

(defun claude-remote--http-tools-call (orig params)
  "Around advice for the tools server's tools/call: map paths, PARAMS to ORIG."
  (let* ((id claude-code-ide-mcp-server--current-session-id)
         (refusal (and id (claude-remote--refusal id))))
    (cond (refusal
           `((content . (((type . "text") (text . ,(concat "Error: " refusal)))))
             (isError . t)))
          ((not (claude-remote--id-prefix id)) (funcall orig params))
          (t
           (let* ((name (alist-get 'name params))
                  (params (cons (cons 'arguments
                                      (claude-remote--map-arguments
                                       id (alist-get 'arguments params)
                                       (claude-remote--tool-path-names name)))
                                (assq-delete-all 'arguments (copy-alist params)))))
             (claude-remote--map-result id (funcall orig params)))))))

;;;; Files of an instance

(defun claude-remote--new-token ()
  "Return a new IDE token: 128 random bits as 32 hex digits."
  (substring (secure-hash 'sha256 'iv-auto 32) 0 32))

(defun claude-remote--state-file (where session-id suffix)
  "Return the state file SESSION-ID SUFFIX on the machine WHERE names."
  (concat (file-name-as-directory (claude-remote--state-dir where)) session-id suffix))

(defun claude-remote--write-private (file content mode)
  "Write CONTENT to FILE with MODE, through a temporary file and a rename."
  (let ((tmp (format "%s.%08x.tmp" file (random #x100000000))))
    (with-temp-buffer
      (insert content)
      (with-file-modes mode
        (let ((coding-system-for-write 'utf-8-unix))
          (write-region nil nil tmp nil 'silent))))
    (set-file-modes tmp mode)
    (condition-case err
        (rename-file tmp file t)
      (error (ignore-errors (delete-file tmp))
             (signal (car err) (cdr err))))
    file))

(defun claude-remote--write-token (where session-id &optional token)
  "Write TOKEN, or a new one, as the IDE token of SESSION-ID; return it."
  (let ((token (or token (claude-remote--new-token))))
    (claude-remote--write-private
     (claude-remote--state-file where session-id ".token") (concat token "\n") #o600)
    token))

(defun claude-remote--read-token (where session-id)
  "Return the IDE token of SESSION-ID on the machine WHERE names."
  (with-temp-buffer
    (insert-file-contents (claude-remote--state-file where session-id ".token"))
    (string-trim (buffer-string))))

(defun claude-remote--sh-quote (string)
  "Quote STRING in single quotes for sh."
  (concat "'" (string-replace "'" "'\\''" string) "'"))

(defun claude-remote--claude-arguments (where session-id tools-port &optional continue resume)
  "Return Claude's command line for SESSION-ID as a list of strings.
It is claude-code-ide's, with the tools server named on TOOLS-PORT and
the extra flags of `claude-remote-extra-flags-function' for WHERE.
CONTINUE and RESUME are as for `claude-code-ide--build-claude-command'."
  (require 'claude-code-ide)
  (let ((claude-code-ide-cli-extra-flags
         (if claude-remote-extra-flags-function
             (or (funcall claude-remote-extra-flags-function where) "")
           claude-code-ide-cli-extra-flags)))
    (cl-letf (((symbol-function 'claude-code-ide-mcp-server-get-port)
               (lambda () tools-port)))
      (let ((parts (claude-code-ide--parse-command-string
                    (claude-code-ide--build-claude-command continue resume session-id))))
        (cons (car parts) (cdr parts))))))

(defun claude-remote--launcher-text (where record arguments)
  "Return the launcher of RECORD on the machine WHERE names.
ARGUMENTS is Claude's command line (contracts/instance-files.md)."
  (let* ((id (alist-get 'sessionId record))
         (ide (alist-get 'idePort record))
         (q #'claude-remote--sh-quote)
         (state (file-local-name (claude-remote--state-dir where)))
         (config (file-local-name (claude-remote--claude-config-dir where)))
         (dir (alist-get 'projectDir record)))
    (concat
     "#!/bin/sh\n"
     "# Written by claude-remote.el. Starts the Claude instance " id ".\n"
     (format "export CLAUDE_CODE_SSE_PORT=%d\n" ide)
     "export CLAUDE_REMOTE_SESSION=" (funcall q id) "\n"
     "export TERM_PROGRAM=emacs FORCE_CODE_TERMINAL=true"
     (if (bound-and-true-p claude-code-ide-no-flicker) " CLAUDE_CODE_NO_FLICKER=1" "")
     "\n"
     "cd " (funcall q dir) " || exit 1\n"
     "umask 077\n"
     "state=" (funcall q state) "\n"
     "token=$(cat \"$state\"/" (funcall q (concat id ".token")) ") || exit 1\n"
     "mkdir -p " (funcall q (concat config "/ide")) "\n"
     "lock=" (funcall q (format "%s/ide/%d.lock" config ide)) "\n"
     "printf '{\"pid\":%d,\"workspaceFolders\":[%s],\"ideName\":\"Emacs\","
     "\"transport\":\"ws\",\"authToken\":\"%s\"}\\n' \"$$\" "
     (funcall q (json-encode-string dir)) " \"$token\" >\"$lock.$$\" &&\n"
     "  mv -f \"$lock.$$\" \"$lock\" || exit 1\n"
     "echo \"$$\" >\"$state\"/" (funcall q (concat id ".pid")) "\n"
     (funcall q claude-remote-ide-proxy-program)
     (format " --listen %d --upstream %d --parent \"$$\""
             ide (alist-get 'ideUpstreamPort record))
     " --token-file \"$state\"/" (funcall q (concat id ".token"))
     " --log \"$state\"/" (funcall q (concat id ".proxy.log"))
     " </dev/null >/dev/null 2>&1 &\n"
     "exec " (mapconcat q arguments " ") " \"$@\"\n")))

(defun claude-remote--write-launcher (where record &optional continue resume)
  "Write the launcher of RECORD on the machine WHERE names; return its file.
CONTINUE and RESUME are as for `claude-code-ide--build-claude-command'."
  (let ((id (alist-get 'sessionId record)))
    (claude-remote--write-private
     (claude-remote--state-file where id ".sh")
     (claude-remote--launcher-text
      where record
      (claude-remote--claude-arguments where id (alist-get 'toolsPort record)
                                       continue resume))
     #o700)))

(defun claude-remote--lockfile (where record)
  "Return Claude's lockfile of RECORD on the machine WHERE names."
  (concat (file-name-as-directory (claude-remote--claude-config-dir where))
          (format "ide/%d.lock" (alist-get 'idePort record))))

(defun claude-remote--remove-files (where record)
  "Remove every file of the instance RECORD on the machine WHERE names."
  (let ((id (alist-get 'sessionId record)))
    (dolist (file (cons (claude-remote--lockfile where record)
                        (mapcar (lambda (suffix)
                                  (claude-remote--state-file where id suffix))
                                '(".json" ".server" ".sh" ".token" ".pid" ".proxy.log"))))
      (ignore-errors (delete-file file)))))

(defun claude-remote--lockfile-advice (orig &rest args)
  "Around advice: under `claude-remote-mode' Emacs writes no lockfile.
The launcher writes it on the instance's machine (research R10).  ORIG
is called with ARGS otherwise."
  (unless claude-remote-mode
    (apply orig args)))

;;;; The owner's Emacs server (research R11)

(defvar claude-remote--ui-server nil
  "The TCP Emacs server instances reach this Emacs through, or nil.")

(defun claude-remote--ui-server-ensure ()
  "Start this Emacs's TCP server for instances unless it runs; return its port.
It listens on 127.0.0.1 with a key of its own, beside the normal server
\(verified V3)."
  (require 'server)
  (unless (process-live-p claude-remote--ui-server)
    (let ((server-name (format "claude-ui-%d" (emacs-pid)))
          (server-use-tcp t)
          (server-host "127.0.0.1")
          (server-port nil)
          (server-process nil)
          (server-clients nil))
      (server-start)
      (setq claude-remote--ui-server server-process)))
  (process-contact claude-remote--ui-server :service))

(defun claude-remote--ui-server-key ()
  "Return the key of this Emacs's TCP server for instances."
  (claude-remote--ui-server-ensure)
  (or (process-get claude-remote--ui-server :auth-key)
      (error "claude-remote: the Emacs server for instances has no key")))

(defun claude-remote--write-server-file (where session-id port)
  "Write the server file of SESSION-ID naming PORT and this Emacs's key."
  (claude-remote--write-private
   (claude-remote--state-file where session-id ".server")
   (format "127.0.0.1:%d %d\n%s" port (emacs-pid) (claude-remote--ui-server-key))
   #o600))

(defun claude-remote-call (session-id function &rest args)
  "Call FUNCTION with ARGS for the instance SESSION-ID.
Each string in ARGS that is an absolute file name is mapped with
`claude-remote-to-emacs'.  Signal an error when this Emacs does not own
the instance.  For `emacsclient --eval' from the instance's machine."
  (let ((side (gethash session-id claude-remote--sides)))
    (unless (and side (eq (claude-remote--side-state side) 'owned))
      (error "Emacs on %s does not hold the Claude instance %s" (system-name) session-id))
    (apply function (mapcar (lambda (arg)
                              (if (and (stringp arg) (string-prefix-p "/" arg))
                                  (claude-remote-to-emacs session-id arg)
                                arg))
                            args))))

;;;; Ports (research R5)

(defun claude-remote--port (side key)
  "Return the port KEY of SIDE's record."
  (alist-get key (claude-remote--side-record side)))

(defun claude-remote--draw-port (taken)
  "Return a port of claude-code-ide's range free here and not in TAKEN."
  (let ((min (car claude-code-ide-mcp-port-range))
        (max (cdr claude-code-ide-mcp-port-range)))
    (or (cl-loop repeat 200
                 for port = (+ min (random (- max min)))
                 when (and (not (memq port taken)) (claude-remote--free-port-p port))
                 return port)
        (error "claude-remote: no free port in %d-%d" min max))))

(defun claude-remote--draw-ports ()
  "Return an alist of four distinct ports, free here, by record field."
  (let (taken)
    (mapcar (lambda (key)
              (let ((port (claude-remote--draw-port taken)))
                (push port taken)
                (cons key port)))
            claude-remote--port-keys)))

(defun claude-remote--channel-name (key)
  "Return the user's name of the channel on the port KEY."
  (pcase key
    ((or 'idePort 'ideUpstreamPort) "IDE connection")
    ('toolsPort "Emacs tools")
    ('emacsServerPort "Emacs server")))

(defun claude-remote--instance-name (record)
  "Return the name of RECORD's instance for messages."
  (let ((name (alist-get 'name record)))
    (if (stringp name) name
      (file-name-nondirectory (directory-file-name (alist-get 'projectDir record))))))

(defun claude-remote--not-restored (side key)
  "Tell the user that SIDE's channel on the port KEY is not restored."
  (message "Claude \"%s\": the %s cannot be restored (port %d is in use).  \
M-x claude-remote-restart continues the conversation in a new process."
           (claude-remote--instance-name (claude-remote--side-record side))
           (claude-remote--channel-name key) (claude-remote--port side key)))

;;;; Rex

(defun claude-remote--rexel-call (buffer method payload &optional timeout)
  "Call METHOD with PAYLOAD on the Rex connection of BUFFER and wait.
Return the result; signal on an error or after TIMEOUT seconds (5)."
  (let ((conn (buffer-local-value 'rexel--conn buffer))
        done result failure)
    (rexel--request conn method payload
                    (lambda (r err) (setq done t result r failure err)))
    (let ((deadline (+ (float-time) (or timeout 5))))
      (while (and (not done) (< (float-time) deadline))
        (accept-process-output nil 0.05)))
    (cond ((not done) (error "claude-remote: Rex %s did not answer" method))
          (failure (error "claude-remote: Rex %s: %S" method failure))
          (t result))))

(defun claude-remote--session-blocks (buffer)
  "Return the ids of the blocks of BUFFER's Rex session."
  (mapcar (lambda (block) (alist-get 'block_id block))
          (alist-get 'blocks (claude-remote--rexel-call
                              buffer "session.list_blocks"
                              `((session_id . ,(rexel-session-id buffer)))))))

(defun claude-remote--close-block (buffer block-id)
  "Close BLOCK-ID of BUFFER's Rex session on its server."
  (claude-remote--rexel-call buffer "block.close"
                             `((session_id . ,(rexel-session-id buffer))
                               (block_id . ,block-id))))

(defun claude-remote--forward-of (buffer port)
  "Return the reverse forward of PORT opened from BUFFER, or nil."
  (cl-find-if (lambda (forward)
                (and (eq (rexel--forward-buffer forward) buffer)
                     (rexel--forward-reverse forward)
                     (eql (rexel--forward-port forward) port)))
              rexel--forwards))

(defun claude-remote--open-forward (buffer port)
  "Open a reverse forward of PORT from the block BUFFER; return it.
Wait until the server listens and has its tunnel block; the port it
listens on may differ from PORT."
  (with-current-buffer buffer
    (rexel-port-forward-reverse port))
  (let ((deadline (+ (float-time) claude-remote-forward-timeout))
        forward)
    (while (and (not (and (setq forward (claude-remote--forward-of buffer port))
                          (rexel--forward-listen-port forward)
                          (rexel--forward-block forward)))
                (< (float-time) deadline))
      (accept-process-output nil 0.05))
    (unless (and forward (rexel--forward-listen-port forward))
      (when forward (ignore-errors (rexel-port-forward-close forward)))
      (error "claude-remote: the forward of port %d did not open in %ss"
             port claude-remote-forward-timeout))
    forward))

(defun claude-remote--close-forward (forward)
  "Close FORWARD if rexel still has it."
  (when (memq forward rexel--forwards)
    (ignore-errors (rexel-port-forward-close forward))))

(defun claude-remote--rebind-ide-server (side port)
  "Move SIDE's IDE server to PORT."
  (let ((session (claude-remote--side-session side)))
    (ignore-errors (websocket-server-close (claude-code-ide-mcp-session-server session)))
    (let* ((claude-code-ide-mcp-port-range (cons port (1+ port)))
           (server-and-port (claude-code-ide-mcp--find-free-port session)))
      (setf (cl-struct-slot-value 'claude-code-ide-mcp-session 'server session)
            (car server-and-port)
            (cl-struct-slot-value 'claude-code-ide-mcp-session 'port session)
            (cdr server-and-port)))))

(defconst claude-remote--forwarded-keys '(ideUpstreamPort toolsPort emacsServerPort)
  "The ports an owner on another machine forwards, by record field.")

(defun claude-remote--ports (side)
  "Return the four ports of SIDE's record as an alist."
  (mapcar (lambda (key) (cons key (claude-remote--port side key)))
          claude-remote--port-keys))

(defun claude-remote--open-forwards (side buffer redraw)
  "Open SIDE's three reverse forwards from the block BUFFER.
When the server listens on another port: with REDRAW draw that port
again (at most 5 times, then signal), else tell the user the channel is
not restored.  Set SIDE's forwards and return them."
  (let ((pending claude-remote--forwarded-keys)
        (attempts 0)
        forwards)
    (while pending
      (let (bad)
        (dolist (key pending)
          (let* ((port (claude-remote--port side key))
                 (forward (claude-remote--open-forward buffer port)))
            (if (eql (rexel--forward-listen-port forward) port)
                (push forward forwards)
              (claude-remote--close-forward forward)
              (push key bad))))
        (setf (claude-remote--side-forwards side) forwards)
        (setq pending nil)
        (when bad
          (if (not redraw)
              (mapc (lambda (key) (claude-remote--not-restored side key)) bad)
            (when (>= (cl-incf attempts) 5)
              (error "claude-remote: port %d is taken on %s; gave up after 5 draws"
                     (claude-remote--port side (car bad))
                     (claude-remote--side-prefix side)))
            (dolist (key bad)
              (let ((port (claude-remote--draw-port
                           (mapcar #'cdr (claude-remote--ports side)))))
                (setf (alist-get key (claude-remote--side-record side)) port)
                (when (eq key 'ideUpstreamPort)
                  (claude-remote--rebind-ide-server side port))))
            (setq pending bad)))))
    forwards))

(defun claude-remote--open-relays (side strict)
  "Open SIDE's relays on its tools and Emacs server ports.
With STRICT a port in use signals; without, the user is told."
  (dolist (pair (list (cons 'toolsPort (claude-code-ide-mcp-server-ensure-server))
                      (cons 'emacsServerPort (claude-remote--ui-server-ensure))))
    (when (cdr pair)
      (condition-case err
          (push (claude-remote--relay-open (claude-remote--port side (car pair)) (cdr pair))
                (claude-remote--side-relays side))
        (file-error
         (if strict (signal (car err) (cdr err))
           (claude-remote--not-restored side (car pair))))))))

(defun claude-remote--close-channels (side)
  "Close SIDE's forwards and relays."
  (mapc #'claude-remote--close-forward (claude-remote--side-forwards side))
  (mapc #'claude-remote--relay-close (claude-remote--side-relays side))
  (setf (claude-remote--side-forwards side) nil
        (claude-remote--side-relays side) nil))

(defun claude-remote--tunnel-blocks (side)
  "Return the ids of SIDE's tunnel blocks as a vector."
  (vconcat (delq nil (mapcar #'rexel--forward-block (claude-remote--side-forwards side)))))

;;;; Start and take-up

(defvar claude-remote--adopting nil
  "The record of the instance being taken up, while it is.")

(defvar claude-remote--restarting nil
  "The Rex session label and conversation id of a restart, while it runs.")

(defun claude-remote--create-session (orig project-dir session-id &optional instance-name)
  "Around advice for `claude-code-ide-mcp-create-session'.
Bind the IDE server to the instance's IDE upstream port and give the
session the instance's token: new ones for a start, the record's for a
take-up.  ORIG is called with PROJECT-DIR, SESSION-ID and INSTANCE-NAME."
  (if (not claude-remote-mode)
      (funcall orig project-dir session-id instance-name)
    (let* ((record (or (copy-alist claude-remote--adopting)
                       `((version . ,claude-remote--record-version)
                         (sessionId . ,session-id)
                         (name . ,(or instance-name :null))
                         (projectDir . ,(directory-file-name
                                         (file-local-name (expand-file-name project-dir))))
                         ,@(claude-remote--draw-ports)
                         (owner . :null)
                         (tunnelBlocks . [])
                         (started . ,(format-time-string "%FT%TZ" nil t)))))
           (side (claude-remote--make-side
                  :prefix (file-remote-p project-dir) :record record :state 'starting
                  :dir project-dir :adopt (and claude-remote--adopting t)
                  :restart claude-remote--restarting))
           (upstream (alist-get 'ideUpstreamPort record))
           (session (if (claude-remote--free-port-p upstream)
                        (let ((claude-code-ide-mcp-port-range (cons upstream (1+ upstream))))
                          (funcall orig project-dir session-id instance-name))
                      (claude-remote--not-restored side 'ideUpstreamPort)
                      (funcall orig project-dir session-id instance-name))))
      (setf (claude-remote--side-token side)
            (if claude-remote--adopting
                (claude-remote--read-token project-dir session-id)
              (claude-remote--new-token))
            (claude-remote--side-session side) session
            (cl-struct-slot-value 'claude-code-ide-mcp-session 'auth-token session)
            (claude-remote--side-token side))
      (puthash session-id side claude-remote--sides)
      session)))

(defvar-local claude-remote--buffer-session-id nil
  "The id of the instance whose Claude this block buffer runs.")

(defun claude-remote--setup-buffer (side buffer)
  "Make BUFFER the instance buffer of SIDE; return the stand-in process."
  (let ((id (alist-get 'sessionId (claude-remote--side-record side))))
    (with-current-buffer buffer
      (when (fboundp 'claude-code-ide--disable-ghostel-title-tracking)
        (claude-code-ide--disable-ghostel-title-tracking))
      (setq-local ghostel-kill-buffer-on-exit nil)
      (when (fboundp 'claude-code-ide--apply-ghostel-evil-escape)
        (claude-code-ide--apply-ghostel-evil-escape))
      (setq-local claude-remote--buffer-session-id id)
      (setq header-line-format nil)
      (add-hook 'kill-buffer-hook #'claude-remote--buffer-killed -50 t))
    (setf (claude-remote--side-buffer side) buffer
          (claude-remote--side-stand-in side)
          (make-pipe-process :name (format "claude-remote %s" id) :noquery t))))

(defun claude-remote--send-return (buffer)
  "Type return in the terminal BUFFER."
  (with-current-buffer buffer
    (ghostel-send-key "return")))

(defun claude-remote--connect (side buffer strict)
  "Open SIDE's forwards from BUFFER (for a remote instance) and relays.
STRICT draws ports again and signals; otherwise a channel that cannot be
opened is reported.  Then write the server file and the record."
  (let ((where (claude-remote--side-dir side))
        (id (alist-get 'sessionId (claude-remote--side-record side))))
    (when (claude-remote--side-prefix side)
      (claude-remote--open-forwards side buffer strict))
    (claude-remote--open-relays side strict)
    (claude-remote--write-server-file where id (claude-remote--port side 'emacsServerPort))
    (let ((record (claude-remote--side-record side)))
      (setf (alist-get 'rexSession record) (rexel-session-id buffer)
            (alist-get 'rexBlock record) (rexel-block-id buffer)
            (alist-get 'owner record) (claude-remote--owner (claude-remote--side-prefix side))
            (alist-get 'tunnelBlocks record) (claude-remote--tunnel-blocks side))
      (setf (claude-remote--side-record side) (claude-remote--write-record where record)))))

(defun claude-remote--undo (side tab)
  "Undo a start or take-up of SIDE that failed; close TAB if it was opened."
  (let ((record (claude-remote--side-record side))
        (where (claude-remote--side-dir side)))
    (claude-remote--close-channels side)
    (when (process-live-p (claude-remote--side-stand-in side))
      (delete-process (claude-remote--side-stand-in side)))
    (remhash (alist-get 'sessionId record) claude-remote--sides)
    (if (claude-remote--side-adopt side)
        (ignore-errors (delete-file (claude-remote--state-file
                                     where (alist-get 'sessionId record) ".server")))
      (claude-remote--remove-files where record))
    (when (buffer-live-p tab)
      (with-current-buffer tab
        (kill-local-variable 'claude-remote--buffer-session-id))
      (let ((kill-buffer-query-functions nil))
        (kill-buffer tab)))))

(defun claude-remote--open-tab (side label command)
  "Open the Rex tab of SIDE's instance in the Rex session LABEL, or the project's.
The tab's block runs COMMAND, a program and its arguments."
  (let ((default-directory (file-name-as-directory (claude-remote--side-dir side))))
    (funcall claude-remote-open-tab-function
             (or label (funcall claude-remote-session-label-function))
             (format "claude: %s" (claude-remote--instance-name
                                   (claude-remote--side-record side)))
             command)))

(defun claude-remote--launch-command (launcher &rest arguments)
  "Return the command a tab runs LAUNCHER, a local file name, with ARGUMENTS.
It waits for a line on the terminal before it execs the launcher: the
tab opens before the launcher, its token and the channels Claude needs
exist, and return is typed once they do.  The tab starts no interactive
shell, so Claude starts without waiting for its startup files."
  (append (list "sh" "-c" "read _ && exec sh \"$0\" \"$@\"" launcher)
          arguments))

(defun claude-remote--create-terminal (orig buffer-name working-dir port continue resume session-id)
  "Around advice for `claude-code-ide--create-terminal-session'.
Under `claude-remote-mode' run Claude in a Rex tab (research R1, R6) or
adopt the block of an instance taken up.  Return (BUFFER . PROCESS),
PROCESS a stand-in that lives as long as the block.  ORIG is called with
BUFFER-NAME, WORKING-DIR, PORT, CONTINUE, RESUME and SESSION-ID otherwise."
  (let ((side (and claude-remote-mode (gethash session-id claude-remote--sides))))
    (if (not side)
        (funcall orig buffer-name working-dir port continue resume session-id)
      (let* ((where (claude-remote--side-dir side))
             (adopt (claude-remote--side-adopt side))
             (restart (claude-remote--side-restart side))
             (tab nil)
             (done nil))
        (unwind-protect
            (let ((buffer
                   (cond ((or restart (not adopt))
                          (setq tab (claude-remote--open-tab
                                     side (car restart)
                                     (apply #'claude-remote--launch-command
                                            (file-local-name
                                             (claude-remote--state-file where session-id ".sh"))
                                            (and restart (list "--resume" (cadr restart)))))))
                         ((rexel-block-buffer
                           (alist-get 'rexBlock (claude-remote--side-record side))))
                         (t (error "claude-remote: the block of %s has no buffer here"
                                   session-id)))))
              (claude-remote--connect side buffer (not adopt))
              (unless adopt
                (claude-remote--write-token where session-id (claude-remote--side-token side))
                (claude-remote--write-launcher
                 where (claude-remote--side-record side) continue resume))
              (let ((process (claude-remote--setup-buffer side buffer)))
                (setf (claude-remote--side-state side) 'owned
                      (claude-remote--side-adopt side) nil
                      (claude-remote--side-restart side) nil)
                (cond ((or restart (not adopt))
                       (claude-remote--send-return buffer))
                      ((not (claude-remote--proxy-running-p side))
                       (message "Claude \"%s\": its IDE proxy is not running.  \
M-x claude-remote-restart continues the conversation in a new process."
                                (claude-remote--instance-name
                                 (claude-remote--side-record side)))))
                (setq done t)
                (cons buffer process)))
          (unless done
            (setf (claude-remote--side-adopt side) (and adopt (not restart)))
            (claude-remote--undo side tab)))))))

(defun claude-remote--proxy-running-p (side)
  "Return non-nil when the IDE proxy of SIDE's instance runs.
It is a child of Claude, whose pid the launcher wrote."
  (let* ((where (claude-remote--side-dir side))
         (id (alist-get 'sessionId (claude-remote--side-record side)))
         (pid (ignore-errors
                (with-temp-buffer
                  (insert-file-contents (claude-remote--state-file where id ".pid"))
                  (string-to-number (buffer-string))))))
    (and pid (> pid 0)
         (let ((default-directory (file-name-as-directory where)))
           (with-temp-buffer
             (and (eql 0 (ignore-errors
                           (process-file "ps" nil t nil "-o" "args=" "--ppid"
                                         (number-to-string pid))))
                  (progn (goto-char (point-min))
                         (search-forward claude-remote-ide-proxy-program nil t))))))))

;;;; The instance's end and release

(defun claude-remote--buffer-killed ()
  "Release or end the instance of this block buffer as it is killed.
A detach drops the session from the connection before it kills the
session's buffers, which releases; any other kill ends the instance."
  (when-let* ((id claude-remote--buffer-session-id)
              (side (gethash id claude-remote--sides)))
    (when (and (eq (claude-remote--side-state side) 'owned)
               (eq (claude-remote--side-buffer side) (current-buffer)))
      (if (null (rexel-session-label))
          (condition-case err
              (claude-remote-release id 'buffer-dying)
            (error (message "claude-remote: releasing %s: %s" id
                            (error-message-string err))))
        (when (process-live-p (claude-remote--side-stand-in side))
          (delete-process (claude-remote--side-stand-in side)))))))

(defun claude-remote--cleanup (session &rest _)
  "After advice for `claude-code-ide--cleanup-session': end SESSION's instance.
An owned instance has ended: its channels close and its files go.  One
released or taken over keeps its files."
  (let* ((id (claude-remote--session-id session))
         (side (gethash id claude-remote--sides)))
    (when (and side (eq (claude-remote--side-session side) session))
      (claude-remote--close-channels side)
      (when (process-live-p (claude-remote--side-stand-in side))
        (delete-process (claude-remote--side-stand-in side)))
      (when (memq (claude-remote--side-state side) '(owned starting))
        (remhash id claude-remote--sides)
        (claude-remote--remove-files (claude-remote--side-dir side)
                                     (claude-remote--side-record side))))))

(defun claude-remote--owned-ids ()
  "Return the ids of the instances this Emacs owns."
  (let (ids)
    (maphash (lambda (id side)
               (when (eq (claude-remote--side-state side) 'owned) (push id ids)))
             claude-remote--sides)
    ids))

(defun claude-remote--read-owned (prompt)
  "Read the id of an instance this Emacs owns with PROMPT.
The instance of the current buffer is taken without asking."
  (or (and claude-remote--buffer-session-id
           (member claude-remote--buffer-session-id (claude-remote--owned-ids))
           claude-remote--buffer-session-id)
      (let ((ids (or (claude-remote--owned-ids)
                     (user-error "This Emacs holds no Claude instance"))))
        (completing-read prompt ids nil t))))

(defun claude-remote-release (session-id &optional buffer-dying)
  "Release the instance SESSION-ID: it runs on, this Emacs lets go.
Close its forwards and relays, stop its IDE server, remove its server
file and write a null owner; the lockfile, token, proxy and launcher
stay.  BUFFER-DYING non-nil means its buffer is being killed."
  (interactive (list (claude-remote--read-owned "Release Claude instance: ")))
  (let ((side (or (gethash session-id claude-remote--sides)
                  (user-error "No Claude instance %s here" session-id))))
    (unless (eq (claude-remote--side-state side) 'owned)
      (user-error "This Emacs does not hold Claude instance %s" session-id))
    (setf (claude-remote--side-state side) 'released)
    (claude-remote--close-channels side)
    (let ((where (claude-remote--side-dir side))
          (record (claude-remote--side-record side)))
      (unwind-protect
          (progn
            (ignore-errors (delete-file (claude-remote--state-file where session-id ".server")))
            (setf (alist-get 'owner record) :null
                  (alist-get 'tunnelBlocks record) [])
            (setf (claude-remote--side-record side) (claude-remote--write-record where record)))
        (claude-code-ide--cleanup-session (claude-remote--side-session side) t)
        (when (process-live-p (claude-remote--side-stand-in side))
          (delete-process (claude-remote--side-stand-in side)))
        (let ((buffer (claude-remote--side-buffer side)))
          (when (and (buffer-live-p buffer) (not buffer-dying))
            (with-current-buffer buffer
              (setq header-line-format
                    "Released: M-x claude-remote-resume takes it up"))))))
    (message "Released Claude \"%s\"; it runs on"
             (claude-remote--instance-name (claude-remote--side-record side)))))

(defun claude-remote--release-all ()
  "Release every instance this Emacs owns, for Emacs exit.
Each machine gets `claude-remote-release-timeout' seconds; what is left
then is let go without writing, and the next Emacs that finds the
instance's tunnels gone takes it up as unowned."
  (let ((groups nil))
    (dolist (id (claude-remote--owned-ids))
      (push id (alist-get (claude-remote--side-prefix (gethash id claude-remote--sides))
                          groups nil nil #'equal)))
    (pcase-dolist (`(,prefix . ,ids) groups)
      (with-timeout (claude-remote-release-timeout
                     (message "claude-remote: %s did not answer in time"
                              (or prefix "this machine"))
                     (dolist (id ids)
                       (when-let* ((side (gethash id claude-remote--sides))
                                   ((eq (claude-remote--side-state side) 'owned)))
                         (setf (claude-remote--side-state side) 'released)
                         (claude-remote--close-channels side))))
        (dolist (id ids)
          (condition-case err
              (claude-remote-release id)
            (error (message "claude-remote: releasing %s: %s" id
                            (error-message-string err)))))))))

;;;; Take-up (research R8, R9)

(defun claude-remote--owner-is-me-p (owner)
  "Return non-nil when the record's OWNER is this Emacs."
  (and (consp owner)
       claude-remote--owner-token
       (equal (alist-get 'host owner) (system-name))
       (equal (alist-get 'pid owner) (emacs-pid))
       (equal (alist-get 'token owner) claude-remote--owner-token)))

(defun claude-remote--take-up (where record)
  "Take up the instance RECORD on the machine WHERE names; return its session.
It is registered with claude-code-ide as a start registers an instance,
under the record's id and name."
  (require 'claude-code-ide)
  (let* ((id (alist-get 'sessionId record))
         (name (alist-get 'name record))
         (claude-remote--adopting record)
         (default-directory (file-name-as-directory
                             (concat (or (file-remote-p where) "")
                                     (alist-get 'projectDir record))))
         (current-prefix-arg '(4)))
    (cl-letf (((symbol-function 'claude-code-ide--generate-session-id) (lambda (_) id))
              ((symbol-function 'claude-code-ide--read-instance-name)
               (lambda (&rest _) (and (stringp name) name))))
      (claude-code-ide--start-session))
    (claude-remote--side-session (gethash id claude-remote--sides))))

(defun claude-remote--session-buffer (rex-session)
  "Return a block buffer of the Rex session REX-SESSION, by id or label."
  (cl-find-if (lambda (buffer)
                (or (equal (rexel-session-id buffer) rex-session)
                    (equal (rexel-session-label buffer) rex-session)))
              (rexel-block-buffers)))

(defun claude-remote--held-message (record)
  "Return the refusal for RECORD, held by another Emacs."
  (format "Claude \"%s\" is held by Emacs on %s.  Run M-x claude-remote-release \
there, or close that Emacs."
          (claude-remote--instance-name record)
          (alist-get 'host (alist-get 'owner record))))

(defun claude-remote-resume (&optional rex-session)
  "Take up the instances of REX-SESSION, by default the current project's.
REX-SESSION is a Rex session id or label.  Return the sessions taken up."
  (interactive)
  (require 'rexel nil t)
  (let* ((buffer (or (if rex-session (claude-remote--session-buffer rex-session)
                       (if (rexel-block-p) (current-buffer)
                         (claude-remote--session-buffer
                          (funcall claude-remote-session-label-function))))
                     (user-error "No attached Rex session %s" (or rex-session ""))))
         (sid (rexel-session-id buffer))
         (where (file-name-as-directory
                 (or (file-remote-p (buffer-local-value 'default-directory buffer)) "/")))
         (blocks (claude-remote--session-blocks buffer))
         (taken nil)
         (held nil))
    (dolist (record (claude-remote--read-records where))
      (when (equal (alist-get 'rexSession record) sid)
        (let ((owner (alist-get 'owner record))
              (side (gethash (alist-get 'sessionId record) claude-remote--sides)))
          (cond
           ((not (member (alist-get 'rexBlock record) blocks))
            (message "Claude \"%s\" has ended; its files are removed (found stale)"
                     (claude-remote--instance-name record))
            (claude-remote--remove-files where record))
           ((and side (eq (claude-remote--side-state side) 'owned)))
           ((or (not (consp owner))
                (claude-remote--owner-is-me-p owner)
                (not (seq-some (lambda (bid) (member bid blocks))
                               (alist-get 'tunnelBlocks record))))
            (push (claude-remote--take-up where record) taken))
           (t (push record (alist-get (alist-get 'token owner) held nil nil #'equal)))))))
    (pcase-dolist (`(,_token . ,records) held)
      (cond
       ((not claude-remote-take-over)
        (dolist (record records)
          (message "%s" (claude-remote--held-message record))))
       ((y-or-n-p (format "Claude \"%s\" is held by Emacs on %s.  Take it over? "
                          (mapconcat #'claude-remote--instance-name records "\", \"")
                          (alist-get 'host (alist-get 'owner (car records)))))
        (dolist (record records)
          (seq-doseq (bid (alist-get 'tunnelBlocks record))
            (condition-case err
                (claude-remote--close-block buffer bid)
              (error (message "claude-remote: closing tunnel %s: %s"
                              bid (error-message-string err)))))
          (push (claude-remote--take-up where record) taken)))))
    (nreverse taken)))

(defun claude-remote--attach-rex-session (directory sid)
  "Attach the Rex session SID on the server of DIRECTORY; return non-nil once it is.
An attached session counts at once.  Waits at most
`claude-remote-attach-timeout' seconds."
  (or (and (claude-remote--session-buffer sid) t)
      (let ((default-directory directory)
            (deadline (+ (float-time) claude-remote-attach-timeout))
            (done nil))
        (condition-case err
            (rexel--connect-directory
             (lambda (conn)
               (rexel--attach conn sid (lambda (_view) (setq done t)))))
          (error (message "claude-remote: attaching Rex session %s: %s"
                          sid (error-message-string err))))
        (while (and (not done) (< (float-time) deadline))
          (accept-process-output nil 0.05))
        done)))

(defun claude-remote-take-up-project (&optional directory)
  "Take up the running instances of the project DIRECTORY this Emacs does not own.
DIRECTORY defaults to `default-directory'.  Their Rex sessions are
attached first, which a restarted Emacs has not done yet.  Return the
sessions taken up, nil when the project has no instance running."
  (require 'rexel nil t)
  (let* ((directory (file-name-as-directory (expand-file-name (or directory default-directory))))
         (project (directory-file-name (file-local-name directory)))
         (sids nil))
    (dolist (record (claude-remote--read-records directory))
      (let ((side (gethash (alist-get 'sessionId record) claude-remote--sides))
            (sid (alist-get 'rexSession record)))
        (when (and (equal (alist-get 'projectDir record) project)
                   (stringp sid)
                   (not (and side (eq (claude-remote--side-state side) 'owned))))
          (cl-pushnew sid sids :test #'equal))))
    (cl-loop for sid in (nreverse sids)
             when (claude-remote--attach-rex-session directory sid)
             append (claude-remote-resume sid))))

(defun claude-remote--mark-taken-over (side record)
  "Mark SIDE taken over by the owner of RECORD, as read now."
  (let ((host (alist-get 'host (alist-get 'owner record))))
    (setf (claude-remote--side-state side) 'taken-over
          (claude-remote--side-record side) record)
    (claude-remote--close-channels side)
    (claude-code-ide--cleanup-session (claude-remote--side-session side) t)
    (when (process-live-p (claude-remote--side-stand-in side))
      (delete-process (claude-remote--side-stand-in side)))
    (when (buffer-live-p (claude-remote--side-buffer side))
      (with-current-buffer (claude-remote--side-buffer side)
        (setq header-line-format (format "Taken over by %s" host))))
    (message "Claude \"%s\" was taken over by Emacs on %s"
             (claude-remote--instance-name record) host)))

(defun claude-remote--forward-closed (_conn bid)
  "After advice for `rexel--forward-block-closed': notice a take-over.
The owner of a forward whose tunnel block BID closed re-reads the record
and, finding another owner, lets the instance go."
  (let (found)
    (maphash (lambda (_id side)
               (when (and (eq (claude-remote--side-state side) 'owned)
                          (seq-contains-p (alist-get 'tunnelBlocks
                                                     (claude-remote--side-record side))
                                          bid))
                 (push side found)))
             claude-remote--sides)
    (dolist (side found)
      (let ((now (ignore-errors
                   (claude-remote--read-record
                    (claude-remote--side-dir side)
                    (alist-get 'sessionId (claude-remote--side-record side))))))
        (when (and now (consp (alist-get 'owner now))
                   (not (claude-remote--owner-is-me-p (alist-get 'owner now))))
          (claude-remote--mark-taken-over side now))))))

(defun claude-remote--reconnected ()
  "Open again the forwards of owned instances that rexel closed.
Run on a timer: once a block's stream is live again after rexel
redialled, the missing forwards of its instance are opened and waited
for.  The IDE proxy redials by itself; nothing is restarted."
  (maphash
   (lambda (_id side)
     (let ((buffer (claude-remote--side-buffer side)))
       (when (and (eq (claude-remote--side-state side) 'owned)
                  (claude-remote--side-prefix side)
                  (buffer-live-p buffer)
                  (rexel-block-live-p buffer))
         (let ((open (cl-remove-if-not (lambda (f) (memq f rexel--forwards))
                                       (claude-remote--side-forwards side))))
           (dolist (key claude-remote--forwarded-keys)
             (let ((port (claude-remote--port side key)))
               (unless (or (cl-find port open :key #'rexel--forward-port)
                           (memq key (claude-remote--side-lost side)))
                 (condition-case err
                     (let ((forward (claude-remote--open-forward buffer port)))
                       (if (eql (rexel--forward-listen-port forward) port)
                           (push forward open)
                         (claude-remote--close-forward forward)
                         ;; Retrying every 2 s only repeats the message.
                         (push key (claude-remote--side-lost side))
                         (claude-remote--not-restored side key)))
                   (error (message "claude-remote: %s" (error-message-string err)))))))
           (setf (claude-remote--side-forwards side) open)))))
   claude-remote--sides))

(defvar claude-remote--watch-timer nil
  "Timer that reopens forwards after a Rex connection came back.")

(defvar claude-remote--attached nil
  "Block buffers made since the last take-up on attach ran.")

(defvar claude-remote--attach-timer nil
  "Idle timer of the next take-up on attach.")

(defun claude-remote--block-mode-hook ()
  "Schedule one take-up per Rex session after an attach made block buffers."
  (push (current-buffer) claude-remote--attached)
  (unless (timerp claude-remote--attach-timer)
    (setq claude-remote--attach-timer
          (run-with-idle-timer 0.5 nil #'claude-remote--resume-attached))))

(defun claude-remote--resume-attached ()
  "Run `claude-remote-resume' once for each session of the new block buffers.
A buffer that is already an instance's, as a tab this Emacs just opened
for a start is, does not count."
  (let ((buffers claude-remote--attached)
        (sessions nil))
    (setq claude-remote--attached nil
          claude-remote--attach-timer nil)
    (dolist (buffer buffers)
      (when-let* (((buffer-live-p buffer))
                  ((not (buffer-local-value 'claude-remote--buffer-session-id buffer)))
                  (sid (rexel-session-id buffer)))
        (unless (member sid sessions)
          (push sid sessions)
          (condition-case err
              (claude-remote-resume sid)
            (error (message "claude-remote: taking up instances: %s"
                            (error-message-string err)))))))))

;;;; Restart (research R16)

(defun claude-remote--wait-quiet (buffer seconds)
  "Wait until BUFFER did not change for SECONDS, at most a minute."
  (let ((deadline (+ (float-time) 60))
        (tick nil)
        (since (float-time)))
    (while (and (buffer-live-p buffer)
                (< (- (float-time) since) seconds)
                (< (float-time) deadline))
      (let ((now (buffer-modified-tick buffer)))
        (unless (eql now tick) (setq tick now since (float-time))))
      (accept-process-output nil 0.2))))

(defun claude-remote--conversation-id (where record)
  "Return the conversation id of RECORD's Claude, or nil.
It is read from `sessions/<pid>.json' in the Claude configuration of
the instance's machine, the pid from the launcher's pid file."
  (ignore-errors
    (let* ((id (alist-get 'sessionId record))
           (pid (with-temp-buffer
                  (insert-file-contents (claude-remote--state-file where id ".pid"))
                  (string-trim (buffer-string))))
           (file (concat (file-name-as-directory (claude-remote--claude-config-dir where))
                         "sessions/" pid ".json")))
      (alist-get 'sessionId (claude-remote--read-json-file file)))))

(defun claude-remote--read-instance (prompt)
  "Read the id of an instance known here with PROMPT."
  (or claude-remote--buffer-session-id
      (let (ids)
        (maphash (lambda (id _) (push id ids)) claude-remote--sides)
        (completing-read prompt (or ids (user-error "No Claude instance known here"))
                         nil t))))

(defun claude-remote-restart (session-id)
  "End Claude of SESSION-ID and start it again on the same conversation.
For an instance whose IDE proxy is not running (FR-018).  It runs in a
new tab of the same Rex session, with the recorded ports and token."
  (interactive (list (claude-remote--read-instance "Restart Claude instance: ")))
  (let* ((side (gethash session-id claude-remote--sides))
         (where (if side (claude-remote--side-dir side) default-directory))
         (record (or (claude-remote--read-record where session-id)
                     (user-error "No record of Claude instance %s" session-id)))
         (buffer (rexel-block-buffer (alist-get 'rexBlock record)))
         (conversation (claude-remote--conversation-id where record)))
    (unless conversation
      (user-error "Claude \"%s\": no conversation id found; nothing changed"
                  (claude-remote--instance-name record)))
    (unless (buffer-live-p buffer)
      (user-error "Claude \"%s\": its Rex block is not shown here"
                  (claude-remote--instance-name record)))
    (claude-remote--wait-quiet buffer 2)
    (let ((label (rexel-session-label buffer)))
      (when (and side (eq (claude-remote--side-state side) 'owned))
        (claude-remote-release session-id))
      (with-current-buffer buffer
        (remove-hook 'kill-buffer-hook #'claude-remote--buffer-killed t)
        (kill-local-variable 'claude-remote--buffer-session-id))
      (claude-remote--close-block buffer (alist-get 'rexBlock record))
      (let ((claude-remote--restarting (list label conversation)))
        (claude-remote--take-up where (claude-remote--read-record where session-id))))))

;;;; Listing

(defvar-local claude-remote--list-where nil
  "The machine whose instances this list shows.")

(defun claude-remote--list-state (record)
  "Return the state of RECORD's instance as seen from this Emacs."
  (let ((side (gethash (alist-get 'sessionId record) claude-remote--sides))
        (owner (alist-get 'owner record)))
    (cond ((and side (eq (claude-remote--side-state side) 'owned)) "owned here")
          ((not (consp owner)) "released")
          ((claude-remote--owner-is-me-p owner) "owned here")
          (t "held"))))

(defun claude-remote--list-refresh ()
  "Fill the instance list from the machine's records."
  (setq tabulated-list-entries
        (mapcar (lambda (record)
                  (let ((owner (alist-get 'owner record)))
                    (list (alist-get 'sessionId record)
                          (vector (claude-remote--instance-name record)
                                  (alist-get 'projectDir record)
                                  (if (consp owner) (format "%s" (alist-get 'host owner)) "-")
                                  (claude-remote--list-state record)))))
                (claude-remote--read-records claude-remote--list-where))))

(defun claude-remote-list-take-up ()
  "Take up the instances of the Rex session of the instance at point."
  (interactive)
  (let* ((id (or (tabulated-list-get-id) (user-error "No instance here")))
         (record (claude-remote--read-record claude-remote--list-where id)))
    (claude-remote-resume (alist-get 'rexSession record))
    (revert-buffer)))

(defun claude-remote-list-release ()
  "Release the instance at point."
  (interactive)
  (claude-remote-release (or (tabulated-list-get-id) (user-error "No instance here")))
  (revert-buffer))

(defvar-keymap claude-remote-list-mode-map
  :parent tabulated-list-mode-map
  "RET" #'claude-remote-list-take-up
  "r" #'claude-remote-list-release)

(define-derived-mode claude-remote-list-mode tabulated-list-mode "Claude instances"
  "The Claude instances of a machine, from their records."
  (setq tabulated-list-format
        [("Name" 20 t) ("Project" 40 t) ("Owner" 16 t) ("State" 12 t)])
  (add-hook 'tabulated-list-revert-hook #'claude-remote--list-refresh nil t)
  (tabulated-list-init-header))

(defun claude-remote-list (&optional where)
  "Show the Claude instances of the machine of WHERE.
WHERE defaults to `default-directory'."
  (interactive)
  (let ((where (or where default-directory)))
    (with-current-buffer (get-buffer-create
                          (format "*Claude instances%s*"
                                  (if (file-remote-p where)
                                      (concat " " (file-remote-p where))
                                    "")))
      (claude-remote-list-mode)
      (setq claude-remote--list-where where)
      (claude-remote--list-refresh)
      (tabulated-list-print)
      (pop-to-buffer (current-buffer)))))

;;;; The mode

(defconst claude-remote--advice
  '((claude-code-ide-mcp-create-session :around claude-remote--create-session)
    (claude-code-ide--create-terminal-session :around claude-remote--create-terminal)
    (claude-code-ide-mcp--handle-tools-call :around claude-remote--ide-tools-call)
    (claude-code-ide-mcp--send-notification :filter-args claude-remote--notification)
    (claude-code-ide-mcp-http-server--handle-tools-call :around claude-remote--http-tools-call)
    (claude-code-ide-mcp--create-lockfile :around claude-remote--lockfile-advice)
    (claude-code-ide-mcp--remove-lockfile :around claude-remote--lockfile-advice)
    (claude-code-ide--cleanup-session :after claude-remote--cleanup)
    (rexel--forward-block-closed :after claude-remote--forward-closed))
  "The advice `claude-remote-mode' installs: (FUNCTION HOW ADVICE).")

;;;###autoload
(define-minor-mode claude-remote-mode
  "Run every Claude instance in a Rex tab and take instances up on attach.
Off, claude-code-ide behaves as upstream."
  :global t
  :group 'claude-remote
  (if claude-remote-mode
      (progn
        (condition-case err
            (claude-remote-check-internals)
          (error (setq claude-remote-mode nil)
                 (signal (car err) (cdr err))))
        (pcase-dolist (`(,fn ,how ,advice) claude-remote--advice)
          (advice-add fn how advice))
        (add-hook 'kill-emacs-hook #'claude-remote--release-all -90)
        (add-hook 'rexel-block-mode-hook #'claude-remote--block-mode-hook)
        (unless (timerp claude-remote--watch-timer)
          (setq claude-remote--watch-timer
                (run-with-timer 2 2 #'claude-remote--reconnected))))
    (pcase-dolist (`(,fn ,_how ,advice) claude-remote--advice)
      (advice-remove fn advice))
    (remove-hook 'kill-emacs-hook #'claude-remote--release-all)
    (remove-hook 'rexel-block-mode-hook #'claude-remote--block-mode-hook)
    (when (timerp claude-remote--watch-timer)
      (cancel-timer claude-remote--watch-timer))
    (setq claude-remote--watch-timer nil)))

(provide 'claude-remote)
;;; claude-remote.el ends here
