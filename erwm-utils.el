;;; erwm-utils.el --- Optional helpers for erwm -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Dilip | Zororg

;; Author: Dilip | Zororg
;; Assisted-by: Claude:claude-opus-5-5
;; URL: https://github.com/idlip/erwm
;; SPDX-License-Identifier: GPL-3.0-or-later

;; This file is not part of GNU Emacs.

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Optional, opinionated helpers for an erwm desktop.  erwm does not
;; load this file.

;;; Code:

(require 'erwm)
(require 'xdg)
(require 'ansi-color)
(require 'ansi-osc)
(require 'thingatpt)

(defun erwm-utils--desktop-files ()
  "Return every desktop file, the user's first."
  (mapcan (lambda (directory)
            (let ((applications (expand-file-name "applications" directory)))
              (and (file-directory-p applications)
                   (directory-files-recursively applications
                                                (rx ".desktop" eos)))))
          (cons (xdg-data-home) (xdg-data-dirs))))

(defun erwm-utils--desktop-groups (file)
  "Return the groups of desktop FILE, read as UTF-8, as (NAME . TABLE)."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8))
      (insert-file-contents file))
    (let (groups)
      (while (re-search-forward (rx bol (regexp xdg-desktop-group-regexp))
                                nil t)
        (let ((name (match-string 1)))
          (forward-line)
          (push (cons name (xdg-desktop-read-group)) groups)))
      groups)))

(defun erwm-utils--exec-command (exec &optional target)
  "Return the desktop Exec value EXEC as a shell command, TARGET in its file code."
  (string-trim (replace-regexp-in-string
                (rx "%" (in "fFuUdDnNickvm"))
                (lambda (code)
                  (if (and target (string-match-p (rx (in "fFuU")) code))
                      (shell-quote-argument target)
                    ""))
                (string-replace "\\\\" "\\" exec) t t)))

(defun erwm-utils--app-candidates (file actions)
  "Return (LABEL COMMAND COMMENT) of FILE's app, with ACTIONS its actions too."
  (let* ((groups (erwm-utils--desktop-groups file))
         (entry (cdr (assoc "Desktop Entry" groups)))
         (name (and entry (gethash "Name" entry)))
         (comment (and entry (gethash "Comment" entry))))
    (when (and name (gethash "Exec" entry)
               (equal (gethash "Type" entry) "Application")
               (not (member "true"
                            (mapcar (lambda (key) (gethash key entry))
                                    '("Hidden" "NoDisplay" "Terminal")))))
      (cons (list name (erwm-utils--exec-command (gethash "Exec" entry))
                  comment)
            (and actions
                 (erwm-utils--action-candidates groups entry name comment))))))

(defun erwm-utils--action-candidates (groups entry name comment)
  "Return action candidates of app NAME with COMMENT, from ENTRY and GROUPS."
  (mapcan (lambda (id)
            (let ((action (cdr (assoc (concat "Desktop Action " id) groups))))
              (when (and action (gethash "Exec" action))
                (list (list (format "%s: %s" name (gethash "Name" action))
                            (erwm-utils--exec-command (gethash "Exec" action))
                            comment)))))
          (xdg-desktop-strings (gethash "Actions" entry ""))))

(defun erwm-utils--programs ()
  "Return (NAME COMMAND nil) for each program on PATH."
  (let (programs)
    (dolist (directory (parse-colon-path (getenv "PATH")))
      (when (file-directory-p directory)
        (dolist (file (directory-files directory t (rx bos (not (in ".")))))
          (when (and (file-regular-p file) (file-executable-p file))
            (let ((name (file-name-nondirectory file)))
              (push (list name (shell-quote-argument name) nil) programs))))))
    (nreverse programs)))

(defun erwm-utils-run (command)
  "Run the shell COMMAND in its own systemd scope when possible.
It starts in `default-directory', or in home when that is remote."
  (make-process :name "erwm-utils-launch" :noquery t :connection-type 'pipe
                :sentinel #'ignore
                :command (append (and (executable-find "systemd-run")
                                      '("systemd-run" "--user" "--scope"
                                        "--quiet" "--slice=app.slice" "--"))
                                 (list "sh" "-c" command))))

;;;###autoload
(defun erwm-utils-move-to-tab (tab-number)
  "Move this window's buffer to tab TAB-NUMBER, the key's digit, and stay here."
  (interactive (list (- (event-basic-type last-command-event) ?0)))
  (let ((buffer (current-buffer))
        (here (1+ (cl-position 'current-tab (funcall tab-bar-tabs-function)
                               :key #'car))))
    (unless (= tab-number here)
      (switch-to-prev-buffer)
      (tab-bar-select-tab tab-number)
      (pop-to-buffer-same-window buffer)
      (tab-bar-switch-to-recent-tab))))

(defcustom erwm-utils-terminal-command "kitty"
  "Shell command that starts kitty; erwm adds its own arguments after it."
  :type 'string
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

;;;###autoload
(defun erwm-utils-terminal ()
  "Start kitty with the Emacs colours, or a new eshell when kitty is missing."
  (interactive)
  (if (erwm-utils--kitty-found-p)
      (erwm-utils--start-kitty nil)
    (eshell t)))

(defconst erwm-utils--run-script
  "while :; do
  \"$0\" -c \"$1\"; status=$?
  printf '\\n[exit %d]  g: run again  q: quit' \"$status\"
  key=
  while [ \"$key\" != g ] && [ \"$key\" != q ]; do
    key=$(stty -icanon -echo 2>/dev/null; dd bs=1 count=1 2>/dev/null; stty icanon echo 2>/dev/null)
    [ -n \"$key\" ] || exit
  done
  [ \"$key\" = q ] && exit
  printf '\\033[H\\033[2J\\033[3J'
done"
  "POSIX sh loop of `erwm-utils-terminal-run': $0 -c $1, then g or q.
g clears the screen and the scrollback and runs again, as compile does.")

(defvar erwm-utils--terminal-run-history nil
  "Commands run with `erwm-utils-terminal-run'.")

;;;###autoload
(defun erwm-utils-terminal-run (command)
  "Run shell COMMAND in a new kitty, as `compile' runs it in a buffer.
When it ends, kitty shows its exit status; g runs it again, q closes
kitty.  Its app id is kitty-run, for a `display-buffer-alist' rule.
`erwm-utils-terminal-scrollback' brings the output to Emacs."
  (interactive (list (read-shell-command "Run in kitty: " nil
                                         'erwm-utils--terminal-run-history)))
  (when (string-blank-p command) (user-error "No command given"))
  (unless (erwm-utils--kitty-found-p)
    (user-error "No kitty: %s" erwm-utils-terminal-command))
  (erwm-utils--start-kitty
   (list "--class=kitty-run" "sh" "-c" erwm-utils--run-script
         shell-file-name command)))

(declare-function project-root "project" (project))

;;;###autoload
(defun erwm-utils-terminal-project ()
  "Start kitty in the current project's root, as `project-shell' does."
  (interactive)
  (let ((default-directory (project-root (project-current t))))
    (erwm-utils-terminal)))

;;;###autoload
(defun erwm-utils-terminal-project-run (command)
  "Run shell COMMAND in a new kitty in the current project's root."
  (interactive (list (read-shell-command "Run in project kitty: " nil
                                         'erwm-utils--terminal-run-history)))
  (let ((default-directory (project-root (project-current t))))
    (erwm-utils-terminal-run command)))

(defun erwm-utils--kitty-buffer-p (&optional buffer)
  "Return non-nil when BUFFER shows a kitty, from `erwm-utils-terminal' or a run."
  (member (erwm-app-id buffer) '("kitty" "kitty-run")))

(defun erwm-utils--kitty-found-p ()
  "Return non-nil when the first word of `erwm-utils-terminal-command' runs."
  (executable-find (car (split-string-shell-command erwm-utils-terminal-command))))

(defun erwm-utils--start-kitty (program)
  "Start kitty with the Emacs colours and a socket, running PROGRAM, a list.
PROGRAM nil runs the shell.  From then on, a theme change recolours
each kitty started here, and kitty buffers follow their shell's directory."
  (add-hook 'enable-theme-functions #'erwm-utils--recolor-terminals)
  (add-hook 'disable-theme-functions #'erwm-utils--recolor-terminals)
  (add-hook 'erwm-app-mode-hook #'erwm-utils-terminal-track-directory)
  (erwm-utils-run (mapconcat #'identity
                             (cons erwm-utils-terminal-command
                                   (mapcar #'shell-quote-argument
                                           (append (erwm-utils--terminal-colors)
                                                   (erwm-utils--kitty-control)
                                                   program)))
                             " ")))

(defun erwm-utils--kitty-socket (pid)
  "Return the remote control socket of kitty PID, in erwm's private directory."
  (expand-file-name (format "erwm/kitty-%s" pid)
                    (or (getenv "XDG_RUNTIME_DIR")
                        (user-error "XDG_RUNTIME_DIR is not set"))))

(defun erwm-utils--kitty-control ()
  "Return kitty arguments that open remote control on a socket for this user only.
kitty refuses peers of another uid; the 0700 directory refuses them too."
  (let* ((socket (erwm-utils--kitty-socket "{kitty_pid}"))
         (directory (file-name-directory socket)))
    (with-file-modes #o700
      (make-directory directory t))
    (unless (= (file-modes directory) #o700)
      (user-error "%s must have mode 700 for kitty's socket" directory))
    (list "-o" "allow_remote_control=socket-only"
          (concat "--listen-on=unix:" socket))))

(defconst erwm-utils--kitty-prefix "\eP@kitty-cmd"
  "Start of each remote control message; ESC \\ ends it.")

(defconst erwm-utils--kitty-version [0 49 0]
  "Version erwm gives kitty, which refuses a client with a newer major.minor.")

(defun erwm-utils--kitty-send (buffer command payload callback)
  "Send COMMAND with PAYLOAD to the kitty of BUFFER; CALLBACK gets its data."
  (let ((process (make-network-process
                  :name "erwm-kitty" :family 'local :noquery t
                  :service (erwm-utils--kitty-socket (erwm-app-pid buffer))
                  :buffer (generate-new-buffer " *erwm-kitty*" t)
                  :coding '(utf-8 . binary)
                  :sentinel #'erwm-utils--kitty-answer)))
    (process-put process :callback callback)
    (process-put process :timer (run-with-timer 5 nil #'delete-process process))
    (process-send-string process
                         (concat erwm-utils--kitty-prefix
                                 (json-serialize
                                  `((cmd . ,command)
                                    (version . ,erwm-utils--kitty-version)
                                    (payload . ,payload)))
                                 "\e\\"))
    (process-send-eof process)))

(defun erwm-utils--kitty-answer (process _event)
  "Pass the data of kitty's answer on PROCESS to its callback once it closes."
  (unless (process-live-p process)
    (cancel-timer (process-get process :timer))
    (funcall (process-get process :callback)
             (erwm-utils--kitty-data
              (with-current-buffer (process-buffer process)
                (prog1 (buffer-string) (kill-buffer)))))))

(defun erwm-utils--kitty-data (answer)
  "Return the data of kitty's framed ANSWER, or signal its error.
No regexp: a scrollback of a few hundred KB overflows the regexp stack."
  (unless (and (string-prefix-p erwm-utils--kitty-prefix answer)
               (string-suffix-p "\e\\" answer))
    (user-error "No answer from kitty"))
  (let ((reply (json-parse-string
                (substring answer (length erwm-utils--kitty-prefix) -2)
                :object-type 'alist :false-object nil :null-object nil)))
    (unless (alist-get 'ok reply)
      (user-error "kitty: %s" (alist-get 'error reply)))
    (alist-get 'data reply)))

(defun erwm-utils--color-number (color)
  "Return the Emacs COLOR as a 24-bit RGB number, or nil for nil."
  (when color
    (cl-reduce (lambda (number value) (+ (* number 256) (/ value 256)))
               (or (color-values color) (user-error "No colour %s for kitty" color))
               :initial-value 0)))

(defun erwm-utils--terminal-palette ()
  "Return (KEY . RGB) for kitty from the default, cursor, region and ANSI faces.
RGB is nil where kitty should keep the text's own colour."
  (mapcar (lambda (entry)
            (cons (car entry) (erwm-utils--color-number (cdr entry))))
          `(("foreground" . ,(face-foreground 'default nil t))
            ("background" . ,(face-background 'default nil t))
            ("cursor" . ,(face-background 'cursor nil t))
            ("selection_foreground" . ,(face-foreground 'region nil t))
            ("selection_background" . ,(face-background 'region nil t))
            ,@(cl-loop for name in '("black" "red" "green" "yellow"
                                     "blue" "magenta" "cyan" "white")
                       for index from 0
                       collect (cons (format "color%d" index)
                                     (face-foreground
                                      (intern (concat "ansi-color-" name)) nil 'default))
                       collect (cons (format "color%d" (+ 8 index))
                                     (face-foreground
                                      (intern (concat "ansi-color-bright-" name))
                                      nil 'default))))))

(defun erwm-utils--terminal-colors ()
  "Return kitty -o arguments for `erwm-utils--terminal-palette'."
  (cl-loop for (key . rgb) in (erwm-utils--terminal-palette)
           append (list "-o" (concat key "=" (if rgb (format "#%06x" rgb) "none")))))

(defun erwm-utils--recolor-terminals (&rest _)
  "Give each kitty from `erwm-utils-terminal' the colours of the theme now.
For the theme hooks; kitty also drops colours its programs set."
  (let ((colors (cl-loop for (key . rgb) in (erwm-utils--terminal-palette)
                         collect (cons (intern key) (or rgb :null)))))
    (dolist (buffer (buffer-list))
      (when (and (erwm-utils--kitty-buffer-p buffer)
                 (file-exists-p (erwm-utils--kitty-socket (erwm-app-pid buffer))))
        (erwm-utils--kitty-send buffer "set-colors"
                                `((colors . ,colors) (all . t) (configured . t))
                                #'ignore)))))

(defvar-local erwm-utils--terminal-shell nil
  "Pid of the shell that this kitty buffer runs.")

(defun erwm-utils--process-stat (pid)
  "Return the fields of /proc/PID/stat after the name: state, ppid and so on."
  (with-temp-buffer
    (ignore-error file-missing
      (insert-file-contents-literally (format "/proc/%d/stat" pid))
      (goto-char (point-max))
      (search-backward ")")
      (split-string (buffer-substring (+ 2 (point)) (point-max))))))

(defun erwm-utils--terminal-shell-of (pid)
  "Return the oldest child of PID on a terminal, or nil; reads all of /proc.
kitty starts helpers without a terminal before the shell."
  (let ((parent (number-to-string pid)))
    (cl-loop for child in (list-system-processes)
             for stat = (erwm-utils--process-stat child)
             when (and (equal (nth 1 stat) parent) (not (equal (nth 4 stat) "0")))
             minimize child)))

(defun erwm-utils--follow-terminal-directory ()
  "Set `default-directory' to the directory of this kitty's foreground job."
  (when-let* ((shell (or erwm-utils--terminal-shell
                         (setq erwm-utils--terminal-shell
                               (erwm-utils--terminal-shell-of (erwm-app-pid)))))
              (job (nth 5 (erwm-utils--process-stat shell)))
              (directory (file-symlink-p (format "/proc/%s/cwd" job))))
    (setq default-directory (file-name-as-directory directory))))

;;;###autoload
(defun erwm-utils-terminal-track-directory ()
  "Make a kitty buffer follow its shell's directory; for `erwm-app-mode-hook'.
It matches the app id, as nixpkgs runs kitty as .kitty-wrapped."
  (when (and (erwm-utils--kitty-buffer-p) (erwm-app-pid))
    (add-hook 'pre-command-hook #'erwm-utils--follow-terminal-directory nil t)))

;;;###autoload
(defun erwm-utils-terminal-scrollback ()
  "Show this kitty's scrollback, or a TUI's screen, in place of kitty."
  (interactive)
  (erwm-utils--kitty-get-text "all" t #'erwm-utils--show-terminal-text))

;;;###autoload
(defun erwm-utils-terminal-last-output ()
  "Show this kitty's last non-empty command output in place of kitty.
kitty finds it through its shell integration."
  (interactive)
  (erwm-utils--kitty-get-text "last_non_empty_output" t
                              #'erwm-utils--show-terminal-text))

;;;###autoload
(defun erwm-utils-terminal-copy-last-output ()
  "Copy this kitty's last non-empty command output to the kill ring."
  (interactive)
  (erwm-utils--kitty-get-text "last_non_empty_output" nil
                              #'erwm-utils--copy-terminal-text))

;;;###autoload
(defun eshell/kitty (&rest arguments)
  "Run ARGUMENTS in a new kitty from eshell, or start kitty without them.
It hides the kitty program in eshell; *kitty runs the program itself."
  (if arguments
      (erwm-utils-terminal-run
       (mapconcat (lambda (argument) (shell-quote-argument (format "%s" argument)))
                  (flatten-tree arguments) " "))
    (erwm-utils-terminal))
  nil)

(defun erwm-utils--kitty-get-text (extent ansi function)
  "Ask this buffer's kitty for its EXTENT text, with colours when ANSI.
FUNCTION gets the kitty buffer and the text."
  (unless (erwm-utils--kitty-buffer-p)
    (user-error "This buffer shows no kitty"))
  (let ((kitty (current-buffer)))
    (erwm-utils--kitty-send kitty "get-text"
                            `((extent . ,extent) (ansi . ,(if ansi t :false)))
                            (lambda (text) (funcall function kitty text)))))

(defun erwm-utils--copy-terminal-text (_kitty text)
  "Put TEXT from kitty in the kill ring and say how many lines it has."
  (let ((output (string-trim-right (or text (user-error "No window in this kitty")))))
    (when (string-empty-p output)
      (user-error "No output; kitty finds it through its shell integration"))
    (kill-new output)
    (message "Copied %d lines of kitty output" (length (split-string output "\n")))))

(defvar-keymap erwm-utils-terminal-text-mode-map
  :parent special-mode-map
  "q" #'kill-current-buffer)

(define-derived-mode erwm-utils-terminal-text-mode special-mode "kitty text"
  "Mode for kitty's text, shown read-only in place of kitty; q goes back.
Lines keep kitty's width.  URLs, OSC 8 links and file:line are buttons,
and `thing-at-point' sees the URL of a link."
  (setq truncate-lines t)
  (setq-local thing-at-point-provider-alist
              (cons '(url . erwm-utils--terminal-link-at-point)
                    thing-at-point-provider-alist))
  (goto-address-mode)
  (compilation-shell-minor-mode))

(defun erwm-utils--terminal-link-at-point ()
  "Return the URL of the OSC 8 link at point, or nil."
  (get-text-property (point) 'browse-url-data))

(defun erwm-utils--show-terminal-text (kitty text)
  "Show TEXT of the KITTY buffer in kitty's window, in kitty's directory.
Colours become faces; escape sequences go."
  (unless text (user-error "No window in this kitty"))
  (let ((buffer (generate-new-buffer "*kitty text*")))
    (with-current-buffer buffer
      (erwm-utils-terminal-text-mode)
      (let ((inhibit-read-only t))
        (insert text)
        (ansi-osc-apply-on-region (point-min) (point-max))
        (ansi-color-apply-on-region (point-min) (point-max)))
      (when (buffer-live-p kitty)
        (with-current-buffer kitty (erwm-utils--follow-terminal-directory))
        (setq default-directory (buffer-local-value 'default-directory kitty)))
      (goto-char (point-max)))
    (when-let* ((window (get-buffer-window kitty)))
      (select-window window))
    (pop-to-buffer-same-window buffer)))

(defun erwm-utils-command (command)
  "Return an interactive command that runs the shell COMMAND with `erwm-utils-run'."
  (lambda ()
    (:documentation (format "Run the shell command: %s" command))
    (interactive)
    (erwm-utils-run command)))

;;;###autoload
(defun erwm-utils-launch (&optional all)
  "Run a desktop app, or typed text; with prefix ALL, also actions and PATH."
  (interactive "P")
  (let* ((apps (mapcan (lambda (file)
                         (with-demoted-errors "erwm-utils: %S"
                           (erwm-utils--app-candidates file all)))
                       (erwm-utils--desktop-files)))
         (candidates (append apps (and all (erwm-utils--programs))))
         (annotate (lambda (label)
                     (when-let* ((comment (nth 2 (assoc label apps))))
                       (concat "  " comment))))
         (choice (completing-read
                  "Run: " (completion-table-with-metadata
                           candidates `((annotation-function . ,annotate))))))
    (when (string-empty-p choice)
      (user-error "Nothing to run"))
    (erwm-utils-run (or (cadr (assoc choice candidates)) choice))))

(defun erwm-utils--file-type (file)
  "Return the MIME type of FILE from xdg-mime."
  (unless (executable-find "xdg-mime")
    (user-error "erwm-utils: Opening a file needs xdg-mime (xdg-utils)"))
  (car (process-lines "timeout" "5" "xdg-mime" "query" "filetype" file)))

(defun erwm-utils--open-apps (mime target)
  "Return (NAME COMMAND) of apps associated with or listing MIME, for TARGET."
  (let ((associated (xdg-mime-apps mime)))
    (mapcan (lambda (file)
              (with-demoted-errors "erwm-utils: %S"
                (let ((entry (cdr (assoc "Desktop Entry"
                                         (erwm-utils--desktop-groups file)))))
                  (when (or (member file associated)
                            (member mime (xdg-desktop-strings
                                          (gethash "MimeType" entry ""))))
                    (list (list (gethash "Name" entry)
                                (erwm-utils--exec-command (gethash "Exec" entry)
                                                          target)))))))
            (delete-dups (append associated (erwm-utils--desktop-files))))))

(declare-function dired-get-filename "dired" (&optional localp no-error))
(declare-function ffap-read-file-or-url "ffap" (prompt guess &optional read-dir))

;;;###autoload
(defun erwm-utils-open-with (target)
  "Open TARGET, a file or URL, in an app that opens its type, or a typed one."
  (interactive (list (or (and (derived-mode-p 'dired-mode)
                              (dired-get-filename nil t))
                         (progn (require 'ffap)
                                (ffap-read-file-or-url "Open with an app: "
                                                       (thing-at-point 'url))))))
  (let* ((scheme (and (string-match (rx bos (group alpha (* (in alnum "+.-"))) ":")
                                    target)
                      (match-string 1 target)))
         (target (if scheme target (expand-file-name target)))
         (mime (if scheme
                   (concat "x-scheme-handler/" scheme)
                 (erwm-utils--file-type target)))
         (apps (erwm-utils--open-apps mime target))
         (choice (completing-read (format "Open with (%s): " mime) apps)))
    (when (string-empty-p choice)
      (user-error "Nothing to run"))
    (erwm-utils-run (or (cadr (assoc choice apps))
                         (concat choice " " (shell-quote-argument target))))))

(declare-function dbus-list-names "dbus" (bus))
(declare-function dbus-get-property "dbus" (bus service path interface property))
(declare-function dbus-call-method "dbus" (bus service path interface method
                                               &rest args))

(defun erwm-utils--media-player ()
  "Return the MPRIS player to use; ask when more than one plays, or none does."
  (require 'dbus)
  (let* ((prefix "org.mpris.MediaPlayer2.")
         (players (seq-filter (lambda (name) (string-prefix-p prefix name))
                              (dbus-list-names :session)))
         (playing (seq-filter
                   (lambda (name)
                     (equal (with-demoted-errors "erwm-utils: %S"
                              (dbus-get-property
                               :session name "/org/mpris/MediaPlayer2"
                               "org.mpris.MediaPlayer2.Player" "PlaybackStatus"))
                            "Playing"))
                   players))
         (choices (or playing players)))
    (cond ((null choices) (user-error "erwm-utils: No media player on the bus"))
          ((cdr choices)
           (let ((names (mapcar (lambda (name) (substring name (length prefix)))
                                choices)))
             (concat prefix (completing-read "Media player: " names nil t nil nil
                                             (car names)))))
          (t (car choices)))))

(defun erwm-utils--media (method)
  "Call the MPRIS Player METHOD of the player to use."
  (dbus-call-method :session (erwm-utils--media-player) "/org/mpris/MediaPlayer2"
                    "org.mpris.MediaPlayer2.Player" method :timeout 1000))

;;;###autoload
(defun erwm-utils-media-play-pause ()
  "Play or pause the media player."
  (interactive)
  (erwm-utils--media "PlayPause"))

;;;###autoload
(defun erwm-utils-media-next ()
  "Skip to the next track."
  (interactive)
  (erwm-utils--media "Next"))

;;;###autoload
(defun erwm-utils-media-previous ()
  "Skip to the previous track."
  (interactive)
  (erwm-utils--media "Previous"))

(defcustom erwm-utils-scratchpad (rx bos "*scratch*" eos)
  "The buffer of `erwm-utils-scratchpad-toggle', a `buffer-match-p' condition.
For an app, use (erwm-app-match :app-id \"scratchpad\") here and
\"foot --app-id=scratchpad\" in `erwm-utils-scratchpad-function'."
  :type 'buffer-predicate
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-utils-scratchpad-function #'get-scratch-buffer-create
  "Make the scratchpad when no buffer matches: a function or a shell command.
A function returns the buffer, or nil when it comes later.  Add the
app id of a command to `erwm-floating-apps' so that the app floats."
  :type '(choice (function-item get-scratch-buffer-create)
                 (string :tag "Shell command")
                 function)
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

;;;###autoload
(defun erwm-utils-scratchpad-toggle (&optional buffer)
  "Hide the scratchpad, float it, or make it; with a prefix, BUFFER becomes it."
  (interactive (list (and current-prefix-arg
                          (read-buffer "Scratchpad buffer: " (current-buffer) t))))
  (when buffer
    (let ((chosen (get-buffer buffer)))
      (setq erwm-utils-scratchpad
            (lambda (candidate &rest _) (eq (get-buffer candidate) chosen)))))
  (let* ((make erwm-utils-scratchpad-function)
         (buffer (or (car (match-buffers erwm-utils-scratchpad))
                     (and (functionp make) (funcall make))))
         (window (and buffer (get-buffer-window buffer t))))
    (cond (window (quit-window nil window))
          (buffer (pop-to-buffer buffer '(erwm-display-buffer-floating)))
          ((functionp make))
          ((not (executable-find (car (split-string make))))
           (user-error "erwm-utils: The scratchpad needs %s" make))
          (t (erwm-utils-run make)))))

;;;; Tab focus
;; mode off          [1: all] [2: all] [3: all]
;; mode on           [1: own] [2: own] [3: own]
;; C-x t F in tab 1  [1: all] [2: own] [3: own]
;; A tab owns the buffers selected or shown in it, and *scratch*.

(defcustom erwm-utils-tab-focus-buffers (rx bos "*scratch*" eos)
  "Buffers that belong to every tab, a `buffer-match-p' condition.
With the Org agenda: (or \"\\\\*scratch\\\\*\" (derived-mode . org-agenda-mode))."
  :type 'buffer-predicate
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-utils-tab-focus-ignored-buffers nil
  "Buffers that a focused tab leaves out, a `buffer-match-p' condition.
For envrc and help: (or \"\\\\`\\\\*envrc\" (derived-mode . help-mode))."
  :type 'buffer-predicate
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defvar erwm-utils--read-buffer-function nil
  "The `read-buffer-function' that `erwm-utils-tab-focus-mode' wraps.")

(defvar-keymap erwm-utils-tab-focus-mode-map
  :doc "Keys of `erwm-utils-tab-focus-mode', under the tab prefix C-x t."
  "C-x t F" #'erwm-utils-tab-focus-toggle
  "C-x t a" #'erwm-utils-tab-take-buffer
  "C-x t g" #'erwm-utils-tab-goto-buffer
  "C-x t c" #'erwm-utils-tab-focus-reset)

;;;###autoload
(define-minor-mode erwm-utils-tab-focus-mode
  "Keep buffer switching to the buffers of the current tab.
\\{erwm-utils-tab-focus-mode-map}"
  :global t
  :group 'erwm
  :package-version '(erwm . "0.2.0")
  (if erwm-utils-tab-focus-mode
      (progn
        (unless (eq read-buffer-function #'erwm-utils--read-buffer)
          (setq erwm-utils--read-buffer-function read-buffer-function
                read-buffer-function #'erwm-utils--read-buffer))
        (add-hook 'after-make-frame-functions #'erwm-utils--focus-frame)
        (add-hook 'tab-bar-tab-post-open-functions #'erwm-utils--tab-opened)
        (mapc #'erwm-utils--focus-frame (frame-list)))
    (setq read-buffer-function erwm-utils--read-buffer-function)
    (remove-hook 'after-make-frame-functions #'erwm-utils--focus-frame)
    (remove-hook 'tab-bar-tab-post-open-functions #'erwm-utils--tab-opened)
    (dolist (frame (frame-list))
      (when (eq (frame-parameter frame 'buffer-predicate)
                #'erwm-utils-tab-buffer-p)
        (set-frame-parameter frame 'buffer-predicate nil)))))

(defun erwm-utils--tab-focused-p ()
  "Return non-nil when the current tab keeps to its own buffers."
  (and erwm-utils-tab-focus-mode
       (alist-get 'erwm-focus (cdr (assq 'current-tab (tab-bar-tabs))) t)))

(defun erwm-utils-tab-buffer-p (buffer)
  "Return non-nil when BUFFER belongs to the current tab, or the tab has no focus."
  (or (not (erwm-utils--tab-focused-p))
      (and (not (buffer-match-p erwm-utils-tab-focus-ignored-buffers buffer))
           (or (buffer-match-p erwm-utils-tab-focus-buffers buffer)
               (memq buffer (frame-parameter nil 'buffer-list))
               (memq buffer (frame-parameter nil 'buried-buffer-list))
               (get-buffer-window buffer)))))

(defun erwm-utils-tab-buffer-list ()
  "Return the buffers of the current tab, recent first, for Consult."
  (seq-filter #'erwm-utils-tab-buffer-p (buffer-list (selected-frame))))

(defun erwm-utils--read-buffer (prompt &optional default require-match predicate)
  "Read a buffer of the current tab, as `read-buffer' reads with PROMPT.
DEFAULT, REQUIRE-MATCH and PREDICATE are those of `read-buffer'."
  (let ((read-buffer-function erwm-utils--read-buffer-function))
    (read-buffer prompt default require-match
                 (lambda (candidate)
                   (and (erwm-utils-tab-buffer-p
                         (get-buffer (or (car-safe candidate) candidate)))
                        (or (not predicate) (funcall predicate candidate)))))))

(defun erwm-utils--focus-frame (frame)
  "Let `switch-to-prev-buffer' and `other-buffer' keep to FRAME's tab."
  (set-frame-parameter frame 'buffer-predicate #'erwm-utils-tab-buffer-p))

;;;###autoload
(defun erwm-utils-tab-focus-toggle (&optional arg)
  "Turn focus on or off for the current tab only.
With ARG, turn it on if ARG is positive, else off, as `toggle-truncate-lines'."
  (interactive "P")
  (let ((focus (if (null arg)
                   (not (erwm-utils--tab-focused-p))
                 (> (prefix-numeric-value arg) 0))))
    (setf (alist-get 'erwm-focus (cdr (assq 'current-tab (tab-bar-tabs)))) focus)
    (erwm-utils-tab-focus-mode 1)
    (when focus
      (erwm-utils-tab-focus-reset))
    (message "erwm-utils: Tab focus %s" (if focus "on" "off"))))

(defun erwm-utils-tab-focus-reset ()
  "Start the current tab clean: it keeps only the buffers its windows show."
  (interactive)
  (set-frame-parameter nil 'buffer-list
                       (delete-dups (mapcar #'window-buffer (window-list nil 'nomini))))
  (set-frame-parameter nil 'buried-buffer-list nil))

(defun erwm-utils--tab-opened (_tab)
  "Start a new tab clean.
A frame's first tab, which `tab-bar-tabs' makes on first use, keeps its buffers."
  (when (cdr (frame-parameter nil 'tabs))
    (erwm-utils-tab-focus-reset)))

(defun erwm-utils--read-any-buffer (prompt &optional predicate)
  "Read a buffer from all tabs with PROMPT, as `read-buffer' with PREDICATE."
  (let ((read-buffer-function (if erwm-utils-tab-focus-mode
                                  erwm-utils--read-buffer-function
                                read-buffer-function)))
    (read-buffer prompt nil t predicate)))

;;;###autoload
(defun erwm-utils-tab-take-buffer (buffer)
  "Switch to BUFFER from another tab, so that it joins the current tab."
  (interactive (list (erwm-utils--read-any-buffer
                      "Take buffer: "
                      (and (erwm-utils--tab-focused-p)
                           (lambda (candidate)
                             (not (erwm-utils-tab-buffer-p
                                   (get-buffer (or (car-safe candidate)
                                                   candidate)))))))))
  (switch-to-buffer buffer))

;;;###autoload
(defun erwm-utils-tab-goto-buffer (buffer)
  "Go to the tab and window that show BUFFER, on any monitor, or show it here."
  (interactive (list (erwm-utils--read-any-buffer "Go to buffer: ")))
  (if (tab-bar-get-buffer-tab buffer t)
      (pop-to-buffer buffer '((display-buffer-in-tab) (reusable-frames . t)))
    (pop-to-buffer-same-window buffer)))

(defcustom erwm-utils-edit-major-mode-function #'text-mode
  "Major mode of a new `erwm-utils-edit' buffer.
As emacs-everywhere-major-mode-function."
  :type '(choice (function-item text-mode)
                 (function-item fundamental-mode)
                 (function-item org-mode)
                 (function-item markdown-mode)
                 function)
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defvar-local erwm-utils--edit-field nil
  "The text field this buffer edits, from `erwm-read-text-field'.")
(put 'erwm-utils--edit-field 'permanent-local t)

(defvar-keymap erwm-utils-edit-mode-map
  "C-c C-c" #'erwm-utils-edit-finish
  "C-c C-k" #'erwm-utils-edit-cancel)

(define-minor-mode erwm-utils-edit-mode
  "Minor mode for a buffer of `erwm-utils-edit'."
  :lighter " Edit"
  (setq header-line-format
        (substitute-command-keys
         "\\[erwm-utils-edit-finish] send  \\[erwm-utils-edit-cancel] drop"))
  (add-hook 'after-change-major-mode-hook #'erwm-utils--edit-keep-mode nil t))

(defun erwm-utils--edit-keep-mode ()
  "Turn `erwm-utils-edit-mode' back on after the user picks a major mode."
  (erwm-utils-edit-mode))
(put 'erwm-utils--edit-keep-mode 'permanent-local-hook t)

;;;###autoload
(defun erwm-utils-edit ()
  "Edit the focused app's text field, or its selection, in a buffer."
  (interactive)
  (erwm-read-text-field #'erwm-utils--edit-field))

(defun erwm-utils--primary ()
  "Return the PRIMARY selection, or nil."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8))
      (and (executable-find "wl-paste")
           (eq 0 (call-process "timeout" nil t nil "2" "wl-paste"
                               "--primary" "--no-newline"))
           (buffer-string)))))

(defun erwm-utils--field-text (field)
  "Return FIELD's selection, or all its text; PRIMARY when it holds more."
  (let ((text (plist-get field :text))
        (cursor (plist-get field :cursor))
        (anchor (plist-get field :anchor)))
    (cond ((null text) (or (erwm-utils--primary) ""))
          ((= cursor anchor) text)
          (t (let ((part (substring text (min cursor anchor)
                                    (max cursor anchor)))
                   (primary (erwm-utils--primary)))
               (if (and primary (string-search part primary)) primary part))))))

(defun erwm-utils--edit-field (field)
  "Show FIELD's selection, or all its text, in a new edit buffer."
  (let ((cursor (plist-get field :cursor)))
    (if (plist-get field :password)
        (message "erwm-utils: Password fields are not edited")
      (pop-to-buffer (generate-new-buffer "*erwm-edit*"))
      (insert (erwm-utils--field-text field))
      (goto-char (if (and cursor (= cursor (plist-get field :anchor)))
                     (1+ cursor)
                   (point-min)))
      (funcall erwm-utils-edit-major-mode-function)
      (erwm-utils-edit-mode)
      (setq erwm-utils--edit-field field))))

(defun erwm-utils-edit-finish ()
  "Send the text back; the buffer returns if it does not go in."
  (interactive)
  (let ((buffer (current-buffer)))
    (quit-window)
    (erwm-insert-text (with-current-buffer buffer (buffer-string))
                      (buffer-local-value 'erwm-utils--edit-field buffer)
                      (lambda (problem)
                        (if problem
                            (pop-to-buffer buffer)
                          (kill-buffer buffer))))))

(defun erwm-utils-edit-cancel ()
  "Drop the edit and leave the field as it is."
  (interactive)
  (quit-window t))

(defvar erwm-utils-consult-source
  `( :name "App" :narrow ?a :hidden t :category buffer
     :history buffer-name-history :action ,#'switch-to-buffer
     :items ,(lambda ()
               (mapcar #'buffer-name
                       (match-buffers '(derived-mode . erwm-app-mode)))))
  "A `consult-buffer' source of app buffers, behind the narrow key a.")

(defun erwm-utils-embark-target ()
  "Target the app's PRIMARY selection in an app buffer for `embark-act'."
  (when-let* (((derived-mode-p 'erwm-app-mode))
              (text (erwm-utils--primary))
              ((not (string-empty-p text))))
    (cons (cond ((string-match-p (rx bos (or "http" "https" "ftp") "://"
                                     (+ (not space)) eos)
                                 text)
                 'url)
                ((file-exists-p (expand-file-name text)) 'file)
                (t 'general))
          text)))

(defvar embark-target-finders)
(declare-function embark-act "embark" (&optional arg))

;;;###autoload
(defun erwm-utils-act ()
  "Run `embark-act', which targets an app's selection in an app buffer."
  (interactive)
  (require 'embark)
  (add-to-list 'embark-target-finders #'erwm-utils-embark-target)
  (embark-act))

(provide 'erwm-utils)
;;; erwm-utils.el ends here
