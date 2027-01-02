;;; erwm-utils-test.el --- Tests for erwm-utils -*- lexical-binding: t; -*-

;;; Commentary:

;; Run with: just test

;;; Code:

(require 'ert)
(require 'cl-lib)
;; Loaded before any stub: a first load inside `cl-letf' would bring the
;; real functions back.
(require 'dbus)
(require 'erwm-utils)

(defun erwm-utils-test--with-files (files function)
  "Call FUNCTION with FILES, a list of (PATH . TEXT), as the only XDG data.
PATH starts with home/ (the user's data), system/, config/ or bin/ (PATH).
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
               ("XDG_CONFIG_HOME" (expand-file-name "config" root))
               ("XDG_CONFIG_DIRS" (expand-file-name "config" root))
               ("PATH" (expand-file-name "bin" root)))
            (let ((xdg-mime-table nil))
              (funcall function))))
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
              ((symbol-function 'erwm-utils-run)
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

(ert-deftest erwm-utils-test-run-uses-this-directory-and-systemd-scope ()
  "An app starts in `default-directory', in a systemd scope when systemd-run exists."
  (let ((default-directory "/somewhere/")
        runs)
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest arguments)
                 (push (list default-directory (plist-get arguments :command))
                       runs))))
      (cl-letf (((symbol-function 'executable-find) #'ignore))
        (erwm-utils-run "foot"))
      (cl-letf (((symbol-function 'executable-find) (lambda (_) "/bin/x")))
        (erwm-utils-run "foot")))
    (should (equal runs
                   '(("/somewhere/"
                      ("systemd-run" "--user" "--scope" "--quiet"
                       "--slice=app.slice" "--" "sh" "-c" "foot"))
                     ("/somewhere/" ("sh" "-c" "foot")))))))

(ert-deftest erwm-utils-test-move-to-tab ()
  "Moving a buffer to another tab shows it there and keeps this tab;
moving it to this tab changes nothing."
  (let ((buffer (generate-new-buffer "moving")))
    (unwind-protect
        (progn
          (tab-bar-new-tab)
          (tab-bar-select-tab 1)
          (switch-to-buffer buffer)
          (erwm-utils-move-to-tab 1)
          (should (eq (window-buffer) buffer))
          (erwm-utils-move-to-tab 2)
          (should (eq (tab-bar--current-tab-index) 0))
          (should-not (eq (window-buffer) buffer))
          (tab-bar-select-tab 2)
          (should (eq (window-buffer) buffer)))
      (tab-bar-close-other-tabs)
      (kill-buffer buffer))))

(ert-deftest erwm-utils-test-terminal ()
  "The terminal runs the kitty command with the colours, or eshell without kitty.
Only the command's first word must be a program.  Starting kitty
makes theme changes recolour it and kitty buffers track directories."
  (let ((erwm-utils-terminal-command "kitty --config /tmp/kitty.conf")
        (enable-theme-functions nil)
        (disable-theme-functions nil)
        (erwm-app-mode-hook nil)
        (runs nil)
        (found nil))
    (cl-letf (((symbol-function 'erwm-utils-run)
               (lambda (command) (push (list 'run command) runs)))
              ((symbol-function 'eshell)
               (lambda (new) (push (list 'eshell new) runs)))
              ((symbol-function 'erwm-utils--terminal-colors)
               (lambda () '("-o" "foreground=#ffffff")))
              ((symbol-function 'erwm-utils--kitty-control)
               (lambda () '("--listen-on=unix:/run/kitty-{kitty_pid}"))))
      (cl-letf (((symbol-function 'executable-find)
                 (lambda (program) (push program found))))
        (erwm-utils-terminal))
      (cl-letf (((symbol-function 'executable-find) #'ignore))
        (erwm-utils-terminal)))
    (should (equal found '("kitty")))
    (should (equal enable-theme-functions '(erwm-utils--recolor-terminals)))
    (should (equal disable-theme-functions '(erwm-utils--recolor-terminals)))
    (should (equal erwm-app-mode-hook '(erwm-utils-terminal-track-directory)))
    (should (equal runs `((eshell t)
                          (run ,(mapconcat
                                 #'identity
                                 (cons "kitty --config /tmp/kitty.conf"
                                       (mapcar #'shell-quote-argument
                                               '("-o" "foreground=#ffffff"
                                                 "--listen-on=unix:/run/kitty-{kitty_pid}")))
                                 " ")))))))

(ert-deftest erwm-utils-test-terminal-recolor-reaches-each-kitty-socket ()
  "A theme change sends the palette to each kitty with a socket, null for none.
A kitty that erwm did not start has no socket and is left alone."
  (let ((runtime (make-temp-file "erwm-runtime-" t))
        (buffers nil)
        (sent nil))
    (unwind-protect
        (with-environment-variables (("XDG_RUNTIME_DIR" runtime))
          (make-directory (expand-file-name "erwm" runtime))
          (write-region "" nil (expand-file-name "erwm/kitty-1" runtime))
          (pcase-dolist (`(,app-id . ,pid) '(("kitty" . 1) ("kitty" . 2) ("foot" . 1)))
            (with-current-buffer (generate-new-buffer "app")
              (setq erwm--app (erwm--window-create :app-id app-id :pid pid))
              (push (current-buffer) buffers)))
          (cl-letf (((symbol-function 'erwm-utils--terminal-palette)
                     (lambda () '(("foreground" . #xffffff)
                                  ("selection_foreground"))))
                    ((symbol-function 'erwm-utils--kitty-send)
                     (lambda (buffer command payload _callback)
                       (push (list (erwm-app-pid buffer) command payload) sent))))
            (erwm-utils--recolor-terminals 'modus-vivendi))
          (should (equal sent '((1 "set-colors"
                                   ((colors (foreground . #xffffff)
                                            (selection_foreground . :null))
                                    (all . t) (configured . t)))))))
      (mapc #'kill-buffer buffers)
      (delete-directory runtime t))))

(ert-deftest erwm-utils-test-terminal-run-loops-in-kitty ()
  "A command runs through the shell in kitty, inside the g and q loop.
In a project, it runs in the project's root.  A blank command, or no
kitty, is an error."
  (let ((shell-file-name "/bin/sh")
        (shell-command-switch "-c")
        (enable-theme-functions nil)
        (disable-theme-functions nil)
        (erwm-app-mode-hook nil)
        (default-directory "/elsewhere/")
        runs)
    (cl-letf (((symbol-function 'erwm-utils-run)
               (lambda (command) (push (list default-directory command) runs)))
              ((symbol-function 'erwm-utils--terminal-colors) #'ignore)
              ((symbol-function 'erwm-utils--kitty-control) #'ignore)
              ((symbol-function 'project-current) (lambda (_) 'project))
              ((symbol-function 'project-root) (lambda (_) "/project/")))
      (cl-letf (((symbol-function 'executable-find) (lambda (_) "/bin/kitty")))
        (erwm-utils-terminal-run "make test")
        (erwm-utils-terminal-project-run "make test")
        (should-error (erwm-utils-terminal-run " ") :type 'user-error))
      (cl-letf (((symbol-function 'executable-find) #'ignore))
        (should-error (erwm-utils-terminal-run "make test") :type 'user-error)))
    (let ((command (mapconcat #'shell-quote-argument
                              (list "kitty" "--class=kitty-run" "sh" "-c" erwm-utils--run-script
                                    "/bin/sh" "make test")
                              " ")))
      (should (equal runs `(("/project/" ,command) ("/elsewhere/" ,command)))))))

(ert-deftest erwm-utils-test-terminal-run-script-keys ()
  "The loop runs the command, shows its status, reruns on g and ends on q.
Other keys wait; the end of input ends it instead of spinning."
  (with-temp-buffer
    (let ((input (make-temp-file "erwm-keys-" nil nil "xgq")))
      (unwind-protect
          (should (= 0 (call-process "timeout" input t nil "5" "sh" "-c"
                                     erwm-utils--run-script "sh" "echo ran; exit 3")))
        (delete-file input)))
    (should (= 2 (how-many "ran$" (point-min) (point-max))))
    (should (= 2 (how-many (regexp-quote "[exit 3]  g: run again  q: quit")
                           (point-min) (point-max)))))
  (let ((input (make-temp-file "erwm-keys-" nil nil "x")))
    (unwind-protect
        (should (/= 124 (call-process "timeout" input nil nil "5" "sh" "-c"
                                      erwm-utils--run-script "sh" "true")))
      (delete-file input))))

(ert-deftest erwm-utils-test-terminal-control-is-private ()
  "kitty listens on a socket per pid in a 0700 directory, socket requests only.
A wider directory is an error."
  (let ((runtime (make-temp-file "erwm-runtime-" t)))
    (unwind-protect
        (with-environment-variables (("XDG_RUNTIME_DIR" runtime))
          (should (equal (erwm-utils--kitty-control)
                         (list "-o" "allow_remote_control=socket-only"
                               (concat "--listen-on=unix:" runtime
                                       "/erwm/kitty-{kitty_pid}"))))
          (should (= (file-modes (expand-file-name "erwm" runtime)) #o700))
          (set-file-modes (expand-file-name "erwm" runtime) #o755)
          (should-error (erwm-utils--kitty-control) :type 'user-error))
      (delete-directory runtime t))))

(ert-deftest erwm-utils-test-terminal-takes-the-theme-colors ()
  "kitty gets the colours of the default, cursor, region and ANSI faces.
A region without a foreground keeps the text colour (none)."
  (let ((colors '((default "#ffffff" . "#000000")
                  (cursor nil . "#ff8000")
                  (region nil . "#202020")
                  (ansi-color-red "#ff0000")
                  (ansi-color-bright-cyan "#00ffff"))))
    (cl-letf (((symbol-function 'face-foreground)
               (lambda (face &rest _)
                 (car (alist-get face colors '("#808080")))))
              ((symbol-function 'face-background)
               (lambda (face &rest _) (cdr (alist-get face colors))))
              ((symbol-function 'color-values)
               (lambda (color)
                 (mapcar (lambda (start)
                           (* 257 (string-to-number
                                   (substring color start (+ start 2)) 16)))
                         '(1 3 5)))))
      (let ((arguments (erwm-utils--terminal-colors)))
        (should (= (length arguments) 42))
        (should (cl-loop for (flag) on arguments by #'cddr
                         always (equal flag "-o")))
        (dolist (setting '("foreground=#ffffff" "background=#000000"
                           "cursor=#ff8000" "selection_foreground=none"
                           "selection_background=#202020" "color0=#808080"
                           "color1=#ff0000" "color14=#00ffff"))
          (should (member setting arguments)))))))

(ert-deftest erwm-utils-test-kitty-send-round-trip ()
  "A command reaches the socket of the buffer's kitty framed as JSON.
The callback gets the data of the answer once kitty closes."
  (let* ((runtime (make-temp-file "erwm-runtime-" t))
         (request nil)
         (data nil)
         (server (progn
                   (make-directory (expand-file-name "erwm" runtime))
                   (make-network-process
                    :name "erwm-test-kitty" :server t :family 'local :noquery t
                    :service (expand-file-name "erwm/kitty-4242" runtime)
                    :coding 'binary
                    :filter (lambda (process chunk)
                              (setq request (concat request chunk))
                              (when (string-suffix-p "\e\\" request)
                                (process-send-string
                                 process
                                 "\eP@kitty-cmd{\"ok\": true, \"data\": \"caf\\u00e9\"}\e\\")
                                (process-send-eof process)))))))
    (unwind-protect
        (with-environment-variables (("XDG_RUNTIME_DIR" runtime))
          (with-temp-buffer
            (setq erwm--app (erwm--window-create :pid 4242))
            (erwm-utils--kitty-send (current-buffer) "get-text" '((extent . "all"))
                                    (lambda (answer) (setq data answer))))
          (with-timeout (5 (error "kitty's answer did not arrive"))
            (while (not data) (accept-process-output nil 0.05)))
          (should (equal data "café"))
          (should (string-match (rx bos "\eP@kitty-cmd" (group (* anychar)) "\e\\" eos)
                                request))
          (should (equal (json-parse-string (match-string 1 request) :object-type 'alist)
                         '((cmd . "get-text") (version . [0 49 0])
                           (payload (extent . "all"))))))
      (delete-process server)
      (delete-directory runtime t))))

(ert-deftest erwm-utils-test-kitty-data-fails-loudly ()
  "An answer with ok false, or without the frame, is an error.
A large answer, as a TUI's scrollback, is read whole."
  (should (equal (erwm-utils--kitty-data "\eP@kitty-cmd{\"ok\": true}\e\\") nil))
  (let ((text (make-string 500000 ?x)))
    (should (equal (erwm-utils--kitty-data
                    (concat "\eP@kitty-cmd{\"ok\": true, \"data\": \"" text "\"}\e\\"))
                   text)))
  (should-error (erwm-utils--kitty-data
                 "\eP@kitty-cmd{\"ok\": false, \"error\": \"No window\"}\e\\")
                :type 'user-error)
  (should-error (erwm-utils--kitty-data "") :type 'user-error))

(ert-deftest erwm-utils-test-terminal-tracks-only-kitty ()
  "Only a kitty buffer, from s-RET or a run, follows its shell's directory."
  (dolist (case '(("kitty" . t) ("kitty-run" . t) ("foot" . nil)))
    (with-temp-buffer
      (setq erwm--app (erwm--window-create :app-id (car case) :pid 4242))
      (erwm-utils-terminal-track-directory)
      (should (eq (and (memq #'erwm-utils--follow-terminal-directory
                             pre-command-hook)
                       t)
                  (cdr case))))))

(ert-deftest erwm-utils-test-terminal-follows-the-shell-directory ()
  "A kitty buffer takes the directory its shell moved to.
Emacs stands in for kitty: the shell is its child on a pty, after a
helper without a terminal, as kitty starts kitten __atexit__ first."
  (let* ((helper (make-process :name "erwm-test-helper" :connection-type 'pipe
                               :noquery t :sentinel #'ignore
                               :command '("sleep" "30")))
         (start (make-temp-file "erwm-start-" t))
         (moved (make-temp-file "erwm-moved-" t))
         (ready nil)
         (shell (let ((default-directory (file-name-as-directory start)))
                  (make-process
                   :name "erwm-test-shell" :connection-type 'pty :noquery t
                   :sentinel #'ignore :filter (lambda (_ _) (setq ready t))
                   :command (list "sh" "-c" (format "cd %s && echo moved && exec sleep 30"
                                                    (shell-quote-argument moved)))))))
    (unwind-protect
        (with-temp-buffer
          (with-timeout (5 (error "The shell did not move"))
            (while (not ready) (accept-process-output shell 0.1)))
          (setq erwm--app (erwm--window-create :pid (emacs-pid)))
          (erwm-utils--follow-terminal-directory)
          (should (equal (file-truename default-directory)
                         (file-name-as-directory (file-truename moved)))))
      (delete-process shell)
      (delete-process helper)
      (delete-directory start)
      (delete-directory moved))))

(ert-deftest erwm-utils-test-terminal-text-asks-kitty-for-colours ()
  "The text commands ask the buffer's kitty for an extent, with colours
to show it and without to copy it.  A buffer without kitty is an error."
  (let (sent)
    (cl-letf (((symbol-function 'erwm-utils--kitty-send)
               (lambda (buffer command payload _callback)
                 (push (list (buffer-name buffer) command payload) sent))))
      (with-temp-buffer
        (rename-buffer "kitty")
        (setq erwm--app (erwm--window-create :app-id "kitty" :pid 4242))
        (erwm-utils-terminal-scrollback)
        (erwm-utils-terminal-last-output)
        (erwm-utils-terminal-copy-last-output)
        (setf (erwm--window-app-id erwm--app) "foot")
        (should-error (erwm-utils-terminal-scrollback) :type 'user-error)))
    (should (equal sent '(("kitty" "get-text"
                           ((extent . "last_non_empty_output") (ansi . :false)))
                          ("kitty" "get-text"
                           ((extent . "last_non_empty_output") (ansi . t)))
                          ("kitty" "get-text" ((extent . "all") (ansi . t))))))))

(ert-deftest erwm-utils-test-terminal-text-shows-in-a-buffer ()
  "kitty's text shows read-only in kitty's window and directory.
Colours are faces, escape sequences are gone, lines are not wrapped,
and a link is a button whose URL `thing-at-point' sees.  q kills the
buffer and kitty shows again."
  (let ((kitty (generate-new-buffer "kitty"))
        (kitty-window (selected-window)))
    (unwind-protect
        (cl-letf (((symbol-function 'erwm-utils--follow-terminal-directory) #'ignore))
          (with-current-buffer kitty (setq default-directory "/tmp/"))
          (switch-to-buffer kitty)
          (select-window (split-window))
          (switch-to-buffer "*scratch*")
          (erwm-utils--show-terminal-text
           kitty "one \e[31mred\e[m \e]8;;https://example.org\e\\link\e]8;;\e\\\n")
          (should (equal (buffer-string) "one red link\n"))
          (should (seq-some (lambda (overlay)
                              (equal (overlay-start overlay) 5))
                            (overlays-in (point-min) (point-max))))
          (should (button-at 9))
          (should (equal (save-excursion (goto-char 9) (thing-at-point 'url))
                         "https://example.org"))
          (should (eq (selected-window) kitty-window))
          (should (eq (window-buffer) (current-buffer)))
          (should truncate-lines)
          (should buffer-read-only)
          (should goto-address-mode)
          (should compilation-shell-minor-mode)
          (should (eobp))
          (should (equal default-directory "/tmp/"))
          (should-error (erwm-utils--show-terminal-text kitty nil) :type 'user-error)
          (let ((text (current-buffer)))
            (call-interactively (keymap-lookup nil "q"))
            (should-not (buffer-live-p text)))
          (should (eq (window-buffer) kitty)))
      (delete-other-windows)
      (when (string-prefix-p "*kitty text*" (buffer-name))
        (kill-buffer))
      (kill-buffer kitty))))

(ert-deftest erwm-utils-test-terminal-copy-last-output ()
  "The last output goes to the kill ring without trailing blank lines.
No output is an error."
  (let ((kill-ring nil))
    (erwm-utils--copy-terminal-text nil "one\ntwo\n\n")
    (should (equal (car kill-ring) "one\ntwo"))
    (should-error (erwm-utils--copy-terminal-text nil "\n") :type 'user-error)))

(ert-deftest erwm-utils-test-eshell-kitty ()
  "kitty in eshell runs its arguments in a new kitty, or starts one."
  (let (calls)
    (cl-letf (((symbol-function 'erwm-utils-terminal-run)
               (lambda (command) (push (list 'run command) calls)))
              ((symbol-function 'erwm-utils-terminal)
               (lambda () (push '(terminal) calls))))
      (should-not (eshell/kitty "claude" '("a b" 2)))
      (eshell/kitty))
    (should (equal calls `((terminal)
                           (run ,(concat "claude " (shell-quote-argument "a b") " 2")))))))

(ert-deftest erwm-utils-test-command-runs-a-shell-command ()
  "A command made from a shell string runs it and documents it."
  (let ((runs nil)
        (command (erwm-utils-command "noctalia msg lock")))
    (cl-letf (((symbol-function 'erwm-utils-run)
               (lambda (string) (push string runs))))
      (should (commandp command))
      (call-interactively command))
    (should (equal runs '("noctalia msg lock")))
    (should (string-search "noctalia msg lock" (documentation command)))))

(defun erwm-utils-test--open (target input)
  "Run `erwm-utils-open-with' on TARGET, answering INPUT.
Return (COMMAND CHOICES PROMPT): what ran, the names offered, the prompt."
  (let (command choices prompt)
    (cl-letf (((symbol-function 'completing-read)
               (lambda (text table &rest _)
                 (setq prompt text
                       choices (all-completions "" table))
                 input))
              ((symbol-function 'erwm-utils-run)
               (lambda (text) (setq command text))))
      (erwm-utils-open-with target))
    (list command choices prompt)))

(ert-deftest erwm-utils-test-open-url-with-its-scheme-handlers ()
  "A URL offers apps associated with its scheme or listing it, file code filled."
  (erwm-utils-test--with-files
   `(("config/mimeapps.list"
      . ,(concat "[Default Applications]\nx-scheme-handler/https=web.desktop;\n"
                 "[Added Associations]\nx-scheme-handler/https=get.desktop;"))
     ("system/applications/web.desktop"
      . "[Desktop Entry]\nName=Web\nExec=run --forward web @@u %u @@ %i")
     ("system/applications/get.desktop"
      . ,(erwm-utils-test--entry "Get" "NoDisplay=true"))
     ("system/applications/listed.desktop"
      . ,(erwm-utils-test--entry "Listed" "MimeType=text/plain;x-scheme-handler/https;"))
     ("system/applications/other.desktop"
      . ,(erwm-utils-test--entry "Other" "MimeType=text/plain;")))
   (lambda ()
     (should (equal (erwm-utils-test--open "https://a.org/a b" "Web")
                    '("run --forward web @@u https\\://a.org/a\\ b @@"
                      ("Web" "Get" "Listed")
                      "Open with (x-scheme-handler/https): ")))
     (should (equal (car (erwm-utils-test--open "HTTPS://a.org" "Get"))
                    "get HTTPS\\://a.org"))
     (should-error (erwm-utils-test--open "https://a.org" "") :type 'user-error))))

(ert-deftest erwm-utils-test-open-file-by-type-or-typed-command ()
  "A file opens by its xdg-mime type; typed text runs with the full path."
  (erwm-utils-test--with-files
   '(("system/applications/mimeinfo.cache" . "[MIME Cache]\ntext/org=ed.desktop;")
     ("system/applications/ed.desktop"
      . "[Desktop Entry]\nType=Application\nName=Ed\nExec=ed %F"))
   (lambda ()
     (let ((default-directory temporary-file-directory)
           (file (make-temp-file "erwm utils test-" nil ".org")))
       (unwind-protect
           (cl-letf (((symbol-function 'erwm-utils--file-type)
                      (lambda (name)
                        (should (equal name file))
                        "text/org")))
             (should (equal (car (erwm-utils-test--open
                                  (file-name-nondirectory file) "Ed"))
                            (concat "ed " (shell-quote-argument file))))
             (should (equal (car (erwm-utils-test--open file "my viewer"))
                            (concat "my viewer " (shell-quote-argument file)))))
         (delete-file file))))))

(ert-deftest erwm-utils-test-file-type-needs-xdg-mime ()
  "Without xdg-mime the file type is a clear error."
  (cl-letf (((symbol-function 'executable-find) #'ignore))
    (should-error (erwm-utils--file-type "/etc/hosts") :type 'user-error)))

(defun erwm-utils-test--media (players input)
  "Run `erwm-utils-media-next' with PLAYERS, a list of (NAME . STATUS).
A STATUS of error fails to answer.  Answer INPUT when asked.  Return
\(CALL CHOICES): the D-Bus call made and the names offered, or nil."
  (let (call choices)
    (cl-letf (((symbol-function 'dbus-list-names)
               (lambda (_bus) (cons "org.freedesktop.Notifications"
                                    (mapcar #'car players))))
              ((symbol-function 'dbus-get-property)
               (lambda (_bus name &rest _)
                 (let ((status (alist-get name players nil nil #'equal)))
                   (if (eq status 'error)
                       (signal 'dbus-error '("No reply"))
                     status))))
              ((symbol-function 'dbus-call-method)
               (lambda (&rest arguments) (setq call arguments)))
              ((symbol-function 'completing-read)
               (lambda (_prompt names &rest _) (setq choices names) input)))
      (let ((inhibit-message t))
        (erwm-utils-media-next)))
    (list call choices)))

(ert-deftest erwm-utils-test-media-takes-the-one-playing-player ()
  "The one player that plays gets the call, with a time limit, unasked."
  (should (equal (erwm-utils-test--media
                  '(("org.mpris.MediaPlayer2.mpv" . "Paused")
                    ("org.mpris.MediaPlayer2.broken" . error)
                    ("org.mpris.MediaPlayer2.firefox.instance_1" . "Playing"))
                  nil)
                 '((:session "org.mpris.MediaPlayer2.firefox.instance_1"
                             "/org/mpris/MediaPlayer2"
                             "org.mpris.MediaPlayer2.Player" "Next" :timeout 1000)
                   nil)))
  (should (equal (cadr (car (erwm-utils-test--media
                             '(("org.mpris.MediaPlayer2.mpv" . "Paused")) nil)))
                 "org.mpris.MediaPlayer2.mpv")))

(ert-deftest erwm-utils-test-media-asks-when-several-could-be-meant ()
  "Several playing players, or several and none playing, are asked for."
  (should (equal (erwm-utils-test--media
                  '(("org.mpris.MediaPlayer2.mpv" . "Playing")
                    ("org.mpris.MediaPlayer2.vlc" . "Paused")
                    ("org.mpris.MediaPlayer2.spotify" . "Playing"))
                  "spotify")
                 '((:session "org.mpris.MediaPlayer2.spotify"
                             "/org/mpris/MediaPlayer2"
                             "org.mpris.MediaPlayer2.Player" "Next" :timeout 1000)
                   ("mpv" "spotify"))))
  (should (equal (cadr (erwm-utils-test--media
                        '(("org.mpris.MediaPlayer2.mpv" . "Paused")
                          ("org.mpris.MediaPlayer2.vlc" . "Stopped"))
                        "vlc"))
                 '("mpv" "vlc"))))

(ert-deftest erwm-utils-test-media-without-player-is-an-error ()
  "No player on the bus is a clear error."
  (should-error (erwm-utils-test--media nil nil) :type 'user-error))

(ert-deftest erwm-utils-test-load-leaves-dbus-unloaded ()
  "Loading erwm-utils does not load dbus, which connects to the buses."
  (with-temp-buffer
    (call-process (expand-file-name invocation-name invocation-directory)
                  nil t nil "-Q" "--batch"
                  "-L" (file-name-directory (locate-library "erwm-utils"))
                  "--eval" "(progn (require 'erwm-utils) (princ (featurep 'dbus)))")
    (should (equal (buffer-string) "nil"))))

(defun erwm-utils-test--toggle (condition make)
  "Run `erwm-utils-scratchpad-toggle' with CONDITION and MAKE.
Return (FLOATED RAN): the arguments of `pop-to-buffer' and the command run."
  (let ((erwm-utils-scratchpad condition)
        (erwm-utils-scratchpad-function make)
        floated ran)
    (cl-letf (((symbol-function 'pop-to-buffer)
               (lambda (&rest arguments) (setq floated arguments)))
              ((symbol-function 'erwm-utils-run)
               (lambda (command) (setq ran command)))
              ((symbol-function 'executable-find)
               (lambda (program) (equal program "pad-app"))))
      (erwm-utils-scratchpad-toggle))
    (list floated ran)))

(ert-deftest erwm-utils-test-scratchpad-hides-a-shown-buffer ()
  "A shown scratchpad leaves its window and stays alive."
  (let ((buffer (get-buffer-create "pad")))
    (unwind-protect
        (save-window-excursion
          (display-buffer buffer '(display-buffer-pop-up-window))
          (erwm-utils-test--toggle (rx bos "pad" eos) #'ignore)
          (should-not (get-buffer-window buffer t))
          (should (buffer-live-p buffer)))
      (kill-buffer buffer))))

(ert-deftest erwm-utils-test-scratchpad-floats-a-hidden-or-made-buffer ()
  "A hidden scratchpad floats; one that is missing is made, then floats."
  (let ((buffer (get-buffer-create "pad"))
        (made (generate-new-buffer "made")))
    (unwind-protect
        (progn
          (should (equal (erwm-utils-test--toggle (rx bos "pad" eos) #'ignore)
                         (list (list buffer '(erwm-display-buffer-floating)) nil)))
          (should (equal (car (erwm-utils-test--toggle (rx bos "none" eos)
                                                       (lambda () made)))
                         (list made '(erwm-display-buffer-floating)))))
      (kill-buffer buffer)
      (kill-buffer made))))

(ert-deftest erwm-utils-test-scratchpad-default-is-scratch ()
  "By default the scratchpad is *scratch*, made again when it is gone."
  (let ((old (get-buffer-create "*scratch*")))
    (with-current-buffer old (rename-buffer "old scratch"))
    (unwind-protect
        (let* ((condition (eval (car (get 'erwm-utils-scratchpad
                                          'standard-value))))
               (floated (car (erwm-utils-test--toggle
                              condition
                              (eval (car (get 'erwm-utils-scratchpad-function
                                              'standard-value)))))))
          (should (equal (buffer-name (car floated)) "*scratch*"))
          (should (equal (match-buffers condition) (list (car floated))))
          (should (eq (buffer-local-value 'major-mode (car floated))
                      initial-major-mode))
          (kill-buffer (car floated)))
      (with-current-buffer old (rename-buffer "*scratch*")))))

(ert-deftest erwm-utils-test-scratchpad-prefix-picks-a-buffer ()
  "A prefix asks for a buffer, which stays the scratchpad when renamed."
  (let ((erwm-utils-scratchpad (rx bos "pad" eos))
        (erwm-utils-scratchpad-function #'ignore)
        (pad (get-buffer-create "pad"))
        (other (get-buffer-create "other"))
        asked floated)
    (unwind-protect
        (cl-letf (((symbol-function 'read-buffer)
                   (lambda (&rest _) (setq asked t) "other"))
                  ((symbol-function 'pop-to-buffer)
                   (lambda (buffer &rest _) (setq floated buffer))))
          (call-interactively #'erwm-utils-scratchpad-toggle)
          (should-not asked)
          (should (eq floated pad))
          (let ((current-prefix-arg '(4)))
            (call-interactively #'erwm-utils-scratchpad-toggle))
          (should asked)
          (should (eq floated other))
          (with-current-buffer other (rename-buffer "renamed"))
          (should (equal (match-buffers erwm-utils-scratchpad) (list other))))
      (kill-buffer pad)
      (kill-buffer other))))

(ert-deftest erwm-utils-test-scratchpad-starts-an-app-command ()
  "A command starts the app; a missing program or a nil function runs nothing."
  (should (equal (erwm-utils-test--toggle (rx bos "none" eos) "pad-app --big")
                 '(nil "pad-app --big")))
  (should-error (erwm-utils-test--toggle (rx bos "none" eos) "missing --x")
                :type 'user-error)
  (should (equal (erwm-utils-test--toggle (rx bos "none" eos) #'ignore)
                 '(nil nil))))

(defun erwm-utils-test--with-tab (function)
  "Call FUNCTION with a buffer in the current tab and one outside it.
The tab's buffer list and the mode come back as they were."
  (let ((inside (generate-new-buffer "inside"))
        (outside (generate-new-buffer "outside"))
        (buffers (frame-parameter nil 'buffer-list))
        (buried (frame-parameter nil 'buried-buffer-list))
        (read-buffer-function nil)
        (erwm-utils--read-buffer-function nil))
    (unwind-protect
        (progn
          (set-frame-parameter nil 'buffer-list (list inside))
          (set-frame-parameter nil 'buried-buffer-list nil)
          (funcall function inside outside))
      (erwm-utils-tab-focus-mode -1)
      (set-frame-parameter nil 'tabs nil)
      (set-frame-parameter nil 'buffer-list buffers)
      (set-frame-parameter nil 'buried-buffer-list buried)
      (kill-buffer inside)
      (kill-buffer outside))))

(defun erwm-utils-test--offered (function)
  "Call FUNCTION and return the buffer names that `read-buffer' offered."
  (let (offered)
    (let ((completing-read-function
           (lambda (_prompt table predicate &rest _)
             (setq offered (all-completions "" table predicate))
             (car offered))))
      (funcall function))
    offered))

(ert-deftest erwm-utils-test-tab-focus-keeps-to-the-tab ()
  "A focused tab keeps to its selected, buried and shown buffers."
  (erwm-utils-test--with-tab
   (lambda (inside outside)
     (should (erwm-utils-tab-buffer-p outside))
     (erwm-utils-tab-focus-mode 1)
     (should (erwm-utils-tab-buffer-p inside))
     (should-not (erwm-utils-tab-buffer-p outside))
     (save-window-excursion
       (display-buffer outside '(display-buffer-pop-up-window))
       (should (erwm-utils-tab-buffer-p outside)))
     (set-frame-parameter nil 'buried-buffer-list (list outside))
     (should (erwm-utils-tab-buffer-p outside))
     (erwm-utils-tab-focus-reset)
     (should-not (erwm-utils-tab-buffer-p outside))
     (let ((erwm-utils-tab-focus-buffers
            (concat "\\`" (regexp-quote (buffer-name outside)) "\\'")))
       (should (erwm-utils-tab-buffer-p outside))
       (should-not (erwm-utils-tab-buffer-p inside)))
     (let ((default (eval (car (get 'erwm-utils-tab-focus-buffers 'standard-value)))))
       (should (buffer-match-p default (get-buffer-create "*scratch*")))
       (should-not (buffer-match-p default inside))))))

(ert-deftest erwm-utils-test-tab-focus-leaves-out-ignored-buffers ()
  "A focused tab leaves out ignored buffers, even shown ones; nil ignores none.
An unfocused tab still offers them."
  (erwm-utils-test--with-tab
   (lambda (inside _outside)
     (should-not (default-value 'erwm-utils-tab-focus-ignored-buffers))
     (let ((erwm-utils-tab-focus-ignored-buffers
            (concat "\\`" (regexp-quote (buffer-name inside)) "\\'")))
       (should (erwm-utils-tab-buffer-p inside))
       (erwm-utils-tab-focus-mode 1)
       (save-window-excursion
         (display-buffer inside '(display-buffer-pop-up-window))
         (should-not (erwm-utils-tab-buffer-p inside))))
     (should (erwm-utils-tab-buffer-p inside)))))

(ert-deftest erwm-utils-test-tab-buffer-list-follows-the-mode ()
  "All buffers with the mode off; with it on, the tab's buffers, recent first."
  (erwm-utils-test--with-tab
   (lambda (inside outside)
     (should (memq outside (erwm-utils-tab-buffer-list)))
     (erwm-utils-tab-focus-mode 1)
     (should (eq (car (erwm-utils-tab-buffer-list)) inside))
     (should-not (memq outside (erwm-utils-tab-buffer-list))))))

(ert-deftest erwm-utils-test-tab-focus-new-tab-starts-clean ()
  "A new focused tab knows only what it shows; the old tab keeps its buffers."
  (erwm-utils-test--with-tab
   (lambda (inside _outside)
     (save-window-excursion
       (erwm-utils-tab-focus-mode 1)
       (tab-bar-new-tab)
       (should-not (erwm-utils-tab-buffer-p inside))
       (should (erwm-utils-tab-buffer-p (window-buffer)))
       (tab-bar-select-tab 1)
       (should (erwm-utils-tab-buffer-p inside))))))

(ert-deftest erwm-utils-test-tab-focus-toggle-works-on-one-tab ()
  "The toggle turns focus off and on for this tab, the choice stays, and an argument sets it."
  (erwm-utils-test--with-tab
   (lambda (inside outside)
     (let ((inhibit-message t))
       (set-frame-parameter nil 'buried-buffer-list (list outside))
       (erwm-utils-tab-focus-toggle)
       (should erwm-utils-tab-focus-mode)
       (should-not (erwm-utils-tab-buffer-p outside))
       (erwm-utils-tab-focus-toggle)
       (should (erwm-utils-tab-buffer-p outside))
       (erwm-utils-tab-focus-mode -1)
       (erwm-utils-tab-focus-mode 1)
       (should (erwm-utils-tab-buffer-p outside))
       (erwm-utils-tab-focus-toggle)
       (should-not (erwm-utils-tab-buffer-p outside))
       (should-not (erwm-utils-tab-buffer-p inside))
       (should (equal (frame-parameter nil 'buffer-list) (list (window-buffer))))
       (erwm-utils-tab-focus-toggle 1)
       (erwm-utils-tab-focus-toggle 1)
       (should-not (erwm-utils-tab-buffer-p outside))
       (erwm-utils-tab-focus-toggle -1)
       (erwm-utils-tab-focus-toggle -1)
       (should (erwm-utils-tab-buffer-p outside))))))

(ert-deftest erwm-utils-test-tab-focus-mode-scopes-reading-and-comes-back ()
  "The mode offers only the tab's buffers, keeps one wrap, and undoes itself."
  (erwm-utils-test--with-tab
   (lambda (inside outside)
     (erwm-utils-tab-focus-mode 1)
     (erwm-utils-tab-focus-mode 1)
     (should (eq read-buffer-function #'erwm-utils--read-buffer))
     (should-not erwm-utils--read-buffer-function)
     (should (eq (frame-parameter nil 'buffer-predicate)
                 #'erwm-utils-tab-buffer-p))
     (let ((offered (erwm-utils-test--offered
                     (lambda () (read-buffer "Buffer: ")))))
       (should (member (buffer-name inside) offered))
       (should-not (member (buffer-name outside) offered)))
     (should-not (member (buffer-name inside)
                         (erwm-utils-test--offered
                          (lambda ()
                            (read-buffer "Buffer: " nil nil
                                         (lambda (candidate)
                                           (not (equal (car candidate) "inside"))))))))
     (should (memq #'erwm-utils--focus-frame after-make-frame-functions))
     (should (eq (key-binding (kbd "C-x t F")) #'erwm-utils-tab-focus-toggle))
     (should (eq (key-binding (kbd "C-x t g")) #'erwm-utils-tab-goto-buffer))
     (should (eq (key-binding (kbd "C-x t o")) #'tab-next))
     (erwm-utils-tab-focus-mode -1)
     (should-not (eq (key-binding (kbd "C-x t F")) #'erwm-utils-tab-focus-toggle))
     (should-not (memq #'erwm-utils--tab-opened tab-bar-tab-post-open-functions))
     (should-not read-buffer-function)
     (should-not (frame-parameter nil 'buffer-predicate))
     (should-not (memq #'erwm-utils--focus-frame after-make-frame-functions)))))

(ert-deftest erwm-utils-test-tab-take-buffer-offers-others-and-joins ()
  "Taking offers the buffers of other tabs, all without focus; the pick joins."
  (erwm-utils-test--with-tab
   (lambda (inside outside)
     (let* (offered
            (completing-read-function
             (lambda (_prompt table predicate &rest _)
               (setq offered (all-completions "" table predicate))
               (buffer-name (window-buffer)))))
       (call-interactively #'erwm-utils-tab-take-buffer)
       (should (member (buffer-name inside) offered))
       (erwm-utils-tab-focus-mode 1)
       (call-interactively #'erwm-utils-tab-take-buffer)
       (should (member (buffer-name outside) offered))
       (should-not (member (buffer-name inside) offered)))
     (save-window-excursion
       (let ((completing-read-function
              (lambda (&rest _) (buffer-name outside))))
         (call-interactively #'erwm-utils-tab-take-buffer))
       (should (eq (window-buffer) outside)))
     (should (erwm-utils-tab-buffer-p outside)))))

(ert-deftest erwm-utils-test-tab-goto-buffer-goes-to-its-tab-or-shows-here ()
  "Going to a buffer selects the tab and window that show it, else shows it here."
  (erwm-utils-test--with-tab
   (lambda (inside outside)
     (save-window-excursion
       (erwm-utils-tab-focus-mode 1)
       (switch-to-buffer inside)
       (let ((tab-bar-new-tab-choice "*scratch*"))
         (tab-bar-new-tab))
       (should-not (member (buffer-name inside)
                           (erwm-utils-test--offered
                            (lambda () (read-buffer "Buffer: ")))))
       (let ((completing-read-function
              (lambda (_prompt table predicate &rest _)
                (should (member (buffer-name inside)
                                (all-completions "" table predicate)))
                (buffer-name inside))))
         (call-interactively #'erwm-utils-tab-goto-buffer))
       (should (equal (tab-bar--current-tab-index) 0))
       (should (eq (window-buffer) inside))
       (tab-bar-select-tab 2)
       (let ((tabs (length (tab-bar-tabs))))
         (erwm-utils-tab-goto-buffer outside)
         (should (= (length (tab-bar-tabs)) tabs))
         (should (equal (tab-bar--current-tab-index) 1))
         (should (eq (window-buffer) outside)))))))

(defun erwm-utils-test--edit (field)
  "Open the edit buffer for FIELD; return (TEXT POINT FIELD) and kill it."
  (save-window-excursion
    (erwm-utils--edit-field field)
    (prog1 (list (buffer-string) (point) erwm-utils--edit-field)
      (kill-buffer))))

(ert-deftest erwm-utils-test-edit-refuses-password ()
  "A password field opens no buffer."
  (let ((buffers (buffer-list))
        (inhibit-message t))
    (erwm-utils--edit-field '(:text "x" :cursor 1 :anchor 1 :password t))
    (should (equal (buffer-list) buffers))))

(ert-deftest erwm-utils-test-edit-takes-field-or-selection ()
  "No selection gives all text with point at the cursor; a selection gives it."
  (let ((field '(:text "hello world" :cursor 5 :anchor 5 :password nil))
        (selected '(:text "hello world" :cursor 11 :anchor 6 :password nil)))
    (cl-letf (((symbol-function 'erwm-utils--primary) #'ignore))
      (should (equal (erwm-utils-test--edit field) (list "hello world" 6 field)))
      (should (equal (erwm-utils-test--edit selected)
                     (list "world" 1 selected))))))

(ert-deftest erwm-utils-test-edit-survives-a-major-mode ()
  "The option picks the major mode; a mode the user picks keeps the edit."
  (let ((field (list :text "hi" :cursor 0 :anchor 0 :password nil))
        (erwm-utils-edit-major-mode-function #'fundamental-mode))
    (save-window-excursion
      (erwm-utils--edit-field field)
      (unwind-protect
          (progn
            (should (eq major-mode 'fundamental-mode))
            (org-mode)
            (should (eq erwm-utils--edit-field field))
            (should (eq (key-binding (kbd "C-c C-c")) #'erwm-utils-edit-finish))
            (should header-line-format))
        (kill-buffer)))))

(defun erwm-utils-test--field-text (field primary)
  "Return the edit text for FIELD when PRIMARY holds PRIMARY, or nil if read."
  (let ((read nil))
    (cl-letf (((symbol-function 'erwm-utils--primary)
               (lambda () (setq read t) primary)))
      (list (erwm-utils--field-text field) read))))

(ert-deftest erwm-utils-test-field-text-uses-primary-only-when-safe ()
  "PRIMARY serves a selection it holds, and a terminal that sends no text."
  (let ((selected '(:text "a two b" :cursor 5 :anchor 2)))
    (should (equal (erwm-utils-test--field-text selected "one two three")
                   '("one two three" t)))
    (should (equal (car (erwm-utils-test--field-text selected "four")) "two"))
    (should (equal (car (erwm-utils-test--field-text selected nil)) "two")))
  (should (equal (erwm-utils-test--field-text '(:text "ab" :cursor 1 :anchor 1)
                                              "stale")
                 '("ab" nil)))
  (should (equal (car (erwm-utils-test--field-text '(:text nil) "ls -l"))
                 "ls -l"))
  (should (equal (car (erwm-utils-test--field-text '(:text nil) nil)) "")))

(ert-deftest erwm-utils-test-primary-reads-wl-paste ()
  "PRIMARY is wl-paste's output when it succeeds, else nil."
  (cl-letf (((symbol-function 'executable-find) (lambda (_) "/bin/x"))
            ((symbol-function 'call-process)
             (lambda (&rest _) (insert "one two") 0)))
    (should (equal (erwm-utils--primary) "one two")))
  (cl-letf (((symbol-function 'executable-find) (lambda (_) "/bin/x"))
            ((symbol-function 'call-process) (lambda (&rest _) 1)))
    (should-not (erwm-utils--primary))))

(ert-deftest erwm-utils-test-finish-keeps-text-that-failed ()
  "The buffer goes when the text went in and comes back when it did not."
  (let (call)
    (cl-letf (((symbol-function 'erwm-insert-text)
               (lambda (&rest arguments) (setq call arguments))))
      (dolist (problem '(nil "erwm: The text field changed; nothing replaced"))
        (save-window-excursion
          (let ((buffer (generate-new-buffer "*erwm-edit*")))
            (pop-to-buffer buffer)
            (insert "new")
            (setq erwm-utils--edit-field '(:text "old"))
            (erwm-utils-edit-finish)
            (should-not (eq (window-buffer) buffer))
            (should (equal (butlast call) '("new" (:text "old"))))
            (funcall (car (last call)) problem)
            (should (eq (buffer-live-p buffer) (and problem t)))
            (when problem
              (should (eq (window-buffer) buffer))
              (kill-buffer buffer))))))))

(defun erwm-utils-test--embark-target (primary &optional mode)
  "Return the Embark target for PRIMARY in a buffer in MODE, app mode by default."
  (with-temp-buffer
    (funcall (or mode #'erwm-app-mode))
    (cl-letf (((symbol-function 'erwm-utils--primary) (lambda () primary)))
      (erwm-utils-embark-target))))

(ert-deftest erwm-utils-test-embark-target-types ()
  "The selection is a url, an existing file or general text; never a region."
  (let ((file (make-temp-file "erwm-utils-test-")))
    (unwind-protect
        (progn
          (should (equal (erwm-utils-test--embark-target "https://a.org/x?y=1")
                         '(url . "https://a.org/x?y=1")))
          (should (equal (erwm-utils-test--embark-target file)
                         (cons 'file file)))
          (should (equal (erwm-utils-test--embark-target "two words")
                         '(general . "two words")))
          (should (equal (erwm-utils-test--embark-target "see https://a.org")
                         '(general . "see https://a.org")))
          (should (equal (erwm-utils-test--embark-target (concat file "x"))
                         (cons 'general (concat file "x")))))
      (delete-file file))))

(ert-deftest erwm-utils-test-embark-target-needs-an-app-buffer-and-text ()
  "No target outside an app buffer, or when nothing is selected."
  (should-not (erwm-utils-test--embark-target "text" #'text-mode))
  (should-not (erwm-utils-test--embark-target nil))
  (should-not (erwm-utils-test--embark-target "")))

(ert-deftest erwm-utils-test-edit-reads-the-field-into-the-edit-buffer ()
  "The command asks erwm for the focused field and opens its buffer with it."
  (let (function)
    (cl-letf (((symbol-function 'erwm-read-text-field)
               (lambda (reader) (setq function reader))))
      (erwm-utils-edit))
    (should (eq function #'erwm-utils--edit-field))))

(ert-deftest erwm-utils-test-edit-mode-shows-its-keys ()
  "The edit buffer's header line names the keys that send and drop."
  (with-temp-buffer
    (erwm-utils-edit-mode)
    (should (string-match-p "C-c C-c.*send.*C-c C-k.*drop"
                            header-line-format))))

(ert-deftest erwm-utils-test-edit-cancel-drops-the-buffer-and-sends-nothing ()
  "C-c C-k kills the edit buffer and leaves the field alone."
  (let ((buffer (generate-new-buffer "*erwm-edit*"))
        (sent nil))
    (cl-letf (((symbol-function 'erwm-insert-text)
               (lambda (&rest arguments) (push arguments sent))))
      (save-window-excursion
        (pop-to-buffer buffer)
        (erwm-utils-edit-cancel)))
    (should-not (buffer-live-p buffer))
    (should-not sent)))

(defvar embark-target-finders)

(ert-deftest erwm-utils-test-consult-source-lists-apps ()
  "The Consult source lists app buffers only, and switches to the choice."
  (let ((app (generate-new-buffer "foot - foot"))
        (other (generate-new-buffer "notes")))
    (with-current-buffer app (erwm-app-mode))
    (unwind-protect
        (save-window-excursion
          (should (equal (funcall (plist-get erwm-utils-consult-source :items))
                         (list (buffer-name app))))
          (funcall (plist-get erwm-utils-consult-source :action)
                   (buffer-name app))
          (should (eq (window-buffer) app))
          (should (eq (plist-get erwm-utils-consult-source :narrow) ?a)))
      (kill-buffer app)
      (kill-buffer other))))

(ert-deftest erwm-utils-test-act-adds-the-finder-once-and-acts ()
  "Each call runs `embark-act'; the finder joins the list once, in front."
  (let ((embark-target-finders '(other))
        (acted 0))
    (unwind-protect
        (cl-letf (((symbol-function 'embark-act)
                   (lambda (&rest _) (cl-incf acted))))
          (provide 'embark)
          (erwm-utils-act)
          (erwm-utils-act))
      (setq features (delq 'embark features)))
    (should (= acted 2))
    (should (equal embark-target-finders '(erwm-utils-embark-target other)))))

(provide 'erwm-utils-test)
;;; erwm-utils-test.el ends here
