;;; generate.el --- Write erwm-protocol.el -*- lexical-binding: t; -*-

;;; Commentary:

;; A development tool, not part of the package.  Run with: just protocols
;; The XML files come from river main 606390d, Wayland f2ecaa6,
;; wayland-protocols-wlr 0.3.12, wayland-protocols 1.48 and
;; wayland-protocols-misc 0.3.12.
;;
;; This is an Elisp wayland-scanner.  ewc-read in ewc.el (rau, commit
;; 85a78f7, URL https://github.com/thkoch2001/rau) does the same job
;; in a macro when the package compiles.  erwm writes erwm-protocol.el
;; once instead, so users need neither libxml nor the XML.  The table
;; is read by erwm--interface and erwm--decode-arguments in erwm.el.

;;; Code:

(require 'dom)

(defconst erwm-generate--directory
  (file-name-directory (or load-file-name buffer-file-name))
  "Directory that holds the protocol XML files.")

(defconst erwm-generate--protocols
  '(("wayland.xml" "wl_display" "wl_registry" "wl_callback" "wl_seat"
     "wl_pointer")
    ("river-window-management-v1.xml")
    ("river-workspace-v1.xml")
    ("river-xkb-bindings-v1.xml")
    ("river-layer-shell-v1.xml")
    ("river-input-management-v1.xml")
    ("river-libinput-config-v1.xml")
    ("river-xkb-config-v1.xml")
    ("river-virtual-keyboard-v1.xml")
    ("river-touch-gestures-v1.xml")
    ("wlr-output-management-unstable-v1.xml")
    ("cursor-shape-v1.xml")
    ("input-method-unstable-v2.xml" "zwp_input_method_manager_v2"
     "zwp_input_method_v2"))
  "Each entry is (FILE INTERFACE...).  No INTERFACE means all of them.")

(defun erwm-generate--symbol (name)
  "Return NAME from the XML as a Lisp symbol, with hyphens.
The same mapping as ewc--node-name in ewc.el and as
erwm--wire-symbol in erwm.el."
  (intern (string-replace "_" "-" name)))

(defun erwm-generate--argument-types (argument)
  "Return the list of wire types for the XML node ARGUMENT.
A new_id without an interface is sent as a string, a uint and an id:
the Wayland book, Wire Format, new_id.  ewc--read-arg in ewc.el
expands it in the same way."
  (let ((type (dom-attr argument 'type))
        (interface (dom-attr argument 'interface)))
    (cond ((and (equal type "new_id") interface)
           (list (list 'new-id (erwm-generate--symbol interface))))
          ((equal type "new_id") (list 'string 'uint 'new-id))
          ((member type '("int" "uint" "fixed" "string" "object" "array" "fd"))
           (list (intern type)))
          (t (error "Unknown argument type %S" type)))))

(defun erwm-generate--message (message)
  "Return the XML node MESSAGE as (NAME ARGUMENT-TYPE...)."
  (cons (erwm-generate--symbol (dom-attr message 'name))
        (mapcan #'erwm-generate--argument-types (dom-by-tag message 'arg))))

(defun erwm-generate--insert-messages (keyword messages)
  "Insert KEYWORD and the vector of MESSAGES, one message per line."
  (insert (format "\n     %s\n     [" keyword))
  (insert (mapconcat (lambda (message)
                       (prin1-to-string (erwm-generate--message message)))
                     messages "\n      "))
  (insert "]"))

(defun erwm-generate--insert-interface (interface)
  "Insert the table entry for the XML node INTERFACE."
  (insert (format "\n    (%s\n     :version %s"
                  (erwm-generate--symbol (dom-attr interface 'name))
                  (dom-attr interface 'version)))
  (erwm-generate--insert-messages :requests (dom-by-tag interface 'request))
  (erwm-generate--insert-messages :events (dom-by-tag interface 'event))
  (insert ")"))

(defun erwm-generate--interfaces (file names)
  "Return the interface nodes in the XML FILE.
Keep only those in NAMES, unless NAMES is nil."
  (let ((dom (with-temp-buffer
               (insert-file-contents
                (expand-file-name file erwm-generate--directory))
               (libxml-parse-xml-region (point-min) (point-max)))))
    (seq-filter (lambda (interface)
                  (or (null names)
                      (member (dom-attr interface 'name) names)))
                (dom-by-tag dom 'interface))))

(defconst erwm-generate--header
  ";;; erwm-protocol.el --- Wayland protocol table -*- lexical-binding: t; -*-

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

;; Generated by `just protocols' from the XML in protocol/.  Do not
;; edit.  The XML files carry their own copyright notices.

;;; Code:

"
  "Text before the table in erwm-protocol.el.")

(defconst erwm-generate--docstring
  "Wayland interfaces erwm can speak, from the XML in protocol/.
Each entry is (INTERFACE :version VERSION :requests REQUESTS :events
EVENTS).  REQUESTS and EVENTS are vectors indexed by opcode.  Each
message is (NAME ARGUMENT-TYPE...).  An ARGUMENT-TYPE is one of
`int', `uint', `fixed', `string', `object', `array', `fd', `new-id',
or the list (new-id INTERFACE) for a typed new object."
  "Docstring of the generated table.")

(defun erwm-generate-protocol-file (output)
  "Write the protocol table to the file OUTPUT."
  (with-temp-file output
    (insert erwm-generate--header
            "(defconst erwm--protocol-interfaces\n  '(")
    (dolist (protocol erwm-generate--protocols)
      (mapc #'erwm-generate--insert-interface
            (erwm-generate--interfaces (car protocol) (cdr protocol))))
    (insert ")\n  " (prin1-to-string erwm-generate--docstring) ")\n\n"
            "(provide 'erwm-protocol)\n;;; erwm-protocol.el ends here\n")))

(provide 'generate)
;;; generate.el ends here
