;; -*- lexical-binding: t; -*-
;;; ob-html-test.el --- ERT suite for ob-html.el

;;; Commentary:

;; Run with `nix build .#test-ob-html -L' (tests/ob-html.nix), or locally
;; with
;;
;;   emacs -batch -L . -l ob-html-test.el -f ert-run-tests-batch-and-exit
;;
;; Batch Emacs has no canvas images and the suite starts no Chromium, so it
;; covers what needs neither: how an Emacs key becomes a CDP key event,
;; which text of a result the page is displayed over, and that the frame of
;; a page out of sight is kept instead of drawn.

;;; Code:

(require 'ert)
(require 'org)
(require 'ob-html)

(ert-deftest ob-html-test-key-character ()
  "A character types itself; its code names the physical key."
  (let ((params (ob-html--key-params ?a)))
    (should (equal (plist-get params :key) "a"))
    (should (equal (plist-get params :text) "a"))
    (should (equal (plist-get params :code) "KeyA"))
    (should (eq (plist-get params :windowsVirtualKeyCode) ?A))
    (should (eq (plist-get params :modifiers) 0)))
  (let ((params (ob-html--key-params ?A)))
    (should (equal (plist-get params :key) "A"))
    (should (equal (plist-get params :text) "A"))
    (should (eq (plist-get params :modifiers) 8)))
  (should (equal (plist-get (ob-html--key-params ?!) :text) "!")))

(ert-deftest ob-html-test-key-with-control-types-nothing ()
  "A key with Control or Meta has modifier bits and no text."
  (let ((params (ob-html--key-params ?\C-a)))
    (should (equal (plist-get params :key) "a"))
    (should (eq (plist-get params :modifiers) 2))
    (should-not (plist-member params :text)))
  (let ((params (ob-html--key-params ?\M-x)))
    (should (eq (plist-get params :modifiers) 1))
    (should-not (plist-member params :text))))

(ert-deftest ob-html-test-key-named ()
  "RET, TAB, ESC and DEL are named keys, as characters and as symbols."
  (dolist (case '((?\r "Enter" 13) (return "Enter" 13)
                  (?\t "Tab" 9) (?\e "Escape" 27)
                  (?\d "Backspace" 8) (backspace "Backspace" 8)
                  (left "ArrowLeft" 37) (next "PageDown" 34) (f5 "F5" 116)))
    (let ((params (ob-html--key-params (car case))))
      (should (equal (plist-get params :key) (nth 1 case)))
      (should (eq (plist-get params :windowsVirtualKeyCode) (nth 2 case)))))
  (should (equal (plist-get (ob-html--key-params 'return) :text) "\r"))
  (should (eq (plist-get (ob-html--key-params 'S-left) :modifiers) 8))
  (should-not (ob-html--key-params 'xterm-paste)))

(ert-deftest ob-html-test-result-region ()
  "The page is displayed over the result's text, not its keyword or the
blank line after it, and the header arguments size it."
  (let (shown)
    (cl-letf (((symbol-function 'ob-html--check) #'ignore)
              ((symbol-function 'ob-html--display)
               (lambda (beg end body width height)
                 (setq shown (list (buffer-substring-no-properties beg end)
                                   body width height)))))
      (with-temp-buffer
        (org-mode)
        (insert "#+begin_src html :width 300\n<p>hi</p>\n#+end_src\n\nAfter.\n")
        (goto-char (point-min))
        (let ((org-confirm-babel-evaluate nil))
          (org-babel-execute-src-block))
        (should (equal shown (list ": live page" "<p>hi</p>"
                                   300 ob-html-height)))
        (should-not ob-html--pending)))))

(ert-deftest ob-html-test-align ()
  "A page is aligned like an image, by `org-image-align'."
  (let ((canvas '(image :type canvas :data-width 640 :data-height 360)))
    (let ((org-image-align 'center))
      (should (equal (get-text-property 0 'display (ob-html--align-string canvas))
                     `(space :align-to (- center (0.5 . ,canvas))))))
    (let ((org-image-align 'right))
      (should (equal (get-text-property 0 'display (ob-html--align-string canvas))
                     `(space :align-to (- right ,canvas)))))
    (let ((org-image-align 'left))
      (should-not (ob-html--align-string canvas)))))

(ert-deftest ob-html-test-frame-out-of-sight-is-kept ()
  "A frame of a page no window shows is kept, and not acknowledged."
  (let (drawn)
    (cl-letf (((symbol-function 'ob-html--draw)
               (lambda (&rest args) (push args drawn))))
      (with-temp-buffer
        (insert "result")
        (let* ((ov (make-overlay 1 7))
               (view (ob-html--make-view :overlay ov)))
          (ob-html--on-frame view "data" 7)
          (should-not drawn)
          (should (equal (ob-html--view-frame view) "data"))
          (should (eq (ob-html--view-ack view) 7))
          ;; Still out of sight: polling draws nothing either.
          (let ((ob-html--views (list view)))
            (ob-html--poll))
          (should-not drawn))))))

(ert-deftest ob-html-test-wheel-keeps-focus ()
  "Only a mouse button ends the focus.  A fast scroll's double and
triple wheel events, and the touch-end after it, reach the default
binding when the pointer is off the page: they are handled by Emacs
and the page keeps the keyboard."
  (let (passed)
    (cl-letf (((symbol-function 'ob-html--pass-event)
               (lambda (event) (push (car event) passed))))
      (with-temp-buffer
        (insert "result")
        (let ((view (ob-html--make-view :overlay (make-overlay 1 7))))
          (ob-html--focus view)
          (dolist (type '(double-wheel-down triple-wheel-up touch-end))
            (let ((last-input-event (list type (list (selected-window) 1 '(0 . 0) 0))))
              (ob-html-send-key))
            (should (eq ob-html--focused view)))
          (should (equal (reverse passed)
                         '(double-wheel-down triple-wheel-up touch-end)))
          (should (eq (overlay-get (ob-html--view-overlay view) 'keymap)
                      ob-html-focused-view-map))
          (should (eq (lookup-key ob-html-focused-view-map [triple-wheel-down])
                      'ob-html-wheel))
          (let ((last-input-event
                 (list 'down-mouse-1 (list (selected-window) 1 '(0 . 0) 0)))
                (unread-command-events nil))
            (ob-html-send-key)
            (should-not ob-html-focus-mode)
            (should (eq (overlay-get (ob-html--view-overlay view) 'keymap)
                        ob-html-view-map))))))))

(ert-deftest ob-html-test-restore ()
  "A placeholder coming into sight shows the page of its html block
again, without executing it; a placeholder of another language does
not, nor one of a block that would ask before running."
  (let (shown)
    (cl-letf (((symbol-function 'ob-html--check) #'ignore)
              ((symbol-function 'ob-html--display)
               (lambda (beg end body width height)
                 (push (list (buffer-substring-no-properties beg end)
                             body width height)
                       shown)))
              ((symbol-function 'org-babel-execute:html)
               (lambda (&rest _) (error "Executed"))))
      (with-temp-buffer
        (org-mode)
        (insert "#+begin_src html :height 200\n<p>hi</p>\n#+end_src\n\n"
                "#+RESULTS:\n: live page\n\n"
                "#+begin_src sh\necho\n#+end_src\n\n"
                "#+RESULTS:\n: live page\n")
        (let ((org-confirm-babel-evaluate nil))
          (ob-html--note-placeholders (point-min) (point-max))
          (should (= (length ob-html--to-restore) 2))
          (ob-html--restore (current-buffer)))
        (should (equal shown (list (list ": live page" "<p>hi</p>"
                                         ob-html-width 200))))
        (should-not ob-html--to-restore)
        (setq shown nil)
        (let ((org-confirm-babel-evaluate t))
          (ob-html--note-placeholders (point-min) (point-max))
          (ob-html--restore (current-buffer)))
        (should-not shown)))))

(ert-deftest ob-html-test-send-queues-while-starting ()
  "A command sent while the browser starts waits for the connection."
  (let ((ob-html--state 'starting)
        (ob-html--queue nil)
        (ob-html--start-timer nil)
        (ob-html--callbacks (make-hash-table))
        sent)
    (ob-html--send "Page.enable" nil "s1")
    (ob-html--send "Page.navigate" '(:url "about:blank") "s1")
    (should (= (length ob-html--queue) 2))
    (cl-letf (((symbol-function 'websocket-send-text)
               (lambda (_socket text) (push text sent))))
      (ob-html--on-open 'socket))
    (should (eq ob-html--state 'ready))
    (should-not ob-html--queue)
    (should (string-match-p "Page.enable" (cadr sent)))
    (should (string-match-p "Page.navigate" (car sent)))))

(provide 'ob-html-test)
;;; ob-html-test.el ends here
