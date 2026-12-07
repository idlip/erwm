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

;;; Wire format

(defconst erwm-test--signature '(int uint object object string string)
  "Signature of `erwm-test--message'.")

(defconst erwm-test--message
  (unibyte-string 7 0 0 0  2 0 40 0
                  #xfe #xff #xff #xff
                  42 0 0 0
                  9 0 0 0
                  0 0 0 0
                  8 0 0 0  ?f ?i ?r ?e ?f ?o ?x 0
                  0 0 0 0)
  "Message for object 7, opcode 2, written by hand from the Wayland book.
Its arguments are -2, 42, object 9, a null object, \"firefox\" and a
null string.")

(defun erwm-test--decode-all (bytes signature)
  "Return each message in BYTES as (ID OPCODE ARGUMENTS...), and the rest.
SIGNATURE types the arguments of every message."
  (let* ((messages nil)
         (rest (erwm--read-messages
                bytes
                (lambda (id opcode bytes index)
                  (push (cl-list* id opcode
                                  (erwm--decode-arguments bytes index signature))
                        messages)))))
    (list (nreverse messages) rest)))

(ert-deftest erwm-test-decode-hand-written-message ()
  "Decoding the hand-written message gives its arguments."
  (should (equal (erwm-test--decode-all erwm-test--message erwm-test--signature)
                 '(((7 2 -2 42 9 nil "firefox" nil)) ""))))

(ert-deftest erwm-test-encode-hand-written-message ()
  "Encoding the arguments gives the hand-written bytes."
  (should (equal (erwm--encode-message 7 2 erwm-test--signature
                                       '(-2 42 9 nil "firefox" nil))
                 erwm-test--message)))

(ert-deftest erwm-test-utf-8-string-round-trip ()
  "A non-ASCII string survives encoding and decoding."
  (let ((bytes (erwm--encode-message 3 0 '(string) '("café ✓"))))
    (should (zerop (% (length bytes) 4)))
    (should (equal (erwm-test--decode-all bytes '(string))
                   '(((3 0 "café ✓")) "")))))

(ert-deftest erwm-test-read-messages-keeps-incomplete-rest ()
  "Complete messages are read and a cut message is returned as the rest."
  (let ((bytes (concat erwm-test--message erwm-test--message
                       (substring erwm-test--message 0 12))))
    (should (equal (erwm-test--decode-all bytes erwm-test--signature)
                   (list '((7 2 -2 42 9 nil "firefox" nil)
                           (7 2 -2 42 9 nil "firefox" nil))
                         (substring erwm-test--message 0 12))))))

(ert-deftest erwm-test-bad-input-signals-error ()
  "A message size below the header and an unknown type signal errors."
  (dolist (bad-call
           (list (lambda () (erwm--read-messages
                             (unibyte-string 1 0 0 0  0 0 4 0) #'ignore))
                 (lambda () (erwm--encode-message 1 0 '(fd) '(3)))
                 (lambda () (erwm--decode-arguments erwm-test--message 8
                                                    '(fixed)))
                 (lambda () (erwm--encode-message 1 0 '(int uint) '(1)))))
    (let ((condition (should-error (funcall bad-call))))
      (should (eq (car condition) 'error))
      (should (string-prefix-p "erwm: " (cadr condition))))))

(provide 'erwm-test)
;;; erwm-test.el ends here
