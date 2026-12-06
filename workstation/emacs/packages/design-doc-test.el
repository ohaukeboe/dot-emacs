;;; design-doc-test.el --- ERT suite for design-doc.el  -*- lexical-binding: t -*-

;;; Commentary:

;; Run with `nix build .#test-design-doc -L' (tests/design-doc.nix), or
;; locally with
;;
;;   emacs -batch -L . -l design-doc-test.el -f ert-run-tests-batch-and-exit
;;
;; Babel executors are stubbed: a stub records its language, writes the
;; block's :file and returns nil, or signals.  Covered: parsing, every rule
;; of the document format, the header-argument limit, which blocks each
;; side executes, the batch run, stamps, the decision index and AFFECTS,
;; remarks and the prompts that are sent.  Real mmdc and PlantUML output,
;; the theme and the look are left to the feature's quickstart.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'org)
(require 'project)
(require 'design-doc)

(defconst design-doc-test--dir
  (file-name-directory (or load-file-name buffer-file-name))
  "The directory of this suite, where template.org and features.org are copied.")

(defconst design-doc-test--valid "#+TITLE: Reading collector
#+DATE: [2026-12-05]
#+DESIGN_DOC: 1
#+TODO: OPEN | DECIDED MOOT
#+PROPERTY: header-args :eval no
#+PROPERTY: header-args:mermaid :eval yes
#+PROPERTY: header-args:plantuml :eval yes
#+PROPERTY: header-args:dot :eval yes
#+PROPERTY: header-args:html :eval yes

* Brief
:PROPERTIES:
:CUSTOM_ID: brief
:VISIBILITY: folded
:END:
#+begin_quote
Collect readings.
#+end_quote

* Goal and scope
:PROPERTIES:
:CUSTOM_ID: goal
:END:
Collect readings from devices.

* Decisions at a glance
:PROPERTIES:
:CUSTOM_ID: index
:END:
#+BEGIN: design-decisions
#+END:

* Overview
:PROPERTIES:
:CUSTOM_ID: overview
:ASSUMES: d1=B
:END:
Assumes [[#d1][D1]]: B.

#+name: overview
#+begin_src mermaid :file img/overview.svg :width 640
flowchart LR
  device --> collector
#+end_src

* Decisions
:PROPERTIES:
:CUSTOM_ID: decisions
:END:
** OPEN D1 Where are readings stored?
:PROPERTIES:
:CUSTOM_ID: d1
:RECOMMENDED: B
:END:
Readings must be kept.
*** A: One file per device
Simple.
*** B: An embedded database
Queries.
*** Comparison
| criterion | A | B |
|-----------+---+---|
| queries   | - | + |
*** Recommendation
B, for queries.

* Assumptions
:PROPERTIES:
:CUSTOM_ID: assumptions
:END:
Devices are online.

* Proposed features
:PROPERTIES:
:CUSTOM_ID: features
:END:
** F1 Collector
:PROPERTIES:
:CUSTOM_ID: f1
:ASSUMES: d1=B
:END:
Collects readings; assumes [[#d1][D1]]: B.

* Sources
:PROPERTIES:
:CUSTOM_ID: sources
:END:
None yet.
"
  "A design document that passes every rule.")

(defconst design-doc-test--sample-head "#+TITLE: Features
#+DESIGN_DOC: sample
#+TODO: OPEN | DECIDED MOOT
#+PROPERTY: header-args :eval no
#+PROPERTY: header-args:mermaid :eval yes
#+PROPERTY: header-args:plantuml :eval yes
#+PROPERTY: header-args:dot :eval yes
#+PROPERTY: header-args:html :eval yes
"
  "The head of a sample document.")

(defun design-doc-test--sub (old new &optional text)
  "TEXT (the valid document by default) with OLD replaced by NEW once."
  (let ((text (or text design-doc-test--valid)))
    (unless (string-search old text) (error "Fixture has no %S" old))
    (let ((i (string-search old text)))
      (concat (substring text 0 i) new (substring text (+ i (length old)))))))

(defun design-doc-test--before (anchor insert &optional text)
  "TEXT with INSERT placed before ANCHOR."
  (design-doc-test--sub anchor (concat insert anchor) text))

(defun design-doc-test--line-of (text needle)
  "The line number of the first NEEDLE in TEXT."
  (1+ (cl-count ?\n (substring text 0 (string-search needle text)))))

(defmacro design-doc-test--in (text &rest body)
  "Run BODY in an Org buffer holding TEXT."
  (declare (indent 1))
  `(with-temp-buffer
     (insert ,text)
     (let ((org-mode-hook nil)) (org-mode))
     (goto-char (point-min))
     ,@body))

(defun design-doc-test--errors (text)
  "The error lines of TEXT."
  (design-doc-test--in text (design-doc-validate)))

(defmacro design-doc-test--with-file (text &rest body)
  "Run BODY visiting a design.org holding TEXT in a fresh directory.
`dir' is the directory and `file' the file's path."
  (declare (indent 1))
  `(let* ((dir (file-name-as-directory (make-temp-file "design-doc-test" t)))
          (file (expand-file-name "design.org" dir))
          (design-doc-stamp-directory (expand-file-name "stamps/" dir))
          (org-mode-hook nil))
     (ignore file)
     (with-temp-file file (insert ,text))
     (unwind-protect
         (let ((enable-local-variables nil))
           (with-current-buffer (find-file-noselect file)
             ,@body))
       (let ((buf (find-buffer-visiting file)))
         (when buf (with-current-buffer buf (set-buffer-modified-p nil)) (kill-buffer buf)))
       (delete-directory dir t))))

(defvar design-doc-test--calls nil "Languages the stubs executed, newest first.")
(defvar org-babel-default-header-args:mermaid)
(defvar org-babel-default-header-args:plantuml)
(defvar org-babel-default-header-args:dot)
(defvar design-doc-test--fail nil "Name of a block whose stub signals.")

(defun design-doc-test--stub (lang)
  "A Babel executor for LANG that records and writes the :file."
  (lambda (body params)
    (push lang design-doc-test--calls)
    (when (and design-doc-test--fail (string-search design-doc-test--fail body))
      (error "Parse error on line 3:\nmore"))
    (let ((file (cdr (assq :file params))))
      (if file (progn (write-region body nil file nil 'silent) nil)
        "page"))))

(defmacro design-doc-test--stubbed (&rest body)
  "Run BODY with stub executors for the drawn languages and python."
  (declare (indent 0))
  `(let ((design-doc-test--calls nil)
         ;; What ob-mermaid, ob-plantuml and ob-dot set: their results are files.
         (org-babel-default-header-args:mermaid '((:results . "file") (:exports . "results")))
         (org-babel-default-header-args:plantuml '((:results . "file") (:exports . "results")))
         (org-babel-default-header-args:dot '((:results . "file") (:exports . "results"))))
     (cl-letf (((symbol-function 'org-babel-execute:mermaid) (design-doc-test--stub "mermaid"))
               ((symbol-function 'org-babel-execute:plantuml) (design-doc-test--stub "plantuml"))
               ((symbol-function 'org-babel-execute:dot) (design-doc-test--stub "dot"))
               ((symbol-function 'org-babel-execute:html) (design-doc-test--stub "html"))
               ((symbol-function 'org-babel-execute:python) (design-doc-test--stub "python")))
       ,@body)))

;;;; Setup

(ert-deftest design-doc-test-loads ()
  "The package loads and provides itself."
  (should (featurep 'design-doc))
  (should (fboundp 'design-doc-open)))

(ert-deftest design-doc-test-constants-are-not-options ()
  "What Emacs executes cannot be widened by customization."
  (should-not (custom-variable-p 'design-doc-drawn-languages))
  (should-not (custom-variable-p 'design-doc-drawn-header-args))
  (should (equal design-doc-drawn-languages '("mermaid" "plantuml" "dot" "html")))
  (should (custom-variable-p 'design-doc-max-table-width))
  (should (= design-doc-max-table-width 90))
  (should (= design-doc-fold-lines 40)))

;;;; Parser

(ert-deftest design-doc-test-parse-sections ()
  "Top-level headings come back with id, position and ASSUMES."
  (design-doc-test--in design-doc-test--valid
    (let ((sections (design-doc--sections)))
      (should (equal (mapcar (lambda (s) (plist-get s :id)) sections)
                     '("brief" "goal" "index" "overview" "decisions" "assumptions"
                       "features" "sources")))
      (let ((overview (nth 3 sections)))
        (should (equal (plist-get overview :assumes) '(("d1" . "B"))))
        (should (= (plist-get overview :line)
                   (design-doc-test--line-of design-doc-test--valid "* Overview")))))))

(ert-deftest design-doc-test-parse-pairs ()
  "ASSUMES and DEPENDS are space-separated dN=X or dN."
  (should (equal (design-doc--pairs "d1=B D3=a d4")
                 '(("d1" . "B") ("d3" . "A") ("d4")))))

(ert-deftest design-doc-test-parse-decisions ()
  "Decisions come back with state, properties, options and parts."
  (design-doc-test--in design-doc-test--valid
    (let ((d (car (design-doc--decisions))))
      (should (equal (plist-get d :id) "d1"))
      (should (equal (plist-get d :state) "OPEN"))
      (should (equal (plist-get d :recommended) "B"))
      (should (equal (mapcar (lambda (o) (plist-get o :letter)) (plist-get d :options))
                     '("A" "B")))
      (should (equal (plist-get (cadr (plist-get d :options)) :name) "An embedded database"))
      (should (eq (plist-get d :comparison) 'table))
      (should (plist-get d :recommendation))
      (should-not (plist-get d :outcome))
      (should-not (plist-get d :chosen)))))

(ert-deftest design-doc-test-parse-blocks ()
  "Blocks come back with language, name, merged header arguments and line."
  (design-doc-test--in (design-doc-test--before
                        "* Decisions\n"
                        "#+HEADER: :var x=1\n#+begin_src python :results output\nprint(1)\n#+end_src\n\n")
    (let* ((blocks (design-doc--blocks))
           (m (car blocks)) (p (cadr blocks)))
      (should (equal (plist-get m :language) "mermaid"))
      (should (equal (plist-get m :name) "overview"))
      (should (equal (plist-get m :eval) "yes"))
      (should (equal (plist-get m :file) "img/overview.svg"))
      (should (= (plist-get m :line)
                 (design-doc-test--line-of design-doc-test--valid "#+begin_src mermaid")))
      (should (equal (plist-get p :eval) "no"))
      (should (assq :var (plist-get p :own)))
      (should (assq :results (plist-get p :own))))))

(ert-deftest design-doc-test-parse-remarks ()
  "Remark blocks come back with their position and first line."
  (design-doc-test--in (design-doc-test--sub
                        "Collect readings from devices.\n"
                        "Collect readings from devices.\n\n#+begin_remark\n\nWhy only devices?\nMore.\n#+end_remark\n")
    (let ((r (design-doc--remarks)))
      (should (= (length r) 1))
      (should (equal (plist-get (car r) :first-line) "Why only devices?")))))

(ert-deftest design-doc-test-place ()
  "A place is a CUSTOM_ID, a block name, or line N."
  (should (equal (design-doc--error "d2" "bad") "d2: bad"))
  (design-doc-test--in design-doc-test--valid
    (let ((tree (org-element-parse-buffer)))
      (should (equal (design-doc--place (car (org-element-map tree 'src-block #'identity)))
                     "overview"))
      (should (equal (design-doc--place (car (org-element-map tree 'table #'identity)))
                     "d1"))
      (should (equal (design-doc--place (car (design-doc--top-headlines tree))) "brief")))))

;;;; File, section and text rules (F1-F5, T1, T3)

(ert-deftest design-doc-test-valid-passes ()
  "The valid fixture has no error."
  (should-not (design-doc-test--errors design-doc-test--valid)))

(ert-deftest design-doc-test-f1-keywords ()
  "F1: title, marker, TODO line and header-args properties are present."
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub "#+TITLE: Reading collector\n" ""))
                 '("line 1: #+TITLE: is missing")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub "#+PROPERTY: header-args:dot :eval yes\n" ""))
                 '("line 1: #+PROPERTY: header-args:dot :eval yes is missing")))
  (should (member "line 1: #+TODO: OPEN | DECIDED MOOT is missing"
                  (design-doc-test--errors
                   (design-doc-test--sub "#+TODO: OPEN | DECIDED MOOT\n" ""))))
  (should (member "line 1: #+DESIGN_DOC: must be 1 or sample"
                  (design-doc-test--errors
                   (design-doc-test--sub "#+DESIGN_DOC: 1\n" "#+DESIGN_DOC: 2\n")))))

(ert-deftest design-doc-test-f2-sections ()
  "F2: required sections, once each, in order; the brief folded."
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub "* Sources\n:PROPERTIES:\n:CUSTOM_ID: sources\n:END:\nNone yet.\n" ""))
                 '("line 1: required section sources is missing")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--before "* Assumptions\n"
                                           "* Data\n:PROPERTIES:\n:CUSTOM_ID: data\n:END:\nShapes.\n\n"))
                 '("data: section is out of order; it belongs before decisions")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--before "* Assumptions\n"
                                           "* More\n:PROPERTIES:\n:CUSTOM_ID: goal\n:END:\nMore.\n\n"))
                 '("goal: section appears more than once")))
  (should (equal (design-doc-test--errors (design-doc-test--sub ":VISIBILITY: folded\n" ""))
                 '("brief: needs :VISIBILITY: folded")))
  (let ((text (design-doc-test--before "* Sources\n" "* Extra\nText.\n\n")))
    (should (equal (design-doc-test--errors text)
                   (list (format "line %d: top-level heading \"Extra\" is not a section of a design document"
                                 (design-doc-test--line-of text "* Extra")))))))

(ert-deftest design-doc-test-f3-empty-section ()
  "F3: a section heading without content is an error."
  (should (equal (design-doc-test--errors
                  (design-doc-test--before "* Assumptions\n"
                                           "* Risks\n:PROPERTIES:\n:CUSTOM_ID: risks\n:END:\n\n"))
                 '("risks: section is empty; write it or leave it out"))))

(ert-deftest design-doc-test-f4-no-local-variables-or-includes ()
  "F4: no file-local variables, #+BIND, #+SETUPFILE or #+INCLUDE."
  (let ((text (design-doc-test--sub "#+DATE: [2026-12-05]\n"
                                    "#+DATE: [2026-12-05]\n#+SETUPFILE: other.org\n")))
    (should (equal (design-doc-test--errors text)
                   (list (format "line %d: #+SETUPFILE: is not allowed"
                                 (design-doc-test--line-of text "#+SETUPFILE"))))))
  (let ((text (concat design-doc-test--valid "\n# Local Variables:\n# eval: (ignore)\n# End:\n")))
    (should (equal (design-doc-test--errors text)
                   (list (format "line %d: file-local variables are not allowed"
                                 (design-doc-test--line-of text "# Local Variables")))))))

(ert-deftest design-doc-test-f5-image-links-stay-inside ()
  "F5: a file: link to an image points inside the document's directory."
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub "Collect readings from devices.\n"
                                        "Collect readings from devices.\n[[file:../x.png]]\n"))
                 '("goal: image link file:../x.png points outside the document's directory")))
  (should-not (design-doc-test--errors
               (design-doc-test--sub "Collect readings from devices.\n"
                                     "Collect readings from devices.\n[[file:img/x.png]]\n"))))

(ert-deftest design-doc-test-t1-table-width ()
  "T1: no table row is wider than 90 columns."
  (let ((row (concat "| " (make-string 100 ?x) " |")))
    (should (equal (design-doc-test--errors
                    (design-doc-test--sub "Collect readings from devices.\n"
                                          (concat "Collect readings from devices.\n\n" row "\n")))
                   '("goal: table row is 104 columns wide (limit 90)")))))

(ert-deftest design-doc-test-t3-footnotes ()
  "T3: every footnote reference has a definition."
  (let ((text (design-doc-test--sub "None yet.\n" "None yet.[fn:1] And[fn:2].\n\n[fn:2] Defined.\n")))
    (should (equal (design-doc-test--errors text)
                   (list (format "line %d: footnote [fn:1] has no definition"
                                 (design-doc-test--line-of text "None yet.")))))))

(ert-deftest design-doc-test-sample-skips-section-rules ()
  "A sample passes without sections, and still fails the table rule."
  (should-not (design-doc-test--errors
               (concat design-doc-test--sample-head "\n* Mermaid\nA flowchart.\n")))
  (should (equal (design-doc-test--errors
                  (concat design-doc-test--sample-head "\n* Tables\n| "
                          (make-string 100 ?x) " |\n"))
                 '("line 11: table row is 104 columns wide (limit 90)"))))

(ert-deftest design-doc-test-settings-drawer ()
  "Settings folded into a :SETTINGS: drawer below the title still count."
  (let ((text (design-doc-test--sub
               "#+DATE: [2026-12-05]\n" ":SETTINGS:\n#+DATE: [2026-12-05]\n"
               (design-doc-test--sub "#+PROPERTY: header-args:html :eval yes\n"
                                     "#+PROPERTY: header-args:html :eval yes\n:END:\n"))))
    (should-not (design-doc-test--errors text))
    (design-doc-test--in text
      (design-doc-maybe-enable)
      (should design-doc-mode)
      (should (equal (plist-get (car (design-doc--blocks)) :eval) "yes")))))

;;;; Block and table rules (B1-B3, B5-B7, T2)

(defun design-doc-test--with-block (block)
  "The valid document with BLOCK added to the goal section."
  (design-doc-test--sub "Collect readings from devices.\n"
                        (concat "Collect readings from devices.\n\n" block "\n")))

(ert-deftest design-doc-test-b1-names-and-files ()
  "B1: a diagram block has a #+name: and :file img/<name>.svg; names are unique."
  (let ((text (design-doc-test--sub "#+name: overview\n" "")))
    (should (equal (design-doc-test--errors text)
                   (list (format "line %d: mermaid block has no #+name:"
                                 (design-doc-test--line-of text "#+begin_src mermaid"))))))
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub ":file img/overview.svg" ":file ../overview.svg"))
                 '("overview: :file must be img/overview.svg")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub ":file img/overview.svg" ":file img/../../x.svg"))
                 '("overview: :file must be img/overview.svg")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--before "* Decisions\n"
                                           "#+name: overview\n#+begin_src dot :file img/overview.svg\ndigraph { a -> b }\n#+end_src\n\n"))
                 '("overview: #+name: is used by more than one block"))))

(ert-deftest design-doc-test-b2-header-arguments ()
  "B2: :cmdline, :var and :dir are refused on every drawn language."
  (dolist (lang '("mermaid" "plantuml" "dot"))
    (dolist (arg '(":cmdline -p x.json" ":var x=1" ":dir /tmp"))
      (let ((text (design-doc-test--with-block
                   (format "#+name: g\n#+begin_src %s :file img/g.svg %s\nx\n#+end_src\n" lang arg))))
        (should (equal (design-doc-test--errors text)
                       (list (format "g: header argument %s is not allowed on a %s block"
                                     (car (split-string arg)) lang)))))))
  (let ((text (design-doc-test--with-block "#+begin_src html :cmdline x\n<p>x</p>\n#+end_src\n")))
    (should (equal (design-doc-test--errors text)
                   (list (format "line %d: header argument :cmdline is not allowed on a html block"
                                 (design-doc-test--line-of text "#+begin_src html"))))))
  ;; :font-size is Mermaid's only.
  (should-not (design-doc-test--errors (design-doc-test--sub ":width 640" ":width 640 :font-size 14")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--with-block
                   "#+name: p\n#+begin_src plantuml :file img/p.svg :font-size 14\nA -> B\n#+end_src\n"))
                 '("p: header argument :font-size is not allowed on a plantuml block"))))

(ert-deftest design-doc-test-b2-header-lines-and-properties ()
  "B2: a #+HEADER: line or a header-args property cannot add an argument."
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub "#+name: overview\n" "#+name: overview\n#+HEADER: :dir /tmp\n"))
                 '("overview: header argument :dir is not allowed on a mermaid block")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub ":ASSUMES: d1=B\n:END:\nAssumes"
                                        ":ASSUMES: d1=B\n:header-args:mermaid: :cmdline -p x.json\n:END:\nAssumes"))
                 '("overview: header argument :cmdline is not allowed on a mermaid block"))))

(ert-deftest design-doc-test-b3-no-local-files-in-diagrams ()
  "B3: PlantUML !include, !import and remote themes; dot image attributes."
  (dolist (case '(("!include /etc/passwd" . "p: !include is not allowed in PlantUML source")
                  ("!import lib" . "p: !import is not allowed in PlantUML source")
                  ("!theme x from https://example.com" .
                   "p: a remote !theme is not allowed in PlantUML source")))
    (should (equal (design-doc-test--errors
                    (design-doc-test--with-block
                     (format "#+name: p\n#+begin_src plantuml :file img/p.svg\n%s\nA -> B\n#+end_src\n"
                             (car case))))
                   (list (cdr case)))))
  (dolist (attr '("image" "imagepath"))
    (should (equal (design-doc-test--errors
                    (design-doc-test--with-block
                     (format "#+name: g\n#+begin_src dot :file img/g.svg\ndigraph { a [%s=\"/etc/x.png\"] }\n#+end_src\n"
                             attr)))
                   (list (format "g: the %s attribute is not allowed in dot source" attr))))))

(ert-deftest design-doc-test-b5-long-blocks-fold ()
  "B5: a block longer than 40 lines needs :fold yes."
  (let* ((body (mapconcat (lambda (i) (format "let x%d = %d;" i i)) (number-sequence 1 41) "\n"))
         (text (design-doc-test--with-block (format "#+begin_src rust\n%s\n#+end_src\n" body))))
    (should (equal (design-doc-test--errors text)
                   (list (format "line %d: block has 41 lines; more than 40 needs :fold yes"
                                 (design-doc-test--line-of text "#+begin_src rust")))))
    (should-not (design-doc-test--errors
                 (design-doc-test--with-block (format "#+begin_src rust :fold yes\n%s\n#+end_src\n" body))))))

(ert-deftest design-doc-test-b6-executed-code-has-a-result ()
  "B6: code marked :eval yes has a result; its arguments are not limited."
  (should (equal (design-doc-test--errors
                  (design-doc-test--with-block
                   "#+name: volume\n#+begin_src python :eval yes :results output\nprint(3)\n#+end_src\n"))
                 '("volume: :eval yes but no result; run design-doc-run first")))
  (should-not (design-doc-test--errors
               (design-doc-test--with-block
                "#+name: volume\n#+begin_src python :eval yes :var x=1 :dir /tmp :results output\nprint(x)\n#+end_src\n\n#+RESULTS: volume\n: 1\n")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--with-block
                   "#+name: plot\n#+begin_src python :eval yes :file ../plot.png\nx\n#+end_src\n\n#+RESULTS: plot\n[[file:img/plot.png]]\n"))
                 '("plot: :file must be under img/"))))

(ert-deftest design-doc-test-b7-unmarked-code-is-not-checked-for-results ()
  "B7: code without :eval yes needs no result."
  (should-not (design-doc-test--errors
               (design-doc-test--with-block "#+begin_src python\nprint(3)\n#+end_src\n"))))

(ert-deftest design-doc-test-t2-error-cells ()
  "T2: no table cell holds #ERROR."
  (should (equal (design-doc-test--errors
                  (design-doc-test--with-block "| a | #ERROR |\n#+TBLFM: $2='(error \"x\")\n"))
                 '("goal: table cell holds #ERROR"))))

;;;; Decision rules (D1-D7) and features (P1)

(defconst design-doc-test--d2 "** OPEN D2 How are devices found?
:PROPERTIES:
:CUSTOM_ID: d2
:RECOMMENDED: A
:END:
Devices must be found.
*** A: A static list
List.
*** B: Discovery
Mdns.
*** Comparison
| criterion | A | B |
|-----------+---+---|
| effort    | + | - |
*** Recommendation
A.

"
  "A second valid decision, to be inserted before Assumptions.")

(defun design-doc-test--with-d2 (&optional d2 text)
  "TEXT with decision D2 (the default second decision) added."
  (design-doc-test--before "* Assumptions\n" (or d2 design-doc-test--d2) text))

(defun design-doc-test--d2-sub (old new)
  "The document with the second decision, OLD replaced by NEW in it."
  (design-doc-test--with-d2 (design-doc-test--sub old new design-doc-test--d2)))

(ert-deftest design-doc-test-d1-identity ()
  "D1: a state, a CUSTOM_ID dN and the title prefix DN."
  (should-not (design-doc-test--errors (design-doc-test--with-d2)))
  (should (equal (design-doc-test--errors (design-doc-test--d2-sub "** OPEN D2" "** D2"))
                 '("d2: decision has no state (OPEN, DECIDED or MOOT)")))
  (should (equal (design-doc-test--errors (design-doc-test--d2-sub "** OPEN D2" "** OPEN D3"))
                 '("d2: title must start with D2")))
  (should (equal (design-doc-test--errors (design-doc-test--d2-sub ":CUSTOM_ID: d2" ":CUSTOM_ID: d1"))
                 '("d1: CUSTOM_ID is used by more than one decision"))))

(ert-deftest design-doc-test-d2-open-decisions ()
  "D2: two options, a comparison table, a recommendation, RECOMMENDED."
  (should (equal (design-doc-test--errors (design-doc-test--d2-sub "*** B: Discovery\nMdns.\n" ""))
                 '("d2: OPEN decision has one option; it needs at least two")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--d2-sub "*** Comparison\n| criterion | A | B |\n|-----------+---+---|\n| effort    | + | - |\n" ""))
                 '("d2: OPEN decision has no Comparison")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--d2-sub "| criterion | A | B |\n|-----------+---+---|\n| effort    | + | - |\n"
                                           "A is less work.\n"))
                 '("d2: Comparison has no table")))
  (should (equal (design-doc-test--errors (design-doc-test--d2-sub "*** Recommendation\nA.\n" ""))
                 '("d2: OPEN decision has no Recommendation")))
  (should (equal (design-doc-test--errors (design-doc-test--d2-sub ":RECOMMENDED: A" ":RECOMMENDED: C"))
                 '("d2: RECOMMENDED names no option (A, B) and is not none")))
  (should-not (design-doc-test--errors (design-doc-test--d2-sub ":RECOMMENDED: A" ":RECOMMENDED: none"))))

(defconst design-doc-test--d2-decided "** DECIDED D2 How are devices found?
:PROPERTIES:
:CUSTOM_ID: d2
:CHOSEN: A
:DECIDED: [2026-12-05 Sat]
:END:
Devices must be found.
*** A: A static list
List.
*** B: Discovery
:PROPERTIES:
:VISIBILITY: folded
:END:
Mdns.
*** Outcome
A, as the list is short.

"
  "A valid decided decision.")

(ert-deftest design-doc-test-d3-decided-decisions ()
  "D3: CHOSEN, a DECIDED timestamp, an Outcome, the other options folded."
  (cl-flet ((errs (old new)
              (design-doc-test--errors
               (design-doc-test--with-d2 (design-doc-test--sub old new design-doc-test--d2-decided)))))
    (should-not (design-doc-test--errors (design-doc-test--with-d2 design-doc-test--d2-decided)))
    (should (equal (errs ":CHOSEN: A\n" "")
                   '("d2: DECIDED decision needs CHOSEN naming an option"
                     "d2: option A is not chosen and needs :VISIBILITY: folded")))
    (should (equal (errs ":DECIDED: [2026-12-05 Sat]\n" "")
                   '("d2: DECIDED decision needs a DECIDED timestamp")))
    (should (equal (errs "*** Outcome\nA, as the list is short.\n" "")
                   '("d2: DECIDED decision has no Outcome")))
    (should (equal (errs ":PROPERTIES:\n:VISIBILITY: folded\n:END:\nMdns." "Mdns.")
                   '("d2: option B is not chosen and needs :VISIBILITY: folded")))))

(ert-deftest design-doc-test-d4-moot-decisions ()
  "D4: a MOOT decision has an Outcome."
  (let ((moot (design-doc-test--sub "** OPEN D2" "** MOOT D2" design-doc-test--d2)))
    (should (equal (design-doc-test--errors (design-doc-test--with-d2 moot))
                   '("d2: MOOT decision has no Outcome")))
    (should-not (design-doc-test--errors
                 (design-doc-test--with-d2 (concat moot "*** Outcome\nMoot after D1.\n\n"))))))

(ert-deftest design-doc-test-d5-dependencies ()
  "D5: DEPENDS names existing decisions and options, without a cycle."
  (cl-flet ((with-depends (value)
              (design-doc-test--errors
               (design-doc-test--d2-sub ":RECOMMENDED: A\n" (format ":RECOMMENDED: A\n:DEPENDS: %s\n" value)))))
    (should-not (with-depends "d1=B"))
    (should (equal (with-depends "d9") '("d2: depends on d9, which does not exist")))
    (should (equal (with-depends "d1=C") '("d2: depends on d1=C, but D1 has no option C")))
    (should (equal (with-depends "d2") '("d2: dependencies form a cycle: d2 d2"))))
  (let ((text (design-doc-test--sub
               ":RECOMMENDED: B\n" ":RECOMMENDED: B\n:DEPENDS: d2\n"
               (design-doc-test--d2-sub ":RECOMMENDED: A\n" ":RECOMMENDED: A\n:DEPENDS: d1\n"))))
    (should (equal (design-doc-test--errors text)
                   '("d1: dependencies form a cycle: d1 d2 d1"
                     "d2: dependencies form a cycle: d2 d1 d2")))))

(ert-deftest design-doc-test-d6-assumptions-agree ()
  "D6: ASSUMES agrees with the decision's recommendation or choice."
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub ":ASSUMES: d1=B\n:END:\nAssumes" ":ASSUMES: d1=A\n:END:\nAssumes"))
                 '("overview: assumes d1=A but D1 recommends B")))
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub ":ASSUMES: d1=B\n:END:\nAssumes" ":ASSUMES: d1=C\n:END:\nAssumes"))
                 '("overview: assumes d1=C, but D1 has no option C")))
  (let ((decided (design-doc-test--with-d2 design-doc-test--d2-decided)))
    (should (equal (design-doc-test--errors
                    (design-doc-test--sub ":ASSUMES: d1=B\n:END:\nAssumes [[#d1][D1]]: B."
                                          ":ASSUMES: d1=B d2=B\n:END:\nAssumes [[#d1][D1]]: B, [[#d2][D2]]: B."
                                          decided))
                   '("overview: assumes d2=B but D2 chose A"))))
  (let ((moot (design-doc-test--with-d2
               (concat (design-doc-test--sub "** OPEN D2" "** MOOT D2" design-doc-test--d2)
                       "*** Outcome\nMoot.\n\n"))))
    (should (equal (design-doc-test--errors
                    (design-doc-test--sub ":ASSUMES: d1=B\n:END:\nAssumes [[#d1][D1]]: B."
                                          ":ASSUMES: d1=B d2=A\n:END:\nAssumes [[#d1][D1]]: B, [[#d2][D2]]: A."
                                          moot))
                   '("overview: assumes d2, which is MOOT"))))
  ;; Also on a proposed feature.
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub ":CUSTOM_ID: f1\n:ASSUMES: d1=B" ":CUSTOM_ID: f1\n:ASSUMES: d1=A"))
                 '("f1: assumes d1=A but D1 recommends B"))))

(ert-deftest design-doc-test-d7-assumptions-link ()
  "D7: a section with ASSUMES links each decision it names."
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub "Assumes [[#d1][D1]]: B.\n" "Assumes D1: B.\n"))
                 '("overview: assumes d1 but has no link [[#d1]]"))))

(ert-deftest design-doc-test-p1-features ()
  "P1: a proposed feature has a unique CUSTOM_ID fN and a body."
  (should (equal (design-doc-test--errors
                  (design-doc-test--sub ":ASSUMES: d1=B\n:END:\nCollects readings; assumes [[#d1][D1]]: B.\n"
                                        ":END:\n"))
                 '("f1: proposed feature has no body")))
  (let ((text (design-doc-test--sub ":CUSTOM_ID: f1\n" ":CUSTOM_ID: collector\n")))
    (should (equal (design-doc-test--errors text)
                   (list (format "line %d: proposed feature needs a CUSTOM_ID fN"
                                 (design-doc-test--line-of text "** F1 Collector"))))))
  (should (equal (design-doc-test--errors
                  (design-doc-test--before "* Sources\n"
                                           "** F2 Viewer\n:PROPERTIES:\n:CUSTOM_ID: f1\n:END:\nShows them.\n\n"))
                 '("f1: CUSTOM_ID is used by more than one feature"))))

;;;; The decision index and AFFECTS

(ert-deftest design-doc-test-index-block ()
  "The index lists the decisions, OPEN first by dependents, with links."
  (let ((text (design-doc-test--with-d2
               (design-doc-test--sub ":RECOMMENDED: A\n" ":RECOMMENDED: A\n:DEPENDS: d1=B\n"
                                     design-doc-test--d2))))
    (design-doc-test--in text
      (design-doc--update-derived)
      (let ((text (buffer-string)))
        (should (string-search "#+BEGIN: design-decisions\nStatus: draft, 2 open of 2\n\n| id" text))
        (should (string-match-p "| \\[\\[#d1\\]\\[D1\\]\\] +| Where are readings stored\\? +| OPEN +| B +| +|" text))
        (should (string-match-p "| \\[\\[#d2\\]\\[D2\\]\\] +| How are devices found\\? +| OPEN +| A +| D1=B +|" text))
        ;; Aligned as Org aligns it, so Org's own alignment changes nothing.
        (let ((table (progn (string-match "^| id[^\0]*?#\\+END:" text)
                            (string-remove-suffix "#+END:" (match-string 0 text)))))
          (should (equal (design-doc--align-table table) table))))
      (should (equal (org-entry-get (save-excursion (re-search-forward "^\\*\\* OPEN D1")) "AFFECTS")
                     "d2"))
      ;; A second run changes nothing.
      (let ((before (buffer-string)))
        (design-doc--update-derived)
        (should (equal before (buffer-string))))
      ;; And the result passes the rules.
      (should-not (design-doc-validate)))))

(ert-deftest design-doc-test-index-settled-and-ordered ()
  "Settled when nothing is OPEN; DECIDED rows show the chosen option."
  (design-doc-test--in (design-doc-test--with-d2 design-doc-test--d2-decided)
    (should (string-search "Status: draft, 1 open of 2\n"
                           (design-doc--index-text (design-doc--decisions))))
    (should (string-match-p "| \\[\\[#d2\\]\\[D2\\]\\] | How are devices found\\? *| DECIDED | A "
                            (design-doc--index-text (design-doc--decisions)))))
  (let ((settled (list (list :id "d1" :state "DECIDED" :chosen "B" :title "D1 Store"))))
    (should (string-prefix-p "Status: settled\n" (design-doc--index-text settled)))))

(ert-deftest design-doc-test-index-truncates-long-titles ()
  "Index rows stay within 90 columns; long titles end in an ellipsis."
  (let* ((title (concat "D1 " (make-string 120 ?w)))
         (text (design-doc--index-text
                (list (list :id "d1" :state "OPEN" :recommended "B" :title title)))))
    (should (string-search "…" text))
    (dolist (line (split-string text "\n"))
      (should (<= (string-width line) 90)))))

(ert-deftest design-doc-test-affects-removed ()
  "AFFECTS is removed when nothing depends on a decision any more."
  (design-doc-test--in (design-doc-test--sub ":RECOMMENDED: B\n" ":RECOMMENDED: B\n:AFFECTS: d7\n")
    (design-doc--update-derived)
    (should-not (string-search ":AFFECTS:" (buffer-string)))))

;;;; Theming

(ert-deftest design-doc-test-theme-arguments ()
  "PlantUML and Graphviz get the theme's colours on the command line."
  (let ((colours '("#111111" "#eeeeee" "#808080")))
    (let ((args (design-doc--plantuml-args colours)))
      (should (equal (seq-take args 5)
                     '("-SbackgroundColor=transparent" "-SdefaultFontColor=#eeeeee"
                       "-SarrowColor=#eeeeee" "-SarrowFontColor=#eeeeee" "-Sshadowing=false")))
      ;; ob-plantuml adds -tsvg itself; a second one makes PlantUML write PNG.
      (should-not (member "-tsvg" args))
      (should (member "-ScomponentBackgroundColor=#111111" args))
      (should (member "-SnodeBorderColor=#808080" args)))
    (should (equal (design-doc--dot-args colours)
                   '("-Tsvg" "-Gbgcolor=transparent" "-Gfontcolor=#eeeeee" "-Ncolor=#808080"
                     "-Nfontcolor=#eeeeee" "-Ecolor=#eeeeee" "-Efontcolor=#eeeeee")))
    (design-doc-test--in design-doc-test--valid
      (cl-letf (((symbol-function 'design-doc--theme-colours) (lambda () colours)))
        (design-doc-mode 1)
        (should (local-variable-p 'org-babel-default-header-args:plantuml))
        (should (string-search "-SdefaultFontColor=#eeeeee"
                               (cdr (assq :cmdline org-babel-default-header-args:plantuml))))
        (should (string-search "-Ncolor=#808080"
                               (cdr (assq :cmdline org-babel-default-header-args:dot))))
        (design-doc-mode -1)
        (should-not (local-variable-p 'org-babel-default-header-args:plantuml))))))

(ert-deftest design-doc-test-theme-colours-in-batch ()
  "Without a colour, the theme falls back to plain #rrggbb values."
  (should (cl-every (lambda (c) (string-match-p "\\`#[0-9a-f]\\{6\\}\\'" c))
                    (design-doc--theme-colours))))

;;;; Rendering

(defconst design-doc-test--render-doc
  (design-doc-test--sub
   "#+end_src\n\n* Decisions"
   "#+end_src

#+name: comp
#+begin_src plantuml :file img/comp.svg
A -> B
#+end_src

#+name: deps
#+begin_src dot :file img/deps.svg
digraph { a -> b }
#+end_src

#+name: calc
#+begin_src python :eval yes :results output
print(3)
#+end_src

#+RESULTS: calc
: 3

| n | double |
|---+--------|
| 2 |        |
#+TBLFM: $2='(progn (setq design-doc-test--formula-ran t) (* 2 (string-to-number $1)))

* Decisions")
  "A valid document with three diagrams, a run code block and a formula.")

(defvar design-doc-test--formula-ran nil "Set by the fixture's table formula.")

(ert-deftest design-doc-test-render-only-stale-diagrams ()
  "Render executes stale diagrams only, and no other language or formula."
  (setq design-doc-test--formula-ran nil)
  (design-doc-test--with-file design-doc-test--render-doc
    (cl-letf (((symbol-function 'design-doc--theme-colours)
               (lambda () '("#000000" "#ffffff" "#808080"))))
      (design-doc-test--stubbed
        (should (equal (design-doc--render) '(3)))
        (should (equal (sort (copy-sequence design-doc-test--calls) #'string<)
                       '("dot" "mermaid" "plantuml")))
        (should (file-exists-p (expand-file-name "img/comp.svg" dir)))
        (should-not design-doc-test--formula-ran)
        ;; Unchanged: nothing runs.
        (setq design-doc-test--calls nil)
        (should (equal (design-doc--render) '(0)))
        (should-not design-doc-test--calls)
        ;; A changed source runs that block alone.
        (goto-char (point-min))
        (search-forward "A -> B")
        (replace-match "A -> C")
        (design-doc--render)
        (should (equal design-doc-test--calls '("plantuml")))
        ;; A changed header argument too.
        (setq design-doc-test--calls nil)
        (goto-char (point-min))
        (search-forward ":file img/deps.svg")
        (insert " :width 300")
        (design-doc--render)
        (should (equal design-doc-test--calls '("dot")))))
    ;; Other theme colours: everything again.
    (cl-letf (((symbol-function 'design-doc--theme-colours)
               (lambda () '("#ffffff" "#000000" "#808080"))))
      (design-doc-test--stubbed
        (design-doc--render)
        (should (= (length design-doc-test--calls) 3))))
    (should-not design-doc-test--formula-ran)))

(ert-deftest design-doc-test-render-reports-failures ()
  "A failing diagram is an error line; other images stay."
  (design-doc-test--with-file design-doc-test--render-doc
    (design-doc-test--stubbed
      (let* ((design-doc-test--fail "A -> B")
             (result (design-doc--render)))
        (should (equal (cdr result) '("comp: Parse error on line 3:")))
        (should (file-exists-p (expand-file-name "img/deps.svg" dir)))
        (should (file-exists-p (expand-file-name "img/overview.svg" dir))))
      ;; The failed block is not stamped, so it is tried again.
      (setq design-doc-test--calls nil)
      (design-doc--render)
      (should (equal design-doc-test--calls '("plantuml"))))))

(ert-deftest design-doc-test-render-html-once ()
  "An html block without a result is executed once."
  (design-doc-test--with-file
      (design-doc-test--sub "#+end_src\n\n* Decisions"
                            "#+end_src\n\n#+begin_src html :width 640 :height 360\n<p>x</p>\n#+end_src\n\n* Decisions")
    (design-doc-test--stubbed
      (design-doc--render)
      (should (member "html" design-doc-test--calls))
      (setq design-doc-test--calls nil)
      (design-doc--render)
      (should-not design-doc-test--calls))))

(ert-deftest design-doc-test-decisive-error-line ()
  "A tool's progress lines are skipped for the line that names the error."
  (should (equal (design-doc--decisive-line
                  "mmdc exited with 1: Generating single mermaid chart\nError: Lexical error on line 3.\nmore")
                 "Error: Lexical error on line 3."))
  (should (equal (design-doc--decisive-line "Parse error on line 3:\nmore")
                 "Parse error on line 3:")))

(ert-deftest design-doc-test-theme-keeps-babel-defaults ()
  "Theming keeps ob-plantuml's and ob-dot's own defaults, such as :results file."
  (design-doc-test--in design-doc-test--valid
    (design-doc--apply-theme)
    (should (featurep 'ob-plantuml))
    (should (equal (cdr (assq :results org-babel-default-header-args:plantuml)) "file"))
    (should (assq :cmdline org-babel-default-header-args:dot))))

(ert-deftest design-doc-test-render-unknown-diagram-language ()
  "A drawn language Babel cannot run is an error line, not a signal."
  (design-doc-test--with-file design-doc-test--valid
    (cl-letf (((symbol-function 'design-doc--load-language) (lambda (_) nil)))
      (should (equal (cdr (design-doc--render))
                     '("overview: no Babel support for mermaid"))))))

(ert-deftest design-doc-test-diagram-shown-at-its-width ()
  "A diagram result is shown at its block's :width."
  (design-doc-test--in (design-doc-test--sub
                        "#+end_src\n\n* Decisions"
                        "#+end_src\n\n#+RESULTS: overview\n[[file:img/overview.svg]]\n\n* Decisions")
    (search-forward "[[file:img/overview.svg")
    (let ((link (org-element-context)))
      (should (equal (design-doc--result-width link) 640))
      (design-doc-mode 1)
      (should (equal (design-doc--image-width (lambda (_) 999) link) 640))
      (design-doc-mode -1)
      (should (equal (design-doc--image-width (lambda (_) 999) link) 999)))))

;;;; Opening (the tool's body)

(ert-deftest design-doc-test-open-ok ()
  "A valid document is rendered, its index written, saved, and summarised."
  (design-doc-test--with-file design-doc-test--valid
    (set-buffer-modified-p nil)
    (design-doc-test--stubbed
      (should (equal (design-doc-open file t)
                     '(ok . "1 diagram, 1 open decision, 0 remarks"))))
    (should-not (buffer-modified-p))
    (let ((saved (with-temp-buffer (insert-file-contents file) (buffer-string))))
      (should (string-search "Status: draft, 1 open of 1" saved))
      (should (string-search "[[file:img/overview.svg]]" saved)))))

(ert-deftest design-doc-test-open-folds-marked-blocks ()
  "After rendering, a block marked :fold t is folded again."
  (design-doc-test--with-file (design-doc-test--sub ":width 640" ":width 640 :fold t")
    (design-doc-test--stubbed
      (should (eq (car (design-doc-open file)) 'ok)))
    (goto-char (point-min))
    (search-forward "flowchart LR")
    (should (org-fold-folded-p (point)))))

(ert-deftest design-doc-test-open-refuses-unsaved ()
  "A modified buffer is left alone."
  (design-doc-test--with-file design-doc-test--valid
    (goto-char (point-max))
    (insert "edited\n")
    (let ((before (buffer-string)))
      (design-doc-test--stubbed
        (should (equal (design-doc-open file) (cons 'unsaved file)))
        (should-not design-doc-test--calls))
      (should (equal before (buffer-string))))))

(ert-deftest design-doc-test-open-errors-write-nothing ()
  "On a rule failure nothing is rendered or written."
  (design-doc-test--with-file (design-doc-test--sub ":VISIBILITY: folded\n" "")
    (design-doc-test--stubbed
      (should (equal (design-doc-open file) '(errors "brief: needs :VISIBILITY: folded")))
      (should-not design-doc-test--calls))
    (should-not (file-exists-p (expand-file-name "img" dir)))
    (should-not (buffer-modified-p))))

(ert-deftest design-doc-test-open-refuses-other-files ()
  "A path that is not *.org is refused."
  (should (eq (car (design-doc-open "/tmp/design.md")) 'errors)))

(defvar design-doc-test--evil nil "Set by a local variable that must not run.")

(ert-deftest design-doc-test-open-ignores-local-variables ()
  "File-local variables are not run, and are error F4."
  (setq design-doc-test--evil nil)
  (let* ((dir (make-temp-file "design-doc-test" t))
         (file (expand-file-name "design.org" dir))
         (enable-local-variables t)
         (enable-local-eval t))
    (unwind-protect
        (progn
          (with-temp-file file
            (insert design-doc-test--valid
                    "\n# Local Variables:\n# eval: (setq design-doc-test--evil t)\n# End:\n"))
          (let ((result (design-doc-open file)))
            (should (eq (car result) 'errors))
            (should (seq-some (lambda (l) (string-suffix-p "file-local variables are not allowed" l))
                              (cdr result))))
          (should-not design-doc-test--evil))
      (let ((buf (find-buffer-visiting file))) (when buf (kill-buffer buf)))
      (delete-directory dir t))))

(ert-deftest design-doc-test-open-shows-without-graphics ()
  "Showing in batch, without a graphic display, signals nothing."
  (design-doc-test--with-file design-doc-test--valid
    (design-doc-test--stubbed
      (design-doc-mode 1)
      (should (eq (car (design-doc-open file t)) 'ok))
      (should (eq (window-buffer (selected-window)) (current-buffer))))))

;;;; Running code (design-doc-run)

(defconst design-doc-test--run-doc
  (design-doc-test--sub
   "#+end_src\n\n* Decisions"
   "#+end_src

#+name: three
#+begin_src emacs-lisp :eval yes
(+ 1 2)
#+end_src

#+name: where
#+begin_src emacs-lisp :eval yes
(write-region \"x\" nil \"wrote.txt\")
#+end_src

#+begin_src emacs-lisp
(setq design-doc-test--unmarked-ran t)
#+end_src

| n | double |
|---+--------|
| 2 |        |
#+TBLFM: $2='(* 2 (string-to-number $1))

* Decisions")
  "A document with two marked blocks, an unmarked one and a Lisp formula.")

(defvar design-doc-test--unmarked-ran nil "Set by a block that must not run.")

(defmacro design-doc-test--sandboxed (&rest body)
  "Run BODY as if inside the sandbox."
  (declare (indent 0))
  `(cl-letf (((symbol-function 'design-doc--sandboxed-p) (lambda () t)))
     ,@body))

(ert-deftest design-doc-test-run-executes-marked-code ()
  "Marked code runs from the document's directory; tables are recalculated."
  (setq design-doc-test--unmarked-ran nil)
  (design-doc-test--with-file design-doc-test--run-doc
    (design-doc-test--sandboxed
      (design-doc-test--stubbed
        (should (equal (design-doc--run file) '(ok . "Ran 2 blocks, 1 table, 0 fragments")))
        (should-not design-doc-test--calls)))
    (should (file-exists-p (expand-file-name "wrote.txt" dir)))
    (should-not design-doc-test--unmarked-ran)
    (let ((saved (with-temp-buffer (insert-file-contents file) (buffer-string))))
      (should (string-search "#+RESULTS: three\n: 3" saved))
      (should (string-match-p "| 2 | +4 |" saved)))))

(ert-deftest design-doc-test-run-reports-errors ()
  "A block that signals is an error line; the others still run."
  (design-doc-test--with-file
      (design-doc-test--sub "(+ 1 2)" "(error \"boom\")" design-doc-test--run-doc)
    (design-doc-test--sandboxed
      (should (equal (design-doc--run file) '(errors "three: boom"))))
    (should (file-exists-p (expand-file-name "wrote.txt" dir)))))

(ert-deftest design-doc-test-run-unknown-language ()
  "A language Babel cannot run is an error line and the run goes on."
  (design-doc-test--with-file
      (design-doc-test--sub "#+name: three\n#+begin_src emacs-lisp :eval yes\n(+ 1 2)"
                            "#+name: three\n#+begin_src nosuchlang :eval yes\n(+ 1 2)"
                            design-doc-test--run-doc)
    (design-doc-test--sandboxed
      (should (equal (design-doc--run file) '(errors "three: no Babel support for nosuchlang"))))
    (should (file-exists-p (expand-file-name "wrote.txt" dir)))))

(ert-deftest design-doc-test-run-loads-languages-on-demand ()
  "ob-<language> is loaded when a block needs it."
  (skip-unless (not (featurep 'ob-calc)))
  (design-doc-test--with-file
      (design-doc-test--sub "#+begin_src emacs-lisp :eval yes\n(+ 1 2)"
                            "#+begin_src calc :eval yes\n1 + 2"
                            design-doc-test--run-doc)
    (design-doc-test--sandboxed
      (should (eq (car (design-doc--run file)) 'ok)))
    (should (featurep 'ob-calc))))

(ert-deftest design-doc-test-run-refuses-outside-sandbox ()
  "Outside the sandbox the run refuses before touching the file."
  (design-doc-test--with-file design-doc-test--run-doc
    (cl-letf (((symbol-function 'design-doc--sandboxed-p) (lambda () nil)))
      (should-error (design-doc--run file) :type 'design-doc-not-sandboxed))
    (should-not (file-exists-p (expand-file-name "wrote.txt" dir)))))

(ert-deftest design-doc-test-sandbox-probe ()
  "The probe is false where $HOME is writable, true where it is not."
  (let ((home (make-temp-file "design-doc-home" t)))
    (unwind-protect
        (progn
          (with-environment-variables (("HOME" home))
            (should-not (design-doc--sandboxed-p))
            (should-not (directory-files home nil "probe")))
          (with-environment-variables (("HOME" (expand-file-name "missing/dir" home)))
            (should (design-doc--sandboxed-p))))
      (delete-directory home t))))

(ert-deftest design-doc-test-run-checks-latex ()
  "Each LaTeX fragment is checked; a failure is an error line."
  (let ((text (design-doc-test--sub "Collect readings from devices.\n"
                                    "Collect readings from devices: \\( a^2 \\) and \\( bad \\).\n"
                                    design-doc-test--run-doc)))
    (design-doc-test--with-file text
      (design-doc-test--sandboxed
        (let ((design-doc-latex-check-function
               (lambda (f) (and (string-search "bad" f) "Undefined control sequence."))))
          (should (equal (design-doc--run file)
                         (list 'errors (format "line %d: LaTeX: Undefined control sequence."
                                               (design-doc-test--line-of text "Collect readings from devices:"))))))
        (let ((design-doc-latex-check-function (lambda (_) 'unchecked)))
          (should (equal (design-doc--run file)
                         '(ok . "Ran 2 blocks, 1 table, 2 fragments unchecked"))))))))

;;;; The mode

(ert-deftest design-doc-test-mode-by-keyword ()
  "The mode turns on by #+DESIGN_DOC: and off without trace."
  (design-doc-test--in design-doc-test--valid
    (setq-local org-todo-keyword-faces nil)
    (kill-local-variable 'org-todo-keyword-faces)
    (design-doc-maybe-enable)
    (should design-doc-mode)
    (should (eq (cdr (assoc "OPEN" org-todo-keyword-faces)) 'design-doc-open))
    (should (memq #'design-doc--before-save before-save-hook))
    (should (memq #'design-doc--refold after-revert-hook))
    (design-doc-mode -1)
    (should-not (memq #'design-doc--refold after-revert-hook))
    (should-not (local-variable-p 'org-todo-keyword-faces))
    (should-not (memq #'design-doc--before-save before-save-hook)))
  (design-doc-test--in "#+TITLE: Notes\n\n* A\n#+DESIGN_DOC: 1 is not a keyword here\n"
    (design-doc-maybe-enable)
    (should-not design-doc-mode)))

(ert-deftest design-doc-test-mode-restores-local-faces ()
  "A buffer-local org-todo-keyword-faces is restored."
  (design-doc-test--in design-doc-test--valid
    (setq-local org-todo-keyword-faces '(("WAIT" . warning)))
    (design-doc-mode 1)
    (should (assoc "WAIT" org-todo-keyword-faces))
    (design-doc-mode -1)
    (should (equal org-todo-keyword-faces '(("WAIT" . warning))))))

(ert-deftest design-doc-test-mode-draws-remarks ()
  "Remark blocks get an overlay with a bar."
  (design-doc-test--in (design-doc-test--sub "None yet.\n" "None yet.\n\n#+begin_remark\nWhy?\n#+end_remark\n")
    (design-doc-mode 1)
    (should (seq-some (lambda (o) (overlay-get o 'design-doc-remark))
                      (overlays-in (point-min) (point-max))))
    (design-doc-mode -1)
    (should-not (seq-some (lambda (o) (overlay-get o 'design-doc-remark))
                          (overlays-in (point-min) (point-max))))))

(ert-deftest design-doc-test-save-updates-index ()
  "Saving in the mode writes the index."
  (design-doc-test--with-file design-doc-test--valid
    (design-doc-mode 1)
    (goto-char (point-max))
    (insert "\n")
    (save-buffer)
    (should (string-search "Status: draft, 1 open of 1"
                           (with-temp-buffer (insert-file-contents file) (buffer-string))))))

(ert-deftest design-doc-test-next-open ()
  "Next open moves to the next OPEN decision and wraps."
  (design-doc-test--in (design-doc-test--with-d2 design-doc-test--d2-decided
                                                 (design-doc-test--with-d2))
    (design-doc-next-open)
    (should (looking-at "\\*\\* OPEN D1"))
    (design-doc-next-open)
    (should (looking-at "\\*\\* OPEN D2"))
    (design-doc-next-open)
    (should (looking-at "\\*\\* OPEN D1"))))

;;;; Remarks, decide, send, specify

(ert-deftest design-doc-test-remark-after-paragraph ()
  "A remark goes after the paragraph at point, with point inside it."
  (design-doc-test--in design-doc-test--valid
    (search-forward "Collect readings from")
    (design-doc-remark)
    (insert "Why?")
    (should (string-search "Collect readings from devices.\n\n#+begin_remark\nWhy?\n#+end_remark\n"
                           (buffer-string)))
    (should (= (length (design-doc--remarks)) 1))))

(ert-deftest design-doc-test-remark-on-heading ()
  "On a heading the remark goes after its property drawer."
  (design-doc-test--in design-doc-test--valid
    (search-forward "* Goal and scope")
    (design-doc-remark)
    (insert "Scope?")
    (should (string-search ":CUSTOM_ID: goal\n:END:\n#+begin_remark\nScope?\n#+end_remark\n"
                           (buffer-string)))))

(ert-deftest design-doc-test-remark-in-drawer ()
  "In a heading's property drawer the remark goes after the drawer."
  (design-doc-test--in design-doc-test--valid
    (search-forward ":ASSUMES: d1=B")
    (design-doc-remark)
    (insert "Why B?")
    (should (string-search ":ASSUMES: d1=B\n:END:\n#+begin_remark\nWhy B?\n#+end_remark\n"
                           (buffer-string)))
    (should-not (design-doc-validate))))

(ert-deftest design-doc-test-remark-after-region ()
  "With a region, the remark goes after the element holding its end."
  (design-doc-test--in design-doc-test--valid
    (transient-mark-mode 1)
    (search-forward "Brief")
    (set-mark (point))
    (search-forward "Collect readings from")
    (activate-mark)
    (design-doc-remark)
    (insert "Both?")
    (should (string-search "Collect readings from devices.\n\n#+begin_remark\nBoth?\n"
                           (buffer-string)))))

(ert-deftest design-doc-test-decide ()
  "Decide offers the options, recommended first, and writes a remark."
  (design-doc-test--in design-doc-test--valid
    (search-forward "Queries.")
    (let (offered)
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_prompt options &rest _) (setq offered options) "A: One file per device"))
                ((symbol-function 'read-string) (lambda (&rest _) "Fewer parts.")))
        (design-doc-decide))
      (should (equal offered '("B: An embedded database" "A: One file per device"))))
    (should (string-search ":RECOMMENDED: B\n:END:\n#+begin_remark\nDecide: A\nFewer parts.\n#+end_remark\n"
                           (buffer-string)))
    (should (equal (plist-get (car (design-doc--remarks)) :first-line) "Decide: A")))
  (design-doc-test--in design-doc-test--valid
    (search-forward "Collect readings from")
    (should-error (design-doc-decide) :type 'user-error)))

(ert-deftest design-doc-test-decide-reopens ()
  "On a DECIDED decision, decide offers to reopen."
  (design-doc-test--in (design-doc-test--with-d2 design-doc-test--d2-decided)
    (search-forward "Mdns.")
    (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) t))
              ((symbol-function 'read-string) (lambda (&rest _) "")))
      (design-doc-decide))
    (should (string-search ":DECIDED: [2026-12-05 Sat]\n:END:\n#+begin_remark\nReopen\n#+end_remark\n"
                           (buffer-string)))))

(ert-deftest design-doc-test-send ()
  "Send saves and sends one prompt naming the remarks and the path."
  (design-doc-test--with-file
      (design-doc-test--sub "None yet.\n" "None yet.\n\n#+begin_remark\nWhy?\n#+end_remark\n")
    (let* (sent
           (design-doc-send-function (lambda (p) (setq sent p)))
           (project-find-functions nil))
      (goto-char (point-max))
      (insert "\n")
      (design-doc-send)
      (should-not (buffer-modified-p))
      (should (equal sent (format "Use the design-document skill: process the 1 remark in %s."
                                  file)))
      ;; Inside a project the path is relative to its root.
      (let ((project-find-functions
             (list (lambda (_) (cons 'transient (file-name-directory (directory-file-name dir)))))))
        (design-doc-send)
        (should (equal sent (format "Use the design-document skill: process the 1 remark in %s."
                                    (concat (file-name-nondirectory (directory-file-name dir))
                                            "/design.org"))))))
    (let ((design-doc-send-function nil))
      (should-error (design-doc-send) :type 'user-error))))

(ert-deftest design-doc-test-send-plural-and-none ()
  "Several remarks are counted; none is refused."
  (design-doc-test--with-file
      (design-doc-test--sub "None yet.\n"
                            "None yet.\n\n#+begin_remark\nA\n#+end_remark\n\n#+begin_remark\nB\n#+end_remark\n\n#+begin_remark\nC\n#+end_remark\n")
    (let* (sent (design-doc-send-function (lambda (p) (setq sent p))) (project-find-functions nil))
      (design-doc-send)
      (should (string-search "process the 3 remarks in" sent))
      (design-doc-test--stubbed
        (should (equal (cdr (design-doc-open file)) "1 diagram, 1 open decision, 3 remarks")))))
  (design-doc-test--with-file design-doc-test--valid
    (let ((design-doc-send-function #'ignore))
      (should-error (design-doc-send) :type 'user-error))))

(ert-deftest design-doc-test-specify ()
  "Specify on a proposed feature sends the specify prompt."
  (design-doc-test--with-file design-doc-test--valid
    (let* (sent (design-doc-send-function (lambda (p) (setq sent p))) (project-find-functions nil))
      (search-forward "Collects readings")
      (design-doc-specify)
      (should (equal sent (format "Use the design-document skill: write a specification for %s#f1."
                                  file)))
      (goto-char (point-min))
      (search-forward "Collect readings from")
      (setq sent nil)
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) nil)))
        (should-error (design-doc-specify) :type 'user-error))
      (should-not sent))))

(ert-deftest design-doc-test-specify-whole ()
  "Specify sends the whole-design prompt with a prefix argument, or outside a
proposed feature once confirmed."
  (design-doc-test--with-file design-doc-test--valid
    (let* (sent asked
           (design-doc-send-function (lambda (p) (setq sent p)))
           (project-find-functions nil)
           (whole (format "Use the design-document skill: write a specification for the whole design in %s."
                          file)))
      (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (setq asked t))))
        (search-forward "Collect readings from")
        (design-doc-specify)
        (should asked)
        (should (equal sent whole))
        (setq sent nil asked nil)
        (goto-char (point-min))
        (search-forward "Collects readings")
        (design-doc-specify '(4))
        (should-not asked)
        (should (equal sent whole))))))

;;;; The skill's template and catalogue

(defun design-doc-test--skill-file (name)
  "The path of the skill file NAME beside this suite, or nil."
  (let ((file (expand-file-name name design-doc-test--dir)))
    (and (file-exists-p file) file)))

(ert-deftest design-doc-test-template-passes-when-filled ()
  "template.org passes once each comment is replaced by a minimal body."
  (let ((file (design-doc-test--skill-file "template.org")))
    (skip-unless file)
    (let ((text (with-temp-buffer
                  (insert-file-contents file)
                  (goto-char (point-min))
                  ;; Org comments under headings become a body line.
                  (while (re-search-forward "^# .*$" nil t)
                    (replace-match "Text."))
                  (buffer-string))))
      (should-not (design-doc-test--errors text)))))

(ert-deftest design-doc-test-features-passes-as-sample ()
  "features.org passes the rules of a sample, with its results in place."
  (let ((file (design-doc-test--skill-file "features.org")))
    (skip-unless file)
    (let ((text (with-temp-buffer (insert-file-contents file) (buffer-string))))
      (design-doc-test--in text
        (should (design-doc--sample-p))
        (should-not (design-doc-validate))))))

(provide 'design-doc-test)
;;; design-doc-test.el ends here
