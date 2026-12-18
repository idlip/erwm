;;; erwm-utils-test.el --- Tests for erwm-utils -*- lexical-binding: t; -*-

;;; Commentary:

;; Run with: just test

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'erwm-utils)

(defun erwm-utils-test--with-files (files function)
  "Call FUNCTION with FILES, a list of (PATH . TEXT), as the only XDG data.
PATH starts with home/ (the user's data), system/ or bin/ (PATH).
A file whose TEXT starts with #! is executable."
  (let ((root (make-temp-file "erwm-utils-test-" t)))
    (unwind-protect
        (progn
          (pcase-dolist (`(,path . ,text) files)
            (let ((file (expand-file-name path root)))
              (make-directory (file-name-directory file) t)
              (let ((coding-system-for-write 'utf-8))
                (write-region text nil file nil 'silent))
              (when (string-prefix-p "#!" text)
                (set-file-modes file #o755))))
          (with-environment-variables
              (("XDG_DATA_HOME" (expand-file-name "home" root))
               ("XDG_DATA_DIRS" (expand-file-name "system" root))
               ("PATH" (expand-file-name "bin" root)))
            (funcall function)))
      (delete-directory root t))))

(defun erwm-utils-test--entry (name &rest lines)
  "Return a desktop file for the app NAME, with LINES after its keys."
  (string-join (append (list "[Desktop Entry]" "Type=Application"
                             (concat "Name=" name)
                             (concat "Exec=" (downcase name) " %U"))
                       lines)
               "\n"))

(defun erwm-utils-test--launch (input all)
  "Run `erwm-utils-launch' with ALL, answering INPUT.
Return (COMMAND CHOICES ANNOTATION): what ran, the labels offered and
the annotation of Foot."
  (let (command choices annotation)
    (cl-letf (((symbol-function 'completing-read)
               (lambda (_prompt table &rest _)
                 (setq choices (all-completions "" table)
                       annotation (funcall (alist-get 'annotation-function
                                                      (cdr (funcall table "" nil
                                                                    'metadata)))
                                           "Foot"))
                 input))
              ((symbol-function 'erwm-utils--run)
               (lambda (text) (setq command text))))
      (erwm-utils-launch all))
    (list command choices annotation)))

(ert-deftest erwm-utils-test-exec-of-emacsclient-desktop-runs-in-sh ()
  "The escaped Exec of emacsclient.desktop runs in sh without its field code."
  (let ((command (erwm-utils--exec-command
                  (concat "sh -c \"if [ -n \\\\\"\\\\$*\\\\\" ]; "
                          "then echo files; else echo none; fi\" sh %F"))))
    (with-temp-buffer
      (should (= (call-process "sh" nil t nil "-c" command) 0))
      (should (equal (buffer-string) "none\n")))))

(ert-deftest erwm-utils-test-launch-lists-shown-apps ()
  "Apps show with their comment; hidden, terminal and non-app entries do not."
  (erwm-utils-test--with-files
   `(("home/applications/foot.desktop"
      . ,(erwm-utils-test--entry "Foot" "Comment=A terminal"))
     ("system/applications/cafe.desktop" . ,(erwm-utils-test--entry "Café"))
     ("system/applications/a.desktop" . ,(erwm-utils-test--entry "A" "Hidden=true"))
     ("system/applications/b.desktop" . ,(erwm-utils-test--entry "B" "NoDisplay=true"))
     ("system/applications/c.desktop" . ,(erwm-utils-test--entry "C" "Terminal=true"))
     ("system/applications/d.desktop"
      . "[Desktop Entry]\nType=Link\nName=D\nExec=d")
     ("system/applications/broken.desktop" . "[Desktop Entry]\nnot a key"))
   (lambda ()
     (let ((inhibit-message t))
       (should (equal (erwm-utils-test--launch "Foot" nil)
                      '("foot" ("Foot" "Café") "  A terminal")))))))

(ert-deftest erwm-utils-test-launch-with-prefix-adds-actions-and-programs ()
  "A prefix adds listed actions and the executable programs on PATH."
  (erwm-utils-test--with-files
   `(("system/applications/browser.desktop"
      . ,(concat (erwm-utils-test--entry "Browser" "Actions=private;")
                 "\n[Desktop Action private]\nName=Private"
                 "\nExec=browser --private %U"))
     ("bin/my tool" . "#!/bin/sh")
     ("bin/.hidden" . "#!/bin/sh")
     ("bin/notes" . "text"))
   (lambda ()
     (should (equal (cadr (erwm-utils-test--launch "x" nil)) '("Browser")))
     (should (equal (erwm-utils-test--launch "Browser: Private" t)
                    '("browser --private"
                      ("Browser" "Browser: Private" "my tool") nil)))
     (should (equal (car (erwm-utils-test--launch "my tool" t)) "my\\ tool")))))

(ert-deftest erwm-utils-test-launch-runs-typed-text ()
  "Text that matches no app runs as typed; empty text is refused."
  (erwm-utils-test--with-files
   nil
   (lambda ()
     (should (equal (car (erwm-utils-test--launch "foot -e htop" nil))
                    "foot -e htop"))
     (should-error (erwm-utils-test--launch "" nil) :type 'user-error))))

(ert-deftest erwm-utils-test-run-uses-home-and-systemd-scope ()
  "An app starts from home, in a systemd scope when systemd-run exists."
  (let ((default-directory "/nonexistent/")
        runs)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest arguments)
                 (push (list default-directory (plist-get arguments :command))
                       runs))))
      (cl-letf (((symbol-function 'executable-find) #'ignore))
        (erwm-utils--run "foot"))
      (cl-letf (((symbol-function 'executable-find) (lambda (_) "/bin/x")))
        (erwm-utils--run "foot")))
    (should (equal runs
                   `((,(expand-file-name "~/")
                      ("systemd-run" "--user" "--scope" "--quiet"
                       "--slice=app.slice" "--" "sh" "-c" "foot"))
                     (,(expand-file-name "~/") ("sh" "-c" "foot")))))))

(provide 'erwm-utils-test)
;;; erwm-utils-test.el ends here
