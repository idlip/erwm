;;; erwm.el --- Emacs as the window manager for river -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Dilip | Zororg

;; Author: Dilip | Zororg
;; Assisted-by: Claude:claude-opus-5-5
;; Version: 0.1.0
;; Package-Requires: ((emacs "31.1"))
;; Keywords: frames, unix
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

;; erwm makes Emacs the window manager for the river Wayland
;; compositor.  Each monitor shows one Emacs frame, each app window is
;; an Emacs buffer, and Emacs window commands do the layout.

;;; Code:

(require 'cl-lib)

;;;; Wayland wire format

;; See "Wire Format" in the Wayland book (doc/book/src/Protocol.md).
;; Integers are little endian: Wayland uses the host byte order.

(defconst erwm--header-size 8
  "Size in bytes of a Wayland message header.")

(defsubst erwm--read-uint32 (bytes index)
  "Return the unsigned 32-bit integer in BYTES at INDEX."
  (logior (aref bytes index)
          (ash (aref bytes (+ index 1)) 8)
          (ash (aref bytes (+ index 2)) 16)
          (ash (aref bytes (+ index 3)) 24)))

(defsubst erwm--read-int32 (bytes index)
  "Return the signed 32-bit integer in BYTES at INDEX."
  (let ((value (erwm--read-uint32 bytes index)))
    (if (< value #x80000000) value (- value #x100000000))))

(defsubst erwm--write-uint32 (bytes index value)
  "Store VALUE as 32 bits in BYTES at INDEX.
A negative VALUE is stored in two's complement."
  (aset bytes index (logand value #xff))
  (aset bytes (+ index 1) (logand (ash value -8) #xff))
  (aset bytes (+ index 2) (logand (ash value -16) #xff))
  (aset bytes (+ index 3) (logand (ash value -24) #xff)))

(defsubst erwm--padded-size (size)
  "Return SIZE rounded up to a multiple of 4."
  (logand (+ size 3) -4))

(defsubst erwm--string-size (bytes)
  "Return the wire size of the string BYTES, counting its null byte.
A nil BYTES is a null string with size 0."
  (if bytes (1+ (length bytes)) 0))

(defun erwm--decode-string (bytes index size)
  "Return the UTF-8 string of SIZE bytes in BYTES at INDEX.
SIZE counts the final null byte.  Return nil when SIZE is 0."
  (unless (zerop size)
    (decode-coding-string (substring bytes index (+ index size -1)) 'utf-8 t)))

(defun erwm--decode-arguments (bytes index signature)
  "Return the arguments in BYTES that start at INDEX.
SIGNATURE is a list of argument types: `int', `uint', `fixed',
`object', `new-id', the list (new-id INTERFACE), `string' or `array'.
A null object or string becomes nil.  A `fixed' becomes a float and
an `array' a unibyte string."
  (cl-loop
   for type in signature
   collect (pcase type
             ('int (prog1 (erwm--read-int32 bytes index) (cl-incf index 4)))
             ('fixed
              (prog1 (/ (erwm--read-int32 bytes index) 256.0)
                (cl-incf index 4)))
             ((or 'uint 'new-id `(new-id ,_))
              (prog1 (erwm--read-uint32 bytes index) (cl-incf index 4)))
             ('object
              (let ((id (erwm--read-uint32 bytes index)))
                (cl-incf index 4)
                (unless (zerop id) id)))
             ('string
              (let ((size (erwm--read-uint32 bytes index)))
                (prog1 (erwm--decode-string bytes (+ index 4) size)
                  (cl-incf index (+ 4 (erwm--padded-size size))))))
             ('array
              (let ((size (erwm--read-uint32 bytes index)))
                (prog1 (substring bytes (+ index 4) (+ index 4 size))
                  (cl-incf index (+ 4 (erwm--padded-size size))))))
             (_ (error "erwm: Unsupported argument type %S" type)))))

(defun erwm--argument-size (type value)
  "Return the wire size of VALUE of argument TYPE.
A string VALUE must already be UTF-8 bytes."
  (pcase type
    ((or 'int 'uint 'fixed 'object 'new-id `(new-id ,_)) 4)
    ('string (+ 4 (erwm--padded-size (erwm--string-size value))))
    ('array (+ 4 (erwm--padded-size (length value))))
    (_ (error "erwm: Unsupported argument type %S" type))))

(defun erwm--write-argument (bytes index type value)
  "Store VALUE of argument TYPE in BYTES at INDEX.
Return the index after it.  A string VALUE must already be UTF-8 bytes.
An `array' VALUE is a unibyte string."
  (pcase type
    ((or 'int 'uint 'new-id `(new-id ,_))
     (erwm--write-uint32 bytes index value))
    ('fixed (erwm--write-uint32 bytes index (round (* value 256))))
    ('object (erwm--write-uint32 bytes index (or value 0)))
    ('string
     (erwm--write-uint32 bytes index (erwm--string-size value))
     (when value
       (store-substring bytes (+ index 4) value)))
    ('array
     (erwm--write-uint32 bytes index (length value))
     (store-substring bytes (+ index 4) value)))
  (+ index (erwm--argument-size type value)))

(defun erwm--encode-message (object-id opcode signature arguments)
  "Return the Wayland message for request OPCODE on OBJECT-ID.
SIGNATURE gives the types of ARGUMENTS, as in `erwm--decode-arguments'.
A nil object or string is sent as null."
  (unless (= (length signature) (length arguments))
    (error "erwm: Signature %S does not match arguments %S"
           signature arguments))
  (let* ((arguments (cl-mapcar (lambda (type value)
                                 (if (and (eq type 'string) value)
                                     (encode-coding-string value 'utf-8 t)
                                   value))
                               signature arguments))
         (size (+ erwm--header-size
                  (cl-reduce #'+ (cl-mapcar #'erwm--argument-size
                                            signature arguments))))
         (bytes (make-string size 0))
         (index erwm--header-size))
    (erwm--write-uint32 bytes 0 object-id)
    (erwm--write-uint32 bytes 4 (logior opcode (ash size 16)))
    (cl-loop for type in signature
             for value in arguments
             do (setq index (erwm--write-argument bytes index type value)))
    bytes))

(defun erwm--message-size (bytes index)
  "Return the size of the message in BYTES that starts at INDEX."
  (let ((size (ash (erwm--read-uint32 bytes (+ index 4)) -16)))
    (when (< size erwm--header-size)
      (error "erwm: Message size %d is below the header size" size))
    size))

(defun erwm--read-messages (bytes function)
  "Call FUNCTION on each complete message in BYTES.
FUNCTION gets the object id, the opcode, BYTES and the index of the
first argument.  Return the bytes of the last message if it is not
complete yet, else an empty string."
  (let ((index 0)
        (total (length bytes)))
    (while (and (<= (+ index erwm--header-size) total)
                (<= (+ index (erwm--message-size bytes index)) total))
      (funcall function
               (erwm--read-uint32 bytes index)
               (logand (erwm--read-uint32 bytes (+ index 4)) #xffff)
               bytes
               (+ index erwm--header-size))
      (cl-incf index (erwm--message-size bytes index)))
    (substring bytes index)))

(provide 'erwm)
;;; erwm.el ends here
