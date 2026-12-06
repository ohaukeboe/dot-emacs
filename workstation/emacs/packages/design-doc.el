;;; design-doc.el --- System design documents in Org  -*- lexical-binding: t -*-

;; Package-Requires: ((emacs "30.1") (org "9.7"))

;;; Commentary:

;; A design document is one Org file, docs/design/<slug>/design.org, that an
;; agent writes from a brief and the user reads in Emacs.  The keyword
;; #+DESIGN_DOC: 1 marks it and turns on `design-doc-mode'; #+DESIGN_DOC:
;; sample marks a file that only shows display features.
;;
;; The format, in brief: top-level sections with fixed CUSTOM_IDs (brief,
;; goal, index, overview, ..., decisions, ..., features, sources, log);
;; decisions as second-level headings under "decisions" in the states
;; OPEN, DECIDED and MOOT, with options "A: ...", "B: ...", a "Comparison"
;; table, a "Recommendation" and, once settled, an "Outcome"; sections
;; that build on a decision say so with :ASSUMES: d1=B; the user's input
;; is a remark block placed after the element it is about.  The rules are
;; those of specs/027-system-design-document/contracts/document-format.md;
;; each failed rule is one line "<place>: <problem>".
;;
;; Code in a document runs in one of two places, fixed by what it is:
;;
;; - In the agent's sandbox, by `design-doc-batch-run' (the command
;;   design-doc-run): every block marked :eval yes in a language other
;;   than the drawn ones, every table formula, Lisp included, and the
;;   LaTeX fragment check.  It refuses to run where it can write to $HOME.
;; - In the user's Emacs, by `design-doc-open': only the drawn languages
;;   (`design-doc-drawn-languages'), with the header arguments of
;;   `design-doc-drawn-header-args'.  It recalculates no table and
;;   evaluates nothing else, and reads the file with local variables off.
;;
;; Entry points: `design-doc-open' (the body of the open_design_doc MCP
;; tool), `design-doc-validate', `design-doc-batch-run', the mode and its
;; commands under C-c C-d (remark, decide, send, specify a feature or the
;; whole design, next open,
;; render, check).  Sending goes through `design-doc-send-function'; this
;; package names no agent.
;;
;; Org internals relied on: `org-element-parse-buffer' and the upcased
;; node properties it puts on headlines; `org-babel-get-src-block-info'
;; with no-eval; `org-babel-where-is-src-block-result'; the error buffer
;; `org-babel-error-buffer-name', which `org-babel-eval' fills instead of
;; signalling; buffer-local `org-babel-default-header-args:<lang>' and
;; `org-todo-keyword-faces'.
;;
;; Render stamps live in `design-doc-stamp-directory', one file per
;; document; deleting them only costs a render.
;;
;; Suite: nix build .#test-design-doc -L (tests/design-doc.nix).

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'org)
(require 'org-element)
(require 'ob-core)
(require 'xdg)

(declare-function project-root "project")
(declare-function org-table-recalculate-buffer-tables "org-table")

(defgroup design-doc nil
  "System design documents in Org."
  :group 'org)

;;;; Constants and options

(defconst design-doc-drawn-languages '("mermaid" "plantuml" "dot" "html")
  "Languages Emacs itself executes in a design document.
A constant, so a file or a directory-local variable cannot widen it.")

(defconst design-doc-drawn-header-args
  '(:file :width :height :exports :results :eval :fold (:font-size "mermaid"))
  "Header arguments a block of a drawn language may have.
An element (ARG LANG...) is allowed only for those languages.")

(defconst design-doc--diagram-languages '("mermaid" "plantuml" "dot")
  "Drawn languages whose blocks write an image and are stamped.")

(defconst design-doc-sections
  '(("brief" . t) ("goal" . t) ("index" . t) ("overview" . t)
    ("flows") ("data") ("storage") ("interfaces") ("decisions" . t)
    ("risks") ("assumptions" . t) ("features" . t) ("sources" . t) ("log"))
  "Section CUSTOM_IDs in order; non-nil cdr for a required one.")

(defconst design-doc--required-properties
  '("header-args :eval no"
    "header-args:mermaid :eval yes"
    "header-args:plantuml :eval yes"
    "header-args:dot :eval yes"
    "header-args:html :eval yes")
  "The #+PROPERTY lines every design document has.")

(defcustom design-doc-max-table-width 90
  "The widest a table row of a design document may be, in columns."
  :type 'natnum)

(defcustom design-doc-fold-lines 40
  "A source block longer than this many lines needs :fold yes."
  :type 'natnum)

(defcustom design-doc-rerender-on-theme-change t
  "Non-nil: re-render diagrams drawn under other theme colours on open."
  :type 'boolean)

(defcustom design-doc-send-function nil
  "Function called with one argument, a prompt for the agent."
  :type '(choice (const nil) function))

(defcustom design-doc-latex-preamble
  "\\documentclass{article}\n\\usepackage{amsmath}\n\\usepackage{amssymb}\n"
  "Preamble a LaTeX fragment is compiled with by `design-doc-batch-run'."
  :type 'string)

(defvar design-doc-latex-check-function #'design-doc--tectonic-check
  "Function that checks one LaTeX fragment, a string.
It returns nil when the fragment compiles, an error line when it does
not, and the symbol `unchecked' when it cannot check.")

(defvar design-doc-stamp-directory
  (expand-file-name "design-doc/" (xdg-cache-home))
  "Directory of the render stamps.")

(define-error 'design-doc-not-sandboxed
  "design-doc-run runs only inside the Claude Code sandbox")

;;;; Faces

(defface design-doc-open '((t :inherit warning :weight bold))
  "Face of the OPEN state of a decision.")

(defface design-doc-decided '((t :inherit success :weight bold))
  "Face of the DECIDED state of a decision.")

(defface design-doc-moot '((t :inherit shadow :weight bold))
  "Face of the MOOT state of a decision.")

(defface design-doc-remark '((t :inherit (variable-pitch default) :slant italic :extend t))
  "Face of the text of a remark block.")

(defface design-doc-remark-bar '((t :inherit warning))
  "Face of the bar beside a remark block.")

;;;; Small helpers

(defun design-doc--error (place problem)
  "Format an error line: PLACE, a colon, PROBLEM."
  (format "%s: %s" place problem))

(defvar design-doc--errors nil
  "Errors collected by `design-doc-validate', as (POS . LINE).")

(defun design-doc--add (pos place fmt &rest args)
  "Collect the error at POS: PLACE, and FMT formatted with ARGS."
  (push (cons pos (design-doc--error place (apply #'format fmt args)))
        design-doc--errors))

(defun design-doc--count (n word)
  "N and WORD, plural unless N is 1."
  (format "%d %s%s" n word (if (= n 1) "" "s")))

(defun design-doc--line (pos)
  "\"line N\" for POS."
  (format "line %d" (line-number-at-pos pos t)))

(defun design-doc--str (x)
  "X as a string without properties, or nil."
  (cond ((null x) nil)
        ((stringp x) (substring-no-properties x))
        (t (format "%s" x))))

(defun design-doc--yes-p (value)
  "Non-nil when VALUE (a header argument) is yes or t."
  (member (design-doc--str value) '("yes" "t")))

(defun design-doc--pairs (string)
  "Parse STRING of words dN=X or dN into ((\"dN\" . \"X\") (\"dN\"))."
  (when string
    (mapcar (lambda (word)
              (if (string-match "\\`\\([^=]+\\)=\\(.+\\)\\'" word)
                  (cons (downcase (match-string 1 word))
                        (upcase (match-string 2 word)))
                (list (downcase word))))
            (split-string (design-doc--str string) "[ \t,]+" t))))

(defun design-doc--doc-dir ()
  "The directory of the current document."
  (file-name-as-directory
   (expand-file-name (if buffer-file-name (file-name-directory buffer-file-name)
                       default-directory))))

;;;; Parser

(defun design-doc--tree (&optional tree)
  "TREE, or the parse of the current buffer."
  (or tree (org-element-parse-buffer)))

(defun design-doc--headline-info (h)
  "A plist describing headline H."
  (let ((begin (org-element-property :begin h)))
    (list :id (design-doc--str (org-element-property :CUSTOM_ID h))
          :title (design-doc--str (org-element-property :raw-value h))
          :level (org-element-property :level h)
          :state (design-doc--str (org-element-property :todo-keyword h))
          :begin begin
          :end (org-element-property :end h)
          :line (line-number-at-pos begin t)
          :assumes (design-doc--pairs (org-element-property :ASSUMES h))
          :visibility (design-doc--str (org-element-property :VISIBILITY h))
          :element h)))

(defun design-doc--child-headlines (h)
  "The headlines directly under H."
  (cl-remove-if-not (lambda (c) (eq (org-element-type c) 'headline))
                    (org-element-contents h)))

(defun design-doc--top-headlines (tree)
  "The level-1 headlines of TREE."
  (org-element-map tree 'headline
    (lambda (h) (and (= (org-element-property :level h) 1) h))
    nil nil 'headline))

(defun design-doc--sections (&optional tree)
  "The top-level headings of the buffer, as plists."
  (mapcar #'design-doc--headline-info
          (design-doc--top-headlines (design-doc--tree tree))))

(defun design-doc--section-element (tree id)
  "The top-level headline of TREE whose CUSTOM_ID is ID."
  (seq-find (lambda (h) (equal (design-doc--str (org-element-property :CUSTOM_ID h))
                               id))
            (design-doc--top-headlines tree)))

(defun design-doc--decision-info (h)
  "A plist describing decision headline H."
  (let ((info (design-doc--headline-info h))
        options comparison recommendation outcome)
    (dolist (c (design-doc--child-headlines h))
      (let ((title (design-doc--str (org-element-property :raw-value c))))
        (cond
         ((string-match "\\`\\([A-Z]\\): *\\(.*\\)\\'" title)
          (push (list :letter (match-string 1 title)
                      :name (match-string 2 title)
                      :folded (equal (design-doc--str
                                      (org-element-property :VISIBILITY c))
                                     "folded")
                      :begin (org-element-property :begin c))
                options))
         ((string-equal title "Comparison")
          (setq comparison
                (if (org-element-map c 'table #'identity nil t) 'table 'empty)))
         ((string-equal title "Recommendation") (setq recommendation t))
         ((string-equal title "Outcome") (setq outcome t)))))
    (append info
            (list :recommended (design-doc--str (org-element-property :RECOMMENDED h))
                  :chosen (design-doc--str (org-element-property :CHOSEN h))
                  :decided (design-doc--str (org-element-property :DECIDED h))
                  :depends (design-doc--pairs (org-element-property :DEPENDS h))
                  :options (nreverse options)
                  :comparison comparison
                  :recommendation recommendation
                  :outcome outcome))))

(defun design-doc--decisions (&optional tree)
  "The decisions of the buffer, as plists, in document order."
  (let* ((tree (design-doc--tree tree))
         (section (design-doc--section-element tree "decisions")))
    (and section
         (mapcar #'design-doc--decision-info
                 (design-doc--child-headlines section)))))

(defun design-doc--features (&optional tree)
  "The proposed features of the buffer, as plists."
  (let* ((tree (design-doc--tree tree))
         (section (design-doc--section-element tree "features")))
    (and section
         (mapcar #'design-doc--headline-info
                 (design-doc--child-headlines section)))))

(defun design-doc--parse-args (string)
  "The header arguments of STRING, without evaluating Lisp."
  (and string (org-babel-parse-header-arguments (design-doc--str string) t)))

(defun design-doc--block-info (b)
  "A plist describing source block B."
  (let* ((begin (org-element-property :post-affiliated b))
         (lang (design-doc--str (org-element-property :language b)))
         (own (append (design-doc--parse-args (org-element-property :parameters b))
                      (mapcan #'design-doc--parse-args
                              (org-element-property :header b))))
         (props (save-excursion
                  (goto-char begin)
                  (append
                   (design-doc--parse-args (org-entry-get (point) "header-args" t))
                   (and lang
                        (design-doc--parse-args
                         (org-entry-get (point) (concat "header-args:" lang) t))))))
         (merged (save-excursion
                   (goto-char begin)
                   (nth 2 (org-babel-get-src-block-info 'no-eval))))
         (value (or (org-element-property :value b) "")))
    (list :language lang
          :name (design-doc--str (org-element-property :name b))
          :begin begin
          :line (line-number-at-pos begin t)
          :own own
          :props props
          :args merged
          :value value
          :lines (length (split-string (string-trim-right value "\n") "\n"))
          :eval (design-doc--str (cdr (assq :eval merged)))
          :file (design-doc--str (cdr (assq :file merged)))
          :fold (design-doc--yes-p (cdr (assq :fold merged)))
          :result (save-excursion
                    (goto-char begin)
                    (org-babel-where-is-src-block-result nil nil))
          :element b)))

(defun design-doc--blocks (&optional tree)
  "The source blocks of the buffer, as plists, in document order."
  (org-element-map (design-doc--tree tree) 'src-block #'design-doc--block-info))

(defun design-doc--remarks (&optional tree)
  "The remark blocks of the buffer, as plists (:begin :line :first-line)."
  (org-element-map (design-doc--tree tree) 'special-block
    (lambda (b)
      (when (string-equal (downcase (org-element-property :type b)) "remark")
        (let* ((cb (org-element-property :contents-begin b))
               (ce (org-element-property :contents-end b))
               (text (if cb (buffer-substring-no-properties cb ce) ""))
               (begin (org-element-property :post-affiliated b)))
          (list :begin begin
                :line (line-number-at-pos begin t)
                :first-line (or (seq-find (lambda (l) (not (string-blank-p l)))
                                          (split-string text "\n"))
                                "")))))))

(defun design-doc--place (el)
  "Where EL is, for an error line.
A heading's CUSTOM_ID, else a block's name, else the CUSTOM_ID of the
heading around it for a table or a paragraph, else line N."
  (or (and (eq (org-element-type el) 'headline)
           (design-doc--str (org-element-property :CUSTOM_ID el)))
      (design-doc--str (org-element-property :name el))
      (and (not (memq (org-element-type el) '(src-block headline)))
           (let ((p (org-element-property :parent el)) id)
             (while (and p (not id))
               (when (eq (org-element-type p) 'headline)
                 (setq id (design-doc--str (org-element-property :CUSTOM_ID p))))
               (setq p (org-element-property :parent p)))
             id))
      (design-doc--line (or (org-element-property :post-affiliated el)
                            (org-element-property :begin el)))))

(defun design-doc--keywords (tree)
  "The keywords of TREE as a list of (KEY VALUE POS)."
  (org-element-map tree 'keyword
    (lambda (k)
      (list (upcase (org-element-property :key k))
            (or (design-doc--str (org-element-property :value k)) "")
            (org-element-property :begin k)))))

(defun design-doc--sample-p (&optional tree)
  "Non-nil when the document is marked #+DESIGN_DOC: sample."
  (seq-some (lambda (k) (and (equal (car k) "DESIGN_DOC")
                             (equal (string-trim (cadr k)) "sample")))
            (design-doc--keywords (design-doc--tree tree))))

(defun design-doc--diagram-count (blocks)
  "How many of BLOCKS are diagrams."
  (seq-count (lambda (b) (member (plist-get b :language) design-doc--diagram-languages))
             blocks))

(defun design-doc--summary (&optional tree)
  "N diagrams, N open decisions, N remarks, from the parse."
  (let ((tree (design-doc--tree tree)))
    (format "%s, %s, %s"
            (design-doc--count (design-doc--diagram-count (design-doc--blocks tree))
                               "diagram")
            (design-doc--count
             (seq-count (lambda (d) (equal (plist-get d :state) "OPEN"))
                        (design-doc--decisions tree))
             "open decision")
            (design-doc--count (length (design-doc--remarks tree)) "remark"))))

;;;; Validation: file and sections

(defun design-doc--check-file (tree)
  "Rules F1, F4 and F5 on TREE."
  (let ((keys (design-doc--keywords tree)))
    (cl-flet ((value (key) (cadr (assoc key keys))))
      (let ((dd (value "DESIGN_DOC")))
        (unless (member (and dd (string-trim dd)) '("1" "sample"))
          (design-doc--add 1 "line 1" "#+DESIGN_DOC: must be 1 or sample")))
      (when (string-blank-p (or (value "TITLE") ""))
        (design-doc--add 1 "line 1" "#+TITLE: is missing"))
      (unless (seq-some (lambda (k) (and (equal (car k) "TODO")
                                         (equal (string-join (split-string (cadr k)) " ")
                                                "OPEN | DECIDED MOOT")))
                        keys)
        (design-doc--add 1 "line 1" "#+TODO: OPEN | DECIDED MOOT is missing"))
      (let ((props (mapcar (lambda (k) (string-join (split-string (cadr k)) " "))
                           (seq-filter (lambda (k) (equal (car k) "PROPERTY")) keys))))
        (dolist (p design-doc--required-properties)
          (unless (member p props)
            (design-doc--add 1 "line 1" "#+PROPERTY: %s is missing" p)))))
    ;; F4
    (dolist (k keys)
      (when (member (car k) '("BIND" "SETUPFILE" "INCLUDE"))
        (design-doc--add (nth 2 k) (design-doc--line (nth 2 k))
                         "#+%s: is not allowed" (car k))))
    (save-excursion
      (goto-char (point-min))
      (let ((case-fold-search t))
        (when (looking-at ".*-\\*-.*:.*-\\*-")
          (design-doc--add 1 "line 1" "file-local variables are not allowed"))
        (when (re-search-forward "^.*Local Variables:" nil t)
          (design-doc--add (match-beginning 0) (design-doc--line (match-beginning 0))
                           "file-local variables are not allowed"))))
    ;; F5
    (let ((dir (design-doc--doc-dir)))
      (org-element-map tree 'link
        (lambda (l)
          (let ((path (design-doc--str (org-element-property :path l))))
            (when (and (equal (org-element-property :type l) "file")
                       (string-match-p "\\.\\(svg\\|png\\|jpe?g\\|gif\\|webp\\)\\'"
                                       (downcase path))
                       (not (string-prefix-p dir (expand-file-name path dir))))
              (design-doc--add (org-element-property :begin l) (design-doc--place l)
                               "image link file:%s points outside the document's directory"
                               path))))))))

(defun design-doc--empty-p (h)
  "Non-nil when headline H has no content but a property drawer."
  (not (seq-some
        (lambda (c)
          (or (eq (org-element-type c) 'headline)
              (and (eq (org-element-type c) 'section)
                   (seq-some (lambda (e) (not (memq (org-element-type e)
                                                    '(property-drawer planning))))
                             (org-element-contents c)))))
        (org-element-contents h))))

(defun design-doc--check-sections (tree)
  "Rules F2 and F3 on TREE."
  (let ((order (mapcar #'car design-doc-sections))
        seen (last -1) last-id)
    (dolist (s (design-doc--sections tree))
      (let* ((id (plist-get s :id))
             (index (and id (cl-position id order :test #'equal)))
             (pos (plist-get s :begin)))
        (cond
         ((null index)
          (design-doc--add pos (design-doc--line pos)
                           "top-level heading \"%s\" is not a section of a design document"
                           (plist-get s :title)))
         ((member id seen)
          (design-doc--add pos id "section appears more than once"))
         (t
          (when (< index last)
            (design-doc--add pos id "section is out of order; it belongs before %s"
                             last-id))
          (when (> index last) (setq last index last-id id))
          (push id seen)
          (when (and (equal id "brief")
                     (not (equal (plist-get s :visibility) "folded")))
            (design-doc--add pos id "needs :VISIBILITY: folded"))
          (when (design-doc--empty-p (plist-get s :element))
            (design-doc--add pos id "section is empty; write it or leave it out"))))))
    (dolist (s design-doc-sections)
      (when (and (cdr s) (not (member (car s) seen)))
        (design-doc--add 1 "line 1" "required section %s is missing" (car s))))))

;;;; Validation: decisions and assumptions

(defun design-doc--option-p (decision letter)
  "Non-nil when DECISION has an option LETTER."
  (seq-some (lambda (o) (equal (plist-get o :letter) letter))
            (plist-get decision :options)))

(defun design-doc--letters (decision)
  "The option letters of DECISION, joined."
  (mapconcat (lambda (o) (plist-get o :letter)) (plist-get decision :options) ", "))

(defun design-doc--cycle (id table)
  "A path from ID back to ID through DEPENDS in TABLE, or nil."
  (let (visited result)
    (cl-labels ((walk (node path)
                  (unless result
                    (dolist (dep (plist-get (gethash node table) :depends))
                      (let ((next (car dep)))
                        (cond ((equal next id)
                               (setq result (reverse (cons next path))))
                              ((and (gethash next table) (not (member next visited)))
                               (push next visited)
                               (walk next (cons next path)))))))))
      (walk id (list id)))
    result))

(defun design-doc--check-decisions (tree)
  "Rules D1 to D5 on TREE."
  (let* ((decisions (design-doc--decisions tree))
         (table (make-hash-table :test #'equal))
         seen)
    (dolist (d decisions)
      (when (plist-get d :id) (puthash (plist-get d :id) d table)))
    (dolist (d decisions)
      (let* ((id (plist-get d :id))
             (pos (plist-get d :begin))
             (place (or id (design-doc--line pos)))
             (state (plist-get d :state))
             (n (length (plist-get d :options))))
        ;; D1
        (unless (member state '("OPEN" "DECIDED" "MOOT"))
          (design-doc--add pos place "decision has no state (OPEN, DECIDED or MOOT)"))
        (cond
         ((not (and id (string-match-p "\\`d[0-9]+\\'" id)))
          (design-doc--add pos place "decision needs a CUSTOM_ID dN"))
         ((member id seen)
          (design-doc--add pos id "CUSTOM_ID is used by more than one decision"))
         (t (push id seen)
            (unless (string-prefix-p (concat (upcase id) " ") (plist-get d :title))
              (design-doc--add pos id "title must start with %s" (upcase id)))))
        ;; D2
        (when (equal state "OPEN")
          (when (< n 2)
            (design-doc--add pos place "OPEN decision has %s; it needs at least two"
                             (if (= n 0) "no option" "one option")))
          (pcase (plist-get d :comparison)
            ('nil (design-doc--add pos place "OPEN decision has no Comparison"))
            ('empty (design-doc--add pos place "Comparison has no table")))
          (unless (plist-get d :recommendation)
            (design-doc--add pos place "OPEN decision has no Recommendation"))
          (let ((r (plist-get d :recommended)))
            (unless (or (equal r "none") (and r (design-doc--option-p d r)))
              (design-doc--add pos place "RECOMMENDED names no option (%s) and is not none"
                               (design-doc--letters d)))))
        ;; D3
        (when (equal state "DECIDED")
          (let ((chosen (plist-get d :chosen)))
            (unless (and chosen (design-doc--option-p d chosen))
              (design-doc--add pos place "DECIDED decision needs CHOSEN naming an option"))
            (unless (and (plist-get d :decided)
                         (string-match-p org-ts-regexp-both (plist-get d :decided)))
              (design-doc--add pos place "DECIDED decision needs a DECIDED timestamp"))
            (unless (plist-get d :outcome)
              (design-doc--add pos place "DECIDED decision has no Outcome"))
            (dolist (o (plist-get d :options))
              (unless (or (equal (plist-get o :letter) chosen) (plist-get o :folded))
                (design-doc--add pos place
                                 "option %s is not chosen and needs :VISIBILITY: folded"
                                 (plist-get o :letter))))))
        ;; D4
        (when (and (equal state "MOOT") (not (plist-get d :outcome)))
          (design-doc--add pos place "MOOT decision has no Outcome"))
        ;; D5
        (dolist (dep (plist-get d :depends))
          (let ((other (gethash (car dep) table)))
            (cond
             ((null other)
              (design-doc--add pos place "depends on %s, which does not exist" (car dep)))
             ((and (cdr dep) (not (design-doc--option-p other (cdr dep))))
              (design-doc--add pos place "depends on %s=%s, but %s has no option %s"
                               (car dep) (cdr dep) (upcase (car dep)) (cdr dep))))))
        (when id
          (let ((path (design-doc--cycle id table)))
            (when path
              (design-doc--add pos id "dependencies form a cycle: %s"
                               (string-join path " ")))))))))

(defun design-doc--check-assumes (tree)
  "Rules D6 and D7 on TREE."
  (let* ((decisions (design-doc--decisions tree))
         (section (design-doc--section-element tree "decisions"))
         (dbeg (and section (org-element-property :begin section)))
         (dend (and section (org-element-property :end section))))
    (org-element-map tree 'headline
      (lambda (h)
        (let ((pos (org-element-property :begin h))
              (pairs (design-doc--pairs (org-element-property :ASSUMES h))))
          (when (and pairs (not (and dbeg (>= pos dbeg) (< pos dend))))
            (let ((place (design-doc--place h))
                  (body (let ((cb (org-element-property :contents-begin h)))
                          (if cb (buffer-substring-no-properties
                                  cb (org-element-property :contents-end h))
                            ""))))
              (dolist (pair pairs)
                (let* ((id (car pair)) (opt (cdr pair))
                       (d (seq-find (lambda (d) (equal (plist-get d :id) id)) decisions))
                       (shown (upcase id)))
                  (cond
                   ((null d) (design-doc--add pos place "assumes %s, which does not exist" id))
                   ((null opt) (design-doc--add pos place "ASSUMES %s names no option" id))
                   ((not (design-doc--option-p d opt))
                    (design-doc--add pos place "assumes %s=%s, but %s has no option %s"
                                     id opt shown opt))
                   ((equal (plist-get d :state) "MOOT")
                    (design-doc--add pos place "assumes %s, which is MOOT" id))
                   ((and (equal (plist-get d :state) "DECIDED")
                         (not (equal opt (plist-get d :chosen))))
                    (design-doc--add pos place "assumes %s=%s but %s chose %s"
                                     id opt shown (plist-get d :chosen)))
                   ((and (equal (plist-get d :state) "OPEN")
                         (not (equal opt (plist-get d :recommended))))
                    (design-doc--add pos place "assumes %s=%s but %s recommends %s"
                                     id opt shown (plist-get d :recommended))))
                  ;; D7
                  (unless (string-match-p (regexp-quote (format "[[#%s]" id)) body)
                    (design-doc--add pos place "assumes %s but has no link [[#%s]]"
                                     id id)))))))))
    nil))

(defun design-doc--check-features (tree)
  "Rule P1 on TREE."
  (let (seen)
    (dolist (f (design-doc--features tree))
      (let ((id (plist-get f :id)) (pos (plist-get f :begin)))
        (cond
         ((not (and id (string-match-p "\\`f[0-9]+\\'" id)))
          (design-doc--add pos (design-doc--line pos) "proposed feature needs a CUSTOM_ID fN"))
         ((member id seen)
          (design-doc--add pos id "CUSTOM_ID is used by more than one feature"))
         (t (push id seen)))
        (when (design-doc--empty-p (plist-get f :element))
          (design-doc--add pos (or id (design-doc--line pos)) "proposed feature has no body"))))))

;;;; Validation: blocks, tables, text

(defun design-doc--allowed-arg-p (arg lang)
  "Non-nil when header argument ARG is allowed on a LANG block."
  (seq-some (lambda (a) (if (consp a) (and (eq (car a) arg) (member lang (cdr a)))
                          (eq a arg)))
            design-doc-drawn-header-args))

(defun design-doc--under-img-p (file)
  "Non-nil when FILE is a relative path under img/ without \"..\"."
  (and file (string-prefix-p "img/" file)
       (not (string-match-p "\\(\\`\\|/\\)\\.\\.\\(/\\|\\'\\)" file))))

(defun design-doc--check-blocks (tree)
  "Rules B1 to B3, B5 and B6 on TREE."
  (let (names)
    (dolist (b (design-doc--blocks tree))
      (let* ((lang (plist-get b :language))
             (name (plist-get b :name))
             (pos (plist-get b :begin))
             (place (or name (design-doc--line pos)))
             (value (plist-get b :value)))
        (when name
          (if (member name names)
              (design-doc--add pos name "#+name: is used by more than one block")
            (push name names)))
        (cond
         ((member lang design-doc-drawn-languages)
          ;; B1
          (when (member lang design-doc--diagram-languages)
            (if (null name)
                (design-doc--add pos place "%s block has no #+name:" lang)
              (unless (equal (plist-get b :file) (format "img/%s.svg" name))
                (design-doc--add pos place ":file must be img/%s.svg" name))))
          (when (and (equal lang "html") (plist-get b :file)
                     (not (design-doc--under-img-p (plist-get b :file))))
            (design-doc--add pos place ":file must be under img/"))
          ;; B2
          (let (bad)
            (dolist (a (append (plist-get b :own) (plist-get b :props)))
              (unless (or (design-doc--allowed-arg-p (car a) lang) (memq (car a) bad))
                (push (car a) bad)
                (design-doc--add pos place "header argument %s is not allowed on a %s block"
                                 (car a) lang))))
          ;; B3
          (when (equal lang "plantuml")
            (let ((case-fold-search t))
              (when (string-match "^[ \t]*!\\(include[a-z_]*\\|import\\)" value)
                (design-doc--add pos place "!%s is not allowed in PlantUML source"
                                 (downcase (match-string 1 value))))
              (when (string-match-p "^[ \t]*!theme[ \t]+[^ \t\n]+[ \t]+from" value)
                (design-doc--add pos place "a remote !theme is not allowed in PlantUML source"))))
          (when (and (equal lang "dot")
                     (string-match "\\_<\\(image\\(?:path\\)?\\)[ \t]*=" value))
            (design-doc--add pos place "the %s attribute is not allowed in dot source"
                             (match-string 1 value))))
         ;; B6
         ((equal (plist-get b :eval) "yes")
          (unless (plist-get b :result)
            (design-doc--add pos place ":eval yes but no result; run design-doc-run first"))
          (when (and (plist-get b :file) (not (design-doc--under-img-p (plist-get b :file))))
            (design-doc--add pos place ":file must be under img/"))))
        ;; B5
        (when (and (> (plist-get b :lines) design-doc-fold-lines) (not (plist-get b :fold)))
          (design-doc--add pos place "block has %d lines; more than %d needs :fold yes"
                           (plist-get b :lines) design-doc-fold-lines))))))

(defun design-doc--check-tables (tree)
  "Rules T1 and T2 on TREE."
  (org-element-map tree 'table
    (lambda (tb)
      (when (eq (org-element-property :type tb) 'org)
        (let* ((pos (org-element-property :post-affiliated tb))
               (text (buffer-substring-no-properties
                      pos (org-element-property :contents-end tb)))
               (widest (apply #'max 0 (mapcar #'string-width
                                              (split-string text "\n")))))
          (when (> widest design-doc-max-table-width)
            (design-doc--add pos (design-doc--place tb)
                             "table row is %d columns wide (limit %d)"
                             widest design-doc-max-table-width))
          (when (string-match-p "#ERROR" text)
            (design-doc--add pos (design-doc--place tb) "table cell holds #ERROR")))))))

(defun design-doc--check-footnotes (tree)
  "Rule T3 on TREE."
  (let ((defined (append
                  (org-element-map tree 'footnote-definition
                    (lambda (d) (design-doc--str (org-element-property :label d))))
                  (org-element-map tree 'footnote-reference
                    (lambda (r) (and (eq (org-element-property :type r) 'inline)
                                     (design-doc--str (org-element-property :label r))))))))
    (org-element-map tree 'footnote-reference
      (lambda (r)
        (let ((label (design-doc--str (org-element-property :label r))))
          (when (and label (eq (org-element-property :type r) 'standard)
                     (not (member label defined)))
            (let ((pos (org-element-property :begin r)))
              (design-doc--add pos (design-doc--line pos)
                               "footnote [fn:%s] has no definition" label))))))))

(defun design-doc-validate ()
  "Check the current buffer against the design document rules.
Return the error lines in document order; nil when it passes.  Renders
nothing and evaluates nothing."
  (let* ((tree (org-element-parse-buffer))
         (design-doc--errors nil))
    (design-doc--check-file tree)
    (unless (design-doc--sample-p tree)
      (design-doc--check-sections tree)
      (design-doc--check-decisions tree)
      (design-doc--check-assumes tree)
      (design-doc--check-features tree))
    (design-doc--check-blocks tree)
    (design-doc--check-tables tree)
    (design-doc--check-footnotes tree)
    (delete-dups
     (mapcar #'cdr (sort (nreverse design-doc--errors)
                         (lambda (a b) (< (car a) (car b))))))))

;;;; Derived parts: AFFECTS and the decision index

(defun design-doc--dependents (decisions)
  "An alist from decision id to the ids that depend on it, from DECISIONS."
  (let (alist)
    (dolist (d decisions)
      (dolist (dep (plist-get d :depends))
        (let ((cell (assoc (car dep) alist)))
          (if cell (cl-pushnew (plist-get d :id) (cdr cell) :test #'equal)
            (push (list (car dep) (plist-get d :id)) alist)))))
    (mapcar (lambda (c) (cons (car c) (sort (cdr c) #'string<))) alist)))

(defun design-doc--truncate (string width)
  "STRING cut to WIDTH columns with an ellipsis."
  (if (<= (string-width string) width) string
    (concat (truncate-string-to-width string (max 1 (1- width))) "…")))

(defun design-doc--index-text (decisions)
  "The text of the decision index for DECISIONS, ending in a newline."
  (let* ((dependents (design-doc--dependents decisions))
         (open (seq-filter (lambda (d) (equal (plist-get d :state) "OPEN")) decisions))
         (rest (seq-remove (lambda (d) (equal (plist-get d :state) "OPEN")) decisions))
         (open (sort (copy-sequence open)
                     (lambda (a b) (> (length (cdr (assoc (plist-get a :id) dependents)))
                                      (length (cdr (assoc (plist-get b :id) dependents)))))))
         (rows (mapcar
                (lambda (d)
                  (let* ((id (or (plist-get d :id) "?"))
                         (state (or (plist-get d :state) ""))
                         (title (string-trim
                                 (replace-regexp-in-string
                                  (format "\\`%s +" (regexp-quote (upcase id))) ""
                                  (plist-get d :title)))))
                    (list (format "[[#%s][%s]]" id (upcase id))
                          title state
                          (pcase state
                            ("OPEN" (or (plist-get d :recommended) ""))
                            ("DECIDED" (or (plist-get d :chosen) ""))
                            (_ ""))
                          (mapconcat (lambda (p) (if (cdr p)
                                                     (format "%s=%s" (upcase (car p)) (cdr p))
                                                   (upcase (car p))))
                                     (plist-get d :depends) " "))))
                (append open rest)))
         (header '("id" "decision" "state" "option" "depends on"))
         ;; Org shows a link by its description, so the id column is as
         ;; wide as "D1" on screen and 9 columns wider in the file.
         (shown (lambda (i r) (if (and (= i 0) (string-match "\\]\\[\\([^]]*\\)\\]\\]" (car r)))
                                (string-width (match-string 1 (car r)))
                              (string-width (nth i r)))))
         (room (max 10 (- design-doc-max-table-width 16 9
                          (cl-loop for i in '(0 2 3 4)
                                   sum (apply #'max
                                              (mapcar (lambda (r) (funcall shown i r))
                                                      (cons header rows))))))))
    (setq rows (mapcar (lambda (r) (let ((r (copy-sequence r)))
                                     (setf (nth 1 r) (design-doc--truncate (nth 1 r) room))
                                     r))
                       rows))
    (concat
     (if open
         (format "Status: draft, %d open of %d\n\n" (length open) (length decisions))
       "Status: settled\n\n")
     (design-doc--align-table
      (concat (design-doc--row header) "|-\n" (mapconcat #'design-doc--row rows ""))))))

(defun design-doc--row (cells)
  "An unaligned table row of CELLS."
  (concat "| " (string-join cells " | ") " |\n"))

(defun design-doc--align-table (text)
  "TEXT, an Org table, aligned the way Org aligns it."
  (with-temp-buffer
    (delay-mode-hooks (org-mode))
    (insert text)
    (goto-char (point-min))
    (org-table-align)
    (buffer-string)))

(defun org-dblock-write:design-decisions (_params)
  "Write the decision index of a design document."
  (insert (string-trim-right (design-doc--index-text (design-doc--decisions)) "\n")))

(defun design-doc--write-affects ()
  "Set AFFECTS on each decision to the ids that depend on it."
  (let* ((decisions (design-doc--decisions))
         (dependents (design-doc--dependents decisions)))
    (dolist (d (reverse decisions))
      (let* ((want (cdr (assoc (plist-get d :id) dependents)))
             (want (and want (string-join want " ")))
             (have (org-entry-get (plist-get d :begin) "AFFECTS")))
        (save-excursion
          (goto-char (plist-get d :begin))
          (cond
           ((and want (not (equal have want)))
            (org-entry-put (point) "AFFECTS" want))
           ((and (not want) have)
            (org-entry-delete (point) "AFFECTS"))))))))

(defun design-doc--write-index ()
  "Rewrite each design-decisions block whose text differs."
  (let ((text (design-doc--index-text (design-doc--decisions)))
        (case-fold-search t))
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward "^[ \t]*#\\+BEGIN:[ \t]+design-decisions\\_>.*\n" nil t)
        (let ((beg (point)))
          (when (re-search-forward "^[ \t]*#\\+END:" nil t)
            (let ((end (match-beginning 0)))
              (unless (equal (buffer-substring-no-properties beg end) text)
                (goto-char beg)
                (delete-region beg end)
                (insert text)))))))))

(defun design-doc--update-derived ()
  "Write AFFECTS and the decision index; nothing in a sample."
  (unless (design-doc--sample-p)
    (design-doc--write-affects)
    (design-doc--write-index)))

(defun design-doc--before-save ()
  "Update the derived parts before saving, never signalling."
  (condition-case err
      (design-doc--update-derived)
    (error (message "design-doc: index not updated: %s" (error-message-string err)))))

;;;; Theme

(defun design-doc--colour (colour fallback)
  "COLOUR as #rrggbb, or FALLBACK when it has no value."
  (let ((values (and (stringp colour) (color-values colour))))
    (if values
        (apply #'format "#%02x%02x%02x" (mapcar (lambda (v) (/ v 256)) values))
      fallback)))

(defun design-doc--theme-colours ()
  "Background and foreground of `default' and foreground of `shadow'."
  (list (design-doc--colour (face-background 'default nil t) "#ffffff")
        (design-doc--colour (face-foreground 'default nil t) "#000000")
        (design-doc--colour (face-foreground 'shadow nil t) "#808080")))

(defconst design-doc--plantuml-elements
  '("component" "database" "actor" "note" "participant" "class" "rectangle" "node")
  "PlantUML elements that get the theme's background and border.")

(defun design-doc--plantuml-args (colours)
  "PlantUML command-line arguments for COLOURS (background fg border)."
  (pcase-let ((`(,bg ,fg ,border) colours))
    (append
     ;; No -tsvg: ob-plantuml adds it from the :file extension, and PlantUML
     ;; given -tsvg twice writes PNG.
     (list "-SbackgroundColor=transparent"
           (concat "-SdefaultFontColor=" fg) (concat "-SarrowColor=" fg)
           (concat "-SarrowFontColor=" fg) "-Sshadowing=false")
     (mapcan (lambda (e) (list (format "-S%sBackgroundColor=%s" e bg)
                               (format "-S%sBorderColor=%s" e border)))
             design-doc--plantuml-elements))))

(defun design-doc--dot-args (colours)
  "Graphviz command-line arguments for COLOURS (background fg border)."
  (pcase-let ((`(,_bg ,fg ,border) colours))
    (list "-Tsvg" "-Gbgcolor=transparent" (concat "-Gfontcolor=" fg)
          (concat "-Ncolor=" border) (concat "-Nfontcolor=" fg)
          (concat "-Ecolor=" fg) (concat "-Efontcolor=" fg))))

(defvar org-babel-default-header-args:plantuml)
(defvar org-babel-default-header-args:dot)

(defun design-doc--with-cmdline (symbol args)
  "The default value of SYMBOL with :cmdline set to ARGS."
  (cons (cons :cmdline (string-join args " "))
        (assq-delete-all :cmdline (copy-alist (and (default-boundp symbol)
                                                   (default-value symbol))))))

(defun design-doc--apply-theme ()
  "Set this buffer's PlantUML and Graphviz defaults to the theme's colours.
A block the user executes by hand is then themed like a rendered one."
  ;; Loaded first, so their own defaults (:results file) are kept.
  (require 'ob-plantuml nil t)
  (require 'ob-dot nil t)
  (let ((colours (design-doc--theme-colours)))
    (setq-local org-babel-default-header-args:plantuml
                (design-doc--with-cmdline 'org-babel-default-header-args:plantuml
                                          (design-doc--plantuml-args colours)))
    (setq-local org-babel-default-header-args:dot
                (design-doc--with-cmdline 'org-babel-default-header-args:dot
                                          (design-doc--dot-args colours)))))

;;;; Rendering

(defun design-doc--stamp-file ()
  "The stamp file of the current document."
  (expand-file-name (concat (sha1 (file-truename (or buffer-file-name default-directory)))
                            ".eld")
                    design-doc-stamp-directory))

(defun design-doc--read-stamps ()
  "The stamps of the current document: ((IMAGE HASH COLOURS) ...)."
  (let ((file (design-doc--stamp-file)))
    (and (file-readable-p file)
         (with-temp-buffer
           (insert-file-contents file)
           (ignore-errors (read (current-buffer)))))))

(defun design-doc--write-stamps (stamps)
  "Write STAMPS for the current document."
  (let ((file (design-doc--stamp-file)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file
      (let ((print-length nil) (print-level nil))
        (prin1 stamps (current-buffer))))))

(defun design-doc--block-hash (b colours)
  "The stamp hash of block plist B under COLOURS."
  ;; The leading number changes when the renderer's command line does, so
  ;; images made by an older one are drawn again.
  (sha1 (prin1-to-string (list 3 (plist-get b :language) (plist-get b :value)
                               (plist-get b :own) colours))))

(defun design-doc--image (b)
  "The absolute image path of block plist B, or nil."
  (and (plist-get b :file) (expand-file-name (plist-get b :file) (design-doc--doc-dir))))

(defun design-doc--stamp (stamps b colours)
  "STAMPS with the stamp of block plist B under COLOURS."
  (let ((image (design-doc--image b)))
    (cons (list image (design-doc--block-hash b colours) colours)
          (seq-remove (lambda (s) (equal (car s) image)) stamps))))

(defun design-doc--clear-error-buffer ()
  "Empty Babel's error buffer."
  (let ((buf (get-buffer org-babel-error-buffer-name)))
    (when buf (with-current-buffer buf (let ((inhibit-read-only t)) (erase-buffer))))))

(defun design-doc--error-output (&optional last)
  "The first (with LAST the last) line of Babel's error buffer, or nil.
Output of a process that exited with code 0 is a warning, not an error."
  (let ((buf (get-buffer org-babel-error-buffer-name)))
    (when (and buf
               (not (with-current-buffer buf
                      (save-excursion
                        (goto-char (point-min))
                        (re-search-forward "^\\[ Babel evaluation exited with code 0 \\]"
                                           nil t)))))
      (let ((lines (seq-remove
                    (lambda (l) (or (string-blank-p l)
                                    (string-match-p "\\`\\[ Babel evaluation exited" l)))
                    (split-string (with-current-buffer buf (buffer-string)) "\n"))))
        (and lines (string-trim (if last (car (last lines)) (car lines))))))))

(defun design-doc--execute-at (pos &optional last-line)
  "Execute the block at POS; return nil or the first line of its error.
With LAST-LINE, the last line of the error output instead."
  (design-doc--clear-error-buffer)
  (let ((org-confirm-babel-evaluate nil))
    (condition-case err
        (save-excursion
          (goto-char pos)
          (org-babel-execute-src-block)
          (design-doc--error-output last-line))
      (error (design-doc--decisive-line (error-message-string err))))))

(defun design-doc--decisive-line (message)
  "The line of MESSAGE that names the error, else its first line.
Tools such as mmdc print progress before the error."
  (let ((lines (seq-remove #'string-blank-p (split-string message "\n"))))
    (string-trim
     (or (seq-find (lambda (l) (string-match-p "\\_<\\(?:[A-Za-z]*Error\\|error\\)\\_>" l))
                   (cdr lines))
         (car lines)
         ""))))

(defun design-doc--render-one (b)
  "Render diagram block plist B; return nil or an error line."
  (let* ((image (design-doc--image b))
         (mtime (lambda () (and image (file-exists-p image)
                                (file-attribute-modification-time (file-attributes image)))))
         (before (funcall mtime))
         (place (or (plist-get b :name) (design-doc--line (plist-get b :begin))))
         (err (design-doc--execute-at (plist-get b :begin))))
    (cond
     (err (design-doc--error place err))
     ((and image (or (not (file-exists-p image)) (equal before (funcall mtime))))
      (design-doc--error place "no image was written"))
     (t nil))))

(defun design-doc--stale-p (b stamps colours)
  "Non-nil when diagram block plist B must be rendered again."
  (let ((image (design-doc--image b)))
    (or (null image) (not (file-exists-p image))
        (not (equal (nth 1 (assoc image stamps)) (design-doc--block-hash b colours))))))

(defmacro design-doc--keeping-unmodified (&rest body)
  "Run BODY; if it leaves the text as it was, keep the buffer unmodified."
  (declare (indent 0))
  (let ((hash (make-symbol "hash")) (was (make-symbol "was")))
    `(let ((,hash (buffer-hash)) (,was (buffer-modified-p)))
       (prog1 (progn ,@body)
         (when (and (not ,was) (equal ,hash (buffer-hash)))
           (set-buffer-modified-p nil))))))

(defun design-doc--render (&optional force)
  "Render the diagrams of the current buffer whose stamp differs.
With FORCE, render every diagram.  Execute html blocks without a result.
Return (EXECUTED . ERRORS).  Executes no other block and no table."
  (design-doc--apply-theme)
  (design-doc--keeping-unmodified
    (let* ((colours (design-doc--theme-colours))
           (stamps (design-doc--read-stamps))
           (todo (seq-filter
                  (lambda (b)
                    (let ((lang (plist-get b :language)))
                      (cond ((member lang design-doc--diagram-languages)
                             (or force (design-doc--stale-p b stamps colours)))
                            ((equal lang "html") (not (plist-get b :result))))))
                  (design-doc--blocks)))
           (markers (mapcar (lambda (b) (copy-marker (plist-get b :begin))) todo))
           (executed 0) errors)
      (when todo (make-directory (expand-file-name "img" (design-doc--doc-dir)) t))
      (cl-loop for b in todo for m in markers do
               (let* ((b (plist-put (copy-sequence b) :begin (marker-position m)))
                      (err (if (not (design-doc--load-language (plist-get b :language)))
                               (design-doc--error
                                (or (plist-get b :name) (design-doc--line m))
                                (format "no Babel support for %s" (plist-get b :language)))
                             (if (equal (plist-get b :language) "html")
                               (let ((e (design-doc--execute-at m)))
                                 (and e (design-doc--error
                                         (or (plist-get b :name) (design-doc--line m)) e)))
                             (design-doc--render-one b)))))
                 (cl-incf executed)
                 (if err (push err errors)
                   (when (plist-get b :file)
                     (setq stamps (design-doc--stamp stamps b colours))))
                 (set-marker m nil)))
      (when todo (design-doc--write-stamps stamps))
      (cons executed (nreverse errors)))))

(defun design-doc--colour-stale-blocks ()
  "Diagram blocks whose stamp was made under other theme colours."
  (let ((colours (design-doc--theme-colours))
        (stamps (design-doc--read-stamps)))
    (seq-filter (lambda (b)
                  (and (member (plist-get b :language) design-doc--diagram-languages)
                       (let ((stamp (assoc (design-doc--image b) stamps)))
                         (and stamp (not (equal (nth 2 stamp) colours))))))
                (design-doc--blocks))))

(defvar-local design-doc--queue nil
  "Markers of blocks waiting to be rendered from the idle timer.")

(defun design-doc--render-next (buffer)
  "Render the next queued block of BUFFER, then queue the one after."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when (and (bound-and-true-p design-doc-mode) design-doc--queue)
        (let ((m (pop design-doc--queue)))
          (design-doc--keeping-unmodified
            (save-excursion
              (goto-char m)
              (let* ((el (org-element-at-point))
                     (b (and (eq (org-element-type el) 'src-block)
                             (design-doc--block-info el))))
                (when (and b (null (design-doc--render-one b)))
                  (design-doc--write-stamps
                   (design-doc--stamp (design-doc--read-stamps) b
                                      (design-doc--theme-colours)))))))
          (set-marker m nil))
        (when design-doc--queue
          (run-with-idle-timer 0.5 nil #'design-doc--render-next buffer))))))

(defun design-doc--queue-theme-renders ()
  "Queue a render of the blocks drawn under other theme colours."
  (when (and design-doc-rerender-on-theme-change buffer-file-name (display-graphic-p))
    (let ((stale (design-doc--colour-stale-blocks)))
      (when stale
        (setq design-doc--queue
              (mapcar (lambda (b) (copy-marker (plist-get b :begin))) stale))
        (run-with-idle-timer 1 nil #'design-doc--render-next (current-buffer))))))

;;;; Showing diagrams at their :width

(defun design-doc--result-width (link)
  "The :width of the drawn block whose result LINK is, as a number, or nil."
  (when-let* ((paragraph (org-element-lineage link 'paragraph))
              ((org-element-property :results paragraph))
              (result (org-element-begin paragraph)))
    (org-with-wide-buffer
     (goto-char result)
     (let ((case-fold-search t))
       (when (re-search-backward "^[ \t]*#\\+begin_src[ \t]+\\(mermaid\\|plantuml\\|dot\\)\\_>"
                                 nil t)
         (let ((info (org-babel-get-src-block-info 'no-eval)))
           (and (eql (org-babel-where-is-src-block-result nil info) result)
                (let ((width (cdr (assq :width (nth 2 info)))))
                  (cond ((numberp width) width)
                        ((stringp width) (string-to-number width)))))))))))

(defun design-doc--natural-width (link)
  "The width in pixels LINK's image has of its own, or nil."
  (ignore-errors
    (let ((file (expand-file-name (org-element-property :path link))))
      (and (display-graphic-p) (file-readable-p file)
           (car (image-size (create-image file) t))))))

(defun design-doc--image-width (width link)
  "Run WIDTH, `org-display-inline-image--width', on LINK.
In a design document a diagram is shown at its block's :width, or at its
own size when that is smaller, never at `org-image-actual-width', which
scales PlantUML and Graphviz diagrams up."
  (or (and (bound-and-true-p design-doc-mode)
           (let ((w (design-doc--result-width link)))
             (and w (> w 0)
                  (let ((own (design-doc--natural-width link)))
                    (if (and own (> own 0)) (min w own) w)))))
      (funcall width link)))

;;;; Opening a document (the open_design_doc tool)

(defvar-local design-doc--refold nil
  "Non-nil when the buffer was reverted or rendered and needs folding again.")

(defvar-local design-doc--shown nil
  "Non-nil once `design-doc-open' has displayed this buffer.")

(defun design-doc--refold ()
  "Fold the drawers and the source blocks marked :fold yes or :fold t.
Reverting and rendering lose the folds Org made when the file was opened."
  (org-fold-hide-drawer-all)
  (org-block-map
   (lambda ()
     (when (design-doc--yes-p
            (cdr (assq :fold (nth 2 (org-babel-get-src-block-info 'no-eval)))))
       (org-fold-hide-block-toggle t t)))))

(defun design-doc--show (buffer)
  "Display BUFFER in a window that is not a side window."
  (let* ((usable (lambda (w) (not (window-parameter w 'window-side))))
         (window (or (seq-find usable (get-buffer-window-list buffer nil t))
                     (let ((w (seq-find usable (window-list-1 nil 'nomini))))
                       (when w (set-window-buffer w buffer))
                       w))))
    (when window
      (with-current-buffer buffer
        (unless design-doc--shown
          (setq design-doc--shown t)
          (set-window-point window (point-min))
          (set-window-start window (point-min)))
        (when (display-graphic-p (window-frame window))
          (cond ((fboundp 'org-link-preview-refresh) (org-link-preview-refresh))
                ((fboundp 'org-redisplay-inline-images) (org-redisplay-inline-images))))))
    window))

(defun design-doc-open (path &optional show)
  "Check the design document at PATH, render its diagrams and save it.
Return (ok . SUMMARY), (unsaved . PATH) or (errors . LINES).  With SHOW,
display it in a window that is not a side window.  Executes no code
block other than those of `design-doc-drawn-languages' and recalculates
no table."
  (let ((path (expand-file-name path)))
    (cond
     ((not (string-suffix-p ".org" path))
      (cons 'errors (list (design-doc--error path "not an .org file"))))
     ((not (file-regular-p path))
      (cons 'errors (list (design-doc--error path "no such file"))))
     (t
      (let ((existing (find-buffer-visiting path)))
        (if (and existing (buffer-modified-p existing))
            (cons 'unsaved path)
          (let* ((enable-local-variables nil)
                 (buffer (or existing (find-file-noselect path))))
            (with-current-buffer buffer
              (unless (verify-visited-file-modtime buffer)
                (revert-buffer t t nil)
                (setq design-doc--refold t))
              (unless (derived-mode-p 'org-mode) (org-mode))
              (let ((errors (design-doc-validate)))
                (if errors
                    (cons 'errors errors)
                  (design-doc--update-derived)
                  (let ((rendered (design-doc--render)))
                    (when (> (car rendered) 0) (setq design-doc--refold t))
                    ;; The tool's own save leaves no backup file beside the document.
                    (when (buffer-modified-p)
                      (let ((make-backup-files nil)) (save-buffer)))
                    (if (cdr rendered)
                        (cons 'errors (cdr rendered))
                      (when design-doc--refold
                        (setq design-doc--refold nil)
                        (design-doc--refold))
                      (when show (design-doc--show buffer))
                      (cons 'ok (design-doc--summary))))))))))))))

;;;; Running code in the sandbox (design-doc-run)

(defun design-doc--sandboxed-p ()
  "Non-nil when a file cannot be created in $HOME, as in the agent sandbox.
The same test as agent-sandbox-probe's."
  (let ((probe (expand-file-name ".design-doc-sandbox-probe" (getenv "HOME"))))
    (condition-case nil
        (progn (write-region "" nil probe nil 'silent)
               (ignore-errors (delete-file probe))
               nil)
      (error t))))

(defconst design-doc--babel-libraries
  '(("elisp" . "emacs-lisp") ("sh" . "shell") ("bash" . "shell") ("zsh" . "shell")
    ("fish" . "shell"))
  "Babel libraries of languages whose library has another name.")

(defun design-doc--load-language (lang)
  "Load ob-LANG on demand; non-nil when Babel can execute LANG."
  (let ((lib (or (cdr (assoc lang design-doc--babel-libraries)) lang))
        (fn (intern (concat "org-babel-execute:" lang))))
    (unless (fboundp fn)
      (require (intern (concat "ob-" lib)) nil t)
      (when (and (equal lib "shell") (not (fboundp fn))
                 (fboundp 'org-babel-shell-initialize))
        (org-babel-shell-initialize)))
    (fboundp fn)))

(defun design-doc--tectonic-check (fragment)
  "Compile FRAGMENT with tectonic; nil, an error line, or `unchecked'."
  (let ((tectonic (executable-find "tectonic")))
    (if (not tectonic) 'unchecked
      (let* ((dir (make-temp-file "design-doc-tex" t))
             (tex (expand-file-name "f.tex" dir)))
        (unwind-protect
            (progn
              (with-temp-file tex
                (insert design-doc-latex-preamble "\\begin{document}\n"
                        fragment "\n\\end{document}\n"))
              (with-temp-buffer
                (unless (zerop (call-process tectonic nil t nil "-p" "--untrusted"
                                             "--chatter" "minimal" "--outdir" dir tex))
                  (goto-char (point-min))
                  (cond ((re-search-forward "^! \\(.*\\)$" nil t)
                         (string-trim (match-string 1)))
                        ((progn (goto-char (point-min))
                                (re-search-forward "^error: \\(.*\\)$" nil t))
                         (string-trim (match-string 1)))
                        (t "tectonic failed")))))
          (delete-directory dir t))))))

(defun design-doc--run (path)
  "Execute the code of the design document at PATH and save it.
Run every block marked :eval yes whose language is not drawn, in
document order, from the document's directory; recalculate the tables;
check the LaTeX fragments.  Return (ok . SUMMARY) or (errors . LINES).
Signal `design-doc-not-sandboxed' outside the sandbox."
  (unless (design-doc--sandboxed-p)
    (signal 'design-doc-not-sandboxed nil))
  (let* ((path (expand-file-name path))
         (enable-local-variables nil)
         (buffer (find-file-noselect path)))
    (with-current-buffer buffer
      (unless (derived-mode-p 'org-mode) (org-mode))
      (let* ((default-directory (design-doc--doc-dir))
             (org-confirm-babel-evaluate nil)
             (errors nil) (ran 0) (fragments 0) (unchecked 0)
             (todo (seq-filter (lambda (b) (and (not (member (plist-get b :language)
                                                            design-doc-drawn-languages))
                                               (equal (plist-get b :eval) "yes")))
                               (design-doc--blocks)))
             (markers (mapcar (lambda (b) (copy-marker (plist-get b :begin))) todo))
             tables)
        ;; Code that writes a figure writes it under img/.
        (when todo (make-directory (expand-file-name "img" default-directory) t))
        (dolist (b todo)
          (when (design-doc--under-img-p (plist-get b :file))
            (make-directory (file-name-directory (design-doc--image b)) t)))
        (cl-loop for b in todo for m in markers do
                 (let ((lang (plist-get b :language))
                       (place (or (plist-get b :name) (design-doc--line m))))
                   (if (not (design-doc--load-language lang))
                       (push (design-doc--error place (format "no Babel support for %s" lang))
                             errors)
                     (let ((err (design-doc--execute-at m t)))
                       (cl-incf ran)
                       (when err (push (design-doc--error place err) errors))))
                   (set-marker m nil)))
        (setq tables (length (org-element-map (org-element-parse-buffer) 'table
                               (lambda (tb) (and (eq (org-element-property :type tb) 'org)
                                                 (org-element-property :tblfm tb)
                                                 tb)))))
        (when (> tables 0)
          (require 'org-table)
          (condition-case err
              (org-table-recalculate-buffer-tables)
            (error (push (design-doc--error "line 1" (concat "table: "
                                                             (error-message-string err)))
                         errors))))
        (dolist (f (org-element-map (org-element-parse-buffer)
                       '(latex-fragment latex-environment)
                     (lambda (f) (cons (org-element-property :begin f)
                                       (design-doc--str (org-element-property :value f))))))
          (cl-incf fragments)
          (let ((result (funcall design-doc-latex-check-function (cdr f))))
            (cond ((eq result 'unchecked) (cl-incf unchecked))
                  (result (push (design-doc--error (design-doc--line (car f))
                                                   (concat "LaTeX: " result))
                                errors)))))
        (when (buffer-modified-p)
          (let ((make-backup-files nil)) (save-buffer)))
        (if errors
            (cons 'errors (nreverse errors))
          (cons 'ok (format "Ran %s, %s, %s"
                            (design-doc--count ran "block")
                            (design-doc--count tables "table")
                            (if (> unchecked 0)
                                (concat (design-doc--count fragments "fragment") " unchecked")
                              (design-doc--count fragments "fragment")))))))))

(defun design-doc-batch-run ()
  "The body of the command design-doc-run, for batch Emacs.
Read the document's path from the command line; print the summary and
exit 0, the error lines and exit 1, or refuse with exit 2 outside the
sandbox."
  (let ((path (pop command-line-args-left))
        (inhibit-message t))
    ;; Org main's font-lock setup needs this in a bare batch Emacs.
    (require 'org-archive nil t)
    (condition-case err
        (if (null path)
            (progn (princ "usage: design-doc-run PATH-TO-DESIGN.ORG\n") (kill-emacs 1))
          (pcase (design-doc--run path)
            (`(ok . ,summary) (princ (concat summary "\n")) (kill-emacs 0))
            (`(errors . ,lines) (princ (concat (string-join lines "\n") "\n"))
             (kill-emacs 1))))
      (design-doc-not-sandboxed
       (princ "design-doc-run: not inside the Claude Code sandbox; the agent runs it\n")
       (kill-emacs 2))
      (error (princ (format "design-doc-run: %s\n" (error-message-string err)))
             (kill-emacs 1)))))

;;;; Commands

(defun design-doc--level-2-under (section-id)
  "The level-2 heading around point whose parent has SECTION-ID, or nil.
Return its position."
  (save-excursion
    (let (found)
      (unless (org-before-first-heading-p)
        (org-back-to-heading t)
        (while (and (not found) (> (org-outline-level) 1))
          (if (and (= (org-outline-level) 2)
                   (save-excursion (org-up-heading-safe)
                                   (equal (org-entry-get (point) "CUSTOM_ID") section-id)))
              (setq found (point))
            (unless (org-up-heading-safe) (goto-char (point-min))))))
      found)))

(defun design-doc--insert-remark (pos text)
  "Insert a remark block holding TEXT at POS; leave point after TEXT."
  (goto-char pos)
  (unless (bolp) (insert "\n"))
  (insert "#+begin_remark\n")
  (let ((p (point)))
    (insert text "\n#+end_remark\n\n")
    (goto-char (+ p (length text)))))

(defun design-doc-remark ()
  "Insert an empty remark block after the element at point, and enter it.
On a heading it goes after the heading's property drawer; with an active
region, after the element that holds the region's end."
  (interactive)
  (let* ((at (if (use-region-p) (max (point-min) (1- (region-end))) (point)))
         (pos (save-excursion
                (goto-char at)
                (if (or (org-at-heading-p)
                        ;; In a heading's drawer or planning line: after them.
                        (memq (org-element-type (org-element-at-point))
                              '(node-property property-drawer planning drawer)))
                    (progn (org-back-to-heading t) (org-end-of-meta-data) (point))
                  (org-element-property :end (org-element-at-point))))))
    (deactivate-mark)
    (design-doc--insert-remark pos "")))

(defun design-doc-decide ()
  "Write a remark that decides the decision at point.
Read an option, the recommended one first, and an optional reason.  On
a decided or moot decision, offer to reopen it."
  (interactive)
  (let ((pos (design-doc--level-2-under "decisions")))
    (unless pos (user-error "Not in a decision"))
    (let* ((d (or (seq-find (lambda (d) (= (plist-get d :begin) pos)) (design-doc--decisions))
                  (user-error "Not in a decision")))
           (id (upcase (or (plist-get d :id) "?")))
           (at (save-excursion (goto-char pos) (org-end-of-meta-data) (point))))
      (if (member (plist-get d :state) '("DECIDED" "MOOT"))
          (when (y-or-n-p (format "%s is %s.  Reopen it? " id
                                  (downcase (plist-get d :state))))
            (let ((reason (read-string "Why reopen: ")))
              (design-doc--insert-remark
               at (if (string-blank-p reason) "Reopen" (concat "Reopen\n" reason)))))
        (let* ((rec (concat (or (plist-get d :recommended) "") ":"))
               (options (mapcar (lambda (o) (format "%s: %s" (plist-get o :letter)
                                                    (plist-get o :name)))
                                (plist-get d :options)))
               (options (append (seq-filter (lambda (o) (string-prefix-p rec o)) options)
                                (seq-remove (lambda (o) (string-prefix-p rec o)) options)))
               (choice (completing-read (format "Decide %s: " id) options nil t nil nil
                                        (car options)))
               (letter (car (split-string choice ":")))
               (reason (read-string "Reason (optional): ")))
          (design-doc--insert-remark
           at (if (string-blank-p reason) (concat "Decide: " letter)
                (format "Decide: %s\n%s" letter reason))))))))

(defun design-doc--relative-path ()
  "The buffer's file relative to its project root, or absolute outside one."
  (let* ((file buffer-file-name)
         (project (and (require 'project nil t)
                       (project-current nil (file-name-directory file)))))
    (if project (file-relative-name file (project-root project)) file)))

(defun design-doc--send (prompt)
  "Send PROMPT through `design-doc-send-function'."
  (unless design-doc-send-function
    (user-error "design-doc-send-function is not set"))
  (funcall design-doc-send-function prompt))

(defun design-doc-send ()
  "Save the document and ask the agent to process its remarks."
  (interactive)
  (unless buffer-file-name (user-error "This buffer visits no file"))
  (unless design-doc-send-function
    (user-error "design-doc-send-function is not set"))
  (let ((n (length (design-doc--remarks))))
    (when (zerop n) (user-error "This document has no remark"))
    (save-buffer)
    (design-doc--send
     (format "Use the design-document skill: process the %s in %s."
             (design-doc--count n "remark") (design-doc--relative-path)))))

(defun design-doc-specify (&optional whole)
  "Ask the agent to write a specification for the proposed feature at point.
With prefix argument WHOLE, or outside a proposed feature once confirmed, ask
for one specification of the whole design instead."
  (interactive "P")
  (unless buffer-file-name (user-error "This buffer visits no file"))
  (let* ((pos (and (not whole) (design-doc--level-2-under "features")))
         (id (and pos (org-entry-get pos "CUSTOM_ID"))))
    (when (and pos (not id)) (user-error "This feature has no CUSTOM_ID"))
    (unless (or pos whole
                (y-or-n-p "Not in a proposed feature.  Specify the whole design? "))
      (user-error "Nothing sent"))
    (design-doc--send
     (if id
         (format "Use the design-document skill: write a specification for %s#%s."
                 (design-doc--relative-path) id)
       (format "Use the design-document skill: write a specification for the whole design in %s."
               (design-doc--relative-path))))))

(defun design-doc-next-open ()
  "Move to the next OPEN decision, wrapping at the end."
  (interactive)
  (let ((re "^\\*\\* OPEN\\_>") (case-fold-search nil) (start (point)))
    (end-of-line)
    (if (or (re-search-forward re nil t)
            (progn (goto-char (point-min)) (re-search-forward re nil t)))
        (beginning-of-line)
      (goto-char start)
      (user-error "No OPEN decision"))))

(defun design-doc--report (lines)
  "Show error LINES in the echo area, or in a buffer when there are several."
  (if (cdr lines)
      (with-current-buffer (get-buffer-create "*design-doc*")
        (let ((inhibit-read-only t))
          (erase-buffer)
          (insert (string-join lines "\n") "\n"))
        (special-mode)
        (display-buffer (current-buffer)))
    (message "%s" (car lines))))

(defun design-doc-render ()
  "Render every diagram of this document anew, ignoring stamps."
  (interactive)
  (let ((result (design-doc--render t)))
    (if (cdr result)
        (design-doc--report (cdr result))
      (message "Rendered %s" (design-doc--count (car result) "block")))))

(defun design-doc-check ()
  "Run the checks of this document and show the errors."
  (interactive)
  (let ((errors (design-doc-validate)))
    (if errors (design-doc--report errors)
      (message "No errors: %s" (design-doc--summary)))))

;;;; Mode

(defvar design-doc-command-map
  (let ((map (make-sparse-keymap)))
    (define-key map "r" #'design-doc-remark)
    (define-key map "d" #'design-doc-decide)
    (define-key map "s" #'design-doc-send)
    (define-key map "f" #'design-doc-specify)
    (define-key map "n" #'design-doc-next-open)
    (define-key map "R" #'design-doc-render)
    (define-key map "c" #'design-doc-check)
    map)
  "Commands of `design-doc-mode', under its prefix.")

(defvar design-doc-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-d") design-doc-command-map)
    map)
  "Keymap of `design-doc-mode'.
C-c C-d shadows `org-deadline', which a design document does not use.")

(defvar-local design-doc--saved-faces nil
  "(LOCAL-P . VALUE) of `org-todo-keyword-faces' before the mode.")

(defvar-local design-doc--saved-modern-faces nil
  "(LOCAL-P . VALUE) of `org-modern-todo-faces' before the mode.")

(defvar org-modern-todo-faces)

(defconst design-doc--modern-faces
  '(("OPEN" :inherit (design-doc-open org-modern-label) :inverse-video t)
    ("DECIDED" :inherit (design-doc-decided org-modern-label) :inverse-video t)
    ("MOOT" :inherit (design-doc-moot org-modern-label) :inverse-video t))
  "Labels of the decision states when org-modern draws keywords.")

(defvar design-doc-mode)

(defvar-local design-doc--remark-timer nil
  "Idle timer that redraws the remark overlays.")

(defun design-doc--remark-overlays ()
  "Draw the remark blocks of the buffer with a face and a bar."
  (remove-overlays (point-min) (point-max) 'design-doc-remark t)
  (save-excursion
    (goto-char (point-min))
    (let ((case-fold-search t)
          (bar (propertize "▌ " 'face 'design-doc-remark-bar)))
      (while (re-search-forward "^[ \t]*#\\+begin_remark\\_>" nil t)
        (let ((beg (line-beginning-position)))
          (when (re-search-forward "^[ \t]*#\\+end_remark\\_>.*$" nil t)
            (let ((ov (make-overlay beg (min (point-max) (1+ (point))))))
              (overlay-put ov 'design-doc-remark t)
              (overlay-put ov 'face 'design-doc-remark)
              (overlay-put ov 'line-prefix bar)
              (overlay-put ov 'wrap-prefix bar)
              (overlay-put ov 'evaporate t)
              ;; The delimiter lines stay quiet.
              (dolist (line (list beg (line-beginning-position)))
                (let ((o (make-overlay line (save-excursion (goto-char line)
                                                            (line-end-position)))))
                  (overlay-put o 'design-doc-remark t)
                  (overlay-put o 'face 'shadow)
                  (overlay-put o 'priority 1)
                  (overlay-put o 'evaporate t))))))))))

(defun design-doc--schedule-remarks (&rest _)
  "Redraw the remark overlays when Emacs is next idle."
  (unless design-doc--remark-timer
    (let ((buffer (current-buffer)))
      (setq design-doc--remark-timer
            (run-with-idle-timer
             0.3 nil
             (lambda ()
               (when (buffer-live-p buffer)
                 (with-current-buffer buffer
                   (setq design-doc--remark-timer nil)
                   (when design-doc-mode (design-doc--remark-overlays))))))))))

(defconst design-doc--keyword-faces
  '(("OPEN" . design-doc-open) ("DECIDED" . design-doc-decided) ("MOOT" . design-doc-moot))
  "Faces of the decision states.")

;;;###autoload
(define-minor-mode design-doc-mode
  "Minor mode for an Org design document (#+DESIGN_DOC:).
Gives the decision states their faces, draws remark blocks, themes
PlantUML and Graphviz, and keeps the decision index and AFFECTS current
on save.

\\{design-doc-mode-map}"
  :lighter " Design"
  :keymap design-doc-mode-map
  (if design-doc-mode
      (progn
        (setq design-doc--saved-faces
              (cons (local-variable-p 'org-todo-keyword-faces) org-todo-keyword-faces))
        (setq-local org-todo-keyword-faces
                    (append design-doc--keyword-faces
                            (seq-remove (lambda (c) (assoc (car c) design-doc--keyword-faces))
                                        org-todo-keyword-faces)))
        ;; Set even before org-modern loads: its defcustom keeps a local value.
        (let ((old (and (boundp 'org-modern-todo-faces) org-modern-todo-faces)))
          (setq design-doc--saved-modern-faces
                (cons (local-variable-p 'org-modern-todo-faces) old))
          (setq-local org-modern-todo-faces (append design-doc--modern-faces old)))
        (design-doc--apply-theme)
        (when (fboundp 'org-display-inline-image--width)
          (advice-add 'org-display-inline-image--width :around #'design-doc--image-width))
        (add-hook 'before-save-hook #'design-doc--before-save nil t)
        ;; Auto-revert follows the agent's edits and drops the folds.
        (add-hook 'after-revert-hook #'design-doc--refold nil t)
        (add-hook 'after-change-functions #'design-doc--schedule-remarks nil t)
        (design-doc--remark-overlays)
        (when (bound-and-true-p font-lock-mode) (font-lock-flush))
        (design-doc--queue-theme-renders))
    (if (car design-doc--saved-faces)
        (setq-local org-todo-keyword-faces (cdr design-doc--saved-faces))
      (kill-local-variable 'org-todo-keyword-faces))
    (setq design-doc--saved-faces nil)
    (when design-doc--saved-modern-faces
      (if (car design-doc--saved-modern-faces)
          (setq-local org-modern-todo-faces (cdr design-doc--saved-modern-faces))
        (kill-local-variable 'org-modern-todo-faces))
      (setq design-doc--saved-modern-faces nil))
    (kill-local-variable 'org-babel-default-header-args:plantuml)
    (kill-local-variable 'org-babel-default-header-args:dot)
    (remove-hook 'before-save-hook #'design-doc--before-save t)
    (remove-hook 'after-revert-hook #'design-doc--refold t)
    (remove-hook 'after-change-functions #'design-doc--schedule-remarks t)
    (when design-doc--remark-timer (cancel-timer design-doc--remark-timer))
    (setq design-doc--remark-timer nil)
    (mapc (lambda (m) (set-marker m nil)) design-doc--queue)
    (setq design-doc--queue nil)
    (remove-overlays (point-min) (point-max) 'design-doc-remark t)
    (when (bound-and-true-p font-lock-mode) (font-lock-flush))))

;;;###autoload
(defun design-doc-maybe-enable ()
  "Turn on `design-doc-mode' when the buffer has a #+DESIGN_DOC: keyword.
For `org-mode-hook'."
  (when (save-excursion
          (goto-char (point-min))
          (let ((case-fold-search t)
                (bound (save-excursion (if (re-search-forward "^\\*+ " nil t)
                                           (point) (point-max)))))
            (re-search-forward "^#\\+DESIGN_DOC:" bound t)))
    (design-doc-mode 1)))

(provide 'design-doc)
;;; design-doc.el ends here
