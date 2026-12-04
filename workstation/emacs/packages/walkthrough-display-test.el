;; -*- lexical-binding: t; -*-
;;; walkthrough-display-test.el --- Display tests for walkthrough.el

;;; Commentary:

;; Tests that need a real window and redisplay: window widths, margins,
;; wrapped lines and what is visible after scrolling.  Batch Emacs has no
;; redisplay, so these run in a terminal frame instead.
;;
;; Run with `nix build .#test-walkthrough -L' (tests/walkthrough.nix), which
;; starts them after the batch suite, in `emacs -nw' on a pseudo-terminal of
;; 160 columns by 50 rows.  To run them locally, in a terminal at least that
;; large:
;;
;;   emacs -nw -Q -L . -l walkthrough-display-test.el \
;;     --eval '(walkthrough-display-test-run "report.txt")'
;;
;; Emacs exits with 0 when every test passed and with 1 otherwise, and
;; report.txt holds the ERT report.
;;
;; A test here must call (redisplay t) before it reads window state, since
;; nothing is laid out until then.  The fixture repository and the drafts
;; come from walkthrough-test.el.

;;; Code:

(require 'ert)
(require 'walkthrough)
(require 'walkthrough-test)

(defun walkthrough-display-test-run (report)
  "Run the display tests, write their ERT report to file REPORT and exit.
Emacs exits with 0 when every test gave the expected result and with 1
otherwise, also when running them signals an error."
  (let ((start (with-current-buffer (messages-buffer) (point-max)))
        (status 1))
    (unwind-protect
        (condition-case err
            (let ((stats (ert-run-tests-batch "\\`walkthrough-display-test-")))
              (when (and (> (ert-stats-total stats) 0)
                         (zerop (ert-stats-completed-unexpected stats)))
                (setq status 0)))
          (error (message "The display tests could not run: %S" err)))
      (with-current-buffer (messages-buffer)
        (write-region start (point-max) report nil 'silent))
      (kill-emacs status))))

(ert-deftest walkthrough-display-test-window-width ()
  "A walkthrough shown in the selected window has the harness's width.
The harness's terminal is 160 columns wide, so this fails in batch
Emacs, whose only frame is 80 columns wide and is never drawn.  The
window's body is narrower, since the text is centred in it."
  (walkthrough-test--with-repo
    (let ((buffer (walkthrough-test--open (walkthrough-test--draft base head))))
      (delete-other-windows)
      (switch-to-buffer buffer)
      (redisplay t)
      (should (eq (window-buffer (selected-window)) buffer))
      (should (> (window-total-width) 120)))))

(ert-deftest walkthrough-display-test-mermaid-source ()
  "A terminal frame shows a Mermaid block's source, also when it is cached.
`display-graphic-p' is really nil here, so the block gets no image, and
`walkthrough-toggle-diagram' says so instead of signalling."
  (walkthrough-test--with-repo
    (walkthrough-test--with-renderer #'walkthrough-test--render-ok
      (let ((buffer (walkthrough-test--open
                     (walkthrough-test--designed-draft base head))))
        (should (walkthrough-test--diagram-files))
        (delete-other-windows)
        (switch-to-buffer buffer)
        (redisplay t)
        (should-not (display-graphic-p))
        (let ((pos (walkthrough-test--diagram-pos))
              said)
          (should-not (get-text-property pos 'display))
          (should-not (invisible-p pos))
          (should (pos-visible-in-window-p pos))
          (goto-char pos)
          (cl-letf (((symbol-function 'message)
                     (lambda (format &rest args)
                       (setq said (apply #'format-message format args)))))
            (walkthrough-toggle-diagram))
          (should (string-match-p "no image to show" said))
          (should-not (get-text-property pos 'display)))))))

;;; Reading

(defun walkthrough-display-test--show (draft)
  "Open DRAFT, show it alone in the selected window and return its buffer.
Point is at the start of the buffer and the window is laid out."
  (let ((buffer (walkthrough-test--open draft)))
    (delete-other-windows)
    (switch-to-buffer buffer)
    (goto-char (point-min))
    (set-window-start nil (point-min))
    (redisplay t)
    buffer))

(defun walkthrough-display-test--long-draft (base head)
  "Return the fixture draft between BASE and HEAD, taller than the window.
Each step's explanation is 70 paragraphs, and both steps have a finding
that is not placed, shown between the explanation and the diff."
  (let* ((draft (walkthrough-test--with-extra-findings
                 (walkthrough-test--draft base head)))
         (steps (alist-get 'steps draft)))
    (dotimes (i (length steps))
      (setf (alist-get 'explanation (aref steps i))
            (mapconcat (lambda (n) (format "Paragraph %d of step %d." n (1+ i)))
                       (number-sequence 1 70) "\n\n")))
    draft))

(defun walkthrough-display-test--stop (id)
  "Return the position of the stop ID: a finding's id or a step's index."
  (cond ((integerp id)
         (oref (nth id (walkthrough-test--sections 'walkthrough-step)) start))
        ((walkthrough-test--finding-section id)
         (oref (walkthrough-test--finding-section id) start))
        (t (overlay-start (walkthrough-test--finding-overlay id)))))

(defun walkthrough-display-test--lines-above ()
  "Return the number of screen lines between the window start and point's line."
  (count-screen-lines (window-start) (line-beginning-position)))

(defun walkthrough-display-test--move (command from recenter to visible)
  "Check what COMMAND does to the window on the way from stop FROM to stop TO.
Point is put on FROM, on screen line RECENTER of the window, before
COMMAND is called.  VISIBLE says whether TO is in the window by then:
if so the window must not scroll, and otherwise TO must end up three
lines below the window start."
  (goto-char (walkthrough-display-test--stop from))
  (recenter recenter)
  (redisplay t)
  (let ((target (walkthrough-display-test--stop to))
        (start (window-start)))
    (should (eq (and (pos-visible-in-window-p target) t) visible))
    (funcall command)
    (redisplay t)
    (should (= (point) target))
    (should (pos-visible-in-window-p target))
    (if visible
        (should (= (window-start) start))
      (should-not (= (window-start) start))
      (should (= (walkthrough-display-test--lines-above) 3)))))

(ert-deftest walkthrough-display-test-next-previous-scroll ()
  "n and p leave the window alone when the target is in it, else show it.
A target outside the window ends up three lines below the window start."
  (walkthrough-test--with-repo
    (walkthrough-display-test--show (walkthrough-display-test--long-draft base head))
    ;; From the first heading at the window top, the first finding is 140
    ;; lines down; the second one follows it closely.
    (walkthrough-display-test--move #'walkthrough-next 0 0 "s1-f2" nil)
    (walkthrough-display-test--move #'walkthrough-next "s1-f2" 0 "s1-f3" t)
    (walkthrough-display-test--move #'walkthrough-previous "s1-f3" 0 "s1-f2" nil)
    (walkthrough-display-test--move #'walkthrough-previous "s1-f3" -1 "s1-f2" t)
    ;; The start of the buffer is a target like any other.
    (goto-char (point-min))
    (set-window-start nil (point-min))
    (redisplay t)
    (walkthrough-next)
    (redisplay t)
    (should (= (point) (walkthrough-display-test--stop 0)))
    (should (= (window-start) (point-min)))))

(ert-deftest walkthrough-display-test-step-scroll ()
  "N and P put the step's heading on the first line of the window."
  (walkthrough-test--with-repo
    (walkthrough-display-test--show (walkthrough-display-test--long-draft base head))
    (let ((steps (walkthrough-test--sections 'walkthrough-step)))
      (dolist (step steps)
        (walkthrough-next-step)
        (redisplay t)
        (should (= (point) (oref step start)))
        (should (= (window-start) (point))))
      (goto-char (point-max))
      (recenter -1)
      (redisplay t)
      (dolist (step (reverse steps))
        (walkthrough-previous-step)
        (redisplay t)
        (should (= (point) (oref step start)))
        (should (= (window-start) (point)))))))

(ert-deftest walkthrough-display-test-body-width ()
  "A walkthrough's text is 120 columns wide and centred, when there is room.
In a window narrower than that the text is as wide as the window."
  (should (locate-library "olivetti"))
  (walkthrough-test--with-repo
    (let ((buffer (walkthrough-display-test--show (walkthrough-test--draft base head))))
      (should (bound-and-true-p olivetti-mode))
      (should (= olivetti-body-width 120))
      (should (= (window-total-width) 160))
      (pcase-let ((`(,left . ,right) (window-margins)))
        (should (= (+ left right) 40))
        (should (<= (abs (- left right)) 1)))
      (should (= (window-body-width) 120))
      ;; The selected window keeps 100 columns, one of which is the line
      ;; between it and the new window.
      (let ((other (split-window nil 100 'right)))
        (unwind-protect
            (progn
              (redisplay t)
              (should (eq (window-buffer) buffer))
              (should (= (window-total-width) 100))
              (pcase-let ((`(,left . ,right) (window-margins)))
                (should (zerop (or left 0)))
                (should (zerop (or right 0))))
              (should (= (window-body-width) 99)))
          (delete-window other))))))

(ert-deftest walkthrough-display-test-wrapped-line ()
  "A diff line of 150 columns takes two screen lines, the second one marked.
The second line starts with the wrap prefix, so its text starts at the
column that is the prefix's length."
  (walkthrough-test--with-repo
    (let ((head (walkthrough-test--commit-long-line)))
      (walkthrough-display-test--show (walkthrough-test--draft base head))
      (goto-char (walkthrough-test--pos walkthrough-test--long-line))
      (beginning-of-line)
      (recenter 5)
      (redisplay t)
      (let ((bol (point))
            (eol (line-end-position)))
        (should (= (- eol bol) 150))
        (should (= (count-screen-lines bol (1+ eol)) 2))
        (should (= (vertical-motion 1) 1))
        (should (< bol (point) eol))
        (let ((prefix (get-text-property (point) 'wrap-prefix)))
          (should (string-prefix-p "↪" prefix))
          (should (= (length prefix) 9))
          (should (= (car (posn-col-row (posn-at-point))) (length prefix))))))))

(provide 'walkthrough-display-test)
;;; walkthrough-display-test.el ends here
