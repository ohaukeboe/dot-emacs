;;; agent-shell-review-test.el --- ERT suite for agent-shell-review.el -*- lexical-binding: t; -*-

;;; Commentary:

;; Run with `nix build .#test-agent-shell-review -L'
;; (tests/agent-shell-review.nix).
;;
;; The shells are real ones of the real agent-shell.  Only the agent is
;; fake: a Python script that speaks the Agent Client Protocol and logs each
;; request it gets, one JSON object per line.  It refuses to load a session
;; whose id starts with "gone", and answers a prompt that contains "wait"
;; only when the file `release' exists.  It streams an answer to a prompt
;; that asks for an <answer>, or only a remark when that contains "refuse".

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'agent-shell)
(require 'agent-shell-review)

(defconst agent-shell-review-test--agent "
import json, os, sys, time, uuid
for line in sys.stdin:
    request = json.loads(line)
    if 'id' not in request or 'method' not in request:
        continue
    method, params = request['method'], request.get('params') or {}
    with open('requests.log', 'a') as log:
        log.write(json.dumps({'method': method, 'params': params}) + '\\n')
    answer = {'result': {}}
    if method == 'initialize':
        fork = {} if os.path.exists('no-fork') else {'fork': {}}
        answer['result'] = {'protocolVersion': 1, 'agentCapabilities': {
            'loadSession': True, 'sessionCapabilities': fork}}
    elif method in ('session/new', 'session/fork'):
        answer['result'] = {'sessionId': str(uuid.uuid4())}
    elif method == 'session/load' and params['sessionId'].startswith('gone'):
        answer = {'error': {'code': -32002, 'message': 'Session not found'}}
    elif method == 'session/prompt':
        if 'wait' in json.dumps(params['prompt']):
            while not os.path.exists('release'):
                time.sleep(0.05)
        prompt = json.dumps(params['prompt'])
        chunks = []
        if '<answer>' in prompt:
            chunks = ['I look first.'] if 'refuse' in prompt else [
                'I look first.', '<answer>\\n# Ti', 'tle\\n\\nBody\\n</answer>']
        for chunk in chunks:
            print(json.dumps({'jsonrpc': '2.0', 'method': 'session/update', 'params': {
                'sessionId': params['sessionId'], 'update': {
                    'sessionUpdate': 'agent_message_chunk',
                    'content': {'type': 'text', 'text': chunk}}}}), flush=True)
        answer['result'] = {'stopReason': 'end_turn'}
    print(json.dumps({'jsonrpc': '2.0', 'id': request['id'], **answer}), flush=True)
"
  "The fake agent.  It runs in, and logs to, the project's directory.")

(defun agent-shell-review-test--config ()
  "Return the agent configuration of the fake agent."
  (agent-shell-make-agent-config
   :identifier 'fake
   :mode-line-name "Fake"
   :buffer-name "Fake"
   :shell-prompt "Fake> "
   :shell-prompt-regexp "Fake> "
   :client-maker (lambda (buffer)
                   (agent-shell--make-acp-client
                    :command "python3"
                    :command-params (list "-c" agent-shell-review-test--agent)
                    :context-buffer buffer))))

(defun agent-shell-review-test--main ()
  "Start a main shell in the current project and return its buffer."
  (agent-shell-review--wait
   (agent-shell--start :config (agent-shell-review-test--config)
                       :session-strategy 'new :new-session t :no-focus t)))

(defmacro agent-shell-review-test--with-project (&rest body)
  "Run BODY in a new project directory; then kill every shell."
  (declare (indent 0))
  `(let* ((dir (file-name-as-directory (make-temp-file "review" t)))
          (default-directory dir)
          (agent-shell-mcp-servers nil)
          (agent-shell-preferred-agent-config (agent-shell-review-test--config))
          (agent-shell-show-welcome-message nil)
          (agent-shell-transcript-file-path-function nil)
          (agent-shell-session-restore-verbosity 'full)
          (agent-shell-display-action '(display-buffer-pop-up-window))
          (agent-shell-review-timeout 10))
     (unwind-protect
         (with-temp-buffer
           (setq default-directory dir)
           ,@body)
       (let ((kill-buffer-query-functions nil))
         (mapc #'kill-buffer (agent-shell-buffers)))
       (delete-other-windows)
       (delete-directory dir t))))

(defun agent-shell-review-test--requests (method)
  "Return the parameters of the logged requests for METHOD, oldest first."
  (when (file-exists-p "requests.log")
    (with-temp-buffer
      (insert-file-contents "requests.log")
      (cl-loop for line in (split-string (buffer-string) "\n" t)
               for request = (json-parse-string line :object-type 'alist)
               when (equal (alist-get 'method request) method)
               collect (alist-get 'params request)))))

(defun agent-shell-review-test--prompts (count)
  "Wait for COUNT prompts to reach the agents.
Return them oldest first, each as (SESSION-ID . TEXT)."
  (with-timeout (10 (ert-fail (format "No %d prompts in time" count)))
    (while (< (length (agent-shell-review-test--requests "session/prompt")) count)
      (accept-process-output nil 0.05)))
  (mapcar (lambda (params)
            (cons (alist-get 'sessionId params)
                  (mapconcat (lambda (block) (or (alist-get 'text block) ""))
                             (alist-get 'prompt params))))
          (agent-shell-review-test--requests "session/prompt")))

(defun agent-shell-review-test--id (buffer)
  "Return the session id of the shell in BUFFER."
  (agent-shell-session-id :shell-buffer buffer))

(ert-deftest agent-shell-review-test-main-submit ()
  "A submitted prompt reaches the main shell whole, as one prompt."
  (agent-shell-review-test--with-project
    (let ((main (agent-shell-review-test--main)))
      (should (eq (agent-shell-review-send "one\n\ntwo" t) main))
      (should (equal (agent-shell-review-test--prompts 1)
                     `((,(agent-shell-review-test--id main) . "one\n\ntwo")))))))

(ert-deftest agent-shell-review-test-main-paste ()
  "A pasted prompt waits in the main shell's input."
  (agent-shell-review-test--with-project
    (let ((main (agent-shell-review-test--main)))
      (should (eq (agent-shell-review-send "one\ntwo" nil) main))
      (with-current-buffer main
        (should (string-suffix-p "one\ntwo" (buffer-string)))
        (should (eobp)))
      (should-not (agent-shell-review-test--requests "session/prompt")))))

(ert-deftest agent-shell-review-test-busy-queues ()
  "A prompt for a busy shell is sent once the shell is idle."
  (agent-shell-review-test--with-project
    (agent-shell-review-test--main)
    (agent-shell-review-send "wait" t)
    (agent-shell-review-test--prompts 1)
    (agent-shell-review-send "later" t)
    (should (length= (agent-shell-review-test--prompts 1) 1))
    (write-region "" nil "release")
    (should (equal (cdr (nth 1 (agent-shell-review-test--prompts 2))) "later"))))

(ert-deftest agent-shell-review-test-no-shell ()
  "Without a shell in the project, one is started, shown and then reused."
  (agent-shell-review-test--with-project
    (let* ((selected (selected-window))
           (main (agent-shell-review-send "one" t)))
      (should (get-buffer-window main))
      (should (eq (selected-window) selected))
      (should (eq (agent-shell-review-send "two" t) main))
      (should (equal (agent-shell-review-test--prompts 2)
                     `((,(agent-shell-review-test--id main) . "one")
                       (,(agent-shell-review-test--id main) . "two"))))
      (should (length= (agent-shell-buffers) 1)))))

(ert-deftest agent-shell-review-test-no-shell-thread ()
  "Without a main shell, a new thread starts an empty session of its own."
  (agent-shell-review-test--with-project
    (let ((id (agent-shell-review-send "one" t 'new)))
      (should (equal (agent-shell-review-test--prompts 1) `((,id . "one"))))
      (should-not (agent-shell-review-test--requests "session/fork"))
      (should (length= (agent-shell-buffers) 1))
      ;; It is a thread, so the main shell is another one.
      (should-not (eq (agent-shell-review-send "main" nil)
                      (agent-shell-review--find id))))))

(ert-deftest agent-shell-review-test-no-shell-resume ()
  "Without a main shell, a closed thread is still resumed."
  (agent-shell-review-test--with-project
    (should (equal (agent-shell-review-send "one" t "old-1") "old-1"))
    (should (equal (agent-shell-review-test--prompts 1) '(("old-1" . "one"))))
    (should (length= (agent-shell-buffers) 1))))

(ert-deftest agent-shell-review-test-no-shell-fails ()
  "Nothing is delivered when the new shell does not start."
  (agent-shell-review-test--with-project
    (cl-letf (((symbol-function 'executable-find) #'ignore))
      (should-error (agent-shell-review-send "x" t))
      (should-error (agent-shell-review-send "x" t 'new)))
    (should-not (agent-shell-buffers))))

(ert-deftest agent-shell-review-test-fork ()
  "A new thread forks the main session, takes its window and the prompt."
  (agent-shell-review-test--with-project
    (let* ((main (agent-shell-review-test--main))
           (window (display-buffer main))
           (selected (selected-window))
           (id (agent-shell-review-send "## a.el:1\n\nWhy?" t 'new))
           (thread (agent-shell-review--find id)))
      (should-not (equal id (agent-shell-review-test--id main)))
      (should (equal (alist-get 'sessionId
                                (car (agent-shell-review-test--requests "session/fork")))
                     (agent-shell-review-test--id main)))
      (should (equal (agent-shell-review-test--prompts 1)
                     `((,id . "## a.el:1\n\nWhy?"))))
      (should (equal (buffer-name thread) "review: a.el:1"))
      (should (eq (window-buffer window) thread))
      (should (eq (selected-window) selected))
      ;; The thread is the most recent shell, but never the main one.
      (should (eq (agent-shell-review-send "main" nil) main))
      (with-current-buffer thread
        (agent-shell-review-show-main))
      (should (eq (window-buffer window) main))
      (should (eq (selected-window) window)))))

(ert-deftest agent-shell-review-test-live-thread ()
  "A second prompt for a thread goes to the shell that has it."
  (agent-shell-review-test--with-project
    (agent-shell-review-test--main)
    (let ((id (agent-shell-review-send "one" t 'new)))
      (agent-shell-review-test--prompts 1)
      (should (equal (agent-shell-review-send "two" t id) id))
      (should (equal (agent-shell-review-test--prompts 2)
                     `((,id . "one") (,id . "two"))))
      (should (length= (agent-shell-buffers) 2)))))

(ert-deftest agent-shell-review-test-paste-selects-thread ()
  "A prompt pasted into a thread selects its window."
  (agent-shell-review-test--with-project
    (agent-shell-review-test--main)
    (let ((id (agent-shell-review-send "one" nil 'new)))
      (should (eq (window-buffer) (agent-shell-review--find id)))
      (should-not (agent-shell-review-test--requests "session/prompt")))))

(ert-deftest agent-shell-review-test-closed-thread ()
  "A thread whose shell was killed is resumed, not forked again."
  (agent-shell-review-test--with-project
    (agent-shell-review-test--main)
    (let ((id (agent-shell-review-send "one" t 'new)))
      (agent-shell-review-test--prompts 1)
      (let ((kill-buffer-query-functions nil))
        (kill-buffer (agent-shell-review--find id)))
      (should (equal (agent-shell-review-send "two" t id) id))
      (should (equal (nth 1 (agent-shell-review-test--prompts 2)) `(,id . "two")))
      (should (length= (agent-shell-review-test--requests "session/load") 1))
      (should (length= (agent-shell-review-test--requests "session/fork") 1)))))

(ert-deftest agent-shell-review-test-gone-thread ()
  "A session that cannot be resumed is replaced by a new fork."
  (agent-shell-review-test--with-project
    (agent-shell-review-test--main)
    (let ((id (agent-shell-review-send "one" t "gone-1")))
      (should-not (equal id "gone-1"))
      (should (equal (agent-shell-review-test--prompts 1) `((,id . "one"))))
      ;; The shell that failed to resume is not left behind.
      (should (length= (agent-shell-buffers) 2)))))

(ert-deftest agent-shell-review-test-no-fork-support ()
  "When the agent cannot fork, a new thread starts with an empty session."
  (agent-shell-review-test--with-project
    (write-region "" nil "no-fork")
    (let* ((main (agent-shell-review-test--main))
           (id (agent-shell-review-send "one" t 'new)))
      (should-not (equal id (agent-shell-review-test--id main)))
      (should (equal (agent-shell-review-test--prompts 1) `((,id . "one"))))
      (should-not (agent-shell-review-test--requests "session/fork"))
      (should (length= (agent-shell-buffers) 2)))))

(ert-deftest agent-shell-review-test-prefix-asks ()
  "With a prefix argument, the user picks one of several main shells."
  (agent-shell-review-test--with-project
    (let ((shells (list (agent-shell-review-test--main)
                        (agent-shell-review-test--main)))
          (current-prefix-arg '(4)))
      (dolist (shell shells)
        (cl-letf (((symbol-function 'completing-read)
                   (lambda (&rest _) (buffer-name shell))))
          (should (eq (agent-shell-review-send "x" nil) shell)))))))

(ert-deftest agent-shell-review-test-ask ()
  "An answer comes from a hidden fork, which is then killed."
  (agent-shell-review-test--with-project
    (let* ((main (agent-shell-review-test--main))
           (answer nil)
           (thread (agent-shell-review-ask "Title?" (lambda (a) (setq answer a)))))
      (should-not (get-buffer-window thread))
      (with-timeout (10 (ert-fail "No answer in time"))
        (while (not answer) (accept-process-output nil 0.05)))
      (should (equal answer "# Title\n\nBody"))
      (should (length= (agent-shell-review-test--requests "session/fork") 1))
      (should (equal (agent-shell-buffers) (list main))))))

(ert-deftest agent-shell-review-test-ask-no-answer ()
  "A thread that ends its turn without an answer is shown, not killed."
  (agent-shell-review-test--with-project
    (agent-shell-review-test--main)
    (let* ((answer nil)
           (thread (agent-shell-review-ask "refuse" (lambda (a) (setq answer a)))))
      (with-timeout (10 (ert-fail "The thread was not shown in time"))
        (while (not (get-buffer-window thread)) (accept-process-output nil 0.05)))
      (should-not answer))))

(ert-deftest agent-shell-review-test-thread-footer ()
  "The footer names the item and asks to record the outcome."
  (should (equal (agent-shell-review-thread-footer "comment:7")
                 (concat "Review item: `comment:7`. When we agree on a conclusion, "
                         "record it with set_review_outcome."))))

(provide 'agent-shell-review-test)
;;; agent-shell-review-test.el ends here
