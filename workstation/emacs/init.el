;; -*- lexical-binding: t; -*-
;; Emacs init file responsible for either loading a pre-compiled configuration
;; file or tangling and loading a literate org configuration file.

;; Because nix home-manager uses symlinks and sets the changed time
;; for the actual file being pointed at to 0 (unix epoch) we have to
;; make sure to read the time of the symlink itself

;; Workarounds for Org main (34203cd, 2026-12-04), which uses two symbols from
;; files nothing loads first. They must come before anything loads Org,
;; including the tangle below. Drop them once Org main fixes this
;; (workstation/emacs/org-main.nix).
;; - `org-mode' fontifies with `org-archive-tag', a defconst in org-archive.el,
;;   and fails with void-variable. org-archive's defconst later sets the same
;;   value.
;; - `org-mode' puts `org-check-running-clock' (org-clock.el) on
;;   `kill-buffer-hook', so killing an Org buffer fails with void-function.
(defvar org-archive-tag "ARCHIVE")
(autoload 'org-check-running-clock "org-clock")

;; Don't attempt to find/apply special file handlers to files loaded during
;; startup.
(let ((file-name-handler-alist nil)
      (config-org (expand-file-name "config.org" user-emacs-directory))
      (config-elc (expand-file-name "config.el" user-emacs-directory)))
  (let* ((org-time (nth 5 (file-attributes config-org 'integer)))
         (elc-time (and (file-exists-p config-elc)
                        (nth 5 (file-attributes config-elc 'integer)))))
    ;; If config is pre-compiled, then load that
    (if (and elc-time
             (time-less-p org-time elc-time))
        (load-file config-elc)
      ;; Otherwise use org-babel to tangle and load the configuration
      (require 'org)
      (delete-file config-elc)
      (org-babel-load-file config-org))))
