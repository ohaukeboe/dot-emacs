;;; render.el --- Render one Org file with the config's look -*- lexical-binding: t; -*-
;; Loaded by render.sh in `emacs -Q' on a headless Wayland compositor.
;; Evaluates the elisp blocks of the config.org headings in
;; RENDER_SECTIONS (comma-separated), opens RENDER_FILE, evaluates
;; RENDER_EVAL if set, and writes the frame as PNG to RENDER_OUT.
;; *Messages* goes to RENDER_OUT.log.

(require 'org)
(require 'use-package)
;; Stand-ins for helpers defined elsewhere in config.org.
(defun font-exists-p (f) (x-list-fonts f))
(defun my/nextcloud-dir-expand (&rest _) nil)

(defun render--section (heading)
  "Return the forms in the elisp blocks under HEADING in config.org."
  (with-temp-buffer
    (insert-file-contents (getenv "RENDER_CONFIG"))
    (goto-char (point-min))
    (re-search-forward (format "^\\*+ %s\n" (regexp-quote heading)))
    (let ((end (save-excursion
                 (if (re-search-forward "^\\*+ " nil t) (match-beginning 0) (point-max))))
          forms)
      (while (re-search-forward "^ *#\\+begin_src elisp\n" end t)
        (let* ((b (point))
               (s (progn (re-search-forward "^ *#\\+end_src")
                         (buffer-substring-no-properties b (match-beginning 0)))))
          (with-temp-buffer
            (insert s)
            (goto-char (point-min))
            (condition-case nil
                (while t (push (read (current-buffer)) forms))
              (end-of-file)))))
      (nreverse forms))))

(set-frame-font "RobotoMono Nerd Font-12" nil t)
(dolist (h (split-string (getenv "RENDER_SECTIONS") "," t "[ \t]+"))
  (dolist (f (render--section h))
    (condition-case err (eval f t)
      (error (message "render: %s: %S" h err)))))
(global-visual-wrap-prefix-mode 1)
(setq inhibit-startup-screen t)

(defun render--dump-log ()
  (with-temp-file (concat (getenv "RENDER_OUT") ".log")
    (insert (with-current-buffer "*Messages*" (buffer-string)))))

(run-at-time 40 nil (lambda () (message "render: timeout") (render--dump-log) (kill-emacs 2)))

(condition-case err
    (let ((file (getenv "RENDER_FILE")) (out (getenv "RENDER_OUT")))
      (find-file file)
      (when (> (length (getenv "RENDER_EVAL")) 0)
        (eval (read (getenv "RENDER_EVAL")) t))
      (set-frame-size (selected-frame) 110 30)
      (delete-other-windows)
      (goto-char (point-max))
      (redisplay t) (sit-for 1) (redisplay t)
      (with-temp-file out
        (set-buffer-multibyte nil)
        (insert (x-export-frames nil 'png)))
      (render--dump-log)
      (kill-emacs 0))
  (error (message "render: error %S" err) (render--dump-log) (kill-emacs 1)))

;;; render.el ends here
