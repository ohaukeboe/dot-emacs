;; -*- lexical-binding: t; -*-
;;; claude-review.el --- Hand review prompts to Claude Code, in threads

;; Package-Requires: ((emacs "30.1"))

;;; Commentary:

;; The glue between the review packages and claude-code-ide.
;; `claude-review-paste' is what `magit-review-send-function',
;; `walkthrough-request-function' and `beads-agent-send-function' are set
;; to: it pastes a prompt into the terminal of the project's main Claude
;; Code instance, or into a review thread.
;;
;; A thread is a second instance whose CLI runs with `--resume <id>
;; --fork-session', so it starts with the main conversation's history but
;; adds nothing to it.  The id is the main instance's `sessionId' in
;; Claude Code's own ~/.claude/sessions/<cli-pid>.json, read at fork time.
;; A thread is named `review-N: LABEL', the label being the start of the
;; prompt's first `## ' heading.  Threads are left out when the main
;; instance is picked, so one is never forked from or sent a plain
;; hand-off.
;;
;; A thread takes the main instance's side-window slot, so it is shown in
;; the Claude window that is already there, in place of the main instance;
;; `claude-review-show-main' (`C-c m' in a thread's buffer) swaps the main
;; instance back.  A thread is identified by its own conversation id, a
;; string that `claude-review-paste' returns.  The id is chosen here and
;; passed to the fork as `--session-id' (see
;; `claude-review-fork-with-session-id').  Given that id again,
;; `claude-review-paste' pastes into the thread while it runs, and
;; otherwise starts an instance with `--resume <id>', so a thread that was
;; closed, or that an earlier Emacs started, is found again.  A
;; conversation that cannot be resumed is replaced by a new fork.
;;
;; claude-code-ide is loaded when a prompt is first delivered, not when
;; this file is, so the configuration can load this file early.  The suite
;; is claude-review-test.el, run with `nix build .#test-claude-review -L'
;; against the real claude-code-ide and a fake CLI.
;;
;; claude-code-ide internals this file leans on, to recheck when bumping
;; it: `claude-code-ide--resolve-session',
;; `claude-code-ide-mcp--sessions-for-project',
;; `claude-code-ide--get-working-directory',
;; `claude-code-ide--terminal-send-string',
;; `claude-code-ide--terminal-send-return', `claude-code-ide--start-session',
;; `claude-code-ide--read-instance-name',
;; `claude-code-ide--assign-window-slot',
;; `claude-code-ide--display-buffer-in-side-window',
;; `claude-code-ide--cleanup-session',
;; `claude-code-ide--session-display-name', the dynamic variable
;; `claude-code-ide--session', the options `claude-code-ide-cli-extra-flags'
;; and `claude-code-ide-focus-on-open', and the session slots `buffer',
;; `cli-pid', `client', `instance-name', `window-slot' and `cleanup-done'.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'project)

(declare-function claude-code-ide--resolve-session "claude-code-ide" (intent &optional prompt))
(declare-function claude-code-ide--get-working-directory "claude-code-ide" ())
(declare-function claude-code-ide--terminal-send-string "claude-code-ide" (string))
(declare-function claude-code-ide--terminal-send-return "claude-code-ide" ())
(declare-function claude-code-ide--start-session "claude-code-ide" (&optional continue resume))
(declare-function claude-code-ide--session-display-name "claude-code-ide" (session))
(declare-function claude-code-ide--display-buffer-in-side-window "claude-code-ide" (buffer))
(declare-function claude-code-ide--cleanup-session "claude-code-ide" (session &optional buffer-dying))
(declare-function claude-code-ide-mcp--sessions-for-project "claude-code-ide-mcp" (project-dir))
(declare-function claude-code-ide-mcp-session-buffer "claude-code-ide-mcp" (session) t)
(declare-function claude-code-ide-mcp-session-cli-pid "claude-code-ide-mcp" (session) t)
(declare-function claude-code-ide-mcp-session-client "claude-code-ide-mcp" (session) t)
(declare-function claude-code-ide-mcp-session-instance-name "claude-code-ide-mcp" (session) t)
(declare-function claude-code-ide-mcp-session-window-slot "claude-code-ide-mcp" (session) t)
(declare-function claude-code-ide-mcp-session-project-dir "claude-code-ide-mcp" (session) t)
(declare-function claude-code-ide-mcp-session-cleanup-done "claude-code-ide-mcp" (session) t)
(declare-function ghostel-paste-string "ghostel" (string))
(declare-function vterm-send-string "vterm" (string &optional paste-p))
(declare-function eat-term-send-string-as-yank "eat" (terminal args))

;; Let-bound below, so they must be dynamic even before claude-code-ide is
;; loaded.
(defvar claude-code-ide--session)
(defvar claude-code-ide-cli-extra-flags)
(defvar claude-code-ide-focus-on-open)
(defvar claude-code-ide-terminal-backend)
(defvar eat-terminal)

(defgroup claude-review nil
  "Review prompts handed to Claude Code, in the main instance or a thread."
  :group 'tools
  :prefix "claude-review-")

(defcustom claude-review-thread-timeout 30
  "Seconds to wait for a new review thread before pasting into it."
  :type 'number)

(defcustom claude-review-fork-with-session-id t
  "Whether a forked thread is started with a conversation id chosen here.
Non-nil passes `--session-id <uuid>' beside `--resume <id> --fork-session',
so the thread's id is known before its CLI has connected and a submitted
prompt can go in on the command line.  Nil is the fallback if the CLI
rejects that flag together with the other two: the fork is then started
without it, and its id is read from ~/.claude/sessions/<cli-pid>.json
once the fork has connected, which makes every new thread wait for the
connection before its prompt is pasted."
  :type 'boolean)

(defcustom claude-review-thread-dropped-flags
  '("--dangerously-load-development-channels")
  "Flags of `claude-code-ide-cli-extra-flags' that a thread is started without.
Each is dropped together with the arguments after it up to the next flag.
The development-channels flag makes the CLI ask for approval in a dialog
before anything else; a prompt pasted into a thread would land in that
dialog, which can pick its Exit item, and the thread's buffer is then
killed.  A thread has no use for channels: their messages go to the main
instance."
  :type '(repeat string))

(defvar claude-review-threads nil
  "The claude-code-ide instances started as review threads, newest first.")

(defvar claude-review--thread-ids (make-hash-table :test #'equal)
  "The running review threads by conversation id.
Maps an id string to the claude-code-ide session of the thread.  An id
without a live session here is a closed thread: the next delivery to it
resumes the conversation.")

(defvar claude-review--thread-names (make-hash-table :test #'equal)
  "The instance name each review thread was given, by conversation id.
Kept after the thread was closed, so it is resumed under the same name.")

(defconst claude-review-argv-limit 100000
  "Bytes above which a thread's prompt is pasted, not passed on the command line.
Kept well below the kernel's argument-size limits.")

(defun claude-review-paste (text submit &optional thread)
  "Paste TEXT into this project's Claude Code terminal; press RET if SUBMIT.
THREAD says which instance gets it, as `magit-review-send-function'
asks:

  nil       the main instance.  Return its terminal buffer.
  `new'     a new thread, forked from the main conversation.  Return
            the thread's conversation id, a string.
  a string  the thread with that conversation id.  It is pasted into
            while it runs, and resumed in a new instance otherwise.
            Return the id the thread has now, which is another one when
            the conversation could not be resumed and a new thread was
            forked in its place.

A thread is shown in the main instance's side window, in place of what
that shows, and its window is selected only when SUBMIT is nil.  Signal
a `user-error' and deliver nothing when the project has no main
instance."
  (require 'claude-code-ide)
  (cond
   ((null thread)
    (claude-review--paste-into
     (claude-code-ide-mcp-session-buffer (claude-review--main-session))
     text submit))
   ((eq thread 'new) (claude-review--fork text submit))
   ((stringp thread) (claude-review--deliver thread text submit))
   (t (error "Not a review thread: %S" thread))))

(defun claude-review--paste-into (buffer text submit)
  "Paste TEXT into Claude terminal BUFFER; press RET if SUBMIT.  Return BUFFER.
The paste goes through the terminal backend's paste primitive, so a
newline in TEXT does not submit half of it."
  (with-current-buffer buffer
    (pcase claude-code-ide-terminal-backend
      ('ghostel (ghostel-paste-string text))
      ('vterm (vterm-send-string text t))
      ('eat (eat-term-send-string-as-yank eat-terminal text))
      (_ (claude-code-ide--terminal-send-string text)))
    (when submit
      (sit-for 0.1)
      (claude-code-ide--terminal-send-return)))
  buffer)

(defun claude-review-thread-p (session)
  "Return non-nil when SESSION is a live review thread."
  (and (memq session claude-review-threads)
       (buffer-live-p (claude-code-ide-mcp-session-buffer session))))

(defun claude-review--main-session ()
  "Return this project's main Claude instance, never a review thread.
It is picked among the other instances as `claude-code-ide--resolve-session'
picks, and a prefix argument asks."
  (let* ((all (symbol-function 'claude-code-ide-mcp--sessions-for-project))
         (session
          (cl-letf (((symbol-function 'claude-code-ide-mcp--sessions-for-project)
                     (lambda (dir)
                       (cl-remove-if #'claude-review-thread-p
                                     (funcall all dir)))))
            (let ((claude-code-ide--session
                   (unless (claude-review-thread-p claude-code-ide--session)
                     claude-code-ide--session)))
              (claude-code-ide--resolve-session
               'auto "Send to Claude instance: ")))))
    (or session (user-error "No Claude Code session for this project"))))

(defun claude-review--conversation-id (session)
  "Return the Claude conversation id SESSION's CLI is in.
It is read from Claude Code's ~/.claude/sessions/<pid>.json, an internal
file, on the machine the CLI runs on: for a project under a TRAMP prefix
that is the remote machine's (`claude-remote-claude-file')."
  (let* ((name (claude-code-ide--session-display-name session))
         (pid (or (claude-code-ide-mcp-session-cli-pid session)
                  (user-error "Claude instance %s has not connected yet" name)))
         (file (if (and (file-remote-p (claude-code-ide-mcp-session-project-dir session))
                        (require 'claude-remote nil t))
                   (claude-remote-claude-file session (format "sessions/%s.json" pid))
                 (expand-file-name (format "~/.claude/sessions/%s.json" pid)))))
    (or (and (file-readable-p file)
             (gethash "sessionId"
                      (with-temp-buffer
                        (insert-file-contents file)
                        (json-parse-buffer))))
        (user-error "No conversation id for Claude instance %s in %s"
                    name file))))

;;; Threads

(defun claude-review--uuid ()
  "Return a random UUID (version 4) as a string, for a new conversation."
  (let ((bytes (cl-loop repeat 16 collect (random 256))))
    (setf (nth 6 bytes) (logior #x40 (logand #x0f (nth 6 bytes)))
          (nth 8 bytes) (logior #x80 (logand #x3f (nth 8 bytes))))
    (apply #'format
           "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x"
           bytes)))

(defun claude-review--label (text)
  "Return a short label for a thread from TEXT's first `## ' heading, or nil.
It is cut to 30 characters, with an ellipsis when cut."
  (when (string-match "^## +\\(.+\\)$" text)
    (truncate-string-to-width (string-trim (match-string 1 text)) 30 nil nil "…")))

(defun claude-review--thread-name (label)
  "Return a free instance name `review-N: LABEL' in this project.
LABEL may be nil, for `review-N'.  The number alone keeps names unique,
whatever the labels."
  (let* ((names (mapcar #'claude-code-ide-mcp-session-instance-name
                        (claude-code-ide-mcp--sessions-for-project
                         (claude-code-ide--get-working-directory))))
         (n (cl-loop for n from 1
                     for prefix = (format "review-%d" n)
                     unless (cl-some (lambda (name)
                                       (and name
                                            (or (equal name prefix)
                                                (string-prefix-p (concat prefix ":")
                                                                 name))))
                                     names)
                     return n)))
    (if label (format "review-%d: %s" n label) (format "review-%d" n))))

(defun claude-review--resumed-name (id text)
  "Return the instance name for resuming the thread with conversation ID.
That is the name the thread had, when this Emacs started it and no
running instance has taken the name since.  Otherwise it is a new name,
labelled as the thread was, or after TEXT's first heading."
  (let ((name (gethash id claude-review--thread-names)))
    (if (and name
             (not (member name
                          (mapcar #'claude-code-ide-mcp-session-instance-name
                                  (claude-code-ide-mcp--sessions-for-project
                                   (claude-code-ide--get-working-directory))))))
        name
      (claude-review--thread-name
       (if (and name (string-match "\\`review-[0-9]+: \\(.+\\)\\'" name))
           (match-string 1 name)
         (and (not name) (claude-review--label text)))))))

(defun claude-review--start (main name flags submit)
  "Start a thread named NAME beside MAIN, with FLAGS added to its command line.
MAIN is the project's main instance.  The thread gets MAIN's side-window
slot, so its buffer is shown in MAIN's window in place of what that
shows; the window is selected unless SUBMIT is non-nil.  Return the
thread's session."
  (let* ((dir (claude-code-ide--get-working-directory))
         (slot (claude-code-ide-mcp-session-window-slot main))
         (before (claude-code-ide-mcp--sessions-for-project dir))
         (claude-code-ide-cli-extra-flags
          (concat (claude-review--thread-extra-flags) " " flags))
         (claude-code-ide-focus-on-open (not submit))
         (current-prefix-arg nil))
    (cl-letf (((symbol-function 'claude-code-ide--read-instance-name)
               (lambda (&rest _) name))
              ;; Upstream gives each instance a slot of its own.
              ((symbol-function 'claude-code-ide--assign-window-slot)
               (lambda (&rest _) slot)))
      (claude-code-ide--start-session))
    (let ((session (or (car (cl-set-difference
                             (claude-code-ide-mcp--sessions-for-project dir)
                             before))
                       (error "Review thread %s did not start" name))))
      (setq claude-review-threads
            (cons session (cl-remove-if-not #'claude-review-thread-p
                                            claude-review-threads)))
      (with-current-buffer (claude-code-ide-mcp-session-buffer session)
        (claude-review-thread-mode 1))
      session)))

(defun claude-review--thread-extra-flags ()
  "Return `claude-code-ide-cli-extra-flags' without the flags a thread drops.
See `claude-review-thread-dropped-flags'.  The string is returned as it is
when it has none of them."
  (let ((words (split-string-shell-command
                (or claude-code-ide-cli-extra-flags "")))
        (kept nil)
        (dropping nil))
    (if (not (cl-some (lambda (flag) (member flag words))
                      claude-review-thread-dropped-flags))
        (or claude-code-ide-cli-extra-flags "")
      (dolist (word words)
        (cond
         ((member word claude-review-thread-dropped-flags) (setq dropping t))
         ((and dropping (not (string-prefix-p "-" word))))
         (t (setq dropping nil)
            (push word kept))))
      (mapconcat #'shell-quote-argument (nreverse kept) " "))))

(defun claude-review--remember (id session name)
  "Record that SESSION, named NAME, is the thread with conversation ID."
  (puthash id session claude-review--thread-ids)
  (puthash id name claude-review--thread-names))

(defun claude-review--live-thread (id)
  "Return the running thread with conversation ID, or nil.
A thread whose buffer is gone is forgotten, which makes it a closed one."
  (when-let* ((session (gethash id claude-review--thread-ids)))
    (if (claude-review-thread-p session)
        session
      (remhash id claude-review--thread-ids)
      nil)))

(defun claude-review--current-id (session id)
  "Return the conversation id of thread SESSION now, known so far as ID.
The id is read again when SESSION's CLI is connected, since resuming a
conversation may give it a new one; the thread is then known by that.
Without a connection ID is returned."
  (let ((current (or (ignore-errors (claude-review--conversation-id session))
                     id)))
    (unless (equal current id)
      (claude-review--remember current session
                               (gethash id claude-review--thread-names))
      (remhash id claude-review--thread-ids)
      (remhash id claude-review--thread-names))
    current))

(defun claude-review--wait-ready (session)
  "Wait until SESSION's CLI is connected and its terminal quiet for a second.
Signal `user-error' after `claude-review-thread-timeout' seconds."
  (let ((buffer (claude-code-ide-mcp-session-buffer session))
        (deadline (+ (float-time) claude-review-thread-timeout))
        (tick nil)
        (quiet-since nil))
    (while (not (and (claude-code-ide-mcp-session-client session)
                     quiet-since
                     (>= (- (float-time) quiet-since) 1.0)))
      (unless (and (buffer-live-p buffer) (< (float-time) deadline))
        (user-error "Review thread %s was not ready in time"
                    (claude-code-ide--session-display-name session)))
      (let ((now (buffer-modified-tick buffer)))
        (unless (eql now tick)
          (setq tick now quiet-since (float-time))))
      (accept-process-output nil 0.2))))

(defun claude-review--forked-id (session main-id)
  "Return the conversation id of SESSION, a connected fork of MAIN-ID.
Wait for Claude Code to report an id other than MAIN-ID, and signal a
`user-error' after `claude-review-thread-timeout' seconds."
  (let ((deadline (+ (float-time) claude-review-thread-timeout))
        id)
    (while (not (and (setq id (ignore-errors
                                (claude-review--conversation-id session)))
                     (not (equal id main-id))))
      (unless (< (float-time) deadline)
        (user-error "No conversation id for review thread %s"
                    (claude-code-ide--session-display-name session)))
      (accept-process-output nil 0.2))
    id))

(defun claude-review--fork (text submit)
  "Fork this project's main Claude instance into a new thread; deliver TEXT.
The thread is named `review-N: LABEL' (see `claude-review--label') and
shown in the main instance's side window.  With
`claude-review-fork-with-session-id' its conversation id is chosen
here, and with SUBMIT, TEXT is then the new CLI's initial prompt, unless
it is longer than `claude-review-argv-limit'.  Otherwise wait for the
thread to be ready, read its id if it was not chosen, and paste TEXT
there, pressing RET if SUBMIT.  Return the thread's conversation id."
  (let* ((main (claude-review--main-session))
         (main-id (claude-review--conversation-id main))
         (id (and claude-review-fork-with-session-id (claude-review--uuid)))
         (positional (and id submit
                          (<= (string-bytes text) claude-review-argv-limit)))
         (name (claude-review--thread-name (claude-review--label text)))
         (session (claude-review--start
                   main name
                   (concat "--resume " (shell-quote-argument main-id)
                           " --fork-session"
                           (if id (concat " --session-id " id) "")
                           (if positional
                               (concat " " (shell-quote-argument text))
                             ""))
                   submit)))
    (unless positional
      (claude-review--wait-ready session)
      (unless id
        (setq id (claude-review--forked-id session main-id)))
      (claude-review--paste-into (claude-code-ide-mcp-session-buffer session)
                                 text submit))
    (claude-review--remember id session name)
    (claude-review--current-id session id)))

(defun claude-review--show (session submit)
  "Show thread SESSION's buffer in the main instance's side window.
It has the main instance's slot, so it replaces whatever that window
shows, or opens the window when none is open.  Select the window unless
SUBMIT is non-nil."
  (let ((claude-code-ide-focus-on-open (not submit)))
    (claude-code-ide--display-buffer-in-side-window
     (claude-code-ide-mcp-session-buffer session))))

(defun claude-review--deliver (id text submit)
  "Deliver TEXT to the thread with conversation ID; press RET if SUBMIT.
Paste into the thread when it is running, and resume it otherwise (see
`claude-review--resume').  Return the thread's conversation id now."
  (if-let* ((session (claude-review--live-thread id)))
      (progn
        (claude-review--show session submit)
        (claude-review--paste-into (claude-code-ide-mcp-session-buffer session)
                                   text submit)
        (claude-review--current-id session id))
    (claude-review--resume id text submit)))

(defun claude-review--resume (id text submit)
  "Resume the closed thread with conversation ID and deliver TEXT there.
Start an instance with `--resume ID' in the main instance's side window,
under the name the thread had, wait for it to be ready and paste TEXT,
pressing RET if SUBMIT.  When the instance does not start or does not
get ready, the conversation is gone: fork a new thread, deliver TEXT
there and say so.  Return the conversation id TEXT went to."
  (let* ((main (claude-review--main-session))
         (name (claude-review--resumed-name id text))
         (session nil)
         (ready nil))
    (condition-case nil
        (progn
          (setq session (claude-review--start
                         main name
                         (concat "--resume " (shell-quote-argument id))
                         submit))
          (claude-review--wait-ready session)
          (setq ready t))
      (error
       ;; An instance that started but never got ready is of no use.
       (when (and session
                  (not (claude-code-ide-mcp-session-cleanup-done session)))
         (claude-code-ide--cleanup-session session))))
    (if (not ready)
        (let ((new (claude-review--fork text submit)))
          (remhash id claude-review--thread-ids)
          (remhash id claude-review--thread-names)
          (message "Thread %s is gone; started a new one" id)
          new)
      (claude-review--remember id session name)
      (claude-review--paste-into (claude-code-ide-mcp-session-buffer session)
                                 text submit)
      (claude-review--current-id session id))))

;;; The main instance and the thread's buffer

(defun claude-review-show-main ()
  "Show this project's main Claude instance in its side window.
A thread is shown in that window in place of the main instance; this
swaps the main instance back."
  (interactive)
  (require 'claude-code-ide)
  (claude-code-ide--display-buffer-in-side-window
   (claude-code-ide-mcp-session-buffer (claude-review--main-session))))

(defun claude-review--thread-lighter ()
  "Return the mode-line text of the thread in the current buffer.
That is \" thread N/M\": the thread is the Nth of its project's M live
threads, oldest first.  Empty when the buffer is not a live thread."
  (let* ((session (bound-and-true-p claude-code-ide--session))
         (threads (and session
                       (reverse
                        (cl-remove-if-not
                         (lambda (thread)
                           (and (claude-review-thread-p thread)
                                (memq thread
                                      (claude-code-ide-mcp--sessions-for-project
                                       (claude-code-ide-mcp-session-project-dir
                                        session)))))
                         claude-review-threads))))
         (n (cl-position session threads)))
    (if n (format " thread %d/%d" (1+ n) (length threads)) "")))

(defvar-keymap claude-review-thread-mode-map
  :doc "Keys of a review thread's buffer."
  "C-c m" #'claude-review-show-main)

(define-minor-mode claude-review-thread-mode
  "Minor mode of a review thread's terminal buffer.
It shows \"thread N/M\" in the mode line, the thread's number among the
project's live threads, and binds \\[claude-review-show-main] to show the
main instance in the thread's place."
  :lighter (:eval (claude-review--thread-lighter)))

;;; The closing line of a threaded prompt

(defun claude-review--tracker-p ()
  "Return non-nil when the current repository has a beads tracker.
That is a .beads directory at the project's root, or in
`default-directory' when that is in no project."
  (file-directory-p
   (expand-file-name ".beads"
                     (if-let* ((project (project-current)))
                         (project-root project)
                       default-directory))))

(defun claude-review-thread-footer (key)
  "Return the closing line of a prompt that goes to a thread about item KEY.
KEY is the review item's key, as `magit-review-item-key' returns it.
The line tells the thread that it is a side discussion and how to
record what was agreed with the `set_review_outcome' tool.  It asks for
a design note filed with bd only where the repository has a tracker.
Meant for `magit-review-thread-footer-function'."
  (concat
   (format "This is a side discussion about review item `%s`. Do not edit files.\n" key)
   "When we reach a conclusion, call set_review_outcome with that item and one\n"
   "paragraph saying what we agreed."
   (when (claude-review--tracker-p)
     (concat
      " If the design needs more than a paragraph,\n"
      "or I say it goes the spec route, first file it with\n"
      "`bd create --type=task --title=… --design=…` and pass the id as design_note.\n"
      "If filing fails, still call set_review_outcome and tell me the note is missing."))))

(provide 'claude-review)
;;; claude-review.el ends here
