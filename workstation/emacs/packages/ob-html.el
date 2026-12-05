;;; ob-html.el --- Live HTML results in Org buffers  -*- lexical-binding: t -*-

;;; Commentary:

;; Executing an html source block shows the page, live, as its result: it
;; animates, and it takes mouse and keyboard input.
;;
;; One headless Chromium renders all blocks, each in its own tab.  Emacs
;; talks to it over the Chrome DevTools Protocol (CDP) on a websocket:
;; Page.startScreencast sends a JPEG whenever a page changes, and the
;; embr-canvas module decodes it into the pixel buffer of a canvas image,
;; which an overlay on the block's result displays.  Canvas images are in
;; Emacs 32, and in Emacs 31 with the canvas patch; without them
;; executing a block is an error.
;;
;; A click on the result goes to the page and focuses it: from then on
;; keys, the wheel and pointer motion go to the page too
;; (`ob-html-focus-mode').  C-g, or a click anywhere else, gives the keys
;; back to Emacs.
;;
;; Header arguments: :width and :height, the size of the page in pixels.
;; The page is aligned like an image, by `org-image-align'.
;;
;; A page out of sight is not drawn, and Chromium stops sending its frames
;; until it shows again; its scripts keep running.  A page ends when its
;; result is removed or replaced, or its buffer killed.
;;
;; The result in the file is a placeholder line.  When a placeholder of an
;; html block first comes into sight, as after the file is reopened, its
;; page is shown again without executing the block (`ob-html-restore').
;; Chromium starts in the background, so neither this nor executing a
;; block waits for it.
;; `ob-html-kill' ends them all, with the browser.
;;
;; The page is a file in a temporary directory, so relative links in it do
;; not resolve; use absolute file: or https: URLs.

;;; Code:

(require 'cl-lib)
(require 'ob)
(require 'websocket)

(declare-function embr-canvas-supported-p "ext:embr-canvas")
(declare-function embr-canvas-blit-jpeg "ext:embr-canvas")
(declare-function embr-canvas-clear "ext:embr-canvas")

(defgroup ob-html nil
  "Live HTML results in Org buffers."
  :group 'org-babel)

(defcustom ob-html-chromium-program "chromium"
  "The Chromium (or Chrome) program that renders the pages."
  :type 'string)

(defcustom ob-html-chromium-arguments nil
  "Extra arguments for `ob-html-chromium-program'."
  :type '(repeat string))

(defcustom ob-html-width 640
  "Width of a page in pixels, when the block has no :width."
  :type 'natnum)

(defcustom ob-html-height 360
  "Height of a page in pixels, when the block has no :height."
  :type 'natnum)

(defcustom ob-html-jpeg-quality 80
  "JPEG quality (1-100) of the frames Chromium sends."
  :type 'natnum)

(defcustom ob-html-scroll-step 100
  "Pixels one wheel notch scrolls a page."
  :type 'natnum)

(defcustom ob-html-restore t
  "Non-nil: show the page of an html block whose result is a placeholder.
The page is shown when the placeholder first comes into sight, as after
the file is reopened, so a file of many pages starts only those that
are looked at.  Only done while `org-confirm-babel-evaluate' lets html
blocks run without asking."
  :type 'boolean)

(defvar org-babel-default-header-args:html
  '((:results . "verbatim replace") (:exports . "code"))
  "Default header arguments of html source blocks.
The result is a placeholder line the live page is displayed over, so
it is not exported.")

;;;; Views

(cl-defstruct (ob-html--view (:constructor ob-html--make-view))
  "One live page: a Chromium tab and the canvas it is drawn in."
  canvas                  ; the canvas image spec
  overlay                 ; displays CANVAS over the block's result
  width height            ; of the page and the canvas, in pixels
  file                    ; the HTML file the page shows
  target                  ; CDP target id of the tab
  session                 ; CDP session id, once attached
  frame                   ; base64 JPEG received while out of sight
  ack                     ; its acknowledgement number
  closed)

(defvar ob-html--views nil
  "The live views.")

(defvar ob-html--counter 0
  "Number of views made, for unique canvas ids and file names.")

(defvar-local ob-html--focused nil
  "The view of this buffer that keys go to, or nil.")

(defun ob-html--view-live-p (view)
  "Non-nil if VIEW is still displayed in a buffer."
  (and (not (ob-html--view-closed view))
       (overlay-buffer (ob-html--view-overlay view))))

(defun ob-html--view-visible-p (view)
  "Non-nil if a window shows a part of VIEW."
  (let* ((ov (ob-html--view-overlay view))
         (buffer (overlay-buffer ov)))
    (and buffer
         (cl-some (lambda (window)
                    (and (< (overlay-start ov) (window-end window))
                         (> (overlay-end ov) (window-start window))))
                  (get-buffer-window-list buffer nil 'visible)))))

;;;; Browser

(defvar ob-html--process nil
  "The Chromium process.")

(defvar ob-html--socket nil
  "The websocket to Chromium's DevTools endpoint.")

(defvar ob-html--directory nil
  "Temporary directory of the browser profile and the page files.")

(defvar ob-html--next-id 0
  "Id of the last CDP command sent.")

(defvar ob-html--callbacks (make-hash-table)
  "Functions awaiting the result of a CDP command, by command id.")

(defvar ob-html--timer nil
  "Timer that draws views coming into sight and ends removed ones.")

(defvar ob-html--state nil
  "Nil without a browser, `starting' until its websocket is open, then `ready'.")

(defvar ob-html--queue nil
  "Messages sent while the browser was starting, newest first.")

(defvar ob-html--start-timer nil
  "Timer that gives up on a browser that does not start.")

(defun ob-html--check ()
  "Signal a `user-error' unless this Emacs can show a live page."
  (unless (display-graphic-p)
    (user-error "ob-html: a live page needs a graphical frame"))
  (unless (image-type-available-p 'canvas)
    (user-error "ob-html: this Emacs has no canvas images (Emacs 32, or 31 with the canvas patch)"))
  (unless (and (require 'embr-canvas nil t)
               (embr-canvas-supported-p))
    (user-error "ob-html: the embr-canvas module is missing or was built without the canvas API")))

(defun ob-html--ensure-browser ()
  "Start Chromium and connect to it, unless that is done or under way.
This returns at once.  Commands sent while Chromium starts wait in
`ob-html--queue' and go out once the connection is open."
  (unless (and ob-html--state (process-live-p ob-html--process))
    (ob-html-kill)
    (setq ob-html--directory (make-temp-file "ob-html-" t)
          ob-html--state 'starting)
    (let ((output ""))
      (setq ob-html--process
            (make-process
             :name "ob-html-chromium"
             :noquery t
             :connection-type 'pipe
             :command
             (append (list ob-html-chromium-program
                           "--headless=new"
                           ;; Port 0: Chromium picks a free port and prints
                           ;; the endpoint, whose path is a random id.
                           "--remote-debugging-port=0"
                           "--remote-allow-origins=*"
                           (concat "--user-data-dir="
                                   (expand-file-name "profile" ob-html--directory))
                           "--no-first-run"
                           "--no-default-browser-check"
                           "--hide-scrollbars")
                     ob-html-chromium-arguments
                     (list "about:blank"))
             :filter
             (lambda (process string)
               (when (and (eq process ob-html--process)
                          (eq ob-html--state 'starting)
                          (not ob-html--socket))
                 (setq output (concat output string))
                 (when (string-match "DevTools listening on \\(ws://[^ \t\r\n]+\\)"
                                     output)
                   (ob-html--connect (match-string 1 output)))))
             :sentinel
             (lambda (process _event)
               (when (eq process ob-html--process)
                 (ob-html--start-failed))))))
    (setq ob-html--start-timer (run-with-timer 15 nil #'ob-html--start-failed))
    (add-hook 'kill-emacs-hook #'ob-html-kill)
    (setq ob-html--timer (run-with-timer 0.3 0.3 #'ob-html--poll))))

(defun ob-html--connect (endpoint)
  "Open the websocket to Chromium's DevTools ENDPOINT."
  (setq ob-html--socket
        (websocket-open endpoint
                        :on-open #'ob-html--on-open
                        :on-message #'ob-html--on-message
                        :on-close (lambda (socket)
                                    (when (eq socket ob-html--socket)
                                      (setq ob-html--socket nil
                                            ob-html--state nil))))))

(defun ob-html--on-open (socket)
  "Send the queued messages over SOCKET, now that the handshake is over.
A command sent before that makes Chromium drop the connection."
  (when (eq ob-html--state 'starting)
    (setq ob-html--state 'ready)
    (when ob-html--start-timer
      (cancel-timer ob-html--start-timer)
      (setq ob-html--start-timer nil))
    (let ((queue (nreverse ob-html--queue)))
      (setq ob-html--queue nil)
      (dolist (text queue)
        (websocket-send-text socket text)))))

(defun ob-html--start-failed ()
  "End a browser that has not started, or has ended, and say so."
  (when (eq ob-html--state 'starting)
    (ob-html-kill)
    (message "ob-html: %s did not start" ob-html-chromium-program)))

(defun ob-html--send (method &optional params session callback)
  "Send the CDP command METHOD with PARAMS, a plist, to Chromium.
SESSION is the session id of the tab the command is for.  CALLBACK is
called with the command's result, an alist.  While Chromium starts,
the command is queued."
  (when ob-html--state
    (let* ((id (cl-incf ob-html--next-id))
           (text (decode-coding-string
                  (json-serialize (append (list :id id :method method)
                                          (and params (list :params params))
                                          (and session (list :sessionId session))))
                  'utf-8)))
      (when callback
        (puthash id callback ob-html--callbacks))
      (if (and (eq ob-html--state 'ready) ob-html--socket)
          (websocket-send-text ob-html--socket text)
        (push text ob-html--queue)))))

(defun ob-html--on-message (_socket frame)
  "Handle FRAME, a CDP message from Chromium."
  (let* ((message (json-parse-string (websocket-frame-text frame)
                                     :object-type 'alist
                                     :null-object nil :false-object nil))
         (id (alist-get 'id message))
         (method (alist-get 'method message)))
    (cond
     (id
      (let ((callback (gethash id ob-html--callbacks))
            (failure (alist-get 'error message)))
        (remhash id ob-html--callbacks)
        (cond (failure
               (message "ob-html: %s" (alist-get 'message failure)))
              (callback
               (funcall callback (alist-get 'result message))))))
     ((equal method "Page.screencastFrame")
      (when-let* ((session (alist-get 'sessionId message))
                  (view (cl-find session ob-html--views
                                 :key #'ob-html--view-session :test #'equal)))
        (let ((params (alist-get 'params message)))
          (ob-html--on-frame view
                             (alist-get 'data params)
                             (alist-get 'sessionId params))))))))

;;;; Frames

(defun ob-html--draw (view data ack)
  "Draw DATA, a base64 JPEG, in VIEW and acknowledge it with ACK."
  (condition-case err
      (embr-canvas-blit-jpeg (ob-html--view-canvas view)
                             (base64-decode-string data))
    (error (message "ob-html: %s" (error-message-string err))))
  (ob-html--send "Page.screencastFrameAck" (list :sessionId ack)
                 (ob-html--view-session view)))

(defun ob-html--on-frame (view data ack)
  "Draw the frame DATA of VIEW, or keep it until VIEW is in sight.
Chromium sends no further frame until ACK is acknowledged, so a view
out of sight costs nothing to draw."
  (cond ((not (ob-html--view-live-p view))
         (ob-html--close view))
        ((ob-html--view-visible-p view)
         (ob-html--draw view data ack))
        (t
         (setf (ob-html--view-frame view) data
               (ob-html--view-ack view) ack))))

(defun ob-html--poll ()
  "Draw the kept frame of views now in sight, and end removed views."
  (dolist (view ob-html--views)
    (cond ((not (ob-html--view-live-p view))
           (ob-html--close view))
          ((and (ob-html--view-frame view)
                (ob-html--view-visible-p view))
           (let ((data (ob-html--view-frame view)))
             (setf (ob-html--view-frame view) nil)
             (ob-html--draw view data (ob-html--view-ack view)))))))

;;;; Opening and closing views

(defun ob-html--open (view)
  "Open a Chromium tab for VIEW and start sending its frames."
  (ob-html--ensure-browser)
  (push view ob-html--views)
  ;; A window of its own: tabs in one window are hidden but for the
  ;; newest, and Chromium renders no frames of a hidden page.
  (ob-html--send
   "Target.createTarget" '(:url "about:blank" :newWindow t) nil
   (lambda (result)
     (setf (ob-html--view-target view) (alist-get 'targetId result))
     (if (ob-html--view-closed view)
         (ob-html--close-target view)
       (ob-html--send
        "Target.attachToTarget"
        (list :targetId (ob-html--view-target view) :flatten t) nil
        (lambda (result)
          (let ((session (alist-get 'sessionId result))
                (width (ob-html--view-width view))
                (height (ob-html--view-height view)))
            (setf (ob-html--view-session view) session)
            (ob-html--send "Page.enable" nil session)
            (ob-html--send "Emulation.setDeviceMetricsOverride"
                           (list :width width :height height
                                 :deviceScaleFactor 1 :mobile :false)
                           session)
            (ob-html--send "Page.navigate"
                           (list :url (concat "file://" (ob-html--view-file view)))
                           session)
            (ob-html--send "Page.startScreencast"
                           (list :format "jpeg" :quality ob-html-jpeg-quality
                                 :maxWidth width :maxHeight height
                                 :everyNthFrame 1)
                           session))))))))

(defun ob-html--close-target (view)
  "Close the Chromium tab of VIEW."
  (when (ob-html--view-target view)
    (ob-html--send "Target.closeTarget"
                   (list :targetId (ob-html--view-target view)))))

(defun ob-html--close (view)
  "End VIEW: remove its overlay, its tab and its file."
  (unless (ob-html--view-closed view)
    (setf (ob-html--view-closed view) t)
    (let* ((ov (ob-html--view-overlay view))
           (buffer (overlay-buffer ov)))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (when (eq ob-html--focused view)
            (ob-html-focus-mode -1))))
      (delete-overlay ov))
    (ob-html--close-target view)
    (ignore-errors (delete-file (ob-html--view-file view))))
  (setq ob-html--views (delq view ob-html--views)))

(defun ob-html--close-buffer-views ()
  "End the views of the current buffer."
  (dolist (view ob-html--views)
    (when (eq (overlay-buffer (ob-html--view-overlay view)) (current-buffer))
      (ob-html--close view))))

(defun ob-html-kill ()
  "End all live pages and the browser."
  (interactive)
  (mapc #'ob-html--close ob-html--views)
  (setq ob-html--state nil
        ob-html--queue nil)
  (when ob-html--start-timer
    (cancel-timer ob-html--start-timer)
    (setq ob-html--start-timer nil))
  (when ob-html--timer
    (cancel-timer ob-html--timer)
    (setq ob-html--timer nil))
  (when ob-html--socket
    (ignore-errors (websocket-close ob-html--socket))
    (setq ob-html--socket nil))
  (when (process-live-p ob-html--process)
    (delete-process ob-html--process))
  (setq ob-html--process nil)
  (clrhash ob-html--callbacks)
  (when ob-html--directory
    (ignore-errors (delete-directory ob-html--directory t))
    (setq ob-html--directory nil)))

;;;; Mouse

(defun ob-html--view-at-event (event)
  "Return the view the mouse EVENT is on and its position in the page.
The value is (VIEW X . Y), or nil if EVENT is not on a view."
  (let* ((posn (event-start event))
         (window (posn-window posn))
         (point (posn-point posn))
         (xy (posn-object-x-y posn)))
    (when (and (windowp window) (integerp point) (posn-image posn) xy)
      (with-current-buffer (window-buffer window)
        (when-let* ((view (cl-some (lambda (ov) (overlay-get ov 'ob-html-view))
                                   (overlays-at point))))
          (cons view xy))))))

(defun ob-html--modifiers (event)
  "Return the CDP modifier bits of EVENT."
  (let ((modifiers (event-modifiers event)))
    (logior (if (memq 'meta modifiers) 1 0)
            (if (memq 'control modifiers) 2 0)
            (if (memq 'super modifiers) 4 0)
            (if (memq 'shift modifiers) 8 0))))

(defun ob-html--send-mouse (view type xy &rest more)
  "Send a mouse event of TYPE at XY, a cons, to the page of VIEW.
MORE is a plist of further parameters of Input.dispatchMouseEvent."
  (ob-html--send "Input.dispatchMouseEvent"
                 (append (list :type type :x (car xy) :y (cdr xy)) more)
                 (ob-html--view-session view)))

(defun ob-html-mouse-press (event)
  "Send the mouse button press EVENT, and what follows it, to its page.
The page gets the press, the motion while the button is held and the
release, and keeps the keyboard afterwards (`ob-html-focus-mode')."
  (interactive "e")
  (pcase (ob-html--view-at-event event)
    (`(,view . ,xy)
     (let* ((button (pcase (event-basic-type event)
                      ('mouse-2 "middle") ('mouse-3 "right") (_ "left")))
            (held (pcase button ("middle" 4) ("right" 2) (_ 1)))
            (modifiers (ob-html--modifiers event))
            (count (max 1 (event-click-count event)))
            next)
       (select-window (posn-window (event-start event)))
       (ob-html--focus view)
       (ob-html--send-mouse view "mousePressed" xy :button button
                            :buttons held :clickCount count
                            :modifiers modifiers)
       (track-mouse
         (while (mouse-movement-p (setq next (read-event)))
           (pcase (ob-html--view-at-event next)
             (`(,(pred (eq view)) . ,at)
              (setq xy at)
              (ob-html--send-mouse view "mouseMoved" xy :button button
                                   :buttons held :modifiers modifiers)))))
       (pcase (and (consp next) (ob-html--view-at-event next))
         (`(,(pred (eq view)) . ,at) (setq xy at)))
       (ob-html--send-mouse view "mouseReleased" xy :button button
                            :buttons 0 :clickCount count
                            :modifiers modifiers)))))

(defvar ob-html--last-motion 0
  "Time the last pointer motion was sent to a page.")

(defun ob-html-mouse-motion (event)
  "Send the pointer motion EVENT to the focused page, if it is on it."
  (interactive "e")
  (pcase (ob-html--view-at-event event)
    (`(,(pred (eq ob-html--focused)) . ,xy)
     (when (> (- (float-time) ob-html--last-motion) 0.03)
       (setq ob-html--last-motion (float-time))
       (ob-html--send-mouse ob-html--focused "mouseMoved" xy
                            :button "none" :buttons 0)))))

(defvar ob-html-focus-mode-map)

(defun ob-html--pass-event (event)
  "Do what EVENT, not a key, does without a focused page.
The command is looked up below the keymaps of this file.  A double or
triple event without a binding does what the single one does, as in
the command loop."
  (let* ((maps (append (remq ob-html-focus-mode-map (current-minor-mode-maps))
                       (delq nil (list (current-local-map)))
                       (list (current-global-map))))
         (single (event-convert-list
                  (append (seq-difference (event-modifiers event)
                                          '(double triple click))
                          (list (event-basic-type event)))))
         (binding (seq-some (lambda (type)
                              (let ((found (lookup-key maps (vector type))))
                                (and found (not (numberp found)) found)))
                            (list (car event) single)))
         (command (or (command-remapping binding) binding)))
    (when (commandp command)
      (setq this-command command)
      (call-interactively command nil (vector event)))))

(defun ob-html-wheel (event)
  "Scroll the focused page by the wheel EVENT, if the pointer is on it.
Elsewhere the wheel does what it does without a focused page."
  (interactive "e")
  (pcase (ob-html--view-at-event event)
    (`(,(pred (eq ob-html--focused)) . ,xy)
     (let* ((type (event-basic-type event))
            (sideways (memq type '(wheel-left wheel-right mouse-6 mouse-7)))
            ;; A touchpad's events carry the distance in pixels, as
            ;; (X . Y); a wheel's do not, and scroll a fixed step.
            (pixels (nth 4 event))
            (distance (if (consp pixels)
                          (abs (round (if sideways (car pixels) (cdr pixels))))
                        ob-html-scroll-step))
            (step (if (memq type '(wheel-up mouse-4 wheel-left mouse-6))
                      (- distance)
                    distance)))
       (ob-html--send-mouse ob-html--focused "mouseWheel" xy
                            :deltaX (if sideways step 0)
                            :deltaY (if sideways 0 step)
                            :modifiers (ob-html--modifiers event))))
    (_ (ob-html--pass-event event))))

(defun ob-html-touch-end (event)
  "Ignore the end of a touchpad scroll, EVENT, on the focused page.
Elsewhere it does what it does without a focused page, which with
`pixel-scroll-precision-mode' is to let the buffer coast on."
  (interactive "e")
  (pcase (ob-html--view-at-event event)
    (`(,(pred (eq ob-html--focused)) . ,_))
    (_ (ob-html--pass-event event))))

(defvar-keymap ob-html-view-map
  :doc "Keymap on a live page."
  "<down-mouse-1>" #'ob-html-mouse-press
  "<down-mouse-2>" #'ob-html-mouse-press
  "<down-mouse-3>" #'ob-html-mouse-press
  "<mouse-1>" #'ignore
  "<mouse-2>" #'ignore
  "<mouse-3>" #'ignore
  "<drag-mouse-1>" #'ignore
  "<drag-mouse-2>" #'ignore
  "<drag-mouse-3>" #'ignore)

(defvar ob-html-focused-view-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map ob-html-view-map)
    ;; The double and triple events too: a fast scroll sends them, and
    ;; unbound here they would be taken by the default binding of
    ;; `ob-html-focus-mode-map' before becoming single ones.
    (dolist (count '("" "double-" "triple-"))
      (dolist (wheel '("wheel-up" "wheel-down" "wheel-left" "wheel-right"
                       "mouse-4" "mouse-5" "mouse-6" "mouse-7"))
        (define-key map (vector (intern (concat count wheel)))
                    #'ob-html-wheel)))
    (define-key map [touch-end] #'ob-html-touch-end)
    map)
  "Keymap on the live page that has the keyboard.
The wheel is bound here and not in `ob-html-focus-mode-map': the
keymap of a scrolling minor mode (`pixel-scroll-precision-mode', which
ultra-scroll turns on) can come before that one, and a keymap on the
text comes before all minor modes.  On a page without the keyboard
the wheel is not bound, and scrolls the buffer.")

;;;; Keyboard

(defconst ob-html--named-keys
  '((return "Enter" 13 "\r") (tab "Tab" 9) (backspace "Backspace" 8)
    (escape "Escape" 27) (delete "Delete" 46) (insert "Insert" 45)
    (left "ArrowLeft" 37) (up "ArrowUp" 38)
    (right "ArrowRight" 39) (down "ArrowDown" 40)
    (home "Home" 36) (end "End" 35) (prior "PageUp" 33) (next "PageDown" 34)
    (f1 "F1" 112) (f2 "F2" 113) (f3 "F3" 114) (f4 "F4" 115)
    (f5 "F5" 116) (f6 "F6" 117) (f7 "F7" 118) (f8 "F8" 119)
    (f9 "F9" 120) (f10 "F10" 121) (f11 "F11" 122) (f12 "F12" 123))
  "Keys without a character: (EMACS-KEY DOM-KEY KEY-CODE [TEXT]).
DOM-KEY is also the key's DOM code.")

(defun ob-html--key-params (event)
  "Return the Input.dispatchKeyEvent parameters of the key EVENT.
The value is a plist without :type, or nil if EVENT is not a key the
page can get."
  (let* ((event (pcase event
                  ;; As characters these are C-m, C-i, C-[ and DEL.
                  (?\r 'return) (?\t 'tab) (?\e 'escape) (?\d 'backspace)
                  (_ event)))
         ;; `event-basic-type' is nil for a key symbol Emacs has not
         ;; read yet.
         (base (if (symbolp event)
                   (car (internal-event-symbol-parse-modifiers event))
                 (event-basic-type event)))
         (modifiers (ob-html--modifiers event))
         (named (assq base ob-html--named-keys)))
    (cond
     (named
      (append (list :key (nth 1 named) :code (nth 1 named)
                    :windowsVirtualKeyCode (nth 2 named)
                    :modifiers modifiers)
              (and (nth 3 named) (zerop (logand modifiers 7))
                   (list :text (nth 3 named)))))
     ((characterp base)
      (let* ((char (if (memq 'shift (event-modifiers event)) (upcase base) base))
             (key (string char))
             (code (cond ((<= ?a base ?z) (format "Key%c" (upcase base)))
                         ((<= ?0 base ?9) (format "Digit%c" base))
                         ((eq base ?\s) "Space"))))
        (append (list :key key
                      :windowsVirtualKeyCode
                      (if (or (<= ?a base ?z) (<= ?0 base ?9) (eq base ?\s))
                          (upcase base)
                        0)
                      :modifiers modifiers)
                (and code (list :code code))
                ;; A key with Control, Alt or Super types nothing.
                (and (zerop (logand modifiers 7)) (list :text key))))))))

(defun ob-html-send-key ()
  "Send the key just typed to the focused page.
A mouse button pressed outside the page ends the focus and is then
handled by Emacs.  Any other event that is not a key, such as the
wheel outside the page, is handled by Emacs and keeps the focus."
  (interactive)
  (let* ((event last-input-event)
         (params (and (or (integerp event) (symbolp event))
                      (ob-html--key-params event)))
         (session (and ob-html--focused
                       (ob-html--view-session ob-html--focused))))
    (cond
     (params
      (ob-html--send "Input.dispatchKeyEvent"
                     (append (list :type (if (plist-get params :text)
                                             "keyDown"
                                           "rawKeyDown"))
                             params)
                     session)
      (ob-html--send "Input.dispatchKeyEvent"
                     (append (list :type "keyUp")
                             (cl-loop for (key value) on params by #'cddr
                                      unless (eq key :text)
                                      append (list key value)))
                     session))
     ((not (consp event)))
     ((string-match-p "\\`mouse-[1-3]\\'"
                      (symbol-name (event-basic-type event)))
      (ob-html-focus-mode -1)
      (push event unread-command-events))
     (t (ob-html--pass-event event)))))

(defun ob-html-unfocus ()
  "Give the keyboard back to Emacs."
  (interactive)
  (ob-html-focus-mode -1))

(defvar-keymap ob-html-focus-mode-map
  :doc "Keymap while a live page has the keyboard: every key goes to it."
  "<t>" #'ob-html-send-key
  "C-g" #'ob-html-unfocus
  "<mouse-movement>" #'ob-html-mouse-motion)

(define-minor-mode ob-html-focus-mode
  "Send keys, the wheel and pointer motion to a live page.
A click on a live page turns this on.  \\[ob-html-unfocus] or a click
elsewhere turns it off."
  :lighter " HTML-focus"
  (if (and ob-html-focus-mode ob-html--focused)
      (progn
        (overlay-put (ob-html--view-overlay ob-html--focused)
                     'keymap ob-html-focused-view-map)
        ;; Motion events are only generated while this is non-nil.
        (setq-local track-mouse t))
    (when ob-html--focused
      (overlay-put (ob-html--view-overlay ob-html--focused)
                   'keymap ob-html-view-map))
    (setq ob-html-focus-mode nil
          ob-html--focused nil)
    (kill-local-variable 'track-mouse)))

(defun ob-html--focus (view)
  "Give the keyboard to VIEW."
  (with-current-buffer (overlay-buffer (ob-html--view-overlay view))
    (ob-html-focus-mode -1)
    (setq ob-html--focused view)
    (ob-html-focus-mode 1)
    (message "%s" (substitute-command-keys
                   "Keys go to the page; \\[ob-html-unfocus] gives them back"))))

;;;; Babel

(defconst ob-html--placeholder "live page"
  "The result of an html block in the file, which its page is shown over.")

(defvar ob-html--pending nil
  "The page to show once the result of the executing block is inserted.
A list (MARKER BODY WIDTH HEIGHT), MARKER being at the block.")

(defun ob-html--page (body params)
  "Return (BODY WIDTH HEIGHT), the page of a block with BODY and PARAMS.
PARAMS are the header arguments; :width and :height size the page."
  (let ((size (lambda (key default)
                (let ((value (cdr (assq key params))))
                  (if (and (integerp value) (> value 0)) value default)))))
    (list (org-babel-expand-body:generic body params)
          (funcall size :width ob-html-width)
          (funcall size :height ob-html-height))))

(defun ob-html--result-region ()
  "Return (BEG . END), the text of the result of the block at point, or nil.
The text is without the result's keyword and the blank lines after it."
  (when-let* ((result (org-babel-where-is-src-block-result)))
    (save-excursion
      (goto-char result)
      (let ((end (save-excursion
                   (goto-char (org-babel-result-end))
                   (skip-chars-backward " \t\n")
                   (point)))
            (beg (line-beginning-position 2)))
        (and (< beg end) (cons beg end))))))

(defun org-babel-execute:html (body params)
  "Show BODY, an HTML document, live as the result of its block.
PARAMS are the header arguments; :width and :height size the page."
  (ob-html--check)
  (setq ob-html--pending
        (cons (copy-marker (or (org-babel-where-is-src-block-head) (point)))
              (ob-html--page body params)))
  ob-html--placeholder)

(defun ob-html--show-pending ()
  "Display the page of the html block just executed over its result."
  (when-let* ((pending ob-html--pending))
    (setq ob-html--pending nil)
    (pcase-let ((`(,marker ,body ,width ,height) pending))
      (when (eq (marker-buffer marker) (current-buffer))
        ;; The views of the result this one replaced.
        (ob-html--poll)
        (save-excursion
          (goto-char marker)
          (pcase (ob-html--result-region)
            (`(,beg . ,end) (ob-html--display beg end body width height)))))
      (set-marker marker nil))))

(defun ob-html--align-string (canvas)
  "Return the string that aligns CANVAS as `org-image-align' aligns images.
Nil when images are not aligned, or aligned left.  Org puts the same
string before an aligned image; it is displayed before the page."
  (let ((align-to (pcase (bound-and-true-p org-image-align)
                    ('center `(- center (0.5 . ,canvas)))
                    ('right `(- right ,canvas)))))
    (when align-to
      (propertize " " 'face 'default 'display `(space :align-to ,align-to)))))

(defun ob-html--display (beg end body width height)
  "Show the HTML document BODY live over the text from BEG to END.
WIDTH and HEIGHT are the size of the page in pixels."
  (ob-html--ensure-browser)
  (let* ((n (cl-incf ob-html--counter))
         (file (expand-file-name (format "page-%d.html" n) ob-html--directory))
         ;; :scale 1 keeps one page pixel on one image pixel, so that a
         ;; position in the image is a position in the page.
         (canvas (list 'image :type 'canvas
                       :id (intern (format "ob-html-canvas-%d" n))
                       :data-width width :data-height height
                       :scale 1))
         (ov (make-overlay beg end nil t))
         (view (ob-html--make-view :canvas canvas :overlay ov
                                   :width width :height height :file file)))
    (let ((coding-system-for-write 'utf-8))
      (write-region body nil file nil 'silent))
    (overlay-put ov 'ob-html-view view)
    (overlay-put ov 'display canvas)
    (overlay-put ov 'before-string (ob-html--align-string canvas))
    (overlay-put ov 'keymap ob-html-view-map)
    (overlay-put ov 'evaporate t)
    (overlay-put ov 'pointer 'arrow)
    (overlay-put ov 'help-echo "mouse-1: use the page")
    (embr-canvas-clear canvas)
    (add-hook 'kill-buffer-hook #'ob-html--close-buffer-views nil t)
    (ob-html--open view)
    view))

(add-hook 'org-babel-after-execute-hook #'ob-html--show-pending)

;;;; Restoring pages

(defvar-local ob-html--to-restore nil
  "Markers at placeholders that came into sight, for `ob-html--restore'.")

(defun ob-html--note-placeholders (beg end)
  "Note the placeholders from BEG to END, text that is coming into sight.
Jit-lock calls this as redisplay draws the text.  It only notes them;
a timer right after redisplay shows their pages."
  (when ob-html-restore
    (save-excursion
      (save-match-data
        (goto-char beg)
        (forward-line 0)
        (let ((was ob-html--to-restore)
              (placeholder (concat "^[ \t]*: " (regexp-quote ob-html--placeholder)
                                   "[ \t]*$")))
          (while (re-search-forward placeholder end t)
            (unless (ob-html--view-at (match-beginning 0))
              (push (copy-marker (match-beginning 0)) ob-html--to-restore)))
          (when (and ob-html--to-restore (not was))
            (run-with-timer 0 nil #'ob-html--restore (current-buffer)))))))
  nil)

(defun ob-html--view-at (pos)
  "Return the view displayed at POS, or nil."
  (cl-some (lambda (ov) (overlay-get ov 'ob-html-view)) (overlays-at pos)))

(defun ob-html--trusted-p (body)
  "Non-nil if an html block with BODY runs without asking."
  (if (functionp org-confirm-babel-evaluate)
      (not (funcall org-confirm-babel-evaluate "html" body))
    (not org-confirm-babel-evaluate)))

(defun ob-html--restore (buffer)
  "Show the pages of the placeholders noted in BUFFER."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (let ((markers ob-html--to-restore))
        (setq ob-html--to-restore nil)
        (when (condition-case nil (progn (ob-html--check) t) (user-error nil))
          (dolist (marker markers)
            (condition-case err
                (ob-html--restore-at marker)
              (error (message "ob-html: %s" (error-message-string err))))))
        (mapc (lambda (marker) (set-marker marker nil)) markers)))))

(defun ob-html--restore-at (pos)
  "Show the page of the html block whose placeholder result starts at POS.
Do nothing unless the text at POS is the whole result of an html
block, no page shows there yet, and the block runs without asking."
  (save-excursion
    (goto-char pos)
    (unless (ob-html--view-at (point))
      ;; From the placeholder over its #+RESULTS: line to the block.
      (forward-line -1)
      (skip-chars-backward " \t\n")
      (when-let* ((head (org-babel-where-is-src-block-head)))
        (goto-char head)
        (let ((info (org-babel-get-src-block-info t)))
          (when (equal (car info) "html")
            (pcase-let ((`(,body ,width ,height)
                         (ob-html--page (nth 1 info) (nth 2 info))))
              (pcase (ob-html--result-region)
                ((and `(,beg . ,end)
                      (guard (= beg pos))
                      (guard (ob-html--trusted-p body)))
                 (ob-html--display beg end body width height))))))))))

(defun ob-html--setup-restore ()
  "Show pages of placeholders in this Org buffer as they come into sight."
  (jit-lock-register #'ob-html--note-placeholders))

(add-hook 'org-mode-hook #'ob-html--setup-restore)

(provide 'ob-html)
;;; ob-html.el ends here
