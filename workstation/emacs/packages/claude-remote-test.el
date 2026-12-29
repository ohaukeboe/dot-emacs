;;; claude-remote-test.el --- ERT suite for claude-remote.el -*- lexical-binding: t; -*-

;;; Commentary:

;; Run with `nix build .#test-claude-remote -L' (tests/claude-remote.nix).
;;
;; The suite's Emacs has the real claude-code-ide and no rexel: the
;; functions of rexel the package calls are stubbed per test with
;; `cl-letf'.  Files of another machine live on a fake one: a file name
;; handler maps every `/fake:<host>:' prefix to one temporary directory
;; and runs `process-file' there with that machine's environment, whose
;; HOME differs from the local one.

;;; Code:

(require 'ert)
(require 'ert-x)
(require 'claude-remote)

(ert-deftest claude-remote-test-loads ()
  "The package loads and provides its feature."
  (should (featurep 'claude-remote))
  (should (get 'claude-remote 'group-documentation)))

(require 'claude-code-ide)
(require 'claude-code-ide-mcp-http-server)

;;;; Fixture: a fake machine under /fake:<host>:

;; A file name handler maps every /fake:<host>: prefix to one temporary
;; directory, the fake machine's root: /fake:a:/x and /fake:user@a.lan:/x
;; are the same file.  `process-file' runs locally with the fake machine's
;; environment (`claude-remote-test--fake-env'), whose HOME is not the
;; local one.

(defvar claude-remote-test--root nil
  "Local directory that is the root of the fake machine.")

(defvar claude-remote-test--fake-env nil
  "Environment of the fake machine, an alist of variable and value.")

(defvar claude-remote-test--process-calls 0
  "Number of `process-file' calls on the fake machine.")

(defconst claude-remote-test--prefix-regexp "\\`/fake:[^:/]*:"
  "Matches the prefix of a fake file name.")

(defun claude-remote-test--local (value)
  "Return VALUE with a fake file name mapped to the local directory."
  (if (and (stringp value) (string-match claude-remote-test--prefix-regexp value))
      (concat claude-remote-test--root (substring value (match-end 0)))
    value))

(defun claude-remote-test--remote (prefix value)
  "Return VALUE with local names under the fake root put under PREFIX."
  (cond ((and (stringp value) prefix
              (or (equal value claude-remote-test--root)
                  (string-prefix-p (concat claude-remote-test--root "/") value)))
         (concat prefix (substring value (length claude-remote-test--root))))
        ((consp value) (cons (claude-remote-test--remote prefix (car value))
                             (claude-remote-test--remote prefix (cdr value))))
        (t value)))

(defun claude-remote-test--handler (operation &rest args)
  "File name handler of the fake machine, for OPERATION with ARGS."
  (let ((prefix (cl-some (lambda (arg)
                           (and (stringp arg)
                                (string-match claude-remote-test--prefix-regexp arg)
                                (match-string 0 arg)))
                         (cons default-directory args))))
    (pcase operation
      ('file-remote-p
       (let ((file (car args)))
         (string-match "\\`\\(/fake:\\([^:/]*\\):\\)\\(.*\\)" file)
         (pcase (cadr args)
           ('nil (match-string 1 file))
           ('localname (match-string 3 file))
           ('method "fake")
           ('host (match-string 2 file))
           (_ nil))))
      (_
       (let ((default-directory (claude-remote-test--local default-directory))
             (process-environment
              (if (eq operation 'process-file)
                  (append (mapcar (lambda (c) (concat (car c) "=" (cdr c)))
                                  claude-remote-test--fake-env)
                          '("XDG_STATE_HOME" "XDG_CONFIG_HOME" "CLAUDE_CONFIG_DIR")
                          process-environment)
                process-environment)))
         (when (eq operation 'process-file)
           (cl-incf claude-remote-test--process-calls))
         (claude-remote-test--remote
          prefix (apply operation (mapcar #'claude-remote-test--local args))))))))

(defmacro claude-remote-test--with-fake (&rest body)
  "Run BODY with a fake machine under /fake:<host>: and fresh package state."
  (declare (indent 0) (debug t))
  `(let* ((claude-remote-test--root
           (directory-file-name (file-truename (make-temp-file "claude-remote-fake" t))))
          (file-name-handler-alist
           (cons (cons claude-remote-test--prefix-regexp #'claude-remote-test--handler)
                 file-name-handler-alist))
          (claude-remote-test--fake-env '(("HOME" . "/home/fake")))
          (claude-remote-test--process-calls 0)
          (claude-remote--machine-env (make-hash-table :test #'equal))
          (claude-remote--sides (make-hash-table :test #'equal)))
     (make-directory (concat claude-remote-test--root "/home/fake") t)
     (unwind-protect (progn ,@body)
       (delete-directory claude-remote-test--root t))))

(defun claude-remote-test--record (&rest fields)
  "Return a valid instance record with FIELDS (a plist) put over it."
  (let ((record (list (cons 'version 1)
                      (cons 'sessionId "x-1733480000-ab12")
                      (cons 'name "main")
                      (cons 'projectDir "/home/fake/projects/x")
                      (cons 'rexSession "s_01")
                      (cons 'rexBlock "b_07")
                      (cons 'idePort 41231)
                      (cons 'ideUpstreamPort 41234)
                      (cons 'toolsPort 41232)
                      (cons 'emacsServerPort 41233)
                      (cons 'owner :null)
                      (cons 'tunnelBlocks [])
                      (cons 'started "2026-12-06T12:00:00Z"))))
    (while fields
      (setf (alist-get (pop fields) record) (pop fields)))
    record))

;;;; Internals

(ert-deftest claude-remote-test-internals ()
  "Every claude-code-ide internal of research R2 is defined."
  (should (equal (claude-remote--missing-internals
                  claude-remote--claude-code-ide-internals)
                 nil)))

(ert-deftest claude-remote-test-check-internals-names-missing ()
  "Without rexel, the check names the first rexel internal."
  (should-not (featurep 'rexel))
  (let ((err (should-error (claude-remote-check-internals) :type 'user-error)))
    (should (string-match-p "rexel--open-session" (cadr err)))))

;;;; Files of the instance's machine

(ert-deftest claude-remote-test-host-file-remote ()
  "A file of a remote machine is put under its prefix; ~ is its home."
  (claude-remote-test--with-fake
    (should (equal (claude-remote-host-file "/fake:a:/proj/" "/etc/x") "/fake:a:/etc/x"))
    (should (equal (claude-remote-host-file "/fake:a:/proj/" "~/a/b")
                   "/fake:a:/home/fake/a/b"))
    (should-not (string-prefix-p (concat "/fake:a:" (expand-file-name "~"))
                                 (claude-remote-host-file "/fake:a:/proj/" "~/a/b")))
    (should (equal (claude-remote-host-file "/fake:user@a.lan:/p/" "~/c")
                   "/fake:user@a.lan:/home/fake/c"))))

(ert-deftest claude-remote-test-host-file-session ()
  "A session names the machine of its project directory."
  (claude-remote-test--with-fake
    (let ((session (make-claude-code-ide-mcp-session
                    :session-id "s1" :project-dir "/fake:a:/proj/")))
      (should (equal (claude-remote-host-file session "~/.claude")
                     "/fake:a:/home/fake/.claude")))))

(ert-deftest claude-remote-test-host-file-local ()
  "For a local directory a file is unchanged."
  (should (equal (claude-remote-host-file "/tmp/proj/" "/a/b") "/a/b"))
  (should (equal (claude-remote-host-file "/tmp/proj/" "~/x")
                 (expand-file-name "~/x"))))

(ert-deftest claude-remote-test-state-dir-default ()
  "The state directory defaults to ~/.local/state/claude-rex there, mode 0700."
  (claude-remote-test--with-fake
    (let ((dir (claude-remote--state-dir "/fake:a:/proj/")))
      (should (equal dir "/fake:a:/home/fake/.local/state/claude-rex"))
      (should (file-directory-p (concat claude-remote-test--root
                                        "/home/fake/.local/state/claude-rex")))
      (should (= (file-modes dir) #o700)))))

(ert-deftest claude-remote-test-state-dir-xdg ()
  "XDG_STATE_HOME of that machine is used, read once per prefix."
  (claude-remote-test--with-fake
    (setq claude-remote-test--fake-env '(("HOME" . "/home/fake")
                                         ("XDG_STATE_HOME" . "/home/fake/st")
                                         ("CLAUDE_CONFIG_DIR" . "/home/fake/cc")))
    (should (equal (claude-remote--state-dir "/fake:a:/p/") "/fake:a:/home/fake/st/claude-rex"))
    (should (equal (claude-remote--claude-config-dir "/fake:a:/p/") "/fake:a:/home/fake/cc"))
    (claude-remote--state-dir "/fake:a:/q/")
    (should (= claude-remote-test--process-calls 1))))

(ert-deftest claude-remote-test-state-dir-published ()
  "The state directory Nix publishes on that machine wins over XDG_STATE_HOME."
  (claude-remote-test--with-fake
    (setq claude-remote-test--fake-env '(("HOME" . "/home/fake")
                                         ("XDG_STATE_HOME" . "/home/fake/st")))
    (make-directory (concat claude-remote-test--root "/home/fake/.config/claude-rex") t)
    (with-temp-file (concat claude-remote-test--root
                            "/home/fake/.config/claude-rex/state-dir")
      (insert "/home/fake/nix-state/claude-rex\n"))
    (should (equal (claude-remote--state-dir "/fake:a:/p/")
                   "/fake:a:/home/fake/nix-state/claude-rex"))
    (should (file-directory-p (concat claude-remote-test--root
                                      "/home/fake/nix-state/claude-rex")))
    (claude-remote--state-dir "/fake:a:/q/")
    (should (= claude-remote-test--process-calls 1))))

(ert-deftest claude-remote-test-state-dir-published-invalid ()
  "A published value that is not an absolute name falls back to XDG_STATE_HOME."
  (claude-remote-test--with-fake
    (setq claude-remote-test--fake-env '(("HOME" . "/home/fake")
                                         ("XDG_STATE_HOME" . "/home/fake/st")))
    (make-directory (concat claude-remote-test--root "/home/fake/.config/claude-rex") t)
    (with-temp-file (concat claude-remote-test--root
                            "/home/fake/.config/claude-rex/state-dir")
      (insert "relative/dir\n"))
    (should (equal (claude-remote--state-dir "/fake:a:/p/")
                   "/fake:a:/home/fake/st/claude-rex"))))

(ert-deftest claude-remote-test-state-dir-local-published ()
  "For this machine the file under the local HOME names the state directory."
  (let* ((home (make-temp-file "claude-remote-home" t))
         (state (expand-file-name "nix-state/claude-rex" home))
         (process-environment (cons (concat "HOME=" home) process-environment)))
    (unwind-protect
        (progn
          (make-directory (expand-file-name ".config/claude-rex" home) t)
          (with-temp-file (expand-file-name ".config/claude-rex/state-dir" home)
            (insert state "\n"))
          (should (equal (claude-remote--state-dir home) state))
          (should (= (file-modes state) #o700)))
      (delete-directory home t))))

(ert-deftest claude-remote-test-state-dir-local ()
  "For this machine the state directory is under the local XDG_STATE_HOME."
  (let* ((tmp (make-temp-file "claude-remote-state" t))
         (process-environment (append (list (concat "XDG_STATE_HOME=" tmp)
                                            (concat "HOME=" tmp))
                                      process-environment)))
    (unwind-protect
        (let ((dir (claude-remote--state-dir tmp)))
          (should (equal dir (expand-file-name "claude-rex" tmp)))
          (should (= (file-modes dir) #o700)))
      (delete-directory tmp t))))

;;;; The instance record

(ert-deftest claude-remote-test-record-round-trip ()
  "A record is written with every field of the data model and read back."
  (claude-remote-test--with-fake
    (let* ((owner (claude-remote--owner "/fake:a:"))
           (record (claude-remote-test--record 'owner owner
                                               'tunnelBlocks ["b_08" "b_09" "b_0a"]))
           (renames nil))
      (cl-letf* ((rename (symbol-function 'rename-file))
                 ((symbol-function 'rename-file)
                  (lambda (from to &rest rest)
                    (push (cons from to) renames)
                    (apply rename from to rest))))
        (claude-remote--write-record "/fake:a:/p/" record))
      (let ((file "/fake:a:/home/fake/.local/state/claude-rex/x-1733480000-ab12.json"))
        ;; The fake machine's handler renames again under the local root.
        (setq renames (cl-remove-if-not (lambda (r) (string-prefix-p "/fake:" (car r)))
                                        renames))
        (should (equal (mapcar #'cdr renames) (list file)))
        (should (equal (file-name-directory (caar renames)) (file-name-directory file)))
        (should-not (equal (caar renames) file))
        (should-not (directory-files (file-name-directory file) nil "\\.tmp\\'")))
      (let ((read (claude-remote--read-record "/fake:a:/p/" "x-1733480000-ab12")))
        (dolist (key '(version sessionId name projectDir rexSession rexBlock idePort
                               ideUpstreamPort toolsPort emacsServerPort tunnelBlocks
                               started))
          (should (equal (alist-get key read) (alist-get key record))))
        (let ((owner-read (alist-get 'owner read)))
          (dolist (key '(host pid token prefix since))
            (should (equal (alist-get key owner-read) (alist-get key owner))))
          (should (equal (alist-get 'prefix owner-read) "/fake:a:")))))))

(ert-deftest claude-remote-test-record-null-owner ()
  "A released record has a null owner and no tunnel blocks."
  (claude-remote-test--with-fake
    (claude-remote--write-record "/fake:a:/p/" (claude-remote-test--record 'name :null))
    (let ((read (claude-remote--read-record "/fake:a:/p/" "x-1733480000-ab12")))
      (should (eq (alist-get 'owner read) :null))
      (should (eq (alist-get 'name read) :null))
      (should (equal (alist-get 'tunnelBlocks read) [])))))

(ert-deftest claude-remote-test-record-keeps-unknown-fields ()
  "A writer keeps fields of an existing record that it does not know."
  (claude-remote-test--with-fake
    (let ((where "/fake:a:/p/"))
      (claude-remote--write-record
       where (append (claude-remote-test--record) '((future . 7))))
      (claude-remote--write-record where (claude-remote-test--record 'rexBlock "b_99"))
      (let ((read (claude-remote--read-record where "x-1733480000-ab12")))
        (should (equal (alist-get 'future read) 7))
        (should (equal (alist-get 'rexBlock read) "b_99"))))))

(ert-deftest claude-remote-test-record-ports-distinct ()
  "The four ports are distinct, or writing signals."
  (claude-remote-test--with-fake
    (should-error (claude-remote--write-record
                   "/fake:a:/p/" (claude-remote-test--record 'toolsPort 41231)))
    (should-error (claude-remote--write-record
                   "/fake:a:/p/" (claude-remote-test--record 'ideUpstreamPort 41233)))
    (should-not (file-exists-p "/fake:a:/home/fake/.local/state/claude-rex/x-1733480000-ab12.json"))))

(ert-deftest claude-remote-test-read-records-skips ()
  "Records of a later version or broken JSON are skipped with a message."
  (claude-remote-test--with-fake
    (let* ((where "/fake:a:/p/")
           (dir (claude-remote--state-dir where)))
      (claude-remote--write-record where (claude-remote-test--record))
      (claude-remote--write-record
       where (claude-remote-test--record 'sessionId "later" 'version 2))
      (with-temp-file (concat dir "/broken.json") (insert "{\"version\": 1,"))
      (ert-with-message-capture messages
        (let ((records (claude-remote--read-records where)))
          (should (equal (mapcar (lambda (r) (alist-get 'sessionId r)) records)
                         '("x-1733480000-ab12"))))
        (should (string-match-p "later\\.json has format version 2" messages))
        (should (string-match-p "broken\\.json cannot be read" messages))))))

;;;; Port relay

(defun claude-remote-test--free-port ()
  "Return a port nothing listens on now."
  (let* ((probe (make-network-process :name "probe" :server t :host "127.0.0.1"
                                      :service t :family 'ipv4 :noquery t))
         (port (process-contact probe :service)))
    (delete-process probe)
    port))

(defun claude-remote-test--wait (predicate &optional seconds)
  "Wait up to SECONDS (default 5) for PREDICATE; return its last value."
  (let ((end (+ (float-time) (or seconds 5))))
    (while (and (not (funcall predicate)) (< (float-time) end))
      (accept-process-output nil 0.02))
    (funcall predicate)))

(defun claude-remote-test--echo-server ()
  "Start a loopback server that echoes; its connections are in `conns'."
  (make-network-process
   :name "echo" :server t :host "127.0.0.1" :service t :family 'ipv4
   :coding 'binary :noquery t
   :filter (lambda (proc string) (process-send-string proc string))
   :log (lambda (server client _message)
          (set-process-coding-system client 'binary 'binary)
          (process-put server 'conns (cons client (process-get server 'conns))))))

(defun claude-remote-test--connect (port)
  "Connect to PORT; what arrives collects in the process's `got'."
  (let ((proc (make-network-process
               :name "client" :host "127.0.0.1" :service port :family 'ipv4
               :coding 'binary :noquery t
               :filter (lambda (proc string)
                         (process-put proc 'got (concat (process-get proc 'got) string))))))
    (process-put proc 'got "")
    proc))

(defun claude-remote-test--got (proc)
  "Return the bytes PROC received, as a unibyte string."
  (let ((got (process-get proc 'got)))
    (if (multibyte-string-p got) (string-to-unibyte got) got)))

(defmacro claude-remote-test--with-relay (bindings &rest body)
  "Run BODY with an echo server and a relay to it.
BINDINGS is (ECHO RELAY PORT): the echo server, the relay, its port."
  (declare (indent 1) (debug t))
  (pcase-let ((`(,echo ,relay ,port) bindings))
    `(let* ((,echo (claude-remote-test--echo-server))
            (,port (claude-remote-test--free-port))
            (,relay (claude-remote--relay-open ,port (process-contact ,echo :service))))
       (unwind-protect (progn ,@body)
         (claude-remote--relay-close ,relay)
         (dolist (c (process-get ,echo 'conns)) (delete-process c))
         (delete-process ,echo)))))

(ert-deftest claude-remote-test-relay-binary ()
  "Binary bytes, NUL and high bytes included, pass the relay unchanged."
  (claude-remote-test--with-relay (_echo _relay port)
    (let ((client (claude-remote-test--connect port))
          (data (apply #'unibyte-string (append (number-sequence 0 255) '(0 255 128)))))
      (process-send-string client data)
      (should (claude-remote-test--wait
               (lambda () (equal (claude-remote-test--got client) data))))
      (delete-process client))))

(ert-deftest claude-remote-test-relay-two-connections ()
  "Two connections at once stay apart."
  (claude-remote-test--with-relay (_echo _relay port)
    (let ((one (claude-remote-test--connect port))
          (two (claude-remote-test--connect port)))
      (process-send-string one "one-one-one")
      (process-send-string two "two")
      (should (claude-remote-test--wait
               (lambda () (and (equal (claude-remote-test--got one) "one-one-one")
                               (equal (claude-remote-test--got two) "two")))))
      (delete-process one)
      (delete-process two))))

(ert-deftest claude-remote-test-relay-close-client-end ()
  "Closing the client's end closes the target's end."
  (claude-remote-test--with-relay (echo _relay port)
    (let ((client (claude-remote-test--connect port)))
      (process-send-string client "x")
      (should (claude-remote-test--wait
               (lambda () (equal (claude-remote-test--got client) "x"))))
      (should (= (length (process-get echo 'conns)) 1))
      (delete-process client)
      (should (claude-remote-test--wait
               (lambda () (not (process-live-p (car (process-get echo 'conns))))))))))

(ert-deftest claude-remote-test-relay-close-target-end ()
  "Closing the target's end closes the client's end."
  (claude-remote-test--with-relay (echo _relay port)
    (let ((client (claude-remote-test--connect port)))
      (process-send-string client "x")
      (should (claude-remote-test--wait
               (lambda () (equal (claude-remote-test--got client) "x"))))
      (delete-process (car (process-get echo 'conns)))
      (should (claude-remote-test--wait (lambda () (not (process-live-p client))))))))

(ert-deftest claude-remote-test-relay-port-in-use ()
  "A relay on a port in use signals; the port is not free while relayed."
  (claude-remote-test--with-relay (echo relay port)
    (should-not (claude-remote--free-port-p port))
    (should-error (claude-remote--relay-open port (process-contact echo :service)))
    (claude-remote--relay-close relay)
    (should (claude-remote--free-port-p port))))

(ert-deftest claude-remote-test-relay-close ()
  "Closing a relay stops its listener and its connections."
  (claude-remote-test--with-relay (_echo relay port)
    (let ((client (claude-remote-test--connect port)))
      (process-send-string client "x")
      (should (claude-remote-test--wait
               (lambda () (equal (claude-remote-test--got client) "x"))))
      (claude-remote--relay-close relay)
      (should-not (process-live-p relay))
      (should (claude-remote-test--wait (lambda () (not (process-live-p client)))))
      (should-error (make-network-process :name "late" :host "127.0.0.1" :service port
                                          :family 'ipv4 :noquery t)))))

;;;; Path mapping (User Story 1)

(defmacro claude-remote-test--with-sides (sides &rest body)
  "Run BODY with SIDES, a list of (ID . PREFIX), as remote sides."
  (declare (indent 1) (debug t))
  `(let ((claude-remote--sides (make-hash-table :test #'equal)))
     (pcase-dolist (`(,id . ,prefix) ,sides)
       (puthash id (claude-remote--make-side :prefix prefix :state 'owned)
                claude-remote--sides))
     ,@body))

(ert-deftest claude-remote-test-to-emacs ()
  "Claude's paths are put under the session's prefix, once."
  (claude-remote-test--with-sides '(("a" . "/fake:a:") ("l" . nil))
    (should (equal (claude-remote-to-emacs "a" "/x/y.el") "/fake:a:/x/y.el"))
    (should (equal (claude-remote-to-emacs "a" "file:///a/b") "file:///fake:a:/a/b"))
    (should (equal (claude-remote-to-emacs "a" "rel/y.el") "rel/y.el"))
    (should (equal (claude-remote-to-emacs "a" "/fake:a:/x") "/fake:a:/x"))
    (should (equal (claude-remote-to-emacs "l" "/x/y.el") "/x/y.el"))
    (should (equal (claude-remote-to-emacs "unknown" "/x") "/x"))))

(ert-deftest claude-remote-test-to-claude ()
  "The prefix is removed wherever it occurs; without one nothing changes."
  (claude-remote-test--with-sides '(("a" . "/fake:a:") ("u" . "/fake:user@a.lan:")
                                    ("l" . nil))
    (should (equal (claude-remote-to-claude "a" "/fake:a:/x.el") "/x.el"))
    (should (equal (claude-remote-to-claude "a" "file:///fake:a:/x.el") "file:///x.el"))
    (should (equal (claude-remote-to-claude
                    "a" "See /fake:a:/one.el:3 and /fake:a:/two.el:9.")
                   "See /one.el:3 and /two.el:9."))
    (should (equal (claude-remote-to-claude "l" "/fake:a:/x") "/fake:a:/x"))
    (should (equal (claude-remote-to-emacs "u" "/x") "/fake:user@a.lan:/x"))
    (should (equal (claude-remote-to-claude "u" "/fake:user@a.lan:/x /fake:a:/y")
                   "/x /fake:a:/y"))))

(ert-deftest claude-remote-test-map-arguments ()
  "Path-named arguments are mapped; every other argument is left alone."
  (claude-remote-test--with-sides '(("a" . "/fake:a:"))
    (let ((mapped (claude-remote--map-arguments
                   "a" '((path . "/p") (file . "/f") (uri . "file:///u") (directory . "/d")
                         (cwd . "/c") (filePath . "/fp") (old_file_path . "/o")
                         (someFile . "/sf") (some_file . "/s_f") (rootDir . "/rd")
                         (root_dir . "/r_d") (paths . "/not") (searchDir . ["/v1" "/v2"])
                         (new_file_contents . "/looks/like/a/path") (text . "/t")
                         (line . 3)))))
      (dolist (pair '((path . "/fake:a:/p") (file . "/fake:a:/f")
                      (uri . "file:///fake:a:/u") (directory . "/fake:a:/d")
                      (cwd . "/fake:a:/c") (filePath . "/fake:a:/fp")
                      (old_file_path . "/fake:a:/o") (someFile . "/fake:a:/sf")
                      (some_file . "/fake:a:/s_f") (rootDir . "/fake:a:/rd")
                      (root_dir . "/fake:a:/r_d") (paths . "/not")
                      (new_file_contents . "/looks/like/a/path") (text . "/t")
                      (line . 3)))
        (should (equal (cons (car pair) (alist-get (car pair) mapped)) pair)))
      (should (equal (alist-get 'searchDir mapped) ["/fake:a:/v1" "/fake:a:/v2"])))
    (should (equal (claude-remote--map-arguments "a" '((target . "/x")) '("target"))
                   '((target . "/fake:a:/x"))))))

(ert-deftest claude-remote-test-map-result ()
  "Every string at any depth of an answer is mapped for Claude."
  (claude-remote-test--with-sides '(("a" . "/fake:a:"))
    (should (equal (claude-remote--map-result
                    "a" `((content . [((type . "text") (text . "at /fake:a:/x.el:1"))])
                          (folders . ("/fake:a:/p" 3))))
                   `((content . [((type . "text") (text . "at /x.el:1"))])
                     (folders . ("/p" 3)))))
    (should (equal (claude-remote--map-result "a" "/fake:a:/q") "/q"))))

(defconst claude-remote-test--ide-path-arguments
  '((filePath . "/home/fake/a.el") (path . "/home/fake/b.el")
    (uri . "file:///home/fake/c.el") (old_file_path . "/home/fake/d.el")
    (new_file_path . "/home/fake/e.el"))
  "The path arguments the pinned claude-code-ide's IDE tools read.")

(ert-deftest claude-remote-test-ide-dispatch-every-tool ()
  "Each IDE tool gets its paths under the prefix; no answer carries it."
  (claude-remote-test--with-sides '(("ide-a" . "/fake:a:"))
    (let* ((session (make-claude-code-ide-mcp-session
                     :session-id "ide-a" :project-dir "/fake:a:/home/fake/"))
           (covered nil)
           (arguments (append claude-remote-test--ide-path-arguments
                              '((new_file_contents . "/not/mapped") (tab_name . "t"))))
           (claude-code-ide-mcp-tools
            (mapcar
             (lambda (tool)
               (let ((name (car tool)))
                 (cons name
                       (lambda (args _session)
                         (push name covered)
                         (pcase-dolist (`(,key . ,value) claude-remote-test--ide-path-arguments)
                           (unless (equal (alist-get key args)
                                          (if (string-prefix-p "file://" value)
                                              (concat "file:///fake:a:" (substring value 7))
                                            (concat "/fake:a:" value)))
                             (ert-fail (list "path argument not mapped" name key
                                             (alist-get key args)))))
                         (should (equal (alist-get 'new_file_contents args) "/not/mapped"))
                         ;; The answer names the files as Emacs does.
                         `(((type . "text") (text . ,(format "%S" args))))))))
             (let ((claude-code-ide-use-ide-diff t)
                   (claude-code-ide-enable-execute-code t))
               (claude-code-ide-mcp--build-tool-list)))))
      (advice-add 'claude-code-ide-mcp--handle-tools-call :around
                  #'claude-remote--ide-tools-call)
      (unwind-protect
          (dolist (tool claude-code-ide-mcp-tools)
            (let ((answer (claude-code-ide-mcp--handle-tools-call
                           1 `((name . ,(car tool)) (arguments . ,arguments)) session)))
              (should-not (string-search "/fake:a:" (format "%S" answer)))))
        (advice-remove 'claude-code-ide-mcp--handle-tools-call
                       #'claude-remote--ide-tools-call))
      (message "IDE tools covered: %s" (mapconcat #'identity (reverse covered) " "))
      (dolist (name '("openFile" "openDiff" "getDiagnostics" "close_tab"
                      "closeAllDiffTabs" "executeCode"))
        (should (member name covered))))))

(ert-deftest claude-remote-test-ide-dispatch-real-open-file ()
  "The real openFile opens the file under the prefix; its answer has none."
  (claude-remote-test--with-fake
    (puthash "ide-b" (claude-remote--make-side :prefix "/fake:a:" :state 'owned)
             claude-remote--sides)
    (with-temp-file (concat claude-remote-test--root "/home/fake/real.el") (insert "x\n"))
    (let ((session (make-claude-code-ide-mcp-session
                    :session-id "ide-b" :project-dir "/fake:a:/home/fake/")))
      (advice-add 'claude-code-ide-mcp--handle-tools-call :around
                  #'claude-remote--ide-tools-call)
      (unwind-protect
          (let ((answer (format "%S" (claude-code-ide-mcp--handle-tools-call
                                      1 '((name . "openFile")
                                          (arguments . ((filePath . "/home/fake/real.el"))))
                                      session))))
            (should (get-file-buffer "/fake:a:/home/fake/real.el"))
            (should-not (string-search "/fake:a:" answer)))
        (advice-remove 'claude-code-ide-mcp--handle-tools-call
                       #'claude-remote--ide-tools-call)
        (when-let* ((buffer (get-file-buffer "/fake:a:/home/fake/real.el")))
          (kill-buffer buffer))))))

(ert-deftest claude-remote-test-notification-mapped ()
  "Notifications to Claude carry no prefix."
  (claude-remote-test--with-sides '(("n" . "/fake:a:"))
    (let ((session (make-claude-code-ide-mcp-session :session-id "n" :client 'fake))
          (sent nil))
      (advice-add 'claude-code-ide-mcp--send-notification :filter-args
                  #'claude-remote--notification)
      (unwind-protect
          (cl-letf (((symbol-function 'websocket-send-text)
                     (lambda (_ws text) (push text sent))))
            (claude-code-ide-mcp--send-notification
             "selection_changed" '((filePath . "/fake:a:/x.el")
                                   (fileUrl . "file:///fake:a:/x.el"))
             session))
        (advice-remove 'claude-code-ide-mcp--send-notification
                       #'claude-remote--notification))
      (should (= (length sent) 1))
      (should (string-search "/x.el" (car sent)))
      (should-not (string-search "/fake:a:" (car sent))))))

(ert-deftest claude-remote-test-http-dispatch ()
  "A tools server tool gets its paths mapped, :path t ones too; text out."
  (claude-remote-test--with-sides '(("h" . "/fake:a:"))
    (let* ((got nil)
           (claude-code-ide-mcp-server-tools nil)
           (claude-code-ide-mcp-server--current-session-id "h"))
      (claude-code-ide-make-tool
       :name "test_tool" :description "A test tool."
       :function (lambda (path target note)
                   (setq got (list path target note))
                   (format "found %s" path))
       :args '((:name "path" :type string :description "A file.")
               (:name "target" :type string :description "Another." :path t)
               (:name "note" :type string :description "Text.")))
      (advice-add 'claude-code-ide-mcp-http-server--handle-tools-call :around
                  #'claude-remote--http-tools-call)
      (unwind-protect
          (let ((answer (claude-code-ide-mcp-http-server--handle-tools-call
                         '((name . "test_tool")
                           (arguments . ((path . "/x.el") (target . "/y.el")
                                         (note . "/z")))))))
            (should (equal got '("/fake:a:/x.el" "/fake:a:/y.el" "/z")))
            (should (string-search "found /x.el" (format "%S" answer)))
            (should-not (string-search "/fake:a:" (format "%S" answer))))
        (advice-remove 'claude-code-ide-mcp-http-server--handle-tools-call
                       #'claude-remote--http-tools-call)))))

;; Every tool of the tools server, the built-in Emacs tools and those of
;; config.org, is called through the path mapping (contracts/emacs-interface.md,
;; SC-002).  The config.org tools are read from the file itself, so a tool
;; added there is covered without a change here; their functions are
;; replaced by stand-ins that record what they get.

(defconst claude-remote-test--config-org
  (or (getenv "CLAUDE_REMOTE_TEST_CONFIG_ORG")
      (expand-file-name "../config.org"
                        (file-name-directory (or load-file-name buffer-file-name))))
  "The config.org whose `claude-code-ide-make-tool' calls the suite reads.")

(defun claude-remote-test--config-tool-specs ()
  "Return the plists of the `claude-code-ide-make-tool' calls of config.org.
Each is the call's keyword arguments with :function left out."
  (with-temp-buffer
    (insert-file-contents claude-remote-test--config-org)
    (with-syntax-table emacs-lisp-mode-syntax-table
      (let ((specs nil))
        (while (search-forward "(claude-code-ide-make-tool" nil t)
          (goto-char (match-beginning 0))
          (let ((form (condition-case nil (read (current-buffer))
                        (error (forward-char 1) nil))))
            (when (eq (car-safe form) 'claude-code-ide-make-tool)
              (let ((slots (cdr form)) (spec nil))
                (while slots
                  (let ((key (pop slots)) (value (pop slots)))
                    (unless (eq key :function)
                      (setq spec (plist-put spec key (eval value t))))))
                (push spec specs)))))
        (nreverse specs)))))

(defun claude-remote-test--file-argument-p (arg)
  "Return non-nil when the argument spec ARG says it names a file."
  (let ((case-fold-search t))
    (and (eq (plist-get arg :type) 'string)
         (string-match-p "\\_<\\(?:file\\|path\\|director\\(?:y\\|ies\\)\\)"
                         (concat (plist-get arg :name) " "
                                 (or (plist-get arg :description) ""))))))

(ert-deftest claude-remote-test-http-dispatch-every-tool ()
  "Each tools server tool gets its file arguments under the prefix; no answer has it."
  (should (file-readable-p claude-remote-test--config-org))
  (require 'claude-code-ide-emacs-tools)
  (claude-remote-test--with-sides '(("t" . "/fake:a:"))
    (let* ((claude-code-ide-mcp-server-tools nil)
           (claude-code-ide-enable-mcp-server nil)
           (claude-code-ide-mcp-server--current-session-id "t")
           (config-specs (claude-remote-test--config-tool-specs))
           (got (make-hash-table :test #'equal))
           (covered nil)
           (unmapped nil))
      (claude-code-ide-emacs-tools-setup)
      (dolist (spec config-specs)
        (let ((name (plist-get spec :name)))
          (apply #'claude-code-ide-make-tool
                 :function (lambda (&rest values)
                             (puthash name values got)
                             (format "%S" values))
                 spec)))
      ;; The built-in tools keep their names and arguments; only the function
      ;; is a stand-in.
      (setq claude-code-ide-mcp-server-tools
            (mapcar (lambda (spec)
                      (let ((name (plist-get spec :name)))
                        (plist-put (copy-sequence spec) :function
                                   (lambda (&rest values)
                                     (puthash name values got)
                                     (format "%S" values)))))
                    claude-code-ide-mcp-server-tools))
      (advice-add 'claude-code-ide-mcp-http-server--handle-tools-call :around
                  #'claude-remote--http-tools-call)
      (unwind-protect
          (dolist (spec claude-code-ide-mcp-server-tools)
            (let* ((name (plist-get spec :name))
                   (args (plist-get spec :args))
                   (arguments
                    (mapcar (lambda (arg)
                              (cons (intern (plist-get arg :name))
                                    (pcase (plist-get arg :type)
                                      ('string (concat "/arg/" (plist-get arg :name)))
                                      ((or 'number 'integer) 1)
                                      ('boolean t)
                                      (_ nil))))
                            args))
                   (answer (claude-code-ide-mcp-http-server--handle-tools-call
                            `((name . ,name) (arguments . ,arguments)))))
              (push name covered)
              (should-not (string-search "/fake:a:" (format "%S" answer)))
              (cl-loop for arg in args
                       for value in (gethash name got)
                       when (claude-remote-test--file-argument-p arg)
                       unless (equal value (concat "/fake:a:/arg/" (plist-get arg :name)))
                       do (push (format "%s(%s)" name (plist-get arg :name)) unmapped))))
        (advice-remove 'claude-code-ide-mcp-http-server--handle-tools-call
                       #'claude-remote--http-tools-call))
      (message "Tools server tools covered: %s" (string-join (reverse covered) " "))
      (should-not unmapped)
      (dolist (name '("claude-code-ide-mcp-xref-find-references"
                      "claude-code-ide-mcp-xref-find-apropos"
                      "claude-code-ide-mcp-project-info"
                      "claude-code-ide-mcp-imenu-list-symbols"
                      "claude-code-ide-mcp-treesit-info"
                      "open_walkthrough" "open_design_doc" "magit_review_comments"
                      "set_review_outcome" "list_shared_buffers" "read_buffer"))
        (should (member name covered))))))

(ert-deftest claude-remote-test-dispatch-refuses-released ()
  "A request for an instance this Emacs does not hold is answered with an error."
  (claude-remote-test--with-sides '(("r" . "/fake:a:"))
    (setf (claude-remote--side-state (gethash "r" claude-remote--sides)) 'released)
    (let ((session (make-claude-code-ide-mcp-session :session-id "r"))
          (called nil))
      (should (alist-get 'error (claude-remote--ide-tools-call
                                 (lambda (&rest _) (setq called t)) 7
                                 '((name . "openFile") (arguments)) session)))
      (let ((claude-code-ide-mcp-server--current-session-id "r"))
        (should (alist-get 'isError (claude-remote--http-tools-call
                                     (lambda (&rest _) (setq called t))
                                     '((name . "x") (arguments))))))
      (should-not called))))

;;;; Fixture: instances with rexel stubbed

(cl-defstruct (rexel--forward (:constructor claude-remote-test--make-forward)
                              (:copier nil))
  "Stand-in for rexel's forward: only the slots the package reads."
  buffer reverse port listen-port block)

(defvar rexel--forwards nil)

(defvar claude-remote-test--fake-cli "#!/bin/sh
if [ \"$1\" = \"--version\" ]; then echo '0.0.0 (fake)'; exit 0; fi
echo $$ > \"$CLAUDE_REMOTE_TEST_OUT/claude.pid\"
for arg in \"$@\"; do printf '%s\\037' \"$arg\"; done > \"$CLAUDE_REMOTE_TEST_OUT/claude.args\"
"
  "A fake Claude CLI: records its pid and arguments in $CLAUDE_REMOTE_TEST_OUT.")

(defvar claude-remote-test--fake-proxy "#!/bin/sh
for arg in \"$@\"; do printf '%s\\037' \"$arg\"; done > \"$CLAUDE_REMOTE_TEST_OUT/proxy.args\"
"
  "A fake IDE proxy: records its arguments in $CLAUDE_REMOTE_TEST_OUT.")

(defvar claude-remote-test--tabs nil "Tabs opened: (LABEL TAB-LABEL DIRECTORY COMMAND).")
(defvar claude-remote-test--sent nil "Strings typed into tabs, newest first.")
(defvar claude-remote-test--requests nil "Rex requests: (METHOD . PAYLOAD).")
(defvar claude-remote-test--blocks nil "Ids of the blocks of the fake Rex session.")
(defvar claude-remote-test--listen nil "Function of a port giving the port listened on.")
(defvar claude-remote-test--detached nil "Non-nil while the session is detached.")
(defvar claude-remote-test--counter 0 "Counter of fake block ids.")
(defvar claude-remote-test--fail-after-tab nil "Non-nil: fail right after the tab.")
(defvar-local claude-remote-test--block-id nil)
(defvar-local claude-remote-test--session-id nil)

(defun claude-remote-test--block-buffer (&optional block-id)
  "Return a new fake block buffer of session s_01, with BLOCK-ID or a new id."
  (let ((buffer (generate-new-buffer "rex-block"))
        (id (or block-id (format "block-%d" (cl-incf claude-remote-test--counter)))))
    (with-current-buffer buffer
      (setq claude-remote-test--block-id id
            claude-remote-test--session-id "s_01")
      (setq-local rexel--conn 'fake-conn)
      (setq default-directory (or claude-remote-test--tab-directory default-directory)))
    (cl-pushnew id claude-remote-test--blocks :test #'equal)
    buffer))

(defvar claude-remote-test--tab-directory nil
  "The directory fake block buffers have, as rexel gives its buffers.")

(defun claude-remote-test--buffer-value (buffer variable)
  "Return the value of VARIABLE in BUFFER, or nil."
  (and (buffer-live-p buffer) (buffer-local-value variable buffer)))

(defun claude-remote-test--forward-reverse (port &optional _host)
  "Stub of \`rexel-port-forward-reverse' for PORT."
  (let ((listen (funcall (or claude-remote-test--listen #'identity) port)))
    (push (claude-remote-test--make-forward
           :buffer (current-buffer) :reverse t :port port :listen-port listen
           :block (format "tunnel-%d-%d" port (cl-incf claude-remote-test--counter)))
          rexel--forwards)))

(defun claude-remote-test--request (_conn method payload &optional callback)
  "Stub of \`rexel--request': record METHOD and PAYLOAD and answer CALLBACK."
  (push (cons method payload) claude-remote-test--requests)
  (funcall callback
           (pcase method
             ("session.list_blocks"
              `((blocks . ,(vconcat (mapcar (lambda (id) `((block_id . ,id)))
                                            claude-remote-test--blocks)))))
             (_ '((revision . 1))))
           nil))

(defun claude-remote-test--forwards (&optional buffer)
  "Return the open fake forwards, of BUFFER if given."
  (cl-remove-if-not (lambda (f) (or (not buffer) (eq (rexel--forward-buffer f) buffer)))
                    rexel--forwards))

(defmacro claude-remote-test--with-instances (&rest body)
  "Run BODY with the fake machine, rexel stubbed and claude-code-ide set up.
\`out' is a directory for the fake CLI's records."
  (declare (indent 0) (debug t))
  `(claude-remote-test--with-fake
     (let* ((out (make-temp-file "claude-remote-out" t))
            (bin (make-temp-file "claude-remote-bin" t))
            (process-environment (append
                                  (list (concat "CLAUDE_REMOTE_TEST_OUT=" out)
                                        (concat "XDG_STATE_HOME=" out "/local-state")
                                        (concat "CLAUDE_CONFIG_DIR=" out "/local-claude"))
                                  process-environment))
            (claude-code-ide-cli-path (expand-file-name "claude" bin))
            (claude-remote-ide-proxy-program (expand-file-name "claude-ide-proxy" bin))
            (claude-code-ide-cli-extra-flags "")
            (claude-code-ide-enable-mcp-server t)
            (claude-code-ide--cli-available t)
            (claude-code-ide-terminal-initialization-delay 0)
            (claude-code-ide-show-backend-recommendation nil)
            (claude-remote--ui-server nil)
            (claude-remote--owner-token nil)
            (claude-remote-forward-timeout 1)
            (rexel--forwards nil)
            (claude-remote-test--tabs nil)
            (claude-remote-test--sent nil)
            (claude-remote-test--requests nil)
            (claude-remote-test--blocks nil)
            (claude-remote-test--listen nil)
            (claude-remote-test--detached nil)
            (claude-remote-test--fail-after-tab nil)
            (claude-remote-test--tab-directory nil)
            (current-prefix-arg nil)
            (inhibit-message t))
       (with-temp-file claude-code-ide-cli-path (insert claude-remote-test--fake-cli))
       (set-file-modes claude-code-ide-cli-path #o755)
       (with-temp-file claude-remote-ide-proxy-program (insert claude-remote-test--fake-proxy))
       (set-file-modes claude-remote-ide-proxy-program #o755)
       (cl-letf (((symbol-function 'my/rexel-open-tab)
                  (lambda (label tab-label command &rest _)
                    (push (list label tab-label default-directory command)
                          claude-remote-test--tabs)
                    (when claude-remote-test--fail-after-tab (error "Fake failure"))
                    (let ((claude-remote-test--tab-directory default-directory))
                      (claude-remote-test--block-buffer))))
                 ((symbol-function 'my/rexel-session-label) (lambda () "proj"))
                 ((symbol-function 'rexel-port-forward-reverse)
                  #'claude-remote-test--forward-reverse)
                 ((symbol-function 'rexel-port-forward-close)
                  (lambda (forward) (setq rexel--forwards (delq forward rexel--forwards))))
                 ((symbol-function 'rexel--request) #'claude-remote-test--request)
                 ((symbol-function 'rexel-block-id)
                  (lambda (&optional b)
                    (claude-remote-test--buffer-value (or b (current-buffer))
                                               'claude-remote-test--block-id)))
                 ((symbol-function 'rexel-block-p)
                  (lambda (&optional b)
                    (and (claude-remote-test--buffer-value (or b (current-buffer))
                                                    'claude-remote-test--block-id)
                         t)))
                 ((symbol-function 'rexel-session-id)
                  (lambda (&optional b)
                    (claude-remote-test--buffer-value (or b (current-buffer))
                                               'claude-remote-test--session-id)))
                 ((symbol-function 'rexel-session-label)
                  (lambda (&optional b)
                    (and (not claude-remote-test--detached)
                         (claude-remote-test--buffer-value (or b (current-buffer))
                                                    'claude-remote-test--session-id)
                         "proj")))
                 ((symbol-function 'rexel-block-buffer)
                  (lambda (id)
                    (cl-find-if (lambda (b) (equal (claude-remote-test--buffer-value
                                                    b 'claude-remote-test--block-id)
                                                   id))
                                (buffer-list))))
                 ((symbol-function 'rexel-block-buffers)
                  (lambda ()
                    (cl-remove-if-not (lambda (b) (claude-remote-test--buffer-value
                                                   b 'claude-remote-test--block-id))
                                      (buffer-list))))
                 ((symbol-function 'rexel-block-live-p) (lambda (&optional _) t))
                 ((symbol-function 'ghostel-send-string)
                  (lambda (s) (push s claude-remote-test--sent)))
                 ((symbol-function 'ghostel-send-key)
                  (lambda (k) (push (format "<%s>" k) claude-remote-test--sent)))
                 ((symbol-function 'claude-code-ide--terminal-ensure-backend) #'ignore)
                 ((symbol-function 'claude-code-ide--display-buffer-in-side-window) #'ignore)
                 ((symbol-function 'claude-remote-check-internals) #'ignore))
         (claude-remote-mode 1)
         (unwind-protect (progn ,@body)
           (claude-code-ide--cleanup-all-sessions)
           (claude-remote-mode -1)
           (when (process-live-p claude-remote--ui-server)
             (delete-process claude-remote--ui-server))
           (dolist (b (buffer-list))
             (when (claude-remote-test--buffer-value b 'claude-remote-test--block-id)
               (with-current-buffer b (setq kill-buffer-hook nil))
               (kill-buffer b)))
           (delete-directory out t)
           (delete-directory bin t))))))

(defun claude-remote-test--start (directory &optional name)
  "Start an instance in DIRECTORY, named NAME; return its session."
  (make-directory (claude-remote-test--local-name directory) t)
  (let ((default-directory directory)
        (current-prefix-arg (and name '(4))))
    (cl-letf (((symbol-function 'claude-code-ide--read-instance-name)
               (lambda (&rest _) name)))
      (claude-code-ide--start-session))
    (let ((session nil))
      (maphash (lambda (_id side)
                 (when (and (equal (claude-remote--side-dir side)
                                   (expand-file-name directory))
                            (eq (claude-remote--side-state side) 'owned))
                   (setq session (claude-remote--side-session side))))
               claude-remote--sides)
      session)))

(defun claude-remote-test--local-name (file)
  "Return FILE as this machine names it, for a fake or local FILE."
  (claude-remote-test--local file))

(defun claude-remote-test--side (session)
  "Return the remote side of SESSION."
  (gethash (claude-code-ide-mcp-session-session-id session) claude-remote--sides))

(defun claude-remote-test--state (where id suffix)
  "Return the state file ID SUFFIX on the machine WHERE names."
  (claude-remote--state-file where id suffix))

(defun claude-remote-test--relay-ports (side)
  "Return the ports SIDE's relays listen on."
  (sort (mapcar (lambda (p) (process-contact p :service))
                (claude-remote--side-relays side))
        #'<))

;;;; Launcher and lockfile

(ert-deftest claude-remote-test-token-file ()
  "The token file holds 32 hex digits, mode 0600."
  (claude-remote-test--with-fake
    (let* ((token (claude-remote--write-token "/fake:a:/p/" "tok"))
           (file (claude-remote--state-file "/fake:a:/p/" "tok" ".token")))
      (should (string-match-p "\\\`[0-9a-f]\\{32\\}\\'" token))
      (should (= (file-modes file) #o600))
      (should (equal (claude-remote--read-token "/fake:a:/p/" "tok") token)))))

(ert-deftest claude-remote-test-launcher-text ()
  "The launcher sets the environment, quotes every argument and ends in exec."
  (claude-remote-test--with-fake
    (let* ((record (claude-remote-test--record))
           (claude-code-ide-no-flicker t)
           (text (claude-remote--launcher-text
                  "/fake:a:/p/" record
                  (list "claude" "--append-system-prompt" "It's\na prompt"
                        "--mcp-config" "{\"a\": \"b\"}"))))
      (should (string-prefix-p "#!/bin/sh\n" text))
      (dolist (line '("export CLAUDE_CODE_SSE_PORT=41231"
                      "export CLAUDE_REMOTE_SESSION='x-1733480000-ab12'"
                      "TERM_PROGRAM=emacs FORCE_CODE_TERMINAL=true CLAUDE_CODE_NO_FLICKER=1"
                      "cd '/home/fake/projects/x' || exit 1"
                      "--listen 41231 --upstream 41234 --parent \"$$\""))
        (should (string-search line text)))
      (should (string-search "exec 'claude' '--append-system-prompt' 'It'\\''s\na prompt' '--mcp-config' '{\"a\": \"b\"}' \"$@\"\n" text))
      (should-not (string-search "/fake:" text))
      (with-temp-buffer
        (insert text)
        (should (eql 0 (call-process-region (point-min) (point-max) "sh" nil nil nil "-n")))))))

(ert-deftest claude-remote-test-launcher-runs ()
  "Run on its machine, the launcher writes lockfile and pid file and execs Claude."
  (claude-remote-test--with-instances
    ;; The fake machine is this one under another HOME, so the launcher
    ;; can run here.
    (let* ((home (make-temp-file "claude-remote-home" t))
           (claude-remote-test--root "")
           (claude-remote-test--fake-env (list (cons "HOME" home)))
           (where (concat "/fake:a:" home "/proj/"))
           (record (claude-remote-test--record
                    'projectDir (concat home "/proj")
                    'sessionId "run-1")))
      (unwind-protect
          (progn
            (make-directory (concat home "/proj") t)
            (let ((token (claude-remote--write-token where "run-1")))
              (cl-letf (((symbol-function 'claude-code-ide-mcp-server-ensure-server)
                         (lambda () 1)))
                (claude-remote--write-launcher where record))
              (let ((launcher (claude-remote--state-file where "run-1" ".sh")))
                (should (= (file-modes launcher) #o700))
                (with-temp-buffer
                  (let ((status (call-process "sh" nil t nil (file-local-name launcher)
                                              "--resume" "conv 1")))
                    (should (equal (list status (buffer-string)) '(0 ""))))))
              (let* ((pid (with-temp-buffer
                            (insert-file-contents (concat out "/claude.pid"))
                            (string-trim (buffer-string))))
                     (lock (concat home "/.claude/ide/41231.lock"))
                     (json (claude-remote--read-json-file lock)))
                (should (= (file-modes lock) #o600))
                (should (equal (format "%s" (alist-get 'pid json)) pid))
                (should (equal (alist-get 'workspaceFolders json) (vector (concat home "/proj"))))
                (should (equal (alist-get 'authToken json) token))
                (should (equal (alist-get 'transport json) "ws"))
                (should (equal (with-temp-buffer
                                 (insert-file-contents
                                  (concat home "/.local/state/claude-rex/run-1.pid"))
                                 (string-trim (buffer-string)))
                               pid))
                (let ((args (split-string (with-temp-buffer
                                            (insert-file-contents (concat out "/claude.args"))
                                            (buffer-string))
                                          "\037" t)))
                  (should (equal (last args 2) '("--resume" "conv 1")))
                  (should (member "--mcp-config" args))
                  (should (cl-some (lambda (a) (string-search
                                                "http://localhost:41232/mcp/run-1" a))
                                   args)))
                (should (claude-remote-test--wait
                         (lambda () (file-exists-p (concat out "/proxy.args")))))
                (should (claude-remote-test--wait
                         (lambda () (> (file-attribute-size
                                        (file-attributes (concat out "/proxy.args")))
                                       0))))
                (let ((proxy (split-string (with-temp-buffer
                                             (insert-file-contents (concat out "/proxy.args"))
                                             (buffer-string))
                                           "\037" t))
                      (state (concat home "/.local/state/claude-rex/")))
                  (should (equal proxy (list "--listen" "41231" "--upstream" "41234"
                                             "--parent" pid
                                             "--token-file" (concat state "run-1.token")
                                             "--log" (concat state "run-1.proxy.log"))))))
              (claude-remote--remove-files where record)
              (should-not (directory-files (concat home "/.local/state/claude-rex/")
                                           nil "run-1"))
              (should-not (file-exists-p (concat home "/.claude/ide/41231.lock")))))
        (delete-directory home t)))))

(ert-deftest claude-remote-test-no-lockfile-from-emacs ()
  "Under the mode claude-code-ide's own lockfile functions write nothing."
  (let ((dir (make-temp-file "claude-remote-lock" t))
        (claude-remote-mode t))
    (unwind-protect
        (cl-letf (((symbol-function 'claude-code-ide-mcp--lockfile-directory)
                   (lambda () dir))
                  ((symbol-function 'claude-code-ide-mcp--lockfile-path)
                   (lambda (port) (format "%s/%d.lock" dir port))))
          (advice-add 'claude-code-ide-mcp--create-lockfile :around
                      #'claude-remote--lockfile-advice)
          (claude-code-ide-mcp--create-lockfile 4242 "/tmp/" "token")
          (should-not (directory-files dir nil "\\.lock\\'")))
      (advice-remove 'claude-code-ide-mcp--create-lockfile #'claude-remote--lockfile-advice)
      (delete-directory dir t))))

;;;; Start (User Story 1)

(ert-deftest claude-remote-test-start-local ()
  "A local start runs Claude in a tab, with relays and no forward."
  (claude-remote-test--with-instances
    (let* ((project (file-name-as-directory (make-temp-file "claude-remote-proj" t)))
           (session (claude-remote-test--start project))
           (side (claude-remote-test--side session))
           (id (claude-code-ide-mcp-session-session-id session))
           (record (claude-remote--read-record project id))
           (buffer (claude-code-ide-mcp-session-buffer session)))
      (unwind-protect
          (progn
            (should (equal (claude-remote-test--buffer-value buffer 'claude-remote-test--block-id)
                           (alist-get 'rexBlock record)))
            (should (equal (car claude-remote-test--tabs)
                           (list "proj" (format "claude: %s" (file-name-nondirectory
                                                             (directory-file-name project)))
                                 project
                                 (list "agent-box" "bypass" "--" "sh" "-c" "read _ && exec sh \"$0\" \"$@\""
                                       (claude-remote--state-file project id ".sh")))))
            (should (= 4 (length (delete-dups (mapcar (lambda (k) (alist-get k record))
                                                      claude-remote--port-keys)))))
            (should (claude-remote--owner-is-me-p (alist-get 'owner record)))
            (should (equal (alist-get 'tunnelBlocks record) []))
            (should (equal (alist-get 'rexSession record) "s_01"))
            (should (equal (claude-remote--read-token project id)
                           (claude-code-ide-mcp-session-auth-token session)))
            (should (equal (claude-remote-test--relay-ports side)
                           (sort (list (alist-get 'toolsPort record)
                                       (alist-get 'emacsServerPort record))
                                 #'<)))
            (should (= (claude-code-ide-mcp-session-port session)
                       (alist-get 'ideUpstreamPort record)))
            (should-not rexel--forwards)
            (should (equal claude-remote-test--sent '("<return>")))
            (should (file-exists-p (claude-remote--state-file project id ".server")))
            (should (process-live-p (claude-code-ide-mcp-session-process session))))
        (delete-directory project t)))))

(ert-deftest claude-remote-test-start-remote ()
  "A start under a prefix also forwards three ports and keeps files there."
  (claude-remote-test--with-instances
    (let* ((project "/fake:a:/home/fake/proj/")
           (session (claude-remote-test--start project "main"))
           (side (claude-remote-test--side session))
           (id (claude-code-ide-mcp-session-session-id session))
           (record (claude-remote--read-record project id))
           (buffer (claude-code-ide-mcp-session-buffer session)))
      (should (equal (alist-get 'name record) "main"))
      (should (equal (alist-get 'projectDir record) "/home/fake/proj"))
      (should (equal (alist-get 'prefix (alist-get 'owner record)) "/fake:a:"))
      (should (equal (sort (mapcar #'rexel--forward-port (claude-remote-test--forwards buffer))
                           #'<)
                     (sort (mapcar (lambda (k) (alist-get k record))
                                   '(ideUpstreamPort toolsPort emacsServerPort))
                           #'<)))
      (should (equal (sort (append (alist-get 'tunnelBlocks record) nil) #'string<)
                     (sort (mapcar #'rexel--forward-block rexel--forwards) #'string<)))
      (dolist (suffix '(".json" ".token" ".server" ".sh"))
        (should (file-exists-p (concat claude-remote-test--root
                                       "/home/fake/.local/state/claude-rex/" id suffix))))
      (should (equal (claude-remote-test--relay-ports side)
                     (sort (list (alist-get 'toolsPort record)
                                 (alist-get 'emacsServerPort record))
                           #'<)))
      (should (equal claude-remote-test--sent '("<return>")))
      (should (equal (nthcdr 3 (car claude-remote-test--tabs))
                     (list (list "agent-box" "bypass" "--" "sh" "-c" "read _ && exec sh \"$0\" \"$@\""
                                 (format "/home/fake/.local/state/claude-rex/%s.sh" id))))))))

(ert-deftest claude-remote-test-start-redraws-taken-port ()
  "A port the server cannot listen on is drawn again."
  (claude-remote-test--with-instances
    (let* ((refused nil)
           (claude-remote-test--listen
            (lambda (port)
              (if (and (not refused) (> port 0))
                  (progn (setq refused port) (1+ port))
                port)))
           (session (claude-remote-test--start "/fake:a:/home/fake/p2/"))
           (record (claude-remote--read-record
                    "/fake:a:/home/fake/p2/" (claude-code-ide-mcp-session-session-id session))))
      (should refused)
      (should-not (memq refused (mapcar (lambda (k) (alist-get k record))
                                        claude-remote--forwarded-keys)))
      (should (= (length rexel--forwards) 3))
      (dolist (f rexel--forwards)
        (should (eql (rexel--forward-port f) (rexel--forward-listen-port f)))))))

(ert-deftest claude-remote-test-start-gives-up ()
  "After five draws the start fails naming the port, and leaves nothing."
  (claude-remote-test--with-instances
    (let ((claude-remote-test--listen (lambda (port) (1+ port))))
      (let ((err (should-error (claude-remote-test--start "/fake:a:/home/fake/p3/"))))
        (should (string-match-p "port [0-9]+ is taken" (error-message-string err))))
      (should-not rexel--forwards)
      (should (= 0 (hash-table-count claude-remote--sides)))
      (should-not (claude-remote-test--forwards))
      (should-not (cl-some (lambda (b) (claude-remote-test--buffer-value
                                        b 'claude-remote-test--block-id))
                           (buffer-list)))
      (should-not (directory-files (concat claude-remote-test--root
                                           "/home/fake/.local/state/claude-rex/")
                                   nil "\\.\\(json\\|sh\\|token\\|server\\)\\'")))))

(ert-deftest claude-remote-test-start-failure-closes-tab ()
  "A failure after the tab opened closes it and leaves no file or listener."
  (claude-remote-test--with-instances
    (cl-letf (((symbol-function 'claude-remote--write-launcher)
               (lambda (&rest _) (error "Fake launcher failure"))))
      (should-error (claude-remote-test--start "/fake:a:/home/fake/p4/")))
    (should claude-remote-test--tabs)
    (should-not (cl-some (lambda (b) (claude-remote-test--buffer-value
                                      b 'claude-remote-test--block-id))
                         (buffer-list)))
    (should-not rexel--forwards)
    (should (= 0 (hash-table-count claude-remote--sides)))
    (should-not (cl-some (lambda (p) (string-prefix-p "claude-remote-relay" (process-name p)))
                         (process-list)))
    (should-not (directory-files (concat claude-remote-test--root
                                         "/home/fake/.local/state/claude-rex/")
                                 nil "\\.\\(json\\|sh\\|token\\|server\\)\\'"))))

(ert-deftest claude-remote-test-end-cleans-up ()
  "When the stand-in process goes, the session ends and its files go."
  (claude-remote-test--with-instances
    (let* ((project "/fake:a:/home/fake/p5/")
           (session (claude-remote-test--start project))
           (id (claude-code-ide-mcp-session-session-id session))
           (side (claude-remote-test--side session))
           (state (concat claude-remote-test--root "/home/fake/.local/state/claude-rex/")))
      (dolist (suffix '(".pid" ".proxy.log"))
        (with-temp-file (concat state id suffix) (insert "x")))
      (make-directory (concat claude-remote-test--root "/home/fake/.claude/ide") t)
      (with-temp-file (format "%s/home/fake/.claude/ide/%d.lock" claude-remote-test--root
                              (claude-remote--port side 'idePort))
        (insert "{}"))
      (delete-process (claude-remote--side-stand-in side))
      (claude-code-ide--cleanup-dead-sessions)
      (should (claude-code-ide-mcp-session-cleanup-done session))
      (should-not (gethash id claude-remote--sides))
      (should-not (directory-files state nil (regexp-quote id)))
      (should-not (directory-files (concat claude-remote-test--root "/home/fake/.claude/ide")
                                   nil "\\.lock\\'"))
      (should-not rexel--forwards)
      (should-not (claude-remote--side-relays side)))))

(ert-deftest claude-remote-test-kill-buffer-ends ()
  "Killing the instance's buffer ends the instance as today."
  (claude-remote-test--with-instances
    (let* ((session (claude-remote-test--start "/fake:a:/home/fake/p6/"))
           (id (claude-code-ide-mcp-session-session-id session)))
      (kill-buffer (claude-code-ide-mcp-session-buffer session))
      (should (claude-code-ide-mcp-session-cleanup-done session))
      (should-not (gethash id claude-remote--sides))
      (should-not (claude-remote--read-record "/fake:a:/home/fake/p6/" id)))))

(ert-deftest claude-remote-test-mode-off-removes-advice ()
  "Switching the mode off leaves no advice on any function of research R2."
  (cl-letf (((symbol-function 'claude-remote-check-internals) #'ignore))
    (claude-remote-mode 1)
    (should (advice-member-p #'claude-remote--create-terminal
                             'claude-code-ide--create-terminal-session))
    (claude-remote-mode -1))
  (pcase-dolist (`(,fn . ,_) (append claude-remote--claude-code-ide-internals
                                     claude-remote--rexel-internals))
    (pcase-dolist (`(,_ ,_ ,advice) claude-remote--advice)
      (should-not (advice-member-p advice fn))))
  (should-not (memq #'claude-remote--release-all kill-emacs-hook)))

;;;; Release (User Story 2)

(ert-deftest claude-remote-test-release ()
  "Release lets go of an instance without ending it."
  (claude-remote-test--with-instances
    (let* ((project "/fake:a:/home/fake/r1/")
           (session (claude-remote-test--start project))
           (id (claude-code-ide-mcp-session-session-id session))
           (side (claude-remote-test--side session))
           (buffer (claude-code-ide-mcp-session-buffer session))
           (state (concat claude-remote-test--root "/home/fake/.local/state/claude-rex/")))
      (setq claude-remote-test--requests nil)
      (claude-remote-release id)
      (should (eq (claude-remote--side-state side) 'released))
      (should-not rexel--forwards)
      (should-not (claude-remote--side-relays side))
      (should-not (file-exists-p (concat state id ".server")))
      (should (file-exists-p (concat state id ".sh")))
      (should (file-exists-p (concat state id ".token")))
      (let ((record (claude-remote--read-record project id)))
        (should (eq (alist-get 'owner record) :null))
        (should (equal (alist-get 'tunnelBlocks record) [])))
      (should (buffer-live-p buffer))
      (should (claude-code-ide-mcp-session-cleanup-done session))
      (should-not (assoc "block.close" claude-remote-test--requests))
      ;; Requests for it are refused.
      (should (alist-get 'error (claude-remote--ide-tools-call
                                 #'ignore 1 '((name . "openFile") (arguments)) session))))))

(ert-deftest claude-remote-test-release-all ()
  "Emacs exit releases every owned instance, and gives up on a silent machine."
  (claude-remote-test--with-instances
    (let* ((one (claude-remote-test--start "/fake:a:/home/fake/r2/"))
           (two (claude-remote-test--start "/fake:b:/home/fake/r3/")))
      (should (memq #'claude-remote--release-all kill-emacs-hook))
      (claude-remote--release-all)
      (dolist (session (list one two))
        (should (eq (claude-remote--side-state (claude-remote-test--side session))
                    'released))))
    (let* ((three (claude-remote-test--start "/fake:c:/home/fake/r4/"))
           (claude-remote-release-timeout 0.5)
           (start (float-time)))
      (cl-letf (((symbol-function 'claude-remote--write-record)
                 (lambda (&rest _) (sleep-for 5))))
        (claude-remote--release-all))
      (should (< (- (float-time) start) 3))
      (should (eq (claude-remote--side-state (claude-remote-test--side three)) 'released)))))

(ert-deftest claude-remote-test-detach-releases ()
  "Killing the block buffers by a detach releases their instances."
  (claude-remote-test--with-instances
    (let* ((project "/fake:a:/home/fake/r5/")
           (session (claude-remote-test--start project))
           (id (claude-code-ide-mcp-session-session-id session)))
      ;; As \`rexel-detach': the session leaves the connection, then its
      ;; buffers are killed.
      (setq claude-remote-test--detached t)
      (kill-buffer (claude-code-ide-mcp-session-buffer session))
      (should (eq (claude-remote--side-state (gethash id claude-remote--sides)) 'released))
      (should (eq (alist-get 'owner (claude-remote--read-record project id)) :null))
      (should (file-exists-p (claude-remote--state-file project id ".sh"))))))

;;;; Take-up (User Story 3)

(defun claude-remote-test--put-instance (where id block &rest fields)
  "Write an unowned instance ID running in BLOCK on WHERE, with its files.
FIELDS are put over the record.  Return the record."
  (let* ((ports (claude-remote--draw-ports))
         (record (apply #'claude-remote-test--record
                        'sessionId id 'rexBlock block 'name id
                        'projectDir (directory-file-name (file-local-name where))
                        (append fields
                                (cl-loop for (k . p) in ports append (list k p))))))
    (make-directory where t)
    (claude-remote--write-record where record)
    (claude-remote--write-token where id)
    (claude-remote--write-private (claude-remote--state-file where id ".sh") "#!/bin/sh\n" #o700)
    (claude-remote--write-private (claude-remote--state-file where id ".pid") "4242\n" #o600)
    record))

(ert-deftest claude-remote-test-take-up ()
  "Unowned instances are taken up under their ids, names and tokens."
  (claude-remote-test--with-instances
    (let* ((claude-remote-test--tab-directory "/fake:a:/home/fake/")
           (where "/fake:a:/home/fake/t1/")
           (b1 (claude-remote-test--block-buffer "blk-1"))
           (_b2 (claude-remote-test--block-buffer "blk-2"))
           (r1 (claude-remote-test--put-instance where "inst-1" "blk-1" 'rexSession "s_01"))
           (_r2 (claude-remote-test--put-instance where "inst-2" "blk-2" 'rexSession "s_01"))
           (launcher-before (with-temp-buffer
                              (insert-file-contents (claude-remote--state-file where "inst-1" ".sh"))
                              (buffer-string)))
           (sessions (cl-letf (((symbol-function 'claude-remote--proxy-running-p) #'always))
                       (with-current-buffer b1 (claude-remote-resume)))))
      (should (equal (sort (mapcar #'claude-code-ide-mcp-session-session-id sessions) #'string<)
                     '("inst-1" "inst-2")))
      (let* ((session (cl-find "inst-1" sessions
                               :key #'claude-code-ide-mcp-session-session-id :test #'equal))
             (side (claude-remote-test--side session))
             (record (claude-remote--read-record where "inst-1")))
        (should (equal (claude-code-ide-mcp-session-instance-name session) "inst-1"))
        (should (equal (claude-code-ide-mcp-session-auth-token session)
                       (claude-remote--read-token where "inst-1")))
        (should (= (claude-code-ide-mcp-session-port session) (alist-get 'ideUpstreamPort r1)))
        (should (eq (claude-code-ide-mcp-session-buffer session) b1))
        (should (process-live-p (claude-code-ide-mcp-session-process session)))
        (should (equal (claude-remote-test--relay-ports side)
                       (sort (list (alist-get 'toolsPort r1) (alist-get 'emacsServerPort r1))
                             #'<)))
        (should (equal (sort (mapcar #'rexel--forward-port (claude-remote-test--forwards b1)) #'<)
                       (sort (mapcar (lambda (k) (alist-get k r1)) claude-remote--forwarded-keys)
                             #'<)))
        (should (claude-remote--owner-is-me-p (alist-get 'owner record)))
        (should (equal (alist-get 'prefix (alist-get 'owner record)) "/fake:a:"))
        (should (= (length (alist-get 'tunnelBlocks record)) 3))
        (should (file-exists-p (claude-remote--state-file where "inst-1" ".server")))
        (should (equal (with-temp-buffer
                         (insert-file-contents (claude-remote--state-file where "inst-1" ".sh"))
                         (buffer-string))
                       launcher-before)))
      (should-not claude-remote-test--sent)
      ;; A second take-up skips what this Emacs holds.
      (should-not (with-current-buffer b1 (claude-remote-resume))))))

(ert-deftest claude-remote-test-take-up-project ()
  "A project's running instance is taken up, its Rex session attached first."
  (claude-remote-test--with-instances
    (let* ((claude-remote-test--tab-directory "/fake:a:/home/fake/")
           (where "/fake:a:/home/fake/t9/")
           (attached nil))
      (claude-remote-test--put-instance where "inst-9" "blk-9" 'rexSession "s_01")
      (claude-remote-test--put-instance "/fake:a:/home/fake/other/" "inst-o" "blk-o"
                                        'rexSession "s_02")
      (cl-letf (((symbol-function 'rexel--connect-directory)
                 (lambda (callback &rest _) (funcall callback 'fake-conn)))
                ((symbol-function 'rexel--attach)
                 (lambda (_conn sid callback)
                   (push sid attached)
                   (claude-remote-test--block-buffer "blk-9")
                   (funcall callback nil)))
                ((symbol-function 'claude-remote--proxy-running-p) #'always))
        (should (equal (mapcar #'claude-code-ide-mcp-session-session-id
                               (claude-remote-take-up-project where))
                       '("inst-9")))
        (should (equal attached '("s_01")))
        ;; Owned here now: nothing to take up, nothing attached again.
        (should-not (claude-remote-take-up-project where))
        (should (equal attached '("s_01")))))))

(ert-deftest claude-remote-test-take-up-project-none ()
  "A project with no instance running attaches nothing."
  (claude-remote-test--with-instances
    (let ((where "/fake:a:/home/fake/t10/")
          (attached nil))
      (make-directory where t)
      (cl-letf (((symbol-function 'rexel--attach)
                 (lambda (&rest _) (setq attached t))))
        (should-not (claude-remote-take-up-project where))
        (should-not attached)))))

(ert-deftest claude-remote-test-take-up-stale ()
  "A record whose block is gone is removed with its files."
  (claude-remote-test--with-instances
    (let* ((claude-remote-test--tab-directory "/fake:a:/home/fake/")
           (where "/fake:a:/home/fake/t2/")
           (b1 (claude-remote-test--block-buffer "blk-live")))
      (claude-remote-test--put-instance where "gone" "blk-gone" 'rexSession "s_01")
      (should-not (with-current-buffer b1 (claude-remote-resume)))
      (should-not (claude-remote--read-record where "gone"))
      (should-not (file-exists-p (claude-remote--state-file where "gone" ".sh"))))))

(ert-deftest claude-remote-test-take-up-stale-owner ()
  "An owner whose tunnels are gone is no owner: no question is asked."
  (claude-remote-test--with-instances
    (let* ((claude-remote-test--tab-directory "/fake:a:/home/fake/")
           (where "/fake:a:/home/fake/t3/")
           (b1 (claude-remote-test--block-buffer "blk-3"))
           (asked 0))
      (claude-remote-test--put-instance
       where "stale-owner" "blk-3" 'rexSession "s_01"
       'owner '((host . "laptop") (pid . 1) (token . "x") (prefix . :null) (since . "t"))
       'tunnelBlocks ["tun-gone-1" "tun-gone-2"])
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) nil))
                ((symbol-function 'claude-remote--proxy-running-p) #'always))
        (should (= 1 (length (with-current-buffer b1 (claude-remote-resume))))))
      (should (= asked 0)))))

(ert-deftest claude-remote-test-take-up-port-in-use ()
  "With a recorded port in use the instance is still taken up, and said so."
  (claude-remote-test--with-instances
    (let* ((claude-remote-test--tab-directory "/fake:a:/home/fake/")
           (where "/fake:a:/home/fake/t4/")
           (b1 (claude-remote-test--block-buffer "blk-4"))
           (record (claude-remote-test--put-instance where "busy" "blk-4" 'rexSession "s_01"))
           (blocker (make-network-process :name "blocker" :server t :host "127.0.0.1"
                                          :service (alist-get 'toolsPort record)
                                          :family 'ipv4 :noquery t))
           (messages nil))
      (unwind-protect
          (cl-letf (((symbol-function 'claude-remote--proxy-running-p) #'always)
                    ((symbol-function 'message)
                     (lambda (fmt &rest args) (push (apply #'format fmt args) messages))))
            (should (= 1 (length (with-current-buffer b1 (claude-remote-resume))))))
        (delete-process blocker))
      (should (cl-some (lambda (m) (string-match-p
                                    (format "the Emacs tools cannot be restored (port %d is in use).*claude-remote-restart"
                                            (alist-get 'toolsPort record))
                                    m))
                       messages))
      (should (= 1 (length (claude-remote--side-relays (gethash "busy" claude-remote--sides))))))))

(ert-deftest claude-remote-test-take-up-no-proxy ()
  "When the instance's proxy is not running the restart is offered."
  (claude-remote-test--with-instances
    (let* ((claude-remote-test--tab-directory "/fake:a:/home/fake/")
           (where "/fake:a:/home/fake/t5/")
           (b1 (claude-remote-test--block-buffer "blk-5"))
           (messages nil))
      (claude-remote-test--put-instance where "noproxy" "blk-5" 'rexSession "s_01")
      (cl-letf (((symbol-function 'message)
                 (lambda (fmt &rest args) (push (apply #'format fmt args) messages))))
        (with-current-buffer b1 (claude-remote-resume)))
      (should (cl-some (lambda (m) (string-match-p "IDE proxy is not running.*claude-remote-restart" m))
                       messages)))))

(ert-deftest claude-remote-test-take-up-second-prefix ()
  "Taking up through another prefix of the same machine uses the same record."
  (claude-remote-test--with-instances
    (let* ((claude-remote-test--tab-directory "/fake:user@a.lan:/home/fake/")
           (b1 (claude-remote-test--block-buffer "blk-6")))
      (claude-remote-test--put-instance "/fake:a:/home/fake/t6/" "other-prefix" "blk-6"
                                        'rexSession "s_01")
      (cl-letf (((symbol-function 'claude-remote--proxy-running-p) #'always))
        (should (= 1 (length (with-current-buffer b1 (claude-remote-resume))))))
      (let ((record (claude-remote--read-record "/fake:a:/home/fake/" "other-prefix")))
        (should (equal (alist-get 'prefix (alist-get 'owner record))
                       "/fake:user@a.lan:"))))))

(ert-deftest claude-remote-test-held-ask-once ()
  "A held instance asks once per owner; no changes nothing, yes takes over."
  (claude-remote-test--with-instances
    (let* ((claude-remote-test--tab-directory "/fake:a:/home/fake/")
           (where "/fake:a:/home/fake/h1/")
           (b1 (claude-remote-test--block-buffer "blk-h1"))
           (_b2 (claude-remote-test--block-buffer "blk-h2"))
           (owner '((host . "laptop") (pid . 1) (token . "other") (prefix . "/x:")
                    (since . "t")))
           (asked 0))
      (push "tun-1" claude-remote-test--blocks)
      (push "tun-2" claude-remote-test--blocks)
      (claude-remote-test--put-instance where "h1" "blk-h1" 'rexSession "s_01"
                                        'owner owner 'tunnelBlocks ["tun-1"])
      (claude-remote-test--put-instance where "h2" "blk-h2" 'rexSession "s_01"
                                        'owner owner 'tunnelBlocks ["tun-2"])
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) nil)))
        (should-not (with-current-buffer b1 (claude-remote-resume))))
      (should (= asked 1))
      (should (equal (alist-get 'token (alist-get 'owner (claude-remote--read-record where "h1")))
                     "other"))
      (setq claude-remote-test--requests nil asked 0)
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) t))
                ((symbol-function 'claude-remote--proxy-running-p) #'always))
        (should (= 2 (length (with-current-buffer b1 (claude-remote-resume))))))
      (should (= asked 1))
      (should (equal (sort (mapcar (lambda (r) (alist-get 'block_id (cdr r)))
                                   (cl-remove-if-not (lambda (r) (equal (car r) "block.close"))
                                                     claude-remote-test--requests))
                           #'string<)
                     '("tun-1" "tun-2"))))))

(ert-deftest claude-remote-test-held-refused ()
  "Without take-over a held instance is refused with the owner's name."
  (claude-remote-test--with-instances
    (let* ((claude-remote-test--tab-directory "/fake:a:/home/fake/")
           (where "/fake:a:/home/fake/h3/")
           (b1 (claude-remote-test--block-buffer "blk-h3"))
           (claude-remote-take-over nil)
           (asked 0)
           (messages nil))
      (push "tun-3" claude-remote-test--blocks)
      (claude-remote-test--put-instance
       where "h3" "blk-h3" 'rexSession "s_01" 'tunnelBlocks ["tun-3"]
       'owner '((host . "laptop") (pid . 1) (token . "o") (prefix . :null) (since . "t")))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) t))
                ((symbol-function 'message)
                 (lambda (fmt &rest args) (push (apply #'format fmt args) messages))))
        (should-not (with-current-buffer b1 (claude-remote-resume))))
      (should (= asked 0))
      (should (member "Claude \"h3\" is held by Emacs on laptop.  Run M-x claude-remote-release there, or close that Emacs."
                      messages)))))

(ert-deftest claude-remote-test-taken-over ()
  "The former owner notices a take-over when its forward closes."
  (claude-remote-test--with-instances
    (let* ((project "/fake:a:/home/fake/h4/")
           (session (claude-remote-test--start project))
           (id (claude-code-ide-mcp-session-session-id session))
           (side (claude-remote-test--side session))
           (buffer (claude-code-ide-mcp-session-buffer session))
           (record (claude-remote--read-record project id))
           (tunnel (aref (alist-get 'tunnelBlocks record) 0)))
      ;; Another Emacs writes itself as owner and closes a tunnel.
      (setf (alist-get 'owner record)
            '((host . "desktop") (pid . 2) (token . "d") (prefix . :null) (since . "t")))
      (claude-remote--write-record project record)
      (claude-remote--forward-closed 'fake-conn tunnel)
      (should (eq (claude-remote--side-state side) 'taken-over))
      (should-not rexel--forwards)
      (should-not (claude-remote--side-relays side))
      (should (equal (buffer-local-value 'header-line-format buffer) "Taken over by desktop"))
      (should (alist-get 'error (claude-remote--ide-tools-call
                                 #'ignore 1 '((name . "openFile") (arguments)) session)))
      ;; Its files stay: the instance runs on under the new owner.
      (should (claude-remote--read-record project id)))))

(ert-deftest claude-remote-test-attach-runs-once ()
  "An attach that makes five block buffers takes up once."
  (claude-remote-test--with-instances
    (let ((runs 0)
          (claude-remote--attached nil)
          (claude-remote--attach-timer nil))
      (cl-letf (((symbol-function 'claude-remote-resume) (lambda (&rest _) (cl-incf runs))))
        (dotimes (_ 5)
          (with-current-buffer (claude-remote-test--block-buffer)
            (claude-remote--block-mode-hook)))
        (should (timerp claude-remote--attach-timer))
        (cancel-timer claude-remote--attach-timer)
        (claude-remote--resume-attached))
      (should (= runs 1)))))

(ert-deftest claude-remote-test-reconnect ()
  "After a reconnect the forwards rexel closed are opened again, once."
  (claude-remote-test--with-instances
    (let* ((session (claude-remote-test--start "/fake:a:/home/fake/n1/"))
           (side (claude-remote-test--side session))
           (lost (car rexel--forwards))
           (opened 0))
      (claude-remote--reconnected)
      (should (= (length rexel--forwards) 3))
      (setq rexel--forwards (delq lost rexel--forwards))
      (cl-letf* ((open (symbol-function 'rexel-port-forward-reverse))
                 ((symbol-function 'rexel-port-forward-reverse)
                  (lambda (&rest args) (cl-incf opened) (apply open args))))
        (claude-remote--reconnected)
        (claude-remote--reconnected))
      (should (= opened 1))
      (should (= (length rexel--forwards) 3))
      (should (memq (rexel--forward-port lost) (mapcar #'rexel--forward-port rexel--forwards)))
      ;; A port in use is reported once, not on every tick.
      (setq rexel--forwards (cl-remove (rexel--forward-port lost) rexel--forwards
                                       :key #'rexel--forward-port))
      (let ((messages 0) (opened 0))
        (cl-letf (((symbol-function 'claude-remote--open-forward)
                   (lambda (&rest _) (cl-incf opened) lost))
                  ((symbol-function 'rexel--forward-listen-port) (lambda (_) 1))
                  ((symbol-function 'message) (lambda (&rest _) (cl-incf messages))))
          (claude-remote--reconnected)
          (claude-remote--reconnected))
        (should (= opened 1))
        (should (= messages 1)))
      ;; Released: left alone.
      (claude-remote-release (claude-code-ide-mcp-session-session-id session))
      (claude-remote--reconnected)
      (should-not rexel--forwards)
      (should-not (claude-remote--side-forwards side)))))

;;;; Restart (FR-018)

(ert-deftest claude-remote-test-restart ()
  "A restart resumes the conversation in a new tab with the same ports."
  (claude-remote-test--with-instances
    (let* ((project "/fake:a:/home/fake/s1/")
           (session (claude-remote-test--start project))
           (id (claude-code-ide-mcp-session-session-id session))
           (old (claude-remote--read-record project id))
           (host-files nil))
      (claude-remote--write-private (claude-remote--state-file project id ".pid") "777\n" #o600)
      (make-directory (concat claude-remote-test--root "/home/fake/.claude/sessions") t)
      (with-temp-file (concat claude-remote-test--root "/home/fake/.claude/sessions/777.json")
        (insert "{\"sessionId\":\"conv-42\"}"))
      (setq claude-remote-test--sent nil)
      (cl-letf* ((host-file (symbol-function 'claude-remote-host-file))
                 ((symbol-function 'claude-remote-host-file)
                  (lambda (where file)
                    (let ((result (funcall host-file where file)))
                      (push result host-files)
                      result)))
                 ((symbol-function 'claude-remote--wait-quiet) #'ignore)
                 ((symbol-function 'claude-remote--proxy-running-p) #'always))
        (claude-remote-restart id))
      (should (member "/fake:a:/home/fake/.claude" host-files))
      (should (assoc "block.close" claude-remote-test--requests))
      (let ((new (claude-remote--read-record project id)))
        (dolist (key claude-remote--port-keys)
          (should (equal (alist-get key new) (alist-get key old))))
        (should-not (equal (alist-get 'rexBlock new) (alist-get 'rexBlock old)))
        (should (claude-remote--owner-is-me-p (alist-get 'owner new))))
      (should (file-exists-p (claude-remote--state-file project id ".pid")))
      (should (equal claude-remote-test--sent '("<return>")))
      (should (equal (nth 3 (car claude-remote-test--tabs))
                     (list "agent-box" "bypass" "--" "sh" "-c" "read _ && exec sh \"$0\" \"$@\""
                           (format "/home/fake/.local/state/claude-rex/%s.sh" id)
                           "--resume" "conv-42"))))))

(ert-deftest claude-remote-test-restart-without-id ()
  "Without a conversation id a restart changes nothing."
  (claude-remote-test--with-instances
    (let* ((session (claude-remote-test--start "/fake:a:/home/fake/s2/"))
           (id (claude-code-ide-mcp-session-session-id session)))
      (setq claude-remote-test--requests nil)
      (should-error (claude-remote-restart id) :type 'user-error)
      (should-not claude-remote-test--requests)
      (should (eq (claude-remote--side-state (claude-remote-test--side session)) 'owned)))))

;;;; The owner's Emacs server (User Story 4)

(ert-deftest claude-remote-test-ui-server ()
  "One TCP server with a key; the server file names the relayed port."
  (claude-remote-test--with-instances
    (let* ((port (claude-remote--ui-server-ensure)))
      (should (integerp port))
      (should (= port (claude-remote--ui-server-ensure)))
      (should (equal (process-contact claude-remote--ui-server :host) "127.0.0.1"))
      (let* ((session (claude-remote-test--start "/fake:a:/home/fake/u1/"))
             (id (claude-code-ide-mcp-session-session-id session))
             (side (claude-remote-test--side session))
             (file (claude-remote--state-file "/fake:a:/home/fake/u1/" id ".server")))
        (should (= (file-modes file) #o600))
        (should (equal (with-temp-buffer (insert-file-contents file) (buffer-string))
                       (format "127.0.0.1:%d %d\n%s" (claude-remote--port side 'emacsServerPort)
                               (emacs-pid) (claude-remote--ui-server-key))))
        (claude-remote-release id)
        (should-not (file-exists-p file))))))

(ert-deftest claude-remote-test-call ()
  "\`claude-remote-call' maps file names, and refuses an instance not held."
  (claude-remote-test--with-sides '(("c" . "/fake:a:"))
    (should (equal (claude-remote-call "c" #'list "/repo" "/tmp/req.json" "text" 3)
                   '("/fake:a:/repo" "/fake:a:/tmp/req.json" "text" 3)))
    (setf (claude-remote--side-state (gethash "c" claude-remote--sides)) 'released)
    (should-error (claude-remote-call "c" #'list "/repo"))
    (should-error (claude-remote-call "unknown" #'list "/repo"))))

(provide 'claude-remote-test)
;;; claude-remote-test.el ends here
