;;; agent-shell-review.el --- Hand review prompts to agent-shell, in threads -*- lexical-binding: t; -*-

;; Package-Requires: ((emacs "30.1") (agent-shell "0"))

;;; Commentary:

;; `agent-shell-review-send' is what `magit-review-send-function',
;; `walkthrough-request-function' and `beads-agent-send-function' are set
;; to: it hands a prompt to the project's main agent-shell, or to a review
;; thread.
;;
;; A thread is a shell whose session is forked from the main one, so it
;; starts with the main conversation's history but adds nothing to it.  It
;; is identified by its session id.  Given that id again, the prompt goes
;; to the shell that has the session, or to a new shell that resumes it.
;;
;; The suite is agent-shell-review-test.el, run with
;; `nix build .#test-agent-shell-review -L' against the real agent-shell and
;; a fake agent.  It fails when one of the agent-shell internals used here
;; is renamed: `agent-shell--start' and the keys `:agent-config', `:failure'
;; and `:supports-session-fork' of `agent-shell--state'.

;;; Code:

(require 'seq)
(require 'map)
(require 'project)
(require 'subr-x)

(declare-function agent-shell--start "agent-shell" (&rest args))
(declare-function agent-shell-buffers "agent-shell" ())
(declare-function agent-shell-cwd "agent-shell-project" ())
(declare-function agent-shell-initialized-p "agent-shell" (&rest args))
(declare-function agent-shell-insert "agent-shell" (&rest args))
(declare-function agent-shell-launch-cookie "agent-shell" (&optional shell-buffer))
(declare-function agent-shell-project-buffers "agent-shell" (&optional cwd))
(declare-function agent-shell-prompt-queue "agent-shell-prompt-queue" (prompt))
(declare-function agent-shell-session-id "agent-shell" (&rest args))
(defvar agent-shell--state)
(defvar agent-shell-display-action)
(defvar agent-shell-prefer-viewport-interaction)

(defgroup agent-shell-review nil
  "Review prompts handed to agent-shell, in the main shell or a thread."
  :group 'tools)

(defcustom agent-shell-review-timeout 30
  "Seconds to wait for a shell to finish starting before a delivery fails."
  :type 'number)

(defvar-keymap agent-shell-review-thread-mode-map
  :doc "Keys of a review thread's shell."
  "C-c m" #'agent-shell-review-show-main)

(define-minor-mode agent-shell-review-thread-mode
  "Minor mode that marks a shell as a review thread.
A thread is never picked as the project's main shell."
  :lighter " thread")

(defun agent-shell-review-send (text submit &optional thread)
  "Hand TEXT to this project's agent-shell; submit it if SUBMIT.
THREAD says which shell gets it, as `magit-review-send-function' asks:

  nil       the main shell.  Return its buffer.
  `new'     a new thread, forked from the main shell's session.  Return
            the thread's session id, a string.
  a string  the thread with that session id, resumed in a new shell when
            none has it.  Return the id the thread has now, which is
            another one when a new thread had to be forked instead.

A submitted prompt is queued while the shell is busy.  Signal a
`user-error' and deliver nothing when the project has no main shell or
the shell does not start."
  (require 'agent-shell)
  (cond
   ((null thread)
    (agent-shell-review--deliver (agent-shell-review--main) text submit))
   ((eq thread 'new)
    (agent-shell-review--deliver-thread
     (agent-shell-review--fork text) text submit))
   (t
    (agent-shell-review--deliver-thread
     (or (agent-shell-review--find thread)
         (agent-shell-review--resume thread text)
         (prog1 (agent-shell-review--fork text)
           (message "Thread %s is gone; started a new one" thread)))
     text submit))))

(defun agent-shell-review-show-main ()
  "Show this project's main shell where a thread is shown, and select it."
  (interactive)
  (require 'agent-shell)
  (select-window (agent-shell-review--show (agent-shell-review--main))))

(defun agent-shell-review--state (buffer key)
  "Return the value of KEY in the agent-shell state of BUFFER."
  (map-elt (buffer-local-value 'agent-shell--state buffer) key))

(defun agent-shell-review--usable-p (buffer)
  "Return non-nil when the shell in BUFFER runs and did not fail to start."
  (and (process-live-p (get-buffer-process buffer))
       (not (agent-shell-review--state buffer :failure))))

(defun agent-shell-review--mains ()
  "Return this project's shells that are not threads, last used first."
  (seq-filter (lambda (buffer)
                (and (agent-shell-review--usable-p buffer)
                     (not (buffer-local-value 'agent-shell-review-thread-mode
                                              buffer))))
              (agent-shell-project-buffers)))

(defun agent-shell-review--main ()
  "Return this project's most recently used shell that is not a thread.
With a prefix argument and several such shells, ask which one."
  (let ((shells (agent-shell-review--mains)))
    (cond
     ((null shells)
      (user-error "No agent-shell for this project; start one with M-x agent-shell"))
     ((and current-prefix-arg (cdr shells))
      (get-buffer (completing-read "Send to agent-shell: "
                                   (mapcar #'buffer-name shells) nil t)))
     (t (car shells)))))

(defun agent-shell-review-available-p ()
  "Return non-nil when this project has a main shell to send to."
  (and (featurep 'agent-shell)
       (agent-shell-review--mains)
       t))

(defun agent-shell-review--find (id)
  "Return the running shell with session ID, or nil."
  (seq-find (lambda (buffer)
              (and (agent-shell-review--usable-p buffer)
                   (equal id (agent-shell-session-id :shell-buffer buffer))))
            (agent-shell-buffers)))

(defun agent-shell-review--wait (buffer)
  "Wait until the shell in BUFFER has finished starting, and return BUFFER.
Signal a `user-error' when it fails, or takes longer than
`agent-shell-review-timeout'."
  (let ((deadline (+ (float-time) agent-shell-review-timeout)))
    (while (not (and (buffer-live-p buffer)
                     (agent-shell-initialized-p :shell-buffer buffer)))
      (unless (buffer-live-p buffer)
        (user-error "The agent-shell was killed while it started"))
      (when-let* ((failure (agent-shell-review--state buffer :failure)))
        (user-error "%s" failure))
      (when (> (float-time) deadline)
        (user-error "%s was not ready in time" (buffer-name buffer)))
      (accept-process-output nil 0.1)))
  buffer)

(defun agent-shell-review--label (text)
  "Return a short label for a thread from TEXT's first `## ' heading, or nil.
It is cut to 30 characters, with an ellipsis when cut."
  (when (string-match "^## +\\(.+\\)$" text)
    (truncate-string-to-width (string-trim (match-string 1 text)) 30 nil nil "…")))

(defun agent-shell-review--start (main text &rest session)
  "Start a thread beside the shell MAIN and return its buffer once ready.
It is named after TEXT's first heading.  SESSION is `:fork-session-id' or
`:session-id' and an id.  A thread that does not get ready is killed."
  (let ((buffer (apply #'agent-shell--start
                       :config (agent-shell-review--state main :agent-config)
                       :launch-cookie (agent-shell-launch-cookie main)
                       :cwd (with-current-buffer main (agent-shell-cwd))
                       :session-strategy 'new
                       :new-session t
                       :no-focus t
                       :buffer-name (concat "review: "
                                            (or (agent-shell-review--label text) "thread"))
                       :fixed-buffer-name t
                       session))
        (ready nil))
    (with-current-buffer buffer
      (agent-shell-review-thread-mode 1))
    (unwind-protect
        (prog1 (agent-shell-review--wait buffer)
          (setq ready t))
      (when (and (not ready) (buffer-live-p buffer))
        (let ((kill-buffer-query-functions nil))
          (kill-buffer buffer))))))

(defun agent-shell-review--fork (text)
  "Fork the main shell's session into a new thread for TEXT."
  (let ((main (agent-shell-review--wait (agent-shell-review--main))))
    ;; Without this capability agent-shell starts an empty session instead.
    (unless (agent-shell-review--state main :supports-session-fork)
      (user-error "The agent of %s cannot fork a session" (buffer-name main)))
    (agent-shell-review--start
     main text :fork-session-id (agent-shell-session-id :shell-buffer main))))

(defun agent-shell-review--resume (id text)
  "Resume session ID in a new thread for TEXT; return nil if that fails."
  (let ((main (agent-shell-review--main)))
    (condition-case nil
        (agent-shell-review--start main text :session-id id)
      (error nil))))

(defun agent-shell-review--show (buffer)
  "Show BUFFER in the window of a shell of its project; return the window.
Without such a window, show it as agent-shell shows a new shell."
  (or (get-buffer-window buffer)
      (when-let* ((window (seq-some #'get-buffer-window
                                    (with-current-buffer buffer
                                      (agent-shell-project-buffers))))
                  ((not (window-dedicated-p window))))
        (set-window-buffer window buffer)
        window)
      (display-buffer buffer agent-shell-display-action)))

(defun agent-shell-review--deliver (buffer text submit)
  "Put TEXT in the prompt of the shell in BUFFER; submit it if SUBMIT.
Return BUFFER."
  (agent-shell-review--wait buffer)
  (with-current-buffer buffer
    (if submit
        ;; It acts on the current shell, and submits at once when that is idle.
        (agent-shell-prompt-queue text)
      (let ((agent-shell-prefer-viewport-interaction nil))
        (agent-shell-insert :text text :no-focus t :shell-buffer buffer))
      ;; So that the user can type on after TEXT.
      (goto-char (point-max))
      (dolist (window (get-buffer-window-list buffer nil t))
        (set-window-point window (point-max)))))
  buffer)

(defun agent-shell-review--deliver-thread (buffer text submit)
  "Deliver TEXT to the thread in BUFFER, as `agent-shell-review--deliver'.
Show the thread, and select it unless SUBMIT.  Return its session id."
  (agent-shell-review--deliver buffer text submit)
  (let ((window (save-selected-window (agent-shell-review--show buffer))))
    (unless submit
      (select-window window)))
  (agent-shell-session-id :shell-buffer buffer))

;;; The closing line of a threaded prompt

(defun agent-shell-review--tracker-p ()
  "Return non-nil when the current repository has a beads tracker.
That is a .beads directory at the project's root, or in
`default-directory' when that is in no project."
  (file-directory-p
   (expand-file-name ".beads"
                     (if-let* ((project (project-current)))
                         (project-root project)
                       default-directory))))

(defun agent-shell-review-thread-footer (key)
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
   (when (agent-shell-review--tracker-p)
     (concat
      " If the design needs more than a paragraph,\n"
      "or I say it goes the spec route, first file it with\n"
      "`bd create --type=task --title=… --design=…` and pass the id as design_note.\n"
      "If filing fails, still call set_review_outcome and tell me the note is missing."))))

(provide 'agent-shell-review)
;;; agent-shell-review.el ends here
