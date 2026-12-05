;; -*- lexical-binding: t; -*-
;;; walkthrough-mermaid-test.el --- Real-render tests for walkthrough.el

;;; Commentary:

;; Tests that render Mermaid diagrams with the real renderer, pele.el and
;; its native module.  The batch suite in walkthrough-test.el stubs the
;; renderer, so only these show that `walkthrough--pele-render' calls pele
;; in a way it accepts, that its output is an SVG image Emacs can load, and
;; that its error is read back as one line.
;;
;; Run with `nix build .#test-walkthrough-mermaid -L'
;; (tests/walkthrough-mermaid.nix), or locally, with pele.el on the
;; load-path and `git' on PATH, with
;;
;;   emacs -batch -L . -l walkthrough-mermaid-test.el \
;;     -f ert-run-tests-batch-and-exit
;;
;; The diagrams rendered here are the constants below.

;;; Code:

(require 'ert)
(require 'walkthrough)

(defconst walkthrough-mermaid-test--flowchart
  "flowchart LR\n  A[draft] --> B{valid?}\n  B --> C[install]\n"
  "A flowchart of three nodes.")

(defconst walkthrough-mermaid-test--broken
  "flowchart LR\n  A --> --> ]]\n"
  "A flowchart with a syntax error on its second line.")

(defmacro walkthrough-mermaid-test--with-repo (&rest body)
  "Run BODY in a fresh, empty Git repository.
The diagram cache lives in a repository's git directory."
  (declare (indent 0))
  `(let* ((repo (file-name-as-directory
                 (file-truename (make-temp-file "walkthrough-mermaid-test" t))))
          (default-directory repo))
     (unwind-protect
         (progn
           (unless (zerop (call-process "git" nil nil nil "init" "--quiet" "."))
             (error "Could not create the test repository"))
           ,@body)
       (delete-directory repo t))))

(ert-deftest walkthrough-mermaid-test-renders-svg ()
  "A flowchart is rendered to an SVG file that Emacs loads as an image."
  (walkthrough-mermaid-test--with-repo
    (let ((file (expand-file-name "flow.svg" default-directory)))
      (should-not (walkthrough--pele-render walkthrough-mermaid-test--flowchart file))
      (should (file-exists-p file))
      (with-temp-buffer
        (insert-file-contents file)
        (should (looking-at-p "<svg"))
        ;; Labels are SVG text; Emacs draws nothing for HTML labels.
        (should-not (search-forward "<foreignObject" nil t)))
      (should (eq (car (create-image file 'svg)) 'image)))))

(ert-deftest walkthrough-mermaid-test-syntax-error ()
  "A syntax error is returned as one line and leaves no file."
  (walkthrough-mermaid-test--with-repo
    (let* ((file (expand-file-name "broken.svg" default-directory))
           (problem (walkthrough--pele-render walkthrough-mermaid-test--broken file)))
      (should (stringp problem))
      (should (> (length problem) 0))
      (should-not (string-search "\n" problem))
      (should-not (file-exists-p file)))))

(ert-deftest walkthrough-mermaid-test-renders-async ()
  "The renderer started without waiting writes the file and calls back."
  (walkthrough-mermaid-test--with-repo
    (let ((file (expand-file-name "async.svg" default-directory))
          called)
      (walkthrough--pele-render-async walkthrough-mermaid-test--flowchart file
                                      (lambda () (setq called t)))
      (with-timeout (20 (error "No render within 20 s"))
        (while (not called) (accept-process-output nil 0.1)))
      (should (file-exists-p file)))))

(ert-deftest walkthrough-mermaid-test-cache ()
  "A diagram in the cache is not rendered again."
  (walkthrough-mermaid-test--with-repo
    (should-not (walkthrough--ensure-diagram walkthrough-mermaid-test--flowchart))
    (let ((file (walkthrough--diagram-file walkthrough-mermaid-test--flowchart)))
      (should (file-exists-p file))
      (should (string-match-p "/walkthroughs/diagrams/[0-9a-f]\\{64\\}\\.svg\\'" file))
      ;; With no renderer, only the cache can answer.
      (cl-letf (((symbol-function 'pele-render)
                 (lambda (&rest _) (error "The renderer must not run"))))
        (should-not (walkthrough--ensure-diagram walkthrough-mermaid-test--flowchart))))))

(provide 'walkthrough-mermaid-test)
;;; walkthrough-mermaid-test.el ends here
