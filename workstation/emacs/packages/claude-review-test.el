;; -*- lexical-binding: t; -*-
;;; claude-review-test.el --- ERT suite for claude-review.el

;;; Commentary:

;; Run with `nix build .#test-claude-review -L' (tests/claude-review.nix).
;;
;; The tests run the glue against the real claude-code-ide with the `eat'
;; terminal backend and a fake CLI: a shell script the fixture writes,
;; which records its arguments, writes the session file Claude Code would
;; write, and then reads its terminal into a file.  So a test sees what a
;; CLI was started with (`claude-review-test--starts'), what a buffer's
;; terminal echoed (a paste) and what reached the CLI (a submitted
;; prompt, `claude-review-test--input').
;;
;; The fake never connects to its instance's MCP server, so the fixture
;; stubs the two session accessors that depend on the connection:
;; `claude-code-ide-mcp-session-cli-pid' answers with the pid of the
;; terminal's process, and `claude-code-ide-mcp-session-client' with t.
;; Both are inlined where claude-code-ide is loaded first, so this file
;; loads claude-review before it.
;;
;; Every test has a HOME and a project directory of its own, and ends by
;; stopping every instance it started.

;;; Code:

(require 'ert)
(require 'ert-x)
(require 'claude-review)
(require 'claude-code-ide)
(require 'eat)

(defconst claude-review-test--cli "#!/bin/sh
# A stand-in for the Claude Code CLI, written by claude-review-test.el.
if [ \"$1\" = \"--version\" ]; then
  echo \"0.0.0 (fake)\"
  exit 0
fi
# One record per start: the arguments, each ended by a unit separator.
for arg in \"$@\"; do printf '%s\\037' \"$arg\"; done >> \"$HOME/argv.log\"
printf '\\036\\n' >> \"$HOME/argv.log\"
session= resume= fork= previous=
for arg in \"$@\"; do
  case \"$previous\" in
    --session-id) session=$arg ;;
    --resume) resume=$arg ;;
  esac
  if [ \"$arg\" = \"--fork-session\" ]; then fork=1; fi
  previous=$arg
done
if [ -n \"$session\" ]; then
  id=$session
elif [ -n \"$resume\" ] && [ -z \"$fork\" ]; then
  id=$resume
elif [ -n \"$fork\" ]; then
  id=fork-conversation
else
  id=main-conversation
fi
# A conversation that is gone cannot be resumed.
if [ -z \"$fork\" ] && [ -n \"$resume\" ] && [ \"$resume\" = \"$CLAUDE_REVIEW_TEST_GONE\" ]; then
  exit 1
fi
mkdir -p \"$HOME/.claude/sessions\"
printf '{\"sessionId\":\"%s\"}\\n' \"$id\" > \"$HOME/.claude/sessions/$$.json\"
exec cat >> \"$HOME/input.$$\"
"
  "The fake CLI.
It records its arguments in ~/argv.log, writes ~/.claude/sessions/PID.json
with a `sessionId' taken from `--session-id', else from `--resume' when
there is no `--fork-session', else a fixed one, and then appends what it
reads from its terminal to ~/input.PID.  With the environment variable
CLAUDE_REVIEW_TEST_GONE set to an id, resuming that id exits at once.")

(defvar claude-review-test--main nil
  "The main instance's session in the current test.")

(defvar claude-review-test--window nil
  "The window showing the project's buffer in the current test.
It stands for the window of the Magit buffer a review is made in.")

(defun claude-review-test--wait-for (what predicate)
  "Wait until PREDICATE returns non-nil and return that; fail after 10 s.
WHAT says what was waited for."
  (let ((deadline (+ (float-time) 10))
        value)
    (while (not (setq value (funcall predicate)))
      (when (> (float-time) deadline)
        (ert-fail (list "timed out waiting for" what)))
      (accept-process-output nil 0.05))
    value))

(defun claude-review-test--pid (session)
  "Return the pid of the process in SESSION's terminal, or nil."
  (when-let* ((process (claude-code-ide-mcp-session-process session)))
    (and (process-live-p process) (process-id process))))

(defun claude-review-test--make-process (make &rest arguments)
  "Call MAKE with ARGUMENTS, with `env' from PATH in place of /usr/bin/env.
Eat starts every process through that fixed path, which the Nix build
sandbox does not have.  Where the path exists nothing is changed."
  (let ((command (plist-get arguments :command)))
    (when (and (equal (car command) "/usr/bin/env")
               (not (file-executable-p "/usr/bin/env")))
      (setq arguments (plist-put (copy-sequence arguments) :command
                                 (cons (executable-find "env") (cdr command)))))
    (apply make arguments)))

(defun claude-review-test--select-project ()
  "Select the project's window and make its buffer current."
  (select-window claude-review-test--window)
  (set-buffer (window-buffer claude-review-test--window)))

(defun claude-review-test--lighter (session)
  "Return what `claude-review-thread-mode' shows in SESSION's mode line.
Batch Emacs formats no mode line, so the lighter's form is evaluated
here, in SESSION's buffer."
  (pcase (cadr (assq 'claude-review-thread-mode minor-mode-alist))
    (`(:eval ,form)
     (with-current-buffer (claude-code-ide-mcp-session-buffer session)
       (eval form t)))
    (lighter (ert-fail (list "unexpected lighter" lighter)))))

(defmacro claude-review-test--with-project (&rest body)
  "Run BODY in a fresh project with a main instance running the fake CLI.
HOME is a directory of the test's own.  BODY runs in a buffer of the
project, shown in the selected window `claude-review-test--window', as a
review is made from a Magit buffer.  `claude-review-test--main' is the
main instance's session, whose conversation id is \"main-conversation\";
its buffer is shown in the Claude side window."
  (declare (indent 0))
  `(let* ((root (file-name-as-directory
                 (file-truename (make-temp-file "claude-review-test" t))))
          (process-environment (copy-sequence process-environment))
          (project (file-name-as-directory (expand-file-name "project" root)))
          (project-buffer (generate-new-buffer " *claude-review-test*"))
          (claude-code-ide-terminal-backend 'eat)
          (claude-code-ide-cli-path (expand-file-name "claude" root))
          (claude-code-ide-cli-extra-flags "")
          (claude-code-ide-enable-mcp-server nil)
          (claude-code-ide--cli-available nil)
          (claude-code-ide-show-backend-recommendation nil)
          (claude-review-thread-timeout 10)
          (claude-review-test--main nil)
          (claude-review-test--window nil)
          (current-prefix-arg nil)
          (inhibit-message t))
     (unwind-protect
         (progn
           (make-directory project t)
           (setenv "HOME" (directory-file-name root))
           (with-temp-file claude-code-ide-cli-path
             (insert claude-review-test--cli))
           (set-file-modes claude-code-ide-cli-path #o755)
           (advice-add 'make-process :around #'claude-review-test--make-process)
           (delete-other-windows)
           (set-window-buffer (selected-window) project-buffer)
           (setq claude-review-test--window (selected-window))
           (with-current-buffer project-buffer
             (setq default-directory project)
             (cl-letf (((symbol-function 'claude-code-ide-mcp-session-cli-pid)
                        #'claude-review-test--pid)
                       ((symbol-function 'claude-code-ide-mcp-session-client)
                        #'always))
               (claude-code-ide--start-session)
               (setq claude-review-test--main
                     (car (claude-code-ide-mcp--sessions-for-project project)))
               (claude-review-test--wait-for
                "the main instance's session file"
                (lambda ()
                  (ignore-errors
                    (claude-review--conversation-id claude-review-test--main))))
               ;; Starting the instance selected its window.
               (claude-review-test--select-project)
               ,@body)))
       (advice-remove 'make-process #'claude-review-test--make-process)
       (claude-code-ide--cleanup-all-sessions)
       (claude-review-test--reset)
       (dolist (window (window-list))
         (when (window-parameter window 'window-side)
           (ignore-errors (delete-window window))))
       (kill-buffer project-buffer)
       (delete-directory root t))))

(defun claude-review-test--starts ()
  "Return the argument list of every start of the fake CLI, oldest first."
  (let ((file (expand-file-name "~/argv.log")))
    (mapcar (lambda (record) (split-string record "\037" t))
            (split-string (with-temp-buffer
                            (insert-file-contents file)
                            (buffer-string))
                          "\036\n" t))))

(defun claude-review-test--flag (arguments flag)
  "Return the argument after FLAG in ARGUMENTS, or nil."
  (cadr (member flag arguments)))

(defun claude-review-test--input (session)
  "Return what the fake CLI of SESSION has read from its terminal so far."
  (let ((file (expand-file-name (format "~/input.%d" (claude-review-test--pid session)))))
    (if (file-exists-p file)
        (with-temp-buffer
          (insert-file-contents file)
          (buffer-string))
      "")))

(defun claude-review-test--echoed-p (session text)
  "Return non-nil when SESSION's terminal buffer shows TEXT."
  (with-current-buffer (claude-code-ide-mcp-session-buffer session)
    (string-search text (buffer-string))))

(defun claude-review-test--thread (id)
  "Return the live instance that is the thread with conversation ID, or nil."
  (seq-find (lambda (session)
              (and (claude-review-thread-p session)
                   (equal (ignore-errors (claude-review--conversation-id session))
                          id)))
            (claude-code-ide-mcp--sessions-for-project default-directory)))

(defun claude-review-test--slot-window ()
  "Return the side window of the main instance's slot, or nil."
  (let ((slot (claude-code-ide-mcp-session-window-slot claude-review-test--main)))
    (seq-find (lambda (window)
                (and (eq (window-parameter window 'window-side)
                         claude-code-ide-window-side)
                     (eql (window-parameter window 'window-slot) slot)))
              (window-list))))

(defun claude-review-test--slot-buffer ()
  "Return the buffer shown in the main instance's side-window slot, or nil."
  (when-let* ((window (claude-review-test--slot-window)))
    (window-buffer window)))

(defun claude-review-test--side-windows ()
  "Return the side windows of the selected frame."
  (seq-filter (lambda (window) (window-parameter window 'window-side))
              (window-list)))

(defun claude-review-test--kill (session)
  "Kill SESSION's terminal buffer, as the user closes a thread."
  (let ((kill-buffer-query-functions nil))
    (kill-buffer (claude-code-ide-mcp-session-buffer session)))
  (claude-review-test--wait-for
   "the instance to be gone"
   (lambda ()
     (not (memq session (claude-code-ide-mcp--sessions-for-project
                         default-directory))))))

(defun claude-review-test--named (regexp)
  "Return the project's instance whose name matches REGEXP, or nil."
  (seq-find (lambda (session)
              (when-let* ((name (claude-code-ide-mcp-session-instance-name session)))
                (string-match-p regexp name)))
            (claude-code-ide-mcp--sessions-for-project default-directory)))

(defun claude-review-test--reset ()
  "Forget every review thread the glue remembers."
  (setq claude-review-threads nil)
  (clrhash claude-review--thread-ids)
  (clrhash claude-review--thread-names))

;;; Pasting and forking, as before the glue became a package

(ert-deftest claude-review-test-paste-main ()
  "With two arguments the prompt is pasted into the main instance's buffer.
It reaches the CLI only when it is submitted."
  (claude-review-test--with-project
    (let ((buffer (claude-code-ide-mcp-session-buffer claude-review-test--main)))
      (should (eq (claude-review-paste "pasted only" nil) buffer))
      (claude-review-test--wait-for
       "the paste in the main buffer"
       (lambda () (claude-review-test--echoed-p claude-review-test--main "pasted only")))
      (should (equal (claude-review-test--input claude-review-test--main) ""))
      (should (eq (claude-review-paste " and submitted" t) buffer))
      (claude-review-test--wait-for
       "the submitted prompt"
       (lambda ()
         (equal (claude-review-test--input claude-review-test--main)
                "pasted only and submitted\n")))
      ;; Nothing else was started.
      (should (= 1 (length (claude-review-test--starts))))
      (should (= 1 (length (claude-code-ide-mcp--sessions-for-project
                            default-directory)))))))

(ert-deftest claude-review-test-fork ()
  "With `new' a second instance is started as a fork of the main conversation.
A submitted prompt is the fork's initial prompt, and the thread is named
after the prompt's first heading."
  (claude-review-test--with-project
    (claude-review-paste "## a.el new L1-2\n\nWhy?" t 'new)
    (let* ((starts (claude-review-test--starts))
           (fork (cadr starts))
           (thread (claude-review-test--named "\\`review-1: a\\.el new L1-2\\'")))
      (should (= 2 (length starts)))
      (should-not (member "--fork-session" (car starts)))
      (should (equal (claude-review-test--flag fork "--resume") "main-conversation"))
      (should (equal (cadr (member "main-conversation" fork)) "--fork-session"))
      (should (equal (car (last fork)) "## a.el new L1-2\n\nWhy?"))
      (should thread)
      (should-not (eq thread claude-review-test--main))
      (should (buffer-live-p (claude-code-ide-mcp-session-buffer thread)))
      ;; Nothing went to the main instance.
      (should (equal (claude-review-test--input claude-review-test--main) "")))))

(ert-deftest claude-review-test-fork-drops-channels ()
  "A thread is started without the development-channels flag and its arguments.
The other extra flags are kept."
  (claude-review-test--with-project
    (let ((claude-code-ide-cli-extra-flags
           "--mcp-config '/a b/mcp.json' --dangerously-load-development-channels server:x server:y --verbose"))
      (claude-review-paste "## t\n\nWhy?" t 'new)
      (let ((fork (cadr (claude-review-test--starts))))
        (should (equal (claude-review-test--flag fork "--mcp-config") "/a b/mcp.json"))
        (should (member "--verbose" fork))
        (should-not (member "--dangerously-load-development-channels" fork))
        (should-not (member "server:x" fork))
        (should-not (member "server:y" fork))))))

(ert-deftest claude-review-test-fork-pasted ()
  "A prompt that is only pasted waits for the fork and is pasted there."
  (claude-review-test--with-project
    (claude-review-paste "pasted into the fork" nil 'new)
    (let ((thread (claude-review-test--named "\\`review-1\\'")))
      (should thread)
      (should-not (member "pasted into the fork" (cadr (claude-review-test--starts))))
      (claude-review-test--wait-for
       "the paste in the thread's buffer"
       (lambda () (claude-review-test--echoed-p thread "pasted into the fork")))
      (should (equal (claude-review-test--input thread) ""))
      (should-not (claude-review-test--echoed-p claude-review-test--main
                                                "pasted into the fork")))))

(ert-deftest claude-review-test-main-is-never-a-thread ()
  "A thread is never forked from and never gets a plain hand-off.
That holds from inside the thread's own buffer too."
  (claude-review-test--with-project
    (claude-review-paste "## First\n\nWhy?" t 'new)
    (let ((thread (claude-review-test--named "\\`review-1: First\\'")))
      (with-current-buffer (claude-code-ide-mcp-session-buffer thread)
        ;; A second thread forks the main conversation, not the first thread.
        (claude-review-paste "## Second\n\nAnd?" t 'new)
        (should (equal (claude-review-test--flag (caddr (claude-review-test--starts))
                                                 "--resume")
                       "main-conversation"))
        (should (claude-review-test--named "\\`review-2: Second\\'"))
        ;; A plain hand-off goes to the main instance.
        (should (eq (claude-review-paste "to the main instance" t)
                    (claude-code-ide-mcp-session-buffer claude-review-test--main))))
      (claude-review-test--wait-for
       "the hand-off in the main instance"
       (lambda ()
         (equal (claude-review-test--input claude-review-test--main)
                "to the main instance\n")))
      (should (equal (claude-review-test--input thread) ""))
      (should (= 3 (length (claude-review-test--starts)))))))

;;; Threads in the main instance's slot, found again by conversation id

(defconst claude-review-test--uuid-re
  "\\`[0-9a-f]\\{8\\}-[0-9a-f]\\{4\\}-4[0-9a-f]\\{3\\}-[89ab][0-9a-f]\\{3\\}-[0-9a-f]\\{12\\}\\'"
  "What a conversation id chosen by the glue looks like.")

(ert-deftest claude-review-test-fork-id-and-slot ()
  "A fork gets a conversation id chosen here and the main instance's slot.
The id is passed as `--session-id' and returned; the thread's buffer
takes the main instance's place in the side window, which is selected
only when the prompt was not submitted."
  (claude-review-test--with-project
    (let* ((main-buffer (claude-code-ide-mcp-session-buffer claude-review-test--main))
           (id (progn
                 (should (eq (claude-review-test--slot-buffer) main-buffer))
                 (claude-review-paste "## Label\n\nWhy?" t 'new)))
           (fork (cadr (claude-review-test--starts)))
           (thread (claude-review-test--named "\\`review-1: Label\\'")))
      (should (stringp id))
      (should (string-match-p claude-review-test--uuid-re id))
      (should (equal (claude-review-test--flag fork "--session-id") id))
      (should (equal (claude-review-test--flag fork "--resume") "main-conversation"))
      (should (member "--fork-session" fork))
      (should (eql (claude-code-ide-mcp-session-window-slot thread)
                   (claude-code-ide-mcp-session-window-slot claude-review-test--main)))
      ;; One Claude window, now showing the thread; point stayed where it was.
      (should (= 1 (length (claude-review-test--side-windows))))
      (should (eq (claude-review-test--slot-buffer)
                  (claude-code-ide-mcp-session-buffer thread)))
      (should (eq (selected-window) claude-review-test--window))
      (should (eq (claude-review-test--thread id) thread))
      ;; A prompt that is only pasted selects the thread's window.
      (let* ((second (claude-review-paste "## Other\n\nPasted" nil 'new))
             (other (claude-review-test--named "\\`review-2: Other\\'")))
        (should (string-match-p claude-review-test--uuid-re second))
        (should-not (equal second id))
        (should (= 1 (length (claude-review-test--side-windows))))
        (should (eq (window-buffer (selected-window))
                    (claude-code-ide-mcp-session-buffer other)))
        (should (eq (selected-window) (claude-review-test--slot-window)))))))

(ert-deftest claude-review-test-fork-without-session-id ()
  "Without `--session-id' the fork's id is read once the fork is connected.
The prompt is then pasted, not passed on the command line."
  (claude-review-test--with-project
    (let* ((claude-review-fork-with-session-id nil)
           (id (claude-review-paste "## Label\n\nWhy?" t 'new))
           (fork (cadr (claude-review-test--starts)))
           (thread (claude-review-test--named "\\`review-1: Label\\'")))
      (should (equal id "fork-conversation"))
      (should-not (member "--session-id" fork))
      (should (equal (claude-review-test--flag fork "--resume") "main-conversation"))
      (should (member "--fork-session" fork))
      (should-not (member "## Label\n\nWhy?" fork))
      (claude-review-test--wait-for
       "the prompt in the fork"
       (lambda () (equal (claude-review-test--input thread) "## Label\n\nWhy?\n")))
      (should (eql (claude-code-ide-mcp-session-window-slot thread)
                   (claude-code-ide-mcp-session-window-slot claude-review-test--main)))
      ;; The id leads back to the thread.
      (should (equal (claude-review-paste "again" t id) id))
      (should (= 2 (length (claude-review-test--starts)))))))

(ert-deftest claude-review-test-deliver-to-live-thread ()
  "A string id of a live thread pastes into that thread and starts nothing."
  (claude-review-test--with-project
    (let* ((id (claude-review-paste "## Label\n\nWhy?" t 'new))
           (thread (claude-review-test--thread id)))
      (should (equal (claude-review-paste "second question" t id) id))
      (claude-review-test--wait-for
       "the prompt in the thread"
       (lambda () (equal (claude-review-test--input thread) "second question\n")))
      (should (equal (claude-review-test--input claude-review-test--main) ""))
      (should (= 2 (length (claude-review-test--starts))))
      (should (= 2 (length (claude-code-ide-mcp--sessions-for-project
                            default-directory)))))))

(ert-deftest claude-review-test-deliver-shows-thread ()
  "Every delivery to a thread shows it in the main instance's slot.
That holds when the main instance is shown there, and when no Claude
window is open at all.  The window is selected only for a paste."
  (claude-review-test--with-project
    (let* ((main-buffer (claude-code-ide-mcp-session-buffer claude-review-test--main))
           (id (claude-review-paste "## Label\n\nWhy?" t 'new))
           (thread-buffer (claude-code-ide-mcp-session-buffer
                           (claude-review-test--thread id))))
      (claude-review-show-main)
      (should (eq (claude-review-test--slot-buffer) main-buffer))
      (claude-review-test--select-project)
      (claude-review-paste "second" t id)
      (should (eq (claude-review-test--slot-buffer) thread-buffer))
      (should (= 1 (length (claude-review-test--side-windows))))
      (should (eq (selected-window) claude-review-test--window))
      ;; No Claude window is open.
      (mapc #'delete-window (claude-review-test--side-windows))
      (should-not (claude-review-test--slot-window))
      (claude-review-paste "third" t id)
      (should (eq (claude-review-test--slot-buffer) thread-buffer))
      (should (eq (selected-window) claude-review-test--window))
      ;; A paste selects the thread's window.
      (claude-review-show-main)
      (claude-review-test--select-project)
      (claude-review-paste "fourth" nil id)
      (should (eq (claude-review-test--slot-buffer) thread-buffer))
      (should (eq (selected-window) (claude-review-test--slot-window))))))

(ert-deftest claude-review-test-resume-closed-thread ()
  "After a thread's buffer was killed, its id resumes the conversation.
The new instance runs `--resume ID' without `--fork-session', in the
main instance's slot and under the thread's name."
  (claude-review-test--with-project
    (let* ((id (claude-review-paste "## Label\n\nWhy?" t 'new))
           (thread (claude-review-test--thread id)))
      (claude-review-test--kill thread)
      (should-not (claude-review-test--thread id))
      (should (equal (claude-review-paste "back again" t id) id))
      (let ((starts (claude-review-test--starts))
            (resumed (claude-review-test--thread id)))
        (should (= 3 (length starts)))
        (should (equal (claude-review-test--flag (caddr starts) "--resume") id))
        (should-not (member "--fork-session" (caddr starts)))
        (should-not (member "--session-id" (caddr starts)))
        (should resumed)
        (should-not (eq resumed thread))
        (should (equal (claude-code-ide-mcp-session-instance-name resumed)
                       "review-1: Label"))
        (should (eql (claude-code-ide-mcp-session-window-slot resumed)
                     (claude-code-ide-mcp-session-window-slot
                      claude-review-test--main)))
        (should (eq (claude-review-test--slot-buffer)
                    (claude-code-ide-mcp-session-buffer resumed)))
        (claude-review-test--wait-for
         "the prompt in the resumed thread"
         (lambda () (equal (claude-review-test--input resumed) "back again\n")))
        ;; It is live again, so the next delivery starts nothing.
        (should (equal (claude-review-paste "and again" t id) id))
        (should (= 3 (length (claude-review-test--starts))))))))

(ert-deftest claude-review-test-resume-unknown-id ()
  "An id this Emacs never saw, as after a restart, is resumed too.
The thread is then named after the prompt."
  (claude-review-test--with-project
    (should (equal (claude-review-paste "## Finding [low] Old one\n\nStill?" t
                                        "conversation-from-before")
                   "conversation-from-before"))
    (let ((starts (claude-review-test--starts))
          (thread (claude-review-test--thread "conversation-from-before")))
      (should (= 2 (length starts)))
      (should (equal (claude-review-test--flag (cadr starts) "--resume")
                     "conversation-from-before"))
      (should-not (member "--fork-session" (cadr starts)))
      (should (equal (claude-code-ide-mcp-session-instance-name thread)
                     "review-1: Finding [low] Old one"))
      (should (claude-review-thread-p thread)))))

(ert-deftest claude-review-test-thread-gone ()
  "A thread that cannot be resumed is replaced by a new fork.
The new id is returned and a message says the old thread is gone."
  (claude-review-test--with-project
    (let* ((id (claude-review-paste "## Label\n\nWhy?" t 'new))
           (thread (claude-review-test--thread id))
           (inhibit-message nil)
           new)
      (claude-review-test--kill thread)
      (setenv "CLAUDE_REVIEW_TEST_GONE" id)
      (ert-with-message-capture messages
        (setq new (claude-review-paste "## Label\n\nAnyone?" t id))
        (should (string-search (format "Thread %s is gone; started a new one" id)
                               messages)))
      (should (stringp new))
      (should-not (equal new id))
      (let ((starts (claude-review-test--starts)))
        (should (= 4 (length starts)))
        ;; First the resume that failed, then the fork that replaced it.
        (should (equal (claude-review-test--flag (caddr starts) "--resume") id))
        (should-not (member "--fork-session" (caddr starts)))
        (should (equal (claude-review-test--flag (cadddr starts) "--resume")
                       "main-conversation"))
        (should (member "--fork-session" (cadddr starts)))
        (should (equal (claude-review-test--flag (cadddr starts) "--session-id") new))
        (should (equal (car (last (cadddr starts))) "## Label\n\nAnyone?")))
      (should (claude-review-test--thread new))
      (should (= 2 (length (claude-code-ide-mcp--sessions-for-project
                            default-directory)))))))

(ert-deftest claude-review-test-id-reread-after-delivery ()
  "When a thread's session file reports another id, that id is returned.
The thread is then known by the new id."
  (claude-review-test--with-project
    (let* ((id (claude-review-paste "## Label\n\nWhy?" t 'new))
           (thread (claude-review-test--thread id)))
      (with-temp-file (expand-file-name
                       (format "~/.claude/sessions/%d.json"
                               (claude-review-test--pid thread)))
        (insert "{\"sessionId\":\"moved-conversation\"}\n"))
      (should (equal (claude-review-paste "second" t id) "moved-conversation"))
      (should (equal (claude-review-paste "third" t "moved-conversation")
                     "moved-conversation"))
      (should (= 2 (length (claude-review-test--starts))))
      (claude-review-test--wait-for
       "both prompts in the thread"
       (lambda () (equal (claude-review-test--input thread) "second\nthird\n"))))))

(ert-deftest claude-review-test-no-main-instance ()
  "Without a main instance nothing is started and an error is signalled."
  (claude-review-test--with-project
    (let ((default-directory (file-name-as-directory
                              (make-temp-file "claude-review-other" t))))
      (unwind-protect
          (progn
            (should-error (claude-review-paste "x" t) :type 'user-error)
            (should-error (claude-review-paste "x" t 'new) :type 'user-error)
            (should-error (claude-review-paste "x" t "some-conversation")
                          :type 'user-error)
            (should-error (claude-review-show-main) :type 'user-error))
        (delete-directory default-directory t)))
    (should (= 1 (length (claude-review-test--starts))))))

(ert-deftest claude-review-test-show-main ()
  "`claude-review-show-main' puts the main instance back in its slot.
It works from the thread's own buffer, where `C-c m' runs it."
  (claude-review-test--with-project
    (let* ((main-buffer (claude-code-ide-mcp-session-buffer claude-review-test--main))
           (id (claude-review-paste "## Label\n\nWhy?" t 'new))
           (thread-buffer (claude-code-ide-mcp-session-buffer
                           (claude-review-test--thread id))))
      (should (eq (claude-review-test--slot-buffer) thread-buffer))
      (with-current-buffer thread-buffer
        (should (eq (keymap-lookup nil "C-c m") #'claude-review-show-main))
        (call-interactively #'claude-review-show-main))
      (should (eq (claude-review-test--slot-buffer) main-buffer))
      (should (= 1 (length (claude-review-test--side-windows))))
      (with-current-buffer main-buffer
        (should-not (eq (keymap-lookup nil "C-c m") #'claude-review-show-main))))))

(ert-deftest claude-review-test-thread-p ()
  "Threads are told from the main instance, so a panel toggle can skip them."
  (claude-review-test--with-project
    (let* ((id (claude-review-paste "## Label\n\nWhy?" t 'new))
           (thread (claude-review-test--thread id)))
      (should (claude-review-thread-p thread))
      (should-not (claude-review-thread-p claude-review-test--main))
      (should (equal (cl-remove-if #'claude-review-thread-p
                                   (claude-code-ide-mcp--sessions-for-project
                                    default-directory))
                     (list claude-review-test--main)))
      (claude-review-test--kill thread)
      (should-not (claude-review-thread-p thread)))))

(ert-deftest claude-review-test-thread-mode ()
  "A thread's buffer says which of the project's live threads it is."
  (claude-review-test--with-project
    (let ((first (claude-review-test--thread
                  (claude-review-paste "## One\n\nWhy?" t 'new))))
      (should (buffer-local-value 'claude-review-thread-mode
                                  (claude-code-ide-mcp-session-buffer first)))
      (should-not (buffer-local-value
                   'claude-review-thread-mode
                   (claude-code-ide-mcp-session-buffer claude-review-test--main)))
      (should (equal (claude-review-test--lighter first) " thread 1/1"))
      (let ((second (claude-review-test--thread
                     (claude-review-paste "## Two\n\nAnd?" t 'new))))
        (should (equal (claude-review-test--lighter first) " thread 1/2"))
        (should (equal (claude-review-test--lighter second) " thread 2/2"))
        (claude-review-test--kill first)
        (should (equal (claude-review-test--lighter second) " thread 1/1"))))))

(ert-deftest claude-review-test-thread-footer ()
  "The footer names the item and the tool that records the outcome.
It tells the thread to file a design note only where there is a tracker."
  (let* ((root (file-name-as-directory
                (file-truename (make-temp-file "claude-review-footer" t))))
         (default-directory root)
         (plain (concat
                 "This is a side discussion about review item `comment:7`. Do not edit files.\n"
                 "When we reach a conclusion, call set_review_outcome with that item and one\n"
                 "paragraph saying what we agreed."))
         (tracked (concat
                   "This is a side discussion about review item `finding:a.json:s1-f2`. Do not edit files.\n"
                   "When we reach a conclusion, call set_review_outcome with that item and one\n"
                   "paragraph saying what we agreed. If the design needs more than a paragraph,\n"
                   "or I say it goes the spec route, first file it with\n"
                   "`bd create --type=task --title=… --design=…` and pass the id as design_note.\n"
                   "If filing fails, still call set_review_outcome and tell me the note is missing.")))
    (unwind-protect
        (progn
          (should (equal (claude-review-thread-footer "comment:7") plain))
          (make-directory (expand-file-name ".beads" root))
          (should (equal (claude-review-thread-footer "finding:a.json:s1-f2") tracked))
          ;; From a directory inside the repository too.
          (make-directory (expand-file-name ".git" root))
          (make-directory (expand-file-name "sub/dir" root) t)
          (let ((default-directory (file-name-as-directory
                                    (expand-file-name "sub/dir" root))))
            (should (equal (claude-review-thread-footer "finding:a.json:s1-f2")
                           tracked))))
      (delete-directory root t))))

(defvar claude-review-test--fake-root nil
  "Local directory that is the root of the fake machine /fake:a:.")

(defun claude-review-test--fake-local (value)
  "Return VALUE with a /fake:a: file name put under the fake root."
  (if (and (stringp value) (string-prefix-p "/fake:a:" value))
      (concat claude-review-test--fake-root (substring value 8))
    value))

(defun claude-review-test--fake-handler (operation &rest args)
  "File name handler of the fake machine /fake:a:, for OPERATION with ARGS.
Its HOME is /home/fake, under the fake root."
  (if (eq operation 'file-remote-p)
      (pcase (cadr args)
        ('nil "/fake:a:")
        ('localname (substring (car args) 8)))
    (let ((inhibit-file-name-handlers (cons 'claude-review-test--fake-handler
                                            inhibit-file-name-handlers))
          (inhibit-file-name-operation operation)
          (default-directory (claude-review-test--fake-local default-directory))
          (process-environment (append '("HOME=/home/fake" "CLAUDE_CONFIG_DIR")
                                       process-environment)))
      (apply operation (mapcar #'claude-review-test--fake-local args)))))

(ert-deftest claude-review-test-conversation-id-remote ()
  "For an instance under a TRAMP prefix the session file is that machine's."
  (let* ((claude-review-test--fake-root
          (directory-file-name (file-truename (make-temp-file "claude-review-fake" t))))
         (file-name-handler-alist (cons (cons "\\`/fake:a:" #'claude-review-test--fake-handler)
                                        file-name-handler-alist))
         (session (make-claude-code-ide-mcp-session
                   :session-id "remote" :project-dir "/fake:a:/home/fake/p/" :cli-pid 77)))
    (unwind-protect
        (progn
          (make-directory (concat claude-review-test--fake-root "/home/fake/.claude/sessions") t)
          (with-temp-file (concat claude-review-test--fake-root
                                  "/home/fake/.claude/sessions/77.json")
            (insert "{\"sessionId\":\"remote-conversation\"}"))
          (should (equal (claude-review--conversation-id session) "remote-conversation")))
      (delete-directory claude-review-test--fake-root t))))

(provide 'claude-review-test)
;;; claude-review-test.el ends here
