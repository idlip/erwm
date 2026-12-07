;;; erwm-test.el --- Tests for erwm -*- lexical-binding: t; -*-

;;; Commentary:

;; Run with: just test

;;; Code:

(require 'ert)
(require 'erwm)

(defconst erwm-test--source
  (expand-file-name "../erwm.el"
                    (file-name-directory (or load-file-name buffer-file-name)))
  "File name of the erwm source.")

(defun erwm-test--fresh-emacs-output (form)
  "Return what FORM prints in a new `emacs -Q --batch'.
This test file has loaded erwm already, so a clean state needs a new
Emacs."
  (with-temp-buffer
    (call-process (expand-file-name invocation-name invocation-directory)
                  nil t nil "-Q" "--batch" "--eval" (format "%S" form))
    (buffer-string)))

(ert-deftest erwm-test-load-binds-no-global-keys ()
  "Loading erwm leaves the global keymap unchanged."
  (should
   (equal "t"
          (erwm-test--fresh-emacs-output
           ;; A text snapshot, because `copy-keymap' shares the prefix
           ;; maps reached through symbols, such as the one under C-c.
           ;; The first snapshot autoloads facemenu and kmacro, which
           ;; add bindings, so it is thrown away.
           `(let ((before (progn (substitute-command-keys "\\{global-map}")
                                 (substitute-command-keys "\\{global-map}"))))
              (load ,erwm-test--source nil t)
              (princ (equal before
                            (substitute-command-keys "\\{global-map}"))))))))

(provide 'erwm-test)
;;; erwm-test.el ends here
