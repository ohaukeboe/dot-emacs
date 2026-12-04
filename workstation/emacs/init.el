;; -*- lexical-binding: t; -*-
;; Emacs init file responsible for either loading the tangled configuration
;; file, byte-compiled if it has been, or tangling and loading the literate
;; org configuration file.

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

(defun my/init-compile-config (config-el)
  "Byte-compile CONFIG-EL to config.elc in a batch Emacs.
The tangled file is loaded as source on the start that tangles it, and
compiled in the background for the starts after that.  The batch Emacs
writes the result under another name and renames it only if

- no macro was compiled as a function call: a macro of a package that is
  not loaded when its use is compiled ends up in the compiler's list of
  unknown functions, and such a file would fail where the source works;
- CONFIG-EL did not change while it was being compiled.

Otherwise there is no config.elc and Emacs keeps loading the source."
  (let* ((elc (concat config-el "c"))
         (tmp (concat config-el "c.tmp"))
         (form
          ;; bytecomp first: its variables have to be special before the
          ;; `let' below binds them.
          `(progn
             (require 'bytecomp)
             (let* ((unknown nil)
                    (stamp (file-attribute-modification-time
                            (file-attributes ,config-el)))
                    (byte-compile-dest-file-function (lambda (_file) ,tmp))
                    (byte-compile-log-warning-function
                  (lambda (string &optional _position _fill level)
                    ;; Errors go to the process buffer; the warnings would
                    ;; only drown them.
                    (unless (eq level :warning)
                      (message "%s" string))
                    (when (string-match-p "not known to be defined" string)
                      (let ((start 0))
                        (while (string-match "[^][ \t\n,.:()‘’`']+" string start)
                          (push (match-string 0 string) unknown)
                          (setq start (match-end 0))))))))
             (package-activate-all)
             ;; The directories config.org adds for the packages in packages/.
             (let ((dir (expand-file-name "packages" user-emacs-directory)))
               (add-to-list 'load-path dir)
               (dolist (subdir (directory-files dir t "^[^.]"))
                 (when (file-directory-p subdir)
                   (add-to-list 'load-path subdir))))
             (unless (byte-compile-file ,config-el)
               (error "Compiling %s failed" ,config-el))
             (let ((macros (seq-filter (lambda (name) (macrop (intern-soft name)))
                                       (delete-dups unknown))))
               (cond
                (macros
                 (delete-file ,tmp)
                 (error "Not using the compiled config: %s compiled as function calls"
                        (string-join macros ", ")))
                ((not (equal stamp (file-attribute-modification-time
                                    (file-attributes ,config-el))))
                 (delete-file ,tmp))
                (t (rename-file ,tmp ,elc t))))))))
    (make-process
     :name "compile-config"
     :buffer " *compile-config*"
     :noquery t
     :command (list (expand-file-name invocation-name invocation-directory)
                    "--batch"
                    (concat "--init-directory=" (expand-file-name user-emacs-directory))
                    "--eval" (prin1-to-string form))
     :sentinel (lambda (process _event)
                 (when (and (eq (process-status process) 'exit)
                            (/= (process-exit-status process) 0))
                   (message "Compiling config.el failed; see %s"
                            (process-buffer process)))))))

;; Don't attempt to find/apply special file handlers to files loaded during
;; startup.
(let* ((file-name-handler-alist nil)
       (config-org (expand-file-name "config.org" user-emacs-directory))
       (config-el (expand-file-name "config.el" user-emacs-directory))
       (config-elc (concat config-el "c"))
       (org-time (nth 5 (file-attributes config-org 'integer)))
       (el-time (and (file-exists-p config-el)
                     (nth 5 (file-attributes config-el 'integer)))))
  (if (and el-time
           (time-less-p org-time el-time))
      ;; The configuration is tangled already: load it, compiled if the
      ;; compiled file belongs to this config.el.
      (load (if (file-newer-than-file-p config-elc config-el)
                config-elc
              config-el)
            nil 'nomessage 'nosuffix)
    ;; Otherwise use org-babel to tangle and load the configuration, and
    ;; compile it for the next start.
    (require 'org)
    (delete-file config-el)
    (delete-file config-elc)
    (org-babel-load-file config-org)
    (my/init-compile-config config-el)))
