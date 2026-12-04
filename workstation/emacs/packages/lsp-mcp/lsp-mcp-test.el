;;; lsp-mcp-test.el --- Tests for lsp-mcp -*- lexical-binding: t; -*-

;;; Commentary:
;; ERT tests for lsp-mcp.el.
;;
;; Most tests exercise pure helpers and require no live LSP server.
;; Tool-registration tests use `mcp-server-lib-ert' to spin up an
;; in-process MCP server and verify the six tools are exposed.
;;
;; Run from the package directory with:
;;   emacs -batch -L . -l lsp-mcp-test.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'json)
(require 'lsp-mcp)
(require 'mcp-server-lib)
(require 'mcp-server-lib-ert)

(setq mcp-server-lib-ert-server-id "lsp-mcp")

;; eglot is loaded only by the tests that need it; lsp-mcp must not need it.
(defvar eglot--servers-by-project)
(defvar eglot-sync-connect)
(defvar project-vc-extra-root-markers)


;;; Pure helpers — no LSP required

(ert-deftest lsp-mcp-test-parse-int-number ()
  (should (= 42 (lsp-mcp--parse-int 42))))

(ert-deftest lsp-mcp-test-parse-int-string ()
  (should (= 42 (lsp-mcp--parse-int "42"))))

(ert-deftest lsp-mcp-test-parse-int-zero-string ()
  (should (= 0 (lsp-mcp--parse-int "0"))))

(ert-deftest lsp-mcp-test-symbol-kind-name-known ()
  (should (string= "Function" (lsp-mcp--symbol-kind-name 12)))
  (should (string= "File" (lsp-mcp--symbol-kind-name 1)))
  (should (string= "TypeParameter" (lsp-mcp--symbol-kind-name 26))))

(ert-deftest lsp-mcp-test-symbol-kind-name-unknown ()
  (should (string= "99" (lsp-mcp--symbol-kind-name 99))))

(ert-deftest lsp-mcp-test-position-params-shape ()
  (let* ((tmp (make-temp-file "lsp-mcp-test" nil ".txt"))
         (params (lsp-mcp--position-params tmp 10 4))
         (pos (plist-get params :position)))
    (unwind-protect
        (progn
          (should (string-prefix-p "file://" (plist-get (plist-get params :textDocument) :uri)))
          ;; line is 1-indexed input → 0-indexed in params
          (should (= 9 (plist-get pos :line)))
          (should (= 4 (plist-get pos :character))))
      (delete-file tmp))))


;;; Location / LocationLink normalization

(ert-deftest lsp-mcp-test-location-p-true ()
  (should (lsp-mcp--location-p
           (list :uri "file:///x.el"
                 :range (list :start (list :line 0 :character 0))))))

(ert-deftest lsp-mcp-test-location-p-false-on-link ()
  (should-not (lsp-mcp--location-p
               (list :targetUri "file:///x.el"
                     :targetRange (list :start (list :line 0 :character 0))))))

(ert-deftest lsp-mcp-test-location-to-alist ()
  (let* ((loc (list :uri "file:///tmp/x.el"
                    :range (list :start (list :line 4 :character 7)
                                 :end   (list :line 4 :character 12))))
         (out (lsp-mcp--location-to-alist loc)))
    (should (string= "/tmp/x.el" (alist-get 'file out)))
    ;; line is converted from 0-indexed (LSP) to 1-indexed (output)
    (should (= 5 (alist-get 'line out)))
    (should (= 7 (alist-get 'column out)))))

(ert-deftest lsp-mcp-test-location-link-to-alist ()
  (let* ((link (list :targetUri "file:///tmp/y.el"
                    :targetRange (list :start (list :line 0 :character 3)
                                       :end   (list :line 0 :character 8))))
         (out (lsp-mcp--location-link-to-alist link)))
    (should (string= "/tmp/y.el" (alist-get 'file out)))
    (should (= 1 (alist-get 'line out)))
    (should (= 3 (alist-get 'column out)))))

(ert-deftest lsp-mcp-test-normalize-locations-nil ()
  (should (null (lsp-mcp--normalize-locations nil))))

(ert-deftest lsp-mcp-test-normalize-locations-empty-vector ()
  (should (null (lsp-mcp--normalize-locations []))))

(ert-deftest lsp-mcp-test-normalize-locations-single-location ()
  (let* ((loc (list :uri "file:///a.el"
                    :range (list :start (list :line 0 :character 0))))
         (out (lsp-mcp--normalize-locations loc)))
    (should (= 1 (length out)))
    (should (string= "/a.el" (alist-get 'file (car out))))))

(ert-deftest lsp-mcp-test-normalize-locations-location-vector ()
  (let* ((locs (vector
                (list :uri "file:///a.el"
                      :range (list :start (list :line 0 :character 0)))
                (list :uri "file:///b.el"
                      :range (list :start (list :line 1 :character 2)))))
         (out (lsp-mcp--normalize-locations locs)))
    (should (= 2 (length out)))
    (should (string= "/a.el" (alist-get 'file (nth 0 out))))
    (should (string= "/b.el" (alist-get 'file (nth 1 out))))
    (should (= 2 (alist-get 'line (nth 1 out))))))

(ert-deftest lsp-mcp-test-normalize-locations-location-link-vector ()
  (let* ((links (vector
                 (list :targetUri "file:///a.el"
                       :targetRange (list :start (list :line 3 :character 1)))))
         (out (lsp-mcp--normalize-locations links)))
    (should (= 1 (length out)))
    (should (string= "/a.el" (alist-get 'file (car out))))
    (should (= 4 (alist-get 'line (car out))))))


;;; DocumentSymbol flattening

(ert-deftest lsp-mcp-test-document-symbols-flatten-flat ()
  (let* ((syms (vector
                (list :name "foo" :kind 12
                      :selectionRange (list :start (list :line 0 :character 0)))
                (list :name "bar" :kind 13
                      :selectionRange (list :start (list :line 5 :character 2)))))
         (out (lsp-mcp--document-symbols-flatten syms)))
    (should (= 2 (length out)))
    (should (string= "foo" (alist-get 'name (nth 0 out))))
    (should (string= "Function" (alist-get 'kind (nth 0 out))))
    (should (= 1 (alist-get 'line (nth 0 out))))
    (should (string= "bar" (alist-get 'name (nth 1 out))))
    (should (= 6 (alist-get 'line (nth 1 out))))))

(ert-deftest lsp-mcp-test-document-symbols-flatten-nested ()
  (let* ((syms (vector
                (list :name "Klass" :kind 5
                      :selectionRange (list :start (list :line 0 :character 0))
                      :children (vector
                                 (list :name "method" :kind 6
                                       :selectionRange
                                       (list :start (list :line 2 :character 4)))))))
         (out (lsp-mcp--document-symbols-flatten syms)))
    (should (= 2 (length out)))
    (should (string= "Klass" (alist-get 'name (nth 0 out))))
    ;; Child name is prefixed by parent breadcrumb
    (should (string= "Klass.method" (alist-get 'name (nth 1 out))))
    (should (string= "Method" (alist-get 'kind (nth 1 out))))
    (should (= 3 (alist-get 'line (nth 1 out))))))

(ert-deftest lsp-mcp-test-document-symbols-flatten-detail ()
  (let* ((syms (vector
                (list :name "f" :kind 12
                      :detail "(arg) -> int"
                      :selectionRange (list :start (list :line 0 :character 0)))
                (list :name "g" :kind 12
                      :detail ""
                      :selectionRange (list :start (list :line 1 :character 0)))))
         (out (lsp-mcp--document-symbols-flatten syms)))
    (should (string= "(arg) -> int" (alist-get 'detail (nth 0 out))))
    ;; Empty detail is dropped
    (should-not (assq 'detail (nth 1 out)))))


;;; Tool registration via mcp-server-lib

(defconst lsp-mcp-test--expected-tool-ids
  '("lsp-find-definitions"
    "lsp-find-references"
    "lsp-hover"
    "lsp-get-diagnostics"
    "lsp-workspace-symbols"
    "lsp-document-symbols"
    "lsp-find-implementations"
    "lsp-find-type-definition"
    "lsp-call-hierarchy"
    "lsp-signature-help"
    "lsp-inlay-hints"
    "lsp-document-highlight"
    "lsp-format-buffer"
    "lsp-format-region"
    "lsp-restart-workspace"))

(defun lsp-mcp-test--registered-p (&optional id)
  "Non-nil when the lsp-mcp server record, or its tool ID, is registered."
  (if id
      (when-let* ((tools (gethash "lsp-mcp" mcp-server-lib--tools)))
        (gethash id tools))
    (gethash "lsp-mcp" mcp-server-lib--servers)))

(defun lsp-mcp-test--drain-registrations ()
  "Fully remove any lingering lsp-mcp registrations.
The running Emacs may have called `lsp-mcp-enable' at startup; ref-counted
registration means a single `lsp-mcp-disable' would not remove the server."
  (cl-loop repeat 20
           while (or (lsp-mcp-test--registered-p)
                     (gethash "lsp-mcp" mcp-server-lib--tools))
           do (mcp-server-lib-unregister-server "lsp-mcp")))

(ert-deftest lsp-mcp-test-enable-registers-all-tools ()
  (unwind-protect
      (progn
        (lsp-mcp-test--drain-registrations)
        (lsp-mcp-enable)
        (mcp-server-lib-ert-with-server :tools t :resources nil
          :version lsp-mcp--version
          (let* ((req (mcp-server-lib-create-tools-list-request))
                 (result (mcp-server-lib-ert-get-success-result "tools/list" req))
                 (tools (alist-get 'tools result))
                 (names (mapcar (lambda (it) (alist-get 'name it))
                                (append tools nil))))
            (dolist (id lsp-mcp-test--expected-tool-ids)
              (should (member id names))))))
    (lsp-mcp-test--drain-registrations)))

(ert-deftest lsp-mcp-test-disable-unregisters-all-tools ()
  "After balanced enable+disable, each tool id must be fully removed."
  (unwind-protect
      (progn
        (lsp-mcp-test--drain-registrations)
        (lsp-mcp-enable)
        (lsp-mcp-disable)
        (should-not (lsp-mcp-test--registered-p))
        (dolist (id lsp-mcp-test--expected-tool-ids)
          (should-not (lsp-mcp-test--registered-p id))))
    (lsp-mcp-test--drain-registrations)))

(ert-deftest lsp-mcp-test-enable-registers-server-and-tools ()
  "`lsp-mcp-enable' must register the server record and every tool id."
  (unwind-protect
      (progn
        (lsp-mcp-test--drain-registrations)
        (lsp-mcp-enable)
        (should (lsp-mcp-test--registered-p))
        (dolist (id lsp-mcp-test--expected-tool-ids)
          (should (lsp-mcp-test--registered-p id))))
    (lsp-mcp-test--drain-registrations)))


;;; LSP-enabled modes — `lsp-mcp-enabled-mode-p'

;; Dummy modes whose hooks each test binds, so no real config leaks in.
(define-derived-mode lsp-mcp-test-parent-mode fundamental-mode "LspMcpParent")
(define-derived-mode lsp-mcp-test-child-mode lsp-mcp-test-parent-mode "LspMcpChild")

(ert-deftest lsp-mcp-test-enabled-mode-p-direct-lsp ()
  (let ((lsp-mcp-test-parent-mode-hook '(lsp)))
    (should (eq 'lsp-mode (lsp-mcp-enabled-mode-p 'lsp-mcp-test-parent-mode)))))

(ert-deftest lsp-mcp-test-enabled-mode-p-direct-lsp-deferred ()
  (let ((lsp-mcp-test-parent-mode-hook '(lsp-deferred)))
    (should (eq 'lsp-mode (lsp-mcp-enabled-mode-p 'lsp-mcp-test-parent-mode)))))

(ert-deftest lsp-mcp-test-enabled-mode-p-eglot-ensure ()
  (let ((lsp-mcp-test-parent-mode-hook '(eglot-ensure)))
    (should (eq 'eglot (lsp-mcp-enabled-mode-p 'lsp-mcp-test-parent-mode)))))

(ert-deftest lsp-mcp-test-enabled-mode-p-parent-hook ()
  "A derived mode inherits its parent's LSP setup."
  (let ((lsp-mcp-test-parent-mode-hook '(lsp-deferred))
        (lsp-mcp-test-child-mode-hook nil))
    (should (eq 'lsp-mode (lsp-mcp-enabled-mode-p 'lsp-mcp-test-child-mode)))))

(ert-deftest lsp-mcp-test-enabled-mode-p-no-lsp-hook ()
  (let ((lsp-mcp-test-parent-mode-hook '(display-line-numbers-mode))
        (lsp-mcp-test-child-mode-hook nil))
    (should-not (lsp-mcp-enabled-mode-p 'lsp-mcp-test-child-mode))))

(ert-deftest lsp-mcp-test-enabled-mode-p-defaults-to-major-mode ()
  (let ((lsp-mcp-test-parent-mode-hook '(eglot-ensure))
        (lsp-mcp-test-child-mode-hook nil))
    (with-temp-buffer
      ;; Delayed, so the hook's `eglot-ensure' does not run in batch.
      (delay-mode-hooks (lsp-mcp-test-child-mode))
      (should (eq 'eglot (lsp-mcp-enabled-mode-p))))))


;;; Error paths — `lsp-mcp--ensure-lsp-buffer'

(ert-deftest lsp-mcp-test-ensure-lsp-buffer-missing-file ()
  (let ((missing "/nonexistent/path/should/not/exist.xyz"))
    (should-error
     ;; mcp-server-lib-tool-throw signals `mcp-server-lib-tool-error'
     (lsp-mcp--ensure-lsp-buffer missing)
     :type 'mcp-server-lib-tool-error)))

;;; call-hierarchy item conversion

(ert-deftest lsp-mcp-test-call-hierarchy-item-to-alist ()
  (let* ((item (list :name "do-thing"
                     :kind 12
                     :uri "file:///src/foo.el"
                     :range (list :start (list :line 9 :character 2)
                                  :end   (list :line 9 :character 10))))
         (out (lsp-mcp--call-hierarchy-item-to-alist item)))
    (should (string= "do-thing" (alist-get 'name out)))
    (should (string= "Function" (alist-get 'kind out)))
    (should (string= "/src/foo.el" (alist-get 'file out)))
    ;; LSP 0-indexed line 9 → 1-indexed 10
    (should (= 10 (alist-get 'line out)))
    (should (= 2  (alist-get 'column out)))))


;;; signature-help formatting (exercised via lsp-mcp--signature-help internals)
;;
;; We test the JSON shape by calling `lsp-mcp--signature-help' with a mocked
;; `lsp-request'.  Use `cl-letf' to stub the request.

(defmacro lsp-mcp-test--with-lsp-request (response &rest body)
  "Execute BODY with `lsp-request' stubbed to return RESPONSE."
  (declare (indent 1))
  `(cl-letf (((symbol-function 'lsp-request) (lambda (_method _params) ,response))
             ((symbol-function 'lsp-mcp--ensure-lsp-buffer)
              (lambda (_file) (current-buffer))))
     ,@body))

(ert-deftest lsp-mcp-test-signature-help-single-sig ()
  (lsp-mcp-test--with-lsp-request
      (list :signatures
            (vector
             (list :label "foo(x: int, y: str) -> bool"
                   :documentation "Does the foo thing."
                   :parameters (vector
                                (list :label "x: int"
                                      :documentation "The x value.")
                                (list :label "y: str"))))
            :activeSignature 0
            :activeParameter 0)
    (let* ((json (lsp-mcp--signature-help "fake.el" 1 0))
           (parsed (json-read-from-string json))
           (sig (aref parsed 0)))
      (should (= 1 (length parsed)))
      (should (string= "foo(x: int, y: str) -> bool" (alist-get 'label sig)))
      (should (string= "Does the foo thing." (alist-get 'documentation sig)))
      (should (eq t (alist-get 'active sig)))
      (should (= 0 (alist-get 'activeParameter sig)))
      (let* ((params (alist-get 'parameters sig))
             (p0 (aref params 0))
             (p1 (aref params 1)))
        (should (string= "x: int" (alist-get 'label p0)))
        (should (string= "The x value." (alist-get 'documentation p0)))
        (should (string= "y: str" (alist-get 'label p1)))
        (should-not (assq 'documentation p1))))))

(ert-deftest lsp-mcp-test-signature-help-nil-response ()
  (lsp-mcp-test--with-lsp-request nil
    (should (string= "[]" (lsp-mcp--signature-help "fake.el" 1 0)))))

(ert-deftest lsp-mcp-test-signature-help-markupcontent-doc ()
  "Documentation as MarkupContent {kind, value} should be extracted as string."
  (lsp-mcp-test--with-lsp-request
      (list :signatures
            (vector
             (list :label "bar()"
                   :documentation (list :kind "markdown" :value "**Bar** docs.")))
            :activeSignature 0)
    (let* ((json (lsp-mcp--signature-help "fake.el" 1 0))
           (parsed (json-read-from-string json))
           (sig (aref parsed 0)))
      (should (string= "**Bar** docs." (alist-get 'documentation sig))))))

(ert-deftest lsp-mcp-test-signature-help-vector-param-label ()
  "Parameter label as [start end] offset vector is resolved to substring."
  (lsp-mcp-test--with-lsp-request
      (list :signatures
            (vector
             (list :label "fn(abc, def)"
                   :parameters (vector
                                (list :label (vector 3 6))   ; "abc"
                                (list :label (vector 8 11))))) ; "def"
            :activeSignature 0)
    (let* ((json (lsp-mcp--signature-help "fake.el" 1 0))
           (parsed (json-read-from-string json))
           (params (alist-get 'parameters (aref parsed 0))))
      (should (string= "abc" (alist-get 'label (aref params 0))))
      (should (string= "def" (alist-get 'label (aref params 1)))))))


;;; inlay hints formatting

(ert-deftest lsp-mcp-test-inlay-hints-basic ()
  (lsp-mcp-test--with-lsp-request
      (vector
       (list :position (list :line 4 :character 8)
             :kind 1
             :label ": i32")
       (list :position (list :line 7 :character 3)
             :kind 2
             :label "value:"))
    (let* ((json (lsp-mcp--inlay-hints "fake.el"))
           (parsed (json-read-from-string json)))
      (should (= 2 (length parsed)))
      (let ((h0 (aref parsed 0))
            (h1 (aref parsed 1)))
        (should (= 5    (alist-get 'line h0)))
        (should (= 8    (alist-get 'column h0)))
        (should (string= "type"      (alist-get 'kind h0)))
        (should (string= ": i32"     (alist-get 'label h0)))
        (should (= 8    (alist-get 'line h1)))
        (should (string= "parameter" (alist-get 'kind h1)))
        (should (string= "value:"    (alist-get 'label h1)))))))

(ert-deftest lsp-mcp-test-inlay-hints-vector-label ()
  "Label as InlayHintLabelPart[] is concatenated."
  (lsp-mcp-test--with-lsp-request
      (vector
       (list :position (list :line 0 :character 0)
             :kind 1
             :label (vector (list :value ": ") (list :value "String"))))
    (let* ((json (lsp-mcp--inlay-hints "fake.el"))
           (parsed (json-read-from-string json)))
      (should (string= ": String" (alist-get 'label (aref parsed 0)))))))

(ert-deftest lsp-mcp-test-inlay-hints-nil-response ()
  (lsp-mcp-test--with-lsp-request nil
    (should (string= "[]" (lsp-mcp--inlay-hints "fake.el")))))

(ert-deftest lsp-mcp-test-inlay-hints-unknown-kind ()
  (lsp-mcp-test--with-lsp-request
      (vector (list :position (list :line 0 :character 0)
                    :kind 99
                    :label "?"))
    (let* ((json (lsp-mcp--inlay-hints "fake.el"))
           (parsed (json-read-from-string json)))
      (should (string= "other" (alist-get 'kind (aref parsed 0)))))))


;;; document highlight formatting

(ert-deftest lsp-mcp-test-document-highlight-basic ()
  (lsp-mcp-test--with-lsp-request
      (vector
       (list :range (list :start (list :line 2 :character 4)
                          :end   (list :line 2 :character 9))
             :kind 2)  ; read
       (list :range (list :start (list :line 5 :character 0)
                          :end   (list :line 5 :character 5))
             :kind 3)) ; write
    (let* ((json (lsp-mcp--document-highlight "fake.el" 2 4))
           (parsed (json-read-from-string json)))
      (should (= 2 (length parsed)))
      (let ((h0 (aref parsed 0))
            (h1 (aref parsed 1)))
        (should (string= "read"  (alist-get 'kind h0)))
        (should (= 3             (alist-get 'line h0)))
        (should (= 4             (alist-get 'column h0)))
        (should (= 3             (alist-get 'end-line h0)))
        (should (= 9             (alist-get 'end-column h0)))
        (should (string= "write" (alist-get 'kind h1)))
        (should (= 6             (alist-get 'line h1)))))))

(ert-deftest lsp-mcp-test-document-highlight-no-kind-defaults-text ()
  "Missing :kind field defaults to \"text\"."
  (lsp-mcp-test--with-lsp-request
      (vector
       (list :range (list :start (list :line 0 :character 0)
                          :end   (list :line 0 :character 3))))
    (let* ((json (lsp-mcp--document-highlight "fake.el" 1 0))
           (parsed (json-read-from-string json)))
      (should (string= "text" (alist-get 'kind (aref parsed 0)))))))

(ert-deftest lsp-mcp-test-document-highlight-nil-response ()
  (lsp-mcp-test--with-lsp-request nil
    (should (string= "[]" (lsp-mcp--document-highlight "fake.el" 1 0)))))


;;; call-hierarchy JSON shape

(ert-deftest lsp-mcp-test-call-hierarchy-nil-prepare ()
  "prepareCallHierarchy returning nil → empty array."
  (cl-letf (((symbol-function 'lsp-request)
             (lambda (method _params)
               (when (string= method "textDocument/prepareCallHierarchy") nil)))
            ((symbol-function 'lsp-mcp--ensure-lsp-buffer)
             (lambda (_file) (current-buffer))))
    (should (string= "[]" (lsp-mcp--call-hierarchy "fake.el" 1 0 "incoming")))))

(ert-deftest lsp-mcp-test-call-hierarchy-incoming-shape ()
  (let* ((callee-item (list :name "target-fn" :kind 12
                            :uri "file:///b.el"
                            :range (list :start (list :line 9 :character 0)
                                         :end   (list :line 9 :character 9))))
         (caller-item (list :name "caller-fn" :kind 12
                            :uri "file:///a.el"
                            :range (list :start (list :line 4 :character 0)
                                         :end   (list :line 4 :character 9))))
         (incoming-call (list :from caller-item
                              :fromRanges (vector
                                           (list :start (list :line 5 :character 2)
                                                 :end   (list :line 5 :character 11))))))
    (cl-letf (((symbol-function 'lsp-request)
               (lambda (method _params)
                 (cond
                  ((string= method "textDocument/prepareCallHierarchy")
                   (vector callee-item))
                  ((string= method "callHierarchy/incomingCalls")
                   (vector incoming-call)))))
              ((symbol-function 'lsp-mcp--ensure-lsp-buffer)
               (lambda (_file) (current-buffer))))
      (let* ((json (lsp-mcp--call-hierarchy "fake.el" 10 0 "incoming"))
             (parsed (json-read-from-string json))
             (entry (aref parsed 0)))
        (should (= 1 (length parsed)))
        (should (string= "caller-fn"  (alist-get 'name entry)))
        (should (string= "/a.el"      (alist-get 'file entry)))
        (should (= 5                  (alist-get 'line entry)))
        ;; call-sites: fromRanges line 5 (0-indexed) → 6 (1-indexed)
        (should (equal [6] (alist-get 'call-sites entry)))))))

(ert-deftest lsp-mcp-test-call-hierarchy-outgoing-shape ()
  (let* ((caller-item (list :name "my-fn" :kind 12
                            :uri "file:///a.el"
                            :range (list :start (list :line 0 :character 0)
                                         :end   (list :line 0 :character 4))))
         (callee-item (list :name "helper" :kind 12
                            :uri "file:///b.el"
                            :range (list :start (list :line 19 :character 0)
                                         :end   (list :line 19 :character 6))))
         (outgoing-call (list :to callee-item
                              :fromRanges (vector
                                           (list :start (list :line 2 :character 4)
                                                 :end   (list :line 2 :character 10))))))
    (cl-letf (((symbol-function 'lsp-request)
               (lambda (method _params)
                 (cond
                  ((string= method "textDocument/prepareCallHierarchy")
                   (vector caller-item))
                  ((string= method "callHierarchy/outgoingCalls")
                   (vector outgoing-call)))))
              ((symbol-function 'lsp-mcp--ensure-lsp-buffer)
               (lambda (_file) (current-buffer))))
      (let* ((json (lsp-mcp--call-hierarchy "fake.el" 1 0 "outgoing"))
             (parsed (json-read-from-string json))
             (entry (aref parsed 0)))
        (should (= 1 (length parsed)))
        (should (string= "helper" (alist-get 'name entry)))
        (should (string= "/b.el"  (alist-get 'file entry)))
        ;; call-sites: fromRanges line 2 (0-indexed) → 3 (1-indexed)
        (should (equal [3] (alist-get 'call-sites entry)))))))


;;; Formatting helpers

(ert-deftest lsp-mcp-test-line-col-to-pos-first-line ()
  (with-temp-buffer
    (insert "hello\nworld\n")
    (should (= 1 (lsp-mcp--line-col-to-pos 1 0)))
    (should (= 3 (lsp-mcp--line-col-to-pos 1 2)))))

(ert-deftest lsp-mcp-test-line-col-to-pos-second-line ()
  (with-temp-buffer
    (insert "hello\nworld\n")
    ;; "hello\n" = 6 chars; line 2, col 0 = position 7
    (should (= 7 (lsp-mcp--line-col-to-pos 2 0)))
    (should (= 9 (lsp-mcp--line-col-to-pos 2 2)))))

(ert-deftest lsp-mcp-test-format-buffer-calls-lsp-format-buffer ()
  "lsp-mcp--format-buffer must call lsp-format-buffer and save-buffer."
  (let ((lsp-format-buffer-on-save t) format-called save-called)
    (cl-letf (((symbol-function 'lsp-mcp--ensure-lsp-buffer)
               (lambda (_file) (current-buffer)))
              ((symbol-function 'lsp-format-buffer)
               (lambda () (setq format-called t)))
              ((symbol-function 'save-buffer)
               (lambda (&rest _) (setq save-called t))))
      (should (string= "formatted" (lsp-mcp--format-buffer "fake.el")))
      (should format-called)
      (should save-called))))

(ert-deftest lsp-mcp-test-format-region-calls-lsp-format-region ()
  "lsp-mcp--format-region must call lsp-format-region with correct positions and save."
  (let ((lsp-format-buffer-on-save t) region-start region-end save-called)
    (cl-letf (((symbol-function 'lsp-mcp--ensure-lsp-buffer)
               (lambda (_file) (current-buffer)))
              ((symbol-function 'lsp-format-region)
               (lambda (s e) (setq region-start s region-end e)))
              ((symbol-function 'save-buffer)
               (lambda (&rest _) (setq save-called t))))
      (with-temp-buffer
        (insert "line one\nline two\nline three\n")
        (should (string= "formatted"
                         (lsp-mcp--format-region "fake.el" 2 5 2 8)))
        (should save-called)
        ;; line 2, col 5 = position 15 ("line one\n" = 9 + 5 = 14 → 1-indexed = 15)
        (should (= 15 region-start))
        ;; line 2, col 8 = position 18
        (should (= 18 region-end))))))

(ert-deftest lsp-mcp-test-format-region-string-params ()
  "start-line/end-line/col params may arrive as strings — must parse."
  (let ((lsp-format-buffer-on-save t) region-start)
    (cl-letf (((symbol-function 'lsp-mcp--ensure-lsp-buffer)
               (lambda (_file) (current-buffer)))
              ((symbol-function 'lsp-format-region)
               (lambda (s _e) (setq region-start s)))
              ((symbol-function 'save-buffer)
               (lambda (&rest _))))
      (with-temp-buffer
        (insert "abc\ndef\n")
        (lsp-mcp--format-region "fake.el" "2" "0" "2" "3")
        ;; "abc\n" = 4 chars; line 2 col 0 = position 5
        (should (= 5 region-start))))))


;;; Tool replies through the MCP interface
;;
;; These tests call the tools as an agent does, through `mcp-server-lib-ert'.
;; `lsp' and the restart functions are stubbed; no language server runs.

(define-derived-mode lsp-mcp-test-lang-mode fundamental-mode "LspMcpLang")
(add-to-list 'auto-mode-alist '("\\.lspmcptest\\'" . lsp-mcp-test-lang-mode))

(defmacro lsp-mcp-test--with-tools (&rest body)
  "Run BODY with the lsp-mcp tools registered on a test MCP server."
  (declare (indent 0))
  `(unwind-protect
       (progn
         (lsp-mcp-test--drain-registrations)
         (lsp-mcp-enable)
         (mcp-server-lib-ert-with-server :tools t :resources nil
          :version lsp-mcp--version
           ,@body))
     (lsp-mcp-test--drain-registrations)))

(defun lsp-mcp-test--call-tool-error (tool params)
  "Call TOOL with PARAMS, expect a tool error and return its text."
  (mcp-server-lib-ert-check-text-response
   (mcp-server-lib-process-jsonrpc-parsed
    (mcp-server-lib-create-tools-call-request tool nil params)
    mcp-server-lib-ert-server-id)
   t))

(defmacro lsp-mcp-test--with-lang-file (var &rest body)
  "Bind VAR to a fresh file in `lsp-mcp-test-lang-mode', run BODY, clean up.
The file is alone in a fabricated checkout, since no server is started for
a file outside one.  The lsp-mode session and the failed starts are fresh."
  (declare (indent 1))
  (let ((dir (make-symbol "dir")))
    `(let* ((,dir (directory-file-name
                   (file-truename (make-temp-file "lsp-mcp-test" t))))
            (,var (expand-file-name "a.lspmcptest" ,dir))
            (lsp--session (make-lsp-session))
            (lsp-mcp--failed-starts (make-hash-table :test #'equal)))
       (make-directory (expand-file-name ".git" ,dir))
       (with-temp-file ,var (insert "x = 1\n"))
       (unwind-protect
           (cl-letf (((symbol-function 'lsp--persist-session) #'ignore))
             ,@body)
         (when-let* ((buf (find-buffer-visiting ,var)))
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf))
         (delete-directory ,dir t)))))

(defun lsp-mcp-test--run-timers ()
  "Let pending zero-delay timers fire."
  (accept-process-output nil 0.05))

(defun lsp-mcp-test--make-workspace (server-id root)
  "Return an initialized lsp-mode workspace for SERVER-ID rooted at ROOT."
  (make-lsp--workspace :client (make-lsp--client :server-id server-id)
                       :root root
                       :status 'initialized))

(defun lsp-mcp-test--attach-ready-server (file)
  "Open FILE as the user would, with an initialized lsp-mode server attached."
  (with-current-buffer (find-file-noselect file)
    (setq-local lsp-mode t)
    (setq-local lsp--buffer-workspaces
                (list (lsp-mcp-test--make-workspace 'test-ls
                                                    (file-name-directory file))))))

(ert-deftest lsp-mcp-test-cold-server-replies-starting-at-once ()
  "A file whose server is not up gets a retry reply; the start is scheduled."
  (let ((lsp-mcp-test-lang-mode-hook '(lsp-deferred))
        (lsp-calls 0))
    (cl-letf (((symbol-function 'lsp-deferred) #'ignore)
              ((symbol-function 'lsp) (lambda (&rest _) (cl-incf lsp-calls))))
      (lsp-mcp-test--with-lang-file file
        (lsp-mcp-test--with-tools
          (let ((start (float-time))
                (reply (lsp-mcp-test--call-tool-error
                        "lsp-hover" `((file . ,file) (line . 1) (column . 0)))))
            (should (string= (format "LSP server for %s is starting; retry in a few seconds."
                                     file)
                             reply))
            (should (< (- (float-time) start) 1))
            ;; Not started inside the tool call, but right after it.
            (should (= 0 lsp-calls))
            (lsp-mcp-test--run-timers)
            (should (= 1 lsp-calls))
            ;; The buffer lsp-mcp opened stays alive for the server.
            (should (find-buffer-visiting file))))))))

(ert-deftest lsp-mcp-test-server-start-never-prompts ()
  "Starting a server from the timer guesses the project root and answers
any question itself, since nobody is there to answer it."
  (let ((lsp-mcp-test-lang-mode-hook '(lsp-deferred))
        (lsp-auto-guess-root nil)
        guessed answered)
    (cl-letf (((symbol-function 'lsp-deferred) #'ignore)
              ((symbol-function 'lsp)
               (lambda (&rest _)
                 (setq guessed lsp-auto-guess-root
                       answered (list (y-or-n-p "Import project? ")
                                      (yes-or-no-p "Really? "))))))
      (lsp-mcp-test--with-lang-file file
        (lsp-mcp-test--with-tools
          (lsp-mcp-test--call-tool-error
           "lsp-hover" `((file . ,file) (line . 1) (column . 0)))
          ;; Stand-ins for a user prompt: answering one reaches nobody.
          (cl-letf (((symbol-function 'y-or-n-p)
                     (lambda (&rest _) (error "Prompted the user")))
                    ((symbol-function 'yes-or-no-p)
                     (lambda (&rest _) (error "Prompted the user"))))
            (lsp-mcp-test--run-timers))
          (should guessed)
          (should (equal '(nil nil) answered)))))))

(ert-deftest lsp-mcp-test-retry-on-starting-server-starts-once ()
  "Retrying while lsp-mcp's own buffer is still starting does not start twice."
  (let ((lsp-mcp-test-lang-mode-hook '(lsp-deferred))
        (lsp-calls 0))
    (cl-letf (((symbol-function 'lsp-deferred) #'ignore)
              ((symbol-function 'lsp)
               (lambda (&rest _) (cl-incf lsp-calls) (setq-local lsp-mode t))))
      (lsp-mcp-test--with-lang-file file
        (lsp-mcp-test--with-tools
          (let ((params `((file . ,file) (line . 1) (column . 0))))
            (lsp-mcp-test--call-tool-error "lsp-hover" params)
            (lsp-mcp-test--run-timers)
            (should (string-match-p "is starting; retry"
                                    (lsp-mcp-test--call-tool-error "lsp-hover" params)))
            (lsp-mcp-test--run-timers)
            (should (= 1 lsp-calls))))))))

(ert-deftest lsp-mcp-test-no-server-start-in-users-open-buffer ()
  "A buffer the user already had open never gets a server from lsp-mcp."
  (let ((lsp-mcp-test-lang-mode-hook '(lsp-deferred))
        (lsp-calls 0))
    (cl-letf (((symbol-function 'lsp-deferred) #'ignore)
              ((symbol-function 'lsp) (lambda (&rest _) (cl-incf lsp-calls))))
      (lsp-mcp-test--with-lang-file file
        (find-file-noselect file)
        (lsp-mcp-test--with-tools
          (should (string= (format "lsp-mode is not active in %s (major-mode: lsp-mcp-test-lang-mode)"
                                   file)
                           (lsp-mcp-test--call-tool-error
                            "lsp-hover" `((file . ,file) (line . 1) (column . 0)))))
          (lsp-mcp-test--run-timers)
          (should (= 0 lsp-calls)))))))

(ert-deftest lsp-mcp-test-mode-without-lsp-is-not-active ()
  (let ((lsp-mcp-test-lang-mode-hook nil)
        (lsp-calls 0))
    (cl-letf (((symbol-function 'lsp) (lambda (&rest _) (cl-incf lsp-calls))))
      (lsp-mcp-test--with-lang-file file
        (lsp-mcp-test--with-tools
          (should (string-match-p "lsp-mode is not active"
                                  (lsp-mcp-test--call-tool-error
                                   "lsp-hover" `((file . ,file) (line . 1) (column . 0)))))
          (lsp-mcp-test--run-timers)
          (should (= 0 lsp-calls)))))))

(ert-deftest lsp-mcp-test-ready-server-answers ()
  "A buffer with an initialized server attached is queried right away."
  (let ((lsp-mcp-test-lang-mode-hook nil))
    (cl-letf (((symbol-function 'lsp-request)
               (lambda (&rest _) (list :contents "the docs"))))
      (lsp-mcp-test--with-lang-file file
        (lsp-mcp-test--attach-ready-server file)
        (lsp-mcp-test--with-tools
          (should (string= "the docs"
                           (mcp-server-lib-ert-call-tool
                            "lsp-hover" `((file . ,file) (line . 1) (column . 0))))))))))

(ert-deftest lsp-mcp-test-request-timeout-replies-retry ()
  "Requests run with a 3 s timeout; a timeout asks the agent to retry."
  (let ((lsp-mcp-test-lang-mode-hook nil)
        seen-timeout)
    (cl-letf (((symbol-function 'lsp-request)
               (lambda (method &rest _)
                 (setq seen-timeout lsp-response-timeout)
                 (error "Timeout while waiting for response.  Method: %s" method))))
      (lsp-mcp-test--with-lang-file file
        (lsp-mcp-test--attach-ready-server file)
        (lsp-mcp-test--with-tools
          (should (string= "LSP request timed out; retry"
                           (lsp-mcp-test--call-tool-error
                            "lsp-hover" `((file . ,file) (line . 1) (column . 0)))))
          (should (= 3 seen-timeout)))))))

(ert-deftest lsp-mcp-test-failed-start-is-reported ()
  "A server that never comes up is reported as not active, not retried.
Restarting the workspace lets the next request try again."
  (let ((lsp-mcp-test-lang-mode-hook '(lsp-deferred))
        (lsp-calls 0))
    (cl-letf (((symbol-function 'lsp-deferred) #'ignore)
              ;; As with no server installed: lsp-mode stays off.
              ((symbol-function 'lsp) (lambda (&rest _) (cl-incf lsp-calls))))
      (lsp-mcp-test--with-lang-file file
        (lsp-mcp-test--with-tools
          (let ((params `((file . ,file) (line . 1) (column . 0))))
            (lsp-mcp-test--call-tool-error "lsp-hover" params)
            (lsp-mcp-test--run-timers)
            (should (string-match-p
                     "lsp-mode is not active in .*: no language server"
                     (lsp-mcp-test--call-tool-error "lsp-hover" params)))
            (lsp-mcp-test--run-timers)
            (should (= 1 lsp-calls))
            (should (string= "no server running; the next request starts one"
                             (mcp-server-lib-ert-call-tool
                              "lsp-restart-workspace" `((file . ,file)))))
            (should (string-match-p "is starting; retry"
                                    (lsp-mcp-test--call-tool-error "lsp-hover" params)))
            (lsp-mcp-test--run-timers)
            (should (= 2 lsp-calls))))))))

(ert-deftest lsp-mcp-test-stale-buffer-is-reverted ()
  "A file rewritten behind Emacs's back is queried as it is on disk."
  (let ((lsp-mcp-test-lang-mode-hook nil)
        seen)
    (cl-letf (((symbol-function 'lsp-request)
               (lambda (&rest _) (setq seen (buffer-string)) nil)))
      (lsp-mcp-test--with-lang-file file
        (lsp-mcp-test--attach-ready-server file)
        ;; As sed would, leaving a modification time Emacs has not seen.
        (with-temp-file file (insert "x = 2\n"))
        (set-file-times file (time-add nil 10))
        (lsp-mcp-test--with-tools
          (mcp-server-lib-ert-call-tool
           "lsp-hover" `((file . ,file) (line . 1) (column . 0)))
          (should (equal "x = 2\n" seen)))))))

(ert-deftest lsp-mcp-test-unsafe-local-variables-never-ask ()
  "Opening a file with unsafe file-local variables asks nobody."
  (let ((lsp-mcp-test-lang-mode-hook nil)
        asked)
    (cl-letf (((symbol-function 'hack-local-variables-confirm)
               (lambda (&rest _) (setq asked t) nil)))
      (lsp-mcp-test--with-lang-file file
        (with-temp-file file
          (insert "-*- lsp-mcp-test-unsafe: 1 -*-\nx = 1\n"))
        (lsp-mcp-test--with-tools
          (lsp-mcp-test--call-tool-error
           "lsp-hover" `((file . ,file) (line . 1) (column . 0)))
          (should-not asked))))))


;;; lsp-restart-workspace

(defun lsp-mcp-test--session-with (root &rest workspaces)
  "Return an lsp-mode session holding WORKSPACES for folder ROOT."
  (let ((session (make-lsp-session :folders (list root))))
    (puthash root workspaces (lsp-session-folder->servers session))
    session))

(defmacro lsp-mcp-test--with-project (root &rest body)
  "Bind ROOT to a fresh project directory around BODY, with no servers."
  (declare (indent 1))
  `(let* ((,root (file-name-as-directory (make-temp-file "lsp-mcp-root" t)))
          (lsp--session (make-lsp-session))
          (lsp-mcp--failed-starts (make-hash-table :test #'equal))
          (project-find-functions nil))
     (unwind-protect (progn ,@body)
       (delete-directory ,root t))))

(ert-deftest lsp-mcp-test-restart-lsp-mode-workspace ()
  (lsp-mcp-test--with-project root
    (let* ((ws (lsp-mcp-test--make-workspace 'ts-ls root))
           (lsp--session (lsp-mcp-test--session-with root ws))
           restarted)
      (cl-letf (((symbol-function 'lsp-workspace-restart)
                 (lambda (w) (push w restarted))))
        (lsp-mcp-test--with-tools
          (should (string= "Restarted: ts-ls"
                           (mcp-server-lib-ert-call-tool
                            "lsp-restart-workspace"
                            `((file . ,(expand-file-name "src/main.ts" root))))))
          (should (equal (list ws) restarted)))))))

(ert-deftest lsp-mcp-test-restart-eglot-server ()
  (require 'eglot)
  (lsp-mcp-test--with-project root
    (let ((project-find-functions (list (lambda (_dir) (cons 'transient root))))
          (eglot--servers-by-project (make-hash-table :test #'equal))
          restarted sync-connect)
      (puthash (cons 'transient root) (list 'fake-server) eglot--servers-by-project)
      (cl-letf (((symbol-function 'eglot--server-info)
                 (lambda (_s) (list :name "vscode-json-language-server")))
                ((symbol-function 'eglot-reconnect)
                 (lambda (s &rest _)
                   (setq sync-connect eglot-sync-connect)
                   (push s restarted))))
        (lsp-mcp-test--with-tools
          (should (string= "Restarted: vscode-json-language-server"
                           (mcp-server-lib-ert-call-tool
                            "lsp-restart-workspace"
                            `((file . ,(expand-file-name "data.json" root))))))
          (should (equal '(fake-server) restarted))
          ;; Reconnecting must not wait for the server to come back.
          (should-not sync-connect))))))

(ert-deftest lsp-mcp-test-restart-without-server ()
  (lsp-mcp-test--with-project root
    (lsp-mcp-test--with-tools
      (should (string= "no server running"
                       (mcp-server-lib-ert-call-tool
                        "lsp-restart-workspace"
                        `((file . ,(expand-file-name "main.ts" root)))))))))


;;; Checkouts and project roots
;;
;; A checkout is fabricated: a `.git' directory makes a main checkout, a
;; `.git' file pointing into a `worktrees' directory makes a worktree.  No
;; git binary is involved.

(defconst lsp-mcp-test--worktree-git
  '(".claude/worktrees/w/.git" . "gitdir: /somewhere/.git/worktrees/w\n")
  "Tree entry that makes `.claude/worktrees/w' a worktree.")

(defun lsp-mcp-test--populate (root spec)
  "Create the entries of SPEC under ROOT.
An entry is a relative name: a directory if it ends in a slash, else an
empty file.  A cons (NAME . CONTENT) is a file holding CONTENT."
  (dolist (entry spec)
    (let* ((name (if (consp entry) (car entry) entry))
           (path (expand-file-name name root)))
      (if (string-suffix-p "/" name)
          (make-directory path t)
        (make-directory (file-name-directory path) t)
        (with-temp-file path
          (when (consp entry) (insert (cdr entry))))))))

(defun lsp-mcp-test--kill-buffers-under (dir)
  "Kill every buffer visiting a file under DIR, asking nothing."
  (dolist (buf (buffer-list))
    (when-let* ((file (buffer-file-name buf))
                ((string-prefix-p (file-name-as-directory dir) file)))
      (with-current-buffer buf (set-buffer-modified-p nil))
      (let ((kill-buffer-query-functions nil))
        (kill-buffer buf)))))

(defmacro lsp-mcp-test--with-tree (var spec &rest body)
  "Bind VAR to a fresh directory holding SPEC around BODY.
VAR is a truename without a trailing slash."
  (declare (indent 2))
  `(let ((,var (directory-file-name
                (file-truename (make-temp-file "lsp-mcp-tree" t)))))
     (unwind-protect
         (progn (lsp-mcp-test--populate ,var ,spec) ,@body)
       (lsp-mcp-test--kill-buffers-under ,var)
       (delete-directory ,var t))))

(defmacro lsp-mcp-test--with-session (folders &rest body)
  "Run BODY with a fresh lsp-mode session holding FOLDERS; nothing is saved."
  (declare (indent 1))
  `(let ((lsp--session (make-lsp-session :folders ,folders))
         (lsp-mcp--failed-starts (make-hash-table :test #'equal)))
     (cl-letf (((symbol-function 'lsp--persist-session) #'ignore))
       ,@body)))

(defun lsp-mcp-test--in (root name)
  "NAME under ROOT, without a trailing slash."
  (directory-file-name (expand-file-name name root)))

(ert-deftest lsp-mcp-test-project-root-is-checkout-top ()
  (lsp-mcp-test--with-tree c '(".git/" "a/b.nix")
    (lsp-mcp-test--with-session nil
      (should (equal c (lsp-mcp-project-root (lsp-mcp-test--in c "a/b.nix")))))))

(ert-deftest lsp-mcp-test-project-root-of-worktree ()
  "A worktree is its own project, though it lies inside the main checkout."
  (lsp-mcp-test--with-tree c (list ".git/" lsp-mcp-test--worktree-git
                                   ".claude/worktrees/w/a.nix")
    (lsp-mcp-test--with-session (list c)
      (should (equal (lsp-mcp-test--in c ".claude/worktrees/w")
                     (lsp-mcp-project-root
                      (lsp-mcp-test--in c ".claude/worktrees/w/a.nix")))))))

(ert-deftest lsp-mcp-test-project-root-submodule-joins-parent ()
  "A `.git' file that is not a worktree's does not start a new project."
  (lsp-mcp-test--with-tree c '(".git/" ("sub/.git" . "gitdir: ../.git/modules/sub\n")
                               "sub/a.nix")
    (lsp-mcp-test--with-session nil
      (should (equal c (lsp-mcp-project-root (lsp-mcp-test--in c "sub/a.nix")))))))

(ert-deftest lsp-mcp-test-project-root-marker ()
  (lsp-mcp-test--with-tree c '(".git/" "sub/.project" "sub/a.py")
    (lsp-mcp-test--with-session nil
      (let ((project-vc-extra-root-markers '(".project")))
        (should (equal (lsp-mcp-test--in c "sub")
                       (lsp-mcp-project-root (lsp-mcp-test--in c "sub/a.py")))))
      (let ((project-vc-extra-root-markers nil))
        (should (equal c (lsp-mcp-project-root (lsp-mcp-test--in c "sub/a.py"))))))))

(ert-deftest lsp-mcp-test-project-root-ignores-manifests ()
  "A nested manifest alone does not make a subdirectory a project."
  (lsp-mcp-test--with-tree c '(".git/" "pkg/package.json" "pkg/a.ts")
    (lsp-mcp-test--with-session nil
      (let ((project-vc-extra-root-markers '(".project")))
        (should (equal c (lsp-mcp-project-root (lsp-mcp-test--in c "pkg/a.ts"))))))))

(ert-deftest lsp-mcp-test-project-root-outside-checkout ()
  (lsp-mcp-test--with-tree c '("scratch.py")
    (lsp-mcp-test--with-session nil
      (should-not (lsp-mcp-project-root (lsp-mcp-test--in c "scratch.py"))))))

(ert-deftest lsp-mcp-test-project-root-marker-above-checkout-ignored ()
  (lsp-mcp-test--with-tree outer '(".project" "c/.git/" "c/a.nix")
    (lsp-mcp-test--with-session nil
      (let ((project-vc-extra-root-markers '(".project")))
        (should (equal (lsp-mcp-test--in outer "c")
                       (lsp-mcp-project-root (lsp-mcp-test--in outer "c/a.nix"))))))))

(ert-deftest lsp-mcp-test-project-root-prefers-users-session-folder ()
  "The root the user picked inside the checkout wins, the longest first."
  (lsp-mcp-test--with-tree c '(".git/" "backend/x.kt" "frontend/y.ts"
                               "a/b/z" "sub/.project" "sub/a.py")
    (let ((project-vc-extra-root-markers '(".project")))
      (lsp-mcp-test--with-session (list c (lsp-mcp-test--in c "backend"))
        (should (equal (lsp-mcp-test--in c "backend")
                       (lsp-mcp-project-root (lsp-mcp-test--in c "backend/x.kt"))))
        ;; A session folder beats a marker.
        (should (equal c (lsp-mcp-project-root (lsp-mcp-test--in c "sub/a.py")))))
      (lsp-mcp-test--with-session (list (lsp-mcp-test--in c "backend"))
        (should (equal c (lsp-mcp-project-root (lsp-mcp-test--in c "frontend/y.ts")))))
      (lsp-mcp-test--with-session (list c (lsp-mcp-test--in c "a")
                                        ;; With a trailing slash, as a user
                                        ;; might have typed it.
                                        (concat (lsp-mcp-test--in c "a/b") "/"))
        (should (equal (lsp-mcp-test--in c "a/b")
                       (lsp-mcp-project-root (lsp-mcp-test--in c "a/b/z"))))))))

(ert-deftest lsp-mcp-test-session-folder-filter ()
  "lsp-mode itself no longer hands a worktree file the main checkout's root."
  (should (advice-member-p #'lsp-mcp--filter-session-folder
                           'lsp-find-session-folder))
  (lsp-mcp-test--with-tree c (list ".git/" "a.nix" lsp-mcp-test--worktree-git
                                   ".claude/worktrees/w/a.nix")
    (let ((wt (lsp-mcp-test--in c ".claude/worktrees/w")))
      (lsp-mcp-test--with-session (list c)
        (should-not (lsp-find-session-folder
                     lsp--session (expand-file-name "a.nix" wt)))
        (should (equal c (lsp-find-session-folder
                          lsp--session (expand-file-name "a.nix" c)))))
      ;; A root inside the worktree is kept.
      (lsp-mcp-test--with-session (list c wt)
        (should (equal wt (lsp-find-session-folder
                           lsp--session (expand-file-name "a.nix" wt)))))))
  ;; Outside any checkout lsp-mode's answer stands.
  (lsp-mcp-test--with-tree d '("p/a.nix")
    (lsp-mcp-test--with-session (list d)
      (should (equal d (lsp-find-session-folder
                        lsp--session (lsp-mcp-test--in d "p/a.nix")))))))


;;; Starting servers — `lsp-mcp-start-server'

(defvar lsp-mcp-test--stopped nil "Workspaces the stubs were asked to stop.")
(defvar lsp-mcp-test--removed nil "Folders the stubs were asked to remove.")

(defmacro lsp-mcp-test--with-lifecycle (&rest body)
  "Run BODY with fresh agent-server records and no real shutdowns.
Shutdowns and folder removals are only noted, in
`lsp-mcp-test--stopped' and `lsp-mcp-test--removed'."
  (declare (indent 0))
  `(let ((lsp-mcp--agent-servers (make-hash-table :test #'eq :weakness 'key))
         (lsp-mcp--pending-eglot (make-hash-table :test #'equal))
         (lsp-mcp--reap-timer nil)
         (lsp-mcp-idle-shutdown-seconds 900)
         (lsp-mcp-test--stopped nil)
         (lsp-mcp-test--removed nil))
     (cl-letf (((symbol-function 'lsp-workspace-shutdown)
                (lambda (ws) (push ws lsp-mcp-test--stopped)))
               ((symbol-function 'lsp-workspace-folders-remove)
                (lambda (root) (push root lsp-mcp-test--removed))))
       (unwind-protect (progn ,@body)
         (when (timerp lsp-mcp--reap-timer)
           (cancel-timer lsp-mcp--reap-timer))))))

(defun lsp-mcp-test--kill-servers ()
  "Kill the processes of every workspace in the session, silently."
  (dolist (ws (lsp-mcp--all-workspaces))
    (when-let* ((proc (lsp--workspace-proc ws))
                ((processp proc)))
      (set-process-sentinel proc #'ignore)
      (delete-process proc))))

(defmacro lsp-mcp-test--with-fake-client (&rest body)
  "Run BODY with one lsp-mode client for `lsp-mcp-test-lang-mode'.
Its server is `sleep', which never answers, so a workspace stays in
status `starting'.  lsp-mode itself runs for real."
  (declare (indent 0))
  `(let ((lsp-clients (make-hash-table :test 'eql))
         (lsp-client-packages nil)
         (lsp-mcp-test-lang-mode-hook '(lsp-deferred))
         (lsp-auto-configure nil)
         (lsp-enabled-clients nil)
         (lsp-disabled-clients nil)
         (lsp-warn-no-matched-clients nil)
         (lsp-restart 'ignore))
     (cl-letf (((symbol-function 'lsp-deferred) #'ignore))
       (lsp-register-client
        (make-lsp-client
         :new-connection (lsp-stdio-connection '("sleep" "60"))
         :major-modes '(lsp-mcp-test-lang-mode)
         :server-id 'lsp-mcp-test-ls))
       (unwind-protect (progn ,@body)
         (lsp-mcp-test--kill-servers)))))

(defun lsp-mcp-test--server-processes ()
  "The fake language server processes now running."
  (seq-filter (lambda (proc) (equal '("sleep" "60") (process-command proc)))
              (process-list)))

(defun lsp-mcp-test--start-in (file)
  "Open FILE as lsp-mcp does and start its server; return the result."
  (with-current-buffer (find-file-noselect file)
    (setq lsp-mcp--own-buffer t)
    (lsp-mcp-start-server)))

(defun lsp-mcp-test--servers-by-root ()
  "Alist of (ROOT . number of workspaces) for the session, sorted by root."
  (let (out)
    (maphash (lambda (root workspaces)
               (when workspaces (push (cons root (length workspaces)) out)))
             (lsp-session-folder->servers (lsp-session)))
    (sort out (lambda (a b) (string< (car a) (car b))))))

(ert-deftest lsp-mcp-test-ten-files-one-server ()
  "FR-001: however many files of a project are opened, one server starts."
  (lsp-mcp-test--with-tree c (cons ".git/"
                                   (mapcar (lambda (n) (format "src/d%d/f.lspmcptest" n))
                                           (number-sequence 1 10)))
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (lsp-mcp-test--with-fake-client
          (dotimes (n 10)
            (should (lsp-mcp-test--start-in
                     (lsp-mcp-test--in c (format "src/d%d/f.lspmcptest" (1+ n))))))
          (should (equal (list (cons c 1)) (lsp-mcp-test--servers-by-root)))
          (should (= 1 (length (lsp-mcp-test--server-processes))))
          ;; The one workspace is recorded as the agent's, root included.
          (let ((record (gethash (car (lsp-mcp--all-workspaces))
                                 lsp-mcp--agent-servers)))
            (should (equal c (plist-get record :root)))
            (should (plist-get record :agent-root))
            (should (plist-get record :owned))))))))

(ert-deftest lsp-mcp-test-worktree-gets-its-own-server ()
  "FR-005: main checkout and worktree each get one server, never a shared one."
  (lsp-mcp-test--with-tree c (list ".git/" "a.lspmcptest"
                                   lsp-mcp-test--worktree-git
                                   ".claude/worktrees/w/a.lspmcptest"
                                   ".claude/worktrees/w/b.lspmcptest")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (lsp-mcp-test--with-fake-client
          (let ((wt (lsp-mcp-test--in c ".claude/worktrees/w")))
            (lsp-mcp-test--start-in (expand-file-name "a.lspmcptest" c))
            (lsp-mcp-test--start-in (expand-file-name "a.lspmcptest" wt))
            (lsp-mcp-test--start-in (expand-file-name "b.lspmcptest" wt))
            (should (equal (list (cons c 1) (cons wt 1))
                           (lsp-mcp-test--servers-by-root)))))))))

(ert-deftest lsp-mcp-test-dead-server-is-replaced-once ()
  "FR-007: after the server exits, the next start makes exactly one."
  (lsp-mcp-test--with-tree c '(".git/" "a.lspmcptest" "b.lspmcptest")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (lsp-mcp-test--with-fake-client
          (lsp-mcp-test--start-in (expand-file-name "a.lspmcptest" c))
          (let ((old (car (lsp-mcp--all-workspaces))))
            (delete-process (lsp--workspace-proc old))
            (accept-process-output nil 0.2)
            (should-not (lsp-mcp--all-workspaces))
            (lsp-mcp-test--start-in (expand-file-name "b.lspmcptest" c))
            (should (equal (list (cons c 1)) (lsp-mcp-test--servers-by-root)))
            (should-not (eq old (car (lsp-mcp--all-workspaces))))))))))

(ert-deftest lsp-mcp-test-start-hands-lsp-mode-the-project-root ()
  "lsp-mode is given the root, not left to guess; pins the internal used."
  (should (fboundp 'lsp--suggest-project-root))
  (lsp-mcp-test--with-tree c '(".git/" "backend/x.lspmcptest")
    (lsp-mcp-test--with-session (list (lsp-mcp-test--in c "backend"))
      (lsp-mcp-test--with-lifecycle
        (let ((lsp-mcp-test-lang-mode-hook '(lsp-deferred))
              seen)
          (cl-letf (((symbol-function 'lsp-deferred) #'ignore)
                    ((symbol-function 'lsp)
                     (lambda (&rest _)
                       (setq seen (list (lsp--suggest-project-root)
                                        lsp-auto-guess-root))
                       (setq-local lsp-mode t))))
            (should (lsp-mcp-test--start-in
                     (lsp-mcp-test--in c "backend/x.lspmcptest")))
            (should (equal (list (lsp-mcp-test--in c "backend") t) seen))))))))

(ert-deftest lsp-mcp-test-start-attaches-to-users-server ()
  "FR-004: a file under the user's root uses the user's server.
No process is started and the server is not recorded as the agent's."
  (lsp-mcp-test--with-tree c '(".git/" "backend/x.lspmcptest")
    (let ((backend (lsp-mcp-test--in c "backend")))
      (lsp-mcp-test--with-session (list backend)
        (lsp-mcp-test--with-lifecycle
          (lsp-mcp-test--with-fake-client
            (let ((ws (lsp-mcp-test--make-workspace 'lsp-mcp-test-ls backend)))
              (puthash backend (list ws)
                       (lsp-session-folder->servers lsp--session))
              (cl-letf (((symbol-function 'lsp--open-in-workspace) #'ignore)
                        ;; The fixture workspace has no process to print.
                        ((symbol-function 'lsp--workspace-print)
                         (lambda (_ws) "users-server"))
                        ((symbol-function 'lsp--start-connection)
                         (lambda (&rest _) (error "Started a second server"))))
                (should (lsp-mcp-test--start-in
                         (expand-file-name "x.lspmcptest" backend))))
              (should (equal (list (cons backend 1))
                             (lsp-mcp-test--servers-by-root)))
              (should-not (gethash ws lsp-mcp--agent-servers))
              (should-not (lsp-mcp-test--server-processes)))))))))

(ert-deftest lsp-mcp-test-no-start-outside-checkout ()
  "FR-010: a scratch file gets no server, and the tool says why."
  (let ((lsp-mcp-test-lang-mode-hook '(lsp-deferred))
        (lsp-calls 0))
    (cl-letf (((symbol-function 'lsp-deferred) #'ignore)
              ((symbol-function 'lsp) (lambda (&rest _) (cl-incf lsp-calls))))
      (lsp-mcp-test--with-tree d '("scratch.lspmcptest")
        (lsp-mcp-test--with-session nil
          (let ((file (lsp-mcp-test--in d "scratch.lspmcptest")))
            (should-not (lsp-mcp-test--start-in file))
            (lsp-mcp-test--with-tools
              (should (string=
                       (format "No language server for %s: it is not inside a repository."
                               file)
                       (lsp-mcp-test--call-tool-error
                        "lsp-hover" `((file . ,file) (line . 1) (column . 0)))))
              (lsp-mcp-test--run-timers))
            (should (= 0 lsp-calls))))))))

(ert-deftest lsp-mcp-test-failed-start-is-per-project ()
  "FR-009: a second file of the project reports the failure, starting nothing."
  (let ((lsp-mcp-test-lang-mode-hook '(lsp-deferred))
        (lsp-calls 0))
    (cl-letf (((symbol-function 'lsp-deferred) #'ignore)
              ((symbol-function 'lsp)
               (lambda (&rest _) (cl-incf lsp-calls) (error "No server here"))))
      (lsp-mcp-test--with-tree c '(".git/" "a.lspmcptest" "b.lspmcptest"
                                   "other/.git/" "other/c.lspmcptest")
        (lsp-mcp-test--with-session nil
          (lsp-mcp-test--with-tools
            (cl-flet ((hover (name)
                        (prog1 (lsp-mcp-test--call-tool-error
                                "lsp-hover"
                                `((file . ,(lsp-mcp-test--in c name))
                                  (line . 1) (column . 0)))
                          (lsp-mcp-test--run-timers))))
              (should (string-match-p "is starting; retry" (hover "a.lspmcptest")))
              (should (= 1 lsp-calls))
              (should (string-match-p
                       "lsp-mode is not active in .*b\\.lspmcptest: .*No server here.*call lsp-restart-workspace"
                       (hover "b.lspmcptest")))
              (should (= 1 lsp-calls))
              ;; Another checkout is another project.
              (should (string-match-p "is starting; retry"
                                      (hover "other/c.lspmcptest")))
              (should (= 2 lsp-calls)))))))))

(ert-deftest lsp-mcp-test-eglot-starts-once-per-project ()
  "FR-012: eglot starts in flight are shared; the stubs stand in for eglot."
  (lsp-mcp-test--with-tree c '(".git/" "a.lspmcptest" "b.lspmcptest")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let ((lsp-mcp-test-lang-mode-hook nil)
              (connects 0)
              (attached 0)
              current)
          (cl-letf (((symbol-function 'eglot-current-server) (lambda () current))
                    ((symbol-function 'eglot--guess-contact) (lambda (&rest _) nil))
                    ((symbol-function 'eglot--connect)
                     (lambda (&rest _) (cl-incf connects)))
                    ((symbol-function 'eglot--maybe-activate-editing-mode)
                     (lambda () (cl-incf attached)))
                    ((symbol-function 'eglot--project)
                     (lambda (_server) (cons 'transient c))))
            (cl-flet ((start (name)
                        (with-current-buffer
                            (find-file-noselect (expand-file-name name c))
                          (lsp-mcp-start-server 'eglot))))
              (should (start "a.lspmcptest"))
              (should (start "b.lspmcptest"))
              (should (= 1 connects))
              ;; The connection completes: the server is the agent's.
              (lsp-mcp--eglot-connected 'fake-server)
              (should (zerop (hash-table-count lsp-mcp--pending-eglot)))
              (should (equal c (plist-get (gethash 'fake-server lsp-mcp--agent-servers)
                                          :root)))
              ;; Once eglot lists it, a new buffer attaches.
              (setq current 'fake-server)
              (should (start "b.lspmcptest"))
              (should (= 1 connects))
              (should (= 1 attached)))))))))

(ert-deftest lsp-mcp-test-eglot-connect-of-users-server-is-not-recorded ()
  (lsp-mcp-test--with-tree c '(".git/")
    (lsp-mcp-test--with-lifecycle
      (cl-letf (((symbol-function 'eglot--project)
                 (lambda (_server) (cons 'transient c))))
        (lsp-mcp--eglot-connected 'users-server)
        (should (zerop (hash-table-count lsp-mcp--agent-servers)))))))


;;; Idle shutdown — `lsp-mcp--reap'

(cl-defun lsp-mcp-test--add-server (root &key (id 'test-ls) age
                                         agent-root (owned t) buffers multi-root)
  "Put an initialized workspace for ROOT into the session and return it.
With AGE, record it as agent-started and last used AGE seconds ago."
  (let ((ws (make-lsp--workspace
             :client (make-lsp--client :server-id id :multi-root multi-root)
             :root root :status 'initialized :buffers buffers)))
    (push ws (gethash root (lsp-session-folder->servers lsp--session)))
    (cl-pushnew root (lsp-session-folders lsp--session) :test #'equal)
    (when age
      (lsp-mcp--record ws root 'lsp-mode agent-root owned)
      (plist-put (gethash ws lsp-mcp--agent-servers)
                 :last-used (- (float-time) age)))
    ws))

(defun lsp-mcp-test--agent-buffer (file)
  "Open FILE as lsp-mcp does: its own buffer, displayed nowhere."
  (with-current-buffer (find-file-noselect file)
    (setq lsp-mcp--own-buffer t)
    (current-buffer)))

(ert-deftest lsp-mcp-test-reap-stops-idle-agent-server ()
  "FR-014, FR-017: idle, agent-started, only agent buffers: stopped."
  (lsp-mcp-test--with-tree c '(".git/" "a.nix")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let* ((buf (lsp-mcp-test--agent-buffer (expand-file-name "a.nix" c)))
               (ws (lsp-mcp-test--add-server c :age 1000 :agent-root t
                                             :buffers (list buf))))
          (lsp-mcp--reap)
          (should-not (buffer-live-p buf))
          ;; Removing the root the agent added also stops its last server.
          (should (equal (list c) lsp-mcp-test--removed))
          (should-not (gethash ws lsp-mcp--agent-servers))
          ;; Nothing left to watch: the timer is gone.
          (should-not lsp-mcp--reap-timer))))))

(ert-deftest lsp-mcp-test-reap-keeps-users-root ()
  "A root the user had before stays in the session; only the server goes."
  (lsp-mcp-test--with-tree c '(".git/")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let ((ws (lsp-mcp-test--add-server c :age 1000 :agent-root nil)))
          (lsp-mcp--reap)
          (should (equal (list ws) lsp-mcp-test--stopped))
          (should-not lsp-mcp-test--removed))))))

(ert-deftest lsp-mcp-test-reap-spares-what-is-in-use ()
  "FR-011, FR-015: recent use, a user's buffer, or no record keeps a server."
  (lsp-mcp-test--with-tree c '(".git/" "a.nix" "b.nix" "x/.git/" "y/.git/"
                               "z/.git/" "z/c.nix")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let* ((user-buf (find-file-noselect (expand-file-name "a.nix" c)))
               (edited (lsp-mcp-test--agent-buffer (expand-file-name "z/c.nix" c))))
          ;; Used a minute ago.
          (lsp-mcp-test--add-server c :id 'recent :age 60 :agent-root t)
          ;; Idle, but the user has a file of the project open.
          (lsp-mcp-test--add-server (lsp-mcp-test--in c "x") :id 'attached
                                    :age 5000 :buffers (list user-buf))
          ;; Never recorded: the user's own server, however idle.
          (lsp-mcp-test--add-server (lsp-mcp-test--in c "y") :id 'users)
          ;; Idle, but the user typed into the buffer lsp-mcp opened.
          (with-current-buffer edited (insert "x"))
          (lsp-mcp-test--add-server (lsp-mcp-test--in c "z") :id 'edited
                                    :age 5000 :buffers (list edited))
          (lsp-mcp--reap)
          (should-not lsp-mcp-test--stopped)
          (should-not lsp-mcp-test--removed)
          (should (buffer-live-p user-buf))
          (should (buffer-live-p edited))
          (should (timerp lsp-mcp--reap-timer)))))))

(ert-deftest lsp-mcp-test-reap-spares-displayed-agent-buffer ()
  (lsp-mcp-test--with-tree c '(".git/" "a.nix")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let ((buf (lsp-mcp-test--agent-buffer (expand-file-name "a.nix" c))))
          (lsp-mcp-test--add-server c :age 5000 :buffers (list buf))
          (cl-letf (((symbol-function 'get-buffer-window-list)
                     (lambda (&rest _) (list 'a-window))))
            (lsp-mcp--reap))
          (should-not lsp-mcp-test--stopped)
          (should (buffer-live-p buf)))))))

(ert-deftest lsp-mcp-test-reap-retires-deleted-checkout-at-once ()
  "FR-016: the checkout is gone, so the server goes, idle or not."
  (lsp-mcp-test--with-tree c '("w/.git/")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let* ((w (lsp-mcp-test--in c "w"))
               (lsp-mcp-idle-shutdown-seconds nil))
          (lsp-mcp-test--add-server w :age 1 :agent-root t)
          (delete-directory w t)
          (lsp-mcp--reap)
          (should (equal (list w) lsp-mcp-test--removed)))))))

(ert-deftest lsp-mcp-test-reap-disabled ()
  "With no idle period an idle server stays."
  (lsp-mcp-test--with-tree c '(".git/")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let ((lsp-mcp-idle-shutdown-seconds nil))
          (lsp-mcp-test--add-server c :age 99999 :agent-root t)
          (lsp-mcp--reap)
          (should-not lsp-mcp-test--stopped)
          (should-not lsp-mcp-test--removed))))))

(ert-deftest lsp-mcp-test-reap-multi-root-server ()
  "A server shared by several folders only loses the idle folder.
One that was running before the agent came is never stopped."
  (lsp-mcp-test--with-tree c '("main/.git/" "wt/.git/")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let* ((main (lsp-mcp-test--in c "main"))
               (wt (lsp-mcp-test--in c "wt"))
               ;; The user's multi-root server, to which the agent's start
               ;; attached the worktree.
               (ws (lsp-mcp-test--add-server main :multi-root t)))
          (push ws (gethash wt (lsp-session-folder->servers lsp--session)))
          (push wt (lsp-session-folders lsp--session))
          (lsp-mcp--record ws wt 'lsp-mode t nil)
          (plist-put (gethash ws lsp-mcp--agent-servers) :last-used 0.0)
          (lsp-mcp--reap)
          (should (equal (list wt) lsp-mcp-test--removed))
          (should-not lsp-mcp-test--stopped)
          ;; Now alone on `main' and still not the agent's to stop.
          (remhash wt (lsp-session-folder->servers lsp--session))
          (lsp-mcp--record ws main 'lsp-mode nil nil)
          (plist-put (gethash ws lsp-mcp--agent-servers) :last-used 0.0)
          (setq lsp-mcp-test--removed nil)
          (lsp-mcp--reap)
          (should-not lsp-mcp-test--removed)
          (should-not lsp-mcp-test--stopped))))))

(ert-deftest lsp-mcp-test-reap-forgets-dead-server ()
  "A recorded server that left the session is dropped without a shutdown."
  (lsp-mcp-test--with-tree c '(".git/")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let ((ws (lsp-mcp-test--add-server c :age 5000 :agent-root t)))
          (remhash c (lsp-session-folder->servers lsp--session))
          (lsp-mcp--reap)
          (should-not (gethash ws lsp-mcp--agent-servers))
          (should-not lsp-mcp-test--stopped)
          (should-not lsp-mcp-test--removed))))))

(ert-deftest lsp-mcp-test-reap-error-stays-in-the-timer ()
  (cl-letf (((symbol-function 'lsp-mcp--reap) (lambda () (error "Boom"))))
    (should (progn (lsp-mcp--reap-safely) t))))

(ert-deftest lsp-mcp-test-tool-call-refreshes-last-use ()
  "A tool answering from an agent-started server keeps it from going idle."
  (let ((lsp-mcp-test-lang-mode-hook nil))
    (cl-letf (((symbol-function 'lsp-request)
               (lambda (&rest _) (list :contents "the docs"))))
      (lsp-mcp-test--with-lang-file file
        (lsp-mcp-test--with-lifecycle
          (lsp-mcp-test--attach-ready-server file)
          (let ((ws (car (buffer-local-value 'lsp--buffer-workspaces
                                             (find-buffer-visiting file)))))
            (lsp-mcp--record ws (file-name-directory file) 'lsp-mode nil t)
            (plist-put (gethash ws lsp-mcp--agent-servers) :last-used 0.0)
            (lsp-mcp-test--with-tools
              (mcp-server-lib-ert-call-tool
               "lsp-hover" `((file . ,file) (line . 1) (column . 0))))
            (should (< (- (float-time)
                          (plist-get (gethash ws lsp-mcp--agent-servers)
                                     :last-used))
                       5))))))))

(ert-deftest lsp-mcp-test-touch-records-nothing-new ()
  "Touching a server the user started does not make it the agent's."
  (let ((lsp-mcp-test-lang-mode-hook nil))
    (lsp-mcp-test--with-lang-file file
      (lsp-mcp-test--with-lifecycle
        (lsp-mcp-test--attach-ready-server file)
        (with-current-buffer (find-buffer-visiting file)
          (lsp-mcp-touch))
        (should (zerop (hash-table-count lsp-mcp--agent-servers)))))))


;;; lsp-restart-workspace — scoping

(ert-deftest lsp-mcp-test-restart-is-scoped-to-the-project ()
  "FR-006: a worktree file restarts the worktree's servers only, and a file
under the user's sub-root only that root's."
  (lsp-mcp-test--with-tree c (list ".git/" "backend/x.kt"
                                   lsp-mcp-test--worktree-git
                                   ".claude/worktrees/w/a.nix")
    (let ((wt (lsp-mcp-test--in c ".claude/worktrees/w"))
          (backend (lsp-mcp-test--in c "backend"))
          restarted)
      (lsp-mcp-test--with-session nil
        (lsp-mcp-test--with-lifecycle
          (let ((main-ws (lsp-mcp-test--add-server c :id 'main-ls))
                (wt-ws (lsp-mcp-test--add-server wt :id 'wt-ls :age 5000))
                (backend-ws (lsp-mcp-test--add-server backend :id 'backend-ls)))
            (cl-letf (((symbol-function 'lsp-workspace-restart)
                       (lambda (w) (push w restarted))))
              (lsp-mcp-test--with-tools
                (should (string= "Restarted: wt-ls"
                                 (mcp-server-lib-ert-call-tool
                                  "lsp-restart-workspace"
                                  `((file . ,(expand-file-name "a.nix" wt))))))
                (should (equal (list wt-ws) restarted))
                ;; A restart counts as a use.
                (should (< (- (float-time)
                              (plist-get (gethash wt-ws lsp-mcp--agent-servers)
                                         :last-used))
                           5))
                (setq restarted nil)
                (should (string= "Restarted: backend-ls"
                                 (mcp-server-lib-ert-call-tool
                                  "lsp-restart-workspace"
                                  `((file . ,(expand-file-name "x.kt" backend))))))
                (should (equal (list backend-ws) restarted))
                (should-not (memq main-ws restarted))))))))))

(ert-deftest lsp-mcp-test-restart-leaves-starting-server-alone ()
  "FR-008: restarting a server that is still starting could leave two."
  (lsp-mcp-test--with-tree c '(".git/" "a.nix")
    (lsp-mcp-test--with-session nil
      (lsp-mcp-test--with-lifecycle
        (let ((ready (lsp-mcp-test--add-server c :id 'ready-ls))
              (starting (lsp-mcp-test--add-server c :id 'slow-ls))
              restarted)
          (setf (lsp--workspace-status starting) 'starting)
          (cl-letf (((symbol-function 'lsp-workspace-restart)
                     (lambda (w) (push w restarted))))
            (lsp-mcp-test--with-tools
              (should (string= (concat "Restarted: ready-ls\n"
                                       "slow-ls still starting; retry in a few seconds.")
                               (mcp-server-lib-ert-call-tool
                                "lsp-restart-workspace"
                                `((file . ,(expand-file-name "a.nix" c))))))
              (should (equal (list ready) restarted))
              (setf (lsp--workspace-status ready) 'starting)
              (setq restarted nil)
              (should (string-match-p
                       "\\`.*still starting; retry in a few seconds\\.\\'"
                       (mcp-server-lib-ert-call-tool
                        "lsp-restart-workspace"
                        `((file . ,(expand-file-name "a.nix" c))))))
              (should-not restarted))))))))


(provide 'lsp-mcp-test)

;;; lsp-mcp-test.el ends here
