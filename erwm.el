;;; erwm.el --- Emacs as river's window manager -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Dilip | Zororg

;; Author: Dilip | Zororg
;; Assisted-by: Claude:claude-opus-5-5
;; Version: 0.2.0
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
;;
;; The code is in sections, read from the top.  Each section comment
;; names the sources the section follows and the sections it uses.
;; A docstring names only what belongs to that one function: the
;; function it learned from, and where erwm differs and why.
;;
;; Sources, cited below by these short names:
;;
;; Wayland book: doc/book/src/Protocol.md in the Wayland repository,
;; commit f2ecaa61a3a82944ae069de5413104ab7ba2109f.
;; URL https://gitlab.freedesktop.org/wayland/wayland/-/blob/f2ecaa61a3a82944ae069de5413104ab7ba2109f/doc/book/src/Protocol.md
;;
;; libwayland: src/wayland-client.c, src/wayland-server.c,
;; src/wayland-util.c and src/wayland-private.h in the same Wayland
;; commit.  The C library that most clients use, and river through
;; wlroots.
;;
;; ewc.el: the Wayland client in Elisp by Michael Bauer (EWX), now
;; kept by Thomas Koch in rau, commit 85a78f7.
;; URL https://github.com/thkoch2001/rau
;;
;; wayland.xml and the river XML: protocol/ in this repository.
;;
;; xkbcommon-keysyms.h: the keysym values of libxkbcommon 1.13.2, the
;; version in nixpkgs.

;;; Code:

(require 'cl-lib)
(require 'erwm-protocol)

;;;; Options

;; Every option of erwm and the keymap of `erwm-mode', in one place, so
;; a section below reads an option without a forward declaration.
;; The setter of `erwm-input-config' reads `erwm--connection', and a
;; defcustom runs its setter when the file loads, so the variable
;; comes first.

(defvar erwm--connection nil
  "The connection of the running erwm session, or nil.")

(defgroup erwm nil
  "Emacs as the window manager of the river compositor."
  :group 'environment
  :prefix "erwm-")

;; The default keys below name erwm-utils commands, so they work in an
;; install that made no autoloads, such as a plain `load-path' entry.
(autoload 'erwm-utils-terminal "erwm-utils" nil t)
(autoload 'erwm-utils-move-to-tab "erwm-utils" nil t)
(autoload 'erwm-utils-launch "erwm-utils" nil t)
(autoload 'erwm-utils-scratchpad-toggle "erwm-utils" nil t)
(autoload 'erwm-utils-edit "erwm-utils" nil t)
(autoload 'erwm-utils-media-play-pause "erwm-utils" nil t)
(autoload 'erwm-utils-media-next "erwm-utils" nil t)
(autoload 'erwm-utils-media-previous "erwm-utils" nil t)

(defvar-keymap erwm-mode-map
  :doc "Keys of `erwm-mode'.
Each key here reaches Emacs even while an app has the keyboard,
because river takes it from every app.  The defaults put i3's and
sway's keys on Super, and point at Emacs commands where Emacs has
one: windmove for windows, tab-bar tabs for workspaces (digits as
`tab-bar-select-tab-modifiers' binds them), `other-frame' for
monitors.  Change a key with `keymap-set' or `keymap-unset' before
erwm starts; a change takes effect at the next start of `erwm-mode'."
  "s-<left>" #'windmove-left
  "s-<right>" #'windmove-right
  "s-<up>" #'windmove-up
  "s-<down>" #'windmove-down
  "S-s-<left>" #'windmove-swap-states-left
  "S-s-<right>" #'windmove-swap-states-right
  "S-s-<up>" #'windmove-swap-states-up
  "S-s-<down>" #'windmove-swap-states-down
  "s-1" #'tab-bar-select-tab
  "s-2" #'tab-bar-select-tab
  "s-3" #'tab-bar-select-tab
  "s-4" #'tab-bar-select-tab
  "s-5" #'tab-bar-select-tab
  "s-6" #'tab-bar-select-tab
  "s-7" #'tab-bar-select-tab
  "s-8" #'tab-bar-select-tab
  "s-9" #'tab-last
  "s-0" #'tab-recent
  "S-s-1" #'erwm-utils-move-to-tab
  "S-s-2" #'erwm-utils-move-to-tab
  "S-s-3" #'erwm-utils-move-to-tab
  "S-s-4" #'erwm-utils-move-to-tab
  "S-s-5" #'erwm-utils-move-to-tab
  "S-s-6" #'erwm-utils-move-to-tab
  "S-s-7" #'erwm-utils-move-to-tab
  "S-s-8" #'erwm-utils-move-to-tab
  "S-s-9" #'erwm-utils-move-to-tab
  "s-<tab>" #'tab-next
  "S-s-<tab>" #'tab-previous
  "s-o" #'other-frame
  "s-f" #'erwm-fullscreen-toggle
  "S-s-SPC" #'erwm-floating-toggle
  "s-<escape>" #'erwm-passthrough-toggle
  "S-s-q" #'kill-current-buffer
  "S-s-e" #'save-buffers-kill-emacs
  "s-y" #'yank-from-kill-ring
  "s-<return>" #'erwm-utils-terminal
  "s-d" #'erwm-utils-launch
  "s-s" #'erwm-utils-scratchpad-toggle
  "s-e" #'erwm-utils-edit
  "<XF86AudioPlay>" #'erwm-utils-media-play-pause
  "<XF86AudioNext>" #'erwm-utils-media-next
  "<XF86AudioPrev>" #'erwm-utils-media-previous)

(defcustom erwm-emacs-keys '("C-x" "C-h" "M-x" "M-:" "M-&")
  "Keys that reach Emacs from any app, with their usual Emacs meaning.
Only the first key of each sequence counts: river sends it to Emacs,
and Emacs reads the rest itself.  Bind erwm's own commands in
`erwm-mode-map' instead.  A change takes effect at the next start of
`erwm-mode'.  EXWM has the same option (exwm-input-prefix-keys), and
so does reka (reka-intercept-prefixes)."
  :type '(repeat key)
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-fullscreen-passthrough t
  "Non-nil passes the keys of `erwm-emacs-keys' to a fullscreen app.
Emacs then does not take those keys from the app.  The keys of
`erwm-mode-map' still reach Emacs, and one that opens the minibuffer
ends the fullscreen, so Emacs shows.  EXWM has the same option
\(exwm-layout-fullscreen-release-keyboard)."
  :type 'boolean
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-floating-move-events '(s-down-mouse-1)
  "Mouse buttons that move a floating app while held down.
Each is an Emacs mouse event with its modifiers, such as
M-s-down-mouse-1 for Alt, Super and the left button.  river takes such
a press everywhere, so neither Emacs nor the app under the pointer
sees it.  EXWM has the same kind of option (exwm-input-move-event).
A change takes effect at the next start of `erwm-mode'."
  :type '(repeat symbol)
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-floating-resize-events '(s-down-mouse-3 M-s-down-mouse-1)
  "Mouse buttons that resize a floating app while held down.
The drag moves the float's corner nearest to the pointer, and the
opposite corner stays.  The defaults are
Super with the right button, and Super and Alt with the left button
for a touchpad.  The events are as in `erwm-floating-move-events'.
EXWM has the same kind of option (exwm-input-resize-event).  A change
takes effect at the next start of `erwm-mode'."
  :type '(repeat symbol)
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defface erwm-floating-border '((t :inherit child-frame-border))
  "Face of the border around a floating app; only its background counts.
It inherits `child-frame-border', so a theme that colours that border
colours this one too.  When it has no background, erwm uses the
foreground of `window-divider'."
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-floating-border-width 2
  "Width of the border around a floating app, in logical pixels.
0 draws none.  A change takes effect when a float is placed again."
  :type 'natnum
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-output-config nil
  "Settings of each monitor, as an alist of (OUTPUT . PLIST).
OUTPUT is the connector name, such as \"eDP-1\", or \"MAKE MODEL
SERIAL\", such as \"Dell U2722D ABC123\", which survives a move to
another port.  PLIST may hold :scale, a number such as 1.5.  erwm
applies it when the monitor appears; without it, see
`erwm-output-guess-scale'.  Tools such as wlr-randr and kanshi still
work.  EWM has an option of the same shape (ewm-output-config)."
  :type '(alist :key-type (string :tag "Output")
                :value-type (plist :options ((:scale number))))
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-input-config '((touchpad :tap t :natural-scroll t :dwt t))
  "Settings of input devices, as an alist of (DEVICE . PLIST).
DEVICE is a kind, keyboard, touchpad, mouse, touch or tablet, or the
exact name river gives a device, such as \"TPPS/2 Elan TrackPoint\"; an
entry for a name wins over the entry for its kind.  A setting left out
keeps the device's default.  PLIST may hold:
  :repeat-rate      keys per second, 0 for no repeat (keyboards)
  :repeat-delay     milliseconds before a held key repeats (keyboards)
  :scroll-factor    how far one scroll step goes, 1.0 by default
  :tap              t to click by tapping (touchpads)
  :tap-button-map   lrm or lmr: the buttons of 1, 2 and 3 finger taps
  :drag             t to drag by tap and hold
  :dwt              t to ignore the touchpad while typing
  :natural-scroll   t to scroll the content, not the view
  :left-handed      t to swap the buttons
  :middle-emulation t to middle click with both buttons
  :accel-speed      pointer speed from -1 (slow) to 1 (fast)
  :accel-profile    flat or adaptive
  :click-method     none, button-areas or clickfinger
  :scroll-method    none, two-finger, edge or on-button-down
These are libinput's settings; river says which a device supports.
The default turns on tap to click, natural scrolling and no taps
while typing for touchpads, as GNOME does.
To change one entry and keep the others, write for example
  (setopt erwm-input-config
          (cons \\='(keyboard :repeat-rate 50) erwm-input-config))
A change through `setopt' or Customize takes effect at once; a plain
`setq' only when a device appears.  The keyboard layout comes from
XKB_DEFAULT_LAYOUT and XKB_DEFAULT_OPTIONS where river starts, because
river takes a keymap only as a file.  EWM has an option of the same
shape (ewm-input-config)."
  :type '(alist :key-type (choice (const keyboard) (const touchpad)
                                  (const mouse) (const touch) (const tablet)
                                  (string :tag "Device name"))
                :value-type
                (plist :options
                       ((:repeat-rate natnum)
                        (:repeat-delay natnum)
                        (:scroll-factor number)
                        (:tap boolean)
                        (:tap-button-map (choice (const lrm) (const lmr)))
                        (:drag boolean)
                        (:dwt boolean)
                        (:natural-scroll boolean)
                        (:left-handed boolean)
                        (:middle-emulation boolean)
                        (:accel-speed (restricted-sexp
                                       :match-alternatives (erwm--speed-p)))
                        (:accel-profile (choice (const flat)
                                                (const adaptive)))
                        (:click-method (choice (const none)
                                               (const button-areas)
                                               (const clickfinger)))
                        (:scroll-method (choice (const none)
                                                (const two-finger)
                                                (const edge)
                                                (const on-button-down))))))
  :set (lambda (symbol value)
         (set-default-toplevel-value symbol value)
         (when erwm--connection
           (erwm--configure-input-devices erwm--connection)))
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-output-guess-scale t
  "Non-nil gives a monitor with no :scale in `erwm-output-config' a guess.
The guess follows the monitor's size and resolution, as niri and
GNOME do (`erwm--guess-scale'); river itself starts every monitor at
scale 1.  Set it to nil when kanshi or wlr-randr manage the monitors,
so erwm never changes their scale."
  :type 'boolean
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-clipboard t
  "Non-nil keeps the kill ring and the Wayland clipboard in sync.
Each text copied in an app lands in the kill ring, and each kill goes
to the clipboard, whatever has the keyboard.  A password manager's
entry is left out, and a cleared clipboard empties nothing.  For an
image, use `yank-media', which reads the live clipboard.
It needs wl-paste and wl-copy, best from wl-clipboard-rs.  Set it to
nil when another tool syncs them.  A change takes effect at the next
start of `erwm-mode'."
  :type 'boolean
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-session-setup t
  "Non-nil makes erwm set up the desktop session at start.
erwm then gives D-Bus and systemd --user its display and desktop name,
so portals, such as the one for screen sharing, and other services
they start talk to erwm's river.  erwm sets XDG_CURRENT_DESKTOP to
\"erwm:river:wlroots\" unless it is set.  With systemd, erwm also
starts graphical-session.target, which portals and other session
services wait for; it runs until Emacs exits.  When a graphical
session runs already, erwm leaves it alone: it belongs to another
desktop, as when erwm runs in a nested river.  Set this to nil when
your login sets up the session itself.  A change takes effect at the
next start of `erwm-mode'."
  :type 'boolean
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-floating-apps '((:app-id "xdg-desktop-portal-gtk")
                                (:app-id "zenity")
                                (:title "Picture-in-Picture"))
  "Apps that float when they open, besides dialogs and fixed heights.
Each entry is a plist for `erwm-app-match': an exact :app-id, an exact
:title, or both.  A buffer name shows both, as \"TITLE - APP_ID\".  The
default floats the dialogs of the GTK portal (file chooser, \"open
with\", permission prompts), which come with no parent, as EWM floats
all portal dialogs; zenity, whose every window is a script's dialog,
with the app id zenity; and the picture-in-picture video of Firefox
and its forks, as niri's default configuration does.  A
`display-buffer-alist' rule still decides first.  A change applies to
apps that open later."
  :type '(repeat (plist :options ((:app-id string) (:title string))))
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defvar-local erwm-screencast-blocked nil
  "Non-nil keeps this buffer, or its app, out of a screencast.
While the monitor that shows it is shared, an app hides and a buffer
shows `erwm--screencast-placeholder' instead of its text, on the
monitor too.  Set it with `erwm-screencast-block-toggle'.")

(defcustom erwm-screencast-blocked-apps nil
  "Apps that stay out of a screencast, as the list of plists they match.
Each entry is a plist for `erwm-app-match', as in `erwm-floating-apps'.
While the output that shows such an app is being shared, erwm hides
the app, and shows it again afterwards.  river cannot black an app out
in the capture alone, so the app also disappears from that monitor
meanwhile; about one frame can show before it hides.  An app whose own
window is shared cannot be hidden from it.  river counts the captures
of portal screen sharing, not those of grim or wf-recorder."
  :type '(repeat (plist :options ((:app-id string) (:title string))))
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-server t
  "Non-nil starts the Emacs server when `erwm-mode' starts.
The screen share chooser reaches Emacs through emacsclient, and so
can any program in the session, as with EDITOR=emacsclient; EWM runs
Emacs as a daemon for the same reason.  erwm starts it only in an erwm
desktop, keeps a server this Emacs runs already, and stops at the end
only a server it started.  A change takes effect at the next start of
`erwm-mode'."
  :type 'boolean
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-file-chooser t
  "Non-nil makes Emacs answer the open and save dialogs of apps.
An app that asks xdg-desktop-portal for a file then gets an Emacs
prompt (`read-file-name') instead of a GTK dialog.  It needs the two
files in etc/ (README, \"File chooser\") and an erwm desktop.  A change
takes effect at the next start of `erwm-mode'."
  :type 'boolean
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

(defcustom erwm-app-decorations nil
  "Non-nil lets apps draw their own title bars and borders.
By default erwm asks each new app to draw none, and river draws none
either, so an app shows only its content, as an Emacs window does.  An
app that can only decorate itself keeps its decorations.  A change
takes effect for windows that open after it."
  :type 'boolean
  :group 'erwm
  :package-version '(erwm . "0.2.0"))

;;;; Wayland wire format

;; Turns messages into bytes and back.  Every type, the header and the
;; padding follow the Wayland book, Wire Format.  Integers are little
;; endian: Wayland uses the host byte order, and `erwm--connect'
;; refuses big-endian hosts.  ewc.el showed that pure Elisp can speak
;; this format.  ewc.el packs with bindat; erwm reads and writes bytes
;; with `aref' and `aset', which was 2 to 3 times faster in erwm's
;; benchmark.  Used by: Connection.

(defconst erwm--header-size 8
  "Size in bytes of a Wayland message header: two 32-bit words.")

(defconst erwm--max-message-size 4096
  "Largest Wayland message in bytes that a compositor accepts.
libwayland ends the connection of a client that sends a longer one
\(wl_client_connection_data in libwayland), so for erwm a long
message would end the session.")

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
A negative VALUE is stored in two's complement, as an int is sent."
  (aset bytes index (logand value #xff))
  (aset bytes (+ index 1) (logand (ash value -8) #xff))
  (aset bytes (+ index 2) (logand (ash value -16) #xff))
  (aset bytes (+ index 3) (logand (ash value -24) #xff)))

(defsubst erwm--padded-size (size)
  "Return SIZE rounded up to a multiple of 4.
Every argument on the wire is aligned to 32 bits."
  (logand (+ size 3) -4))

(defsubst erwm--string-size (bytes)
  "Return the wire size of the string BYTES, counting its null byte.
A nil BYTES is a null string with size 0."
  (if bytes (1+ (length bytes)) 0))

(defun erwm--decode-string (bytes index size)
  "Return the UTF-8 string of SIZE bytes in BYTES at INDEX.
SIZE counts the final null byte.  Return nil when SIZE is 0.
ewc.el decodes strings as UTF-8 too (ewc-to-utf8)."
  (unless (zerop size)
    (decode-coding-string (substring bytes index (+ index size -1)) 'utf-8 t)))

(defun erwm--decode-arguments (bytes index signature)
  "Return the arguments in BYTES that start at INDEX.
SIGNATURE is a list of argument types: `int', `uint', `fixed',
`object', `new-id', the list (new-id INTERFACE), `string' or `array'.
A null object or string becomes nil.  A `fixed' becomes a float and
an `array' a unibyte string.  `erwm--encode-message' does the
reverse.

ewc.el turns each message into its own bindat spec (ewc--read-arg).
One loop over the types is as fast as code per message in erwm's
benchmark, and much shorter."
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
A nil object or string is sent as null.  A message longer than
`erwm--max-message-size' signals an error and is not sent.  This does
the job of ewc--pack in ewc.el, without bindat."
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
         (bytes (if (> size erwm--max-message-size)
                    (error "erwm: A message of %d bytes is longer than %d"
                           size erwm--max-message-size)
                  (make-string size 0)))
         (index erwm--header-size))
    (erwm--write-uint32 bytes 0 object-id)
    (erwm--write-uint32 bytes 4 (logior opcode (ash size 16)))
    (cl-loop for type in signature
             for value in arguments
             do (setq index (erwm--write-argument bytes index type value)))
    bytes))

(defun erwm--message-size (bytes index)
  "Return the size of the message in BYTES that starts at INDEX.
A size below the header is an error.  ewc--filter in ewc.el drops
the buffer in that case; erwm fails loudly instead."
  (let ((size (ash (erwm--read-uint32 bytes (+ index 4)) -16)))
    (when (< size erwm--header-size)
      (error "erwm: Message size %d is below the header size" size))
    size))

(defun erwm--read-messages (bytes function)
  "Call FUNCTION on each complete message in BYTES.
FUNCTION gets the object id, the opcode, BYTES and the index of the
first argument.  Return the bytes of the last message if it is not
complete yet, else an empty string.  `erwm--receive' keeps that rest
until the next chunk, as ewc--filter in ewc.el does."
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

;;;; Connection

;; A connection is a local socket to the compositor and a table of
;; the objects on it.  Object ids follow the Wayland book, Creating
;; Objects: id 1 is the display, the client hands out dense ids from
;; 2, the server uses ids from #xff000000.  Objects are made and
;; released as libwayland does with its proxies.  ewc.el's client does
;; the same job.  erwm differs from it in three ways, each explained
;; in its function: listeners are explicit (`erwm--add-listener'),
;; objects made by events are recorded at once
;; (`erwm--record-server-objects'), and a bad event closes the
;; connection (`erwm--dispatch-chunk'), while an error in a listener
;; only warns (`erwm--call-listener').  The socket is an Emacs network
;; process: Info node `(elisp)Network Processes', Info node
;; `(elisp)Filter Functions' and Info node `(elisp)Sentinels'.
;; Uses: Wayland wire format.  Used by: Registry.

(defconst erwm--last-client-id #xfeffffff
  "Highest object id a client may hand out.
WL_SERVER_ID_START in libwayland is the next id.")

(cl-defstruct (erwm--connection (:constructor erwm--connection-create)
                                (:copier nil))
  "A connection to a Wayland compositor and the objects on it.
It plays the part of ewc-client in ewc.el, but an object is only
its interface: erwm keeps window data in its own tables."
  (process nil :documentation "The network process of the socket.")
  (display nil :documentation "The WAYLAND_DISPLAY name or socket file.")
  (objects (make-hash-table) :documentation "Interface of each object id.")
  (next-id 2 :documentation "Next client id never used so far.")
  (free-ids nil :documentation "Client ids the server has released.")
  (pending "" :documentation "Bytes of an event not complete yet.")
  (listeners (make-hash-table :test #'equal)
             :documentation "Function for each (INTERFACE . EVENT).")
  (registry nil :documentation "Id of the wl_registry object.")
  (manager nil :documentation "Id of the river_window_manager_v1 object.")
  (windows (make-hash-table)
           :documentation "The `erwm--window' of each river window, by id.")
  (outputs (make-hash-table)
           :documentation "The `erwm--output' of each river output, by id.")
  (seats nil :documentation "Ids of the river_seat_v1 objects.")
  (xkb-bindings nil :documentation "Id of the river_xkb_bindings_v1 object.")
  (layer-shell nil :documentation "Id of the river_layer_shell_v1 object.")
  (layer-seats (make-hash-table)
               :documentation "Id of each seat's river_layer_shell_seat_v1.")
  (default-output nil
                  :documentation "Id of the output layer surfaces open on.")
  (locked nil :documentation "Non-nil while river has the session locked.")
  (key-state nil
             :documentation "Bindings turned off: nil, passthrough or locked.")
  (output-manager nil :documentation "Id of the zwlr_output_manager_v1 object.")
  (heads (make-hash-table)
         :documentation "The `erwm--head' of each zwlr_output_head_v1, by id.")
  (mode-sizes (make-hash-table)
              :documentation "(WIDTH . HEIGHT) of each zwlr_output_mode_v1.")
  (output-serial nil :documentation "Serial of the last output manager done.")
  (output-change nil
                 :documentation "(CONFIGURATION . HEADS) river has to answer.")
  (layer-exclusive nil
                   :documentation "Non-nil while a layer surface has the keys.")
  (keys (make-hash-table)
        :documentation "(SEAT . EVENT) of each key and pointer binding, by id.")
  (pointer-windows (make-hash-table)
                   :documentation "Id of the window under each seat's pointer.")
  (pointer-positions (make-hash-table)
                     :documentation "(X . Y) of each seat's pointer.")
  (operation nil
             :documentation "(SEAT FRAME BOX STATE KIND) of a pointer drag.")
  (cursor-manager nil
                  :documentation "Id of wp_cursor_shape_manager_v1, or nil.")
  (input-devices (make-hash-table)
                 :documentation "The `erwm--input-device' of each, by id.")
  (libinput-devices (make-hash-table)
                    :documentation "The input device of each libinput id.")
  (libinput-results (make-hash-table)
                    :documentation "(NAME . PROPERTY) of each result id.")
  (wl-seats (make-hash-table)
            :documentation "The river seat of each wl_seat erwm bound, by id.")
  (cursors (make-hash-table)
           :documentation "Id of each seat's cursor shape device, by seat.")
  (input-method-manager
   nil :documentation "Id of the zwp_input_method_manager_v2, or nil.")
  (workspace-manager
   nil :documentation "Id of the river_workspace_manager_v1, or nil.")
  (insertion nil :documentation "The `erwm--insertion' on its way, or nil.")
  (new-keys nil :documentation "Ids of key bindings not enabled yet.")
  (keyboard-held nil
                 :documentation "Non-nil while a global key's command runs.")
  (focused nil :documentation "The `erwm--window' that has keyboard focus.")
  (frame-tokens (make-hash-table :test #'equal)
                :documentation "(FRAME . OLD-TITLE) of each title token.")
  (globals (make-hash-table)
           :documentation "(INTERFACE . VERSION) of each global, by name.")
  (callbacks (make-hash-table)
             :documentation "Function for each wl_callback id.")
  (screencast-covers
   nil :documentation "Overlays that hide blocked buffers from a share."))

(defun erwm--interface (interface)
  "Return the protocol table entry of INTERFACE.
The table is `erwm--protocol-interfaces', written by
protocol/generate.el from the XML."
  (or (alist-get interface erwm--protocol-interfaces)
      (error "erwm: Unknown interface %S" interface)))

(defun erwm--wire-symbol (name)
  "Return the Lisp symbol for the interface NAME from the wire.
The same mapping as ewc--node-name in ewc.el and as
erwm-generate--symbol in protocol/generate.el."
  (intern (string-replace "_" "-" name)))

(defun erwm--object-interface (connection id)
  "Return the interface of object ID on CONNECTION."
  (or (gethash id (erwm--connection-objects connection))
      (error "erwm: Unknown object %d" id)))

(defun erwm--add-object (connection interface)
  "Record a new client object of INTERFACE on CONNECTION.
Return its id.  An id given back by `erwm--forget-object' is used
again first, so ids stay dense.  ewc--client-get-id in ewc.el reuses
ids in the same way."
  (let ((id (or (pop (erwm--connection-free-ids connection))
                (prog1 (erwm--connection-next-id connection)
                  (cl-incf (erwm--connection-next-id connection))))))
    (when (> id erwm--last-client-id)
      (error "erwm: No client object ids left"))
    (puthash id interface (erwm--connection-objects connection))
    id))

(defun erwm--forget-object (connection id)
  "Forget object ID on CONNECTION, and keep a client id for reuse.
`erwm--add-object' takes such an id again first.  A server id is the
compositor's to reuse: libwayland's server frees it without a
delete_id (remove_and_destroy_resource in src/wayland-server.c)."
  (remhash id (erwm--connection-objects connection))
  (when (<= id erwm--last-client-id)
    (push id (erwm--connection-free-ids connection))))

(defun erwm--add-listener (connection interface event function)
  "Call FUNCTION for each EVENT of INTERFACE on CONNECTION.
FUNCTION gets CONNECTION, the object id and the event arguments.
ewc.el finds listeners by their names and checks them all at start
\(ewc-build-listeners).  erwm takes them one by one and checks
each at once, so a typo fails where it is written."
  (unless (cl-find event (plist-get (erwm--interface interface) :events)
                   :key #'car)
    (error "erwm: Interface %S has no event %S" interface event))
  (puthash (cons interface event) function
           (erwm--connection-listeners connection)))

(defun erwm--full-arguments (connection signature arguments)
  "Return ARGUMENTS for SIGNATURE with a new object id put in.
The new object is recorded on CONNECTION.  An untyped `new-id', as in
wl_registry.bind, takes its interface from the string two places
before it: the Wayland book, Wire Format, new_id.
ewc--on-wl-registry-global in ewc.el builds bind the same way."
  (let ((full nil))
    (dolist (type signature)
      (push (pcase type
              (`(new-id ,interface) (erwm--add-object connection interface))
              ('new-id (erwm--add-object connection
                                         (erwm--wire-symbol (nth 1 full))))
              (_ (pop arguments)))
            full))
    (nreverse full)))

(defsubst erwm--new-id-p (type)
  "Return non-nil when the argument TYPE makes a new object."
  (or (eq type 'new-id) (eq (car-safe type) 'new-id)))

(defun erwm--send (connection id request &rest arguments)
  "Send REQUEST with ARGUMENTS to object ID on CONNECTION.
Leave out the id of a new object: erwm picks it and records the
object.  Return the new object id, or nil when REQUEST makes none.
A wrong count of ARGUMENTS signals an error before any id is taken.
This does the job of ewc-request in ewc.el."
  (let* ((interface (erwm--object-interface connection id))
         (requests (plist-get (erwm--interface interface) :requests))
         (opcode (or (cl-position request requests :key #'car)
                     (error "erwm: Interface %S has no request %S"
                            interface request)))
         (signature (cdr (aref requests opcode)))
         (count (cl-count-if-not #'erwm--new-id-p signature)))
    (unless (= (length arguments) count)
      (error "erwm: Request %S of %S takes %d arguments, not %d"
             request interface count (length arguments)))
    (erwm--send-message connection id opcode signature arguments)))

(defun erwm--send-message (connection id opcode signature arguments)
  "Send request OPCODE with ARGUMENTS of SIGNATURE to object ID.
Return the id of the object the request makes, or nil.  Making the
object while sending follows create_outgoing_proxy in libwayland.
When encoding or sending fails, the new id goes back to CONNECTION:
the compositor refuses a new id that skips one (wl_map_reserve_new
in libwayland), so a lost id would end the connection at the next
new object."
  (let* ((full (erwm--full-arguments connection signature arguments))
         (new-id (cl-loop for type in signature
                          for value in full
                          when (erwm--new-id-p type) return value)))
    (condition-case error
        (process-send-string (erwm--connection-process connection)
                             (erwm--encode-message id opcode signature full))
      (error (when new-id (erwm--forget-object connection new-id))
             (signal (car error) (cdr error))))
    new-id))

(defun erwm--record-server-objects (connection signature arguments)
  "Record on CONNECTION each object an event made, per SIGNATURE.
ARGUMENTS are the decoded event arguments.  libwayland does this in
create_proxies.  rau adds such objects by hand in its listeners
\(rau--on-river-window-manager-v1-window in rau-be.el)."
  (cl-loop for type in signature
           for value in arguments
           when (eq (car-safe type) 'new-id)
           do (puthash value (cadr type)
                       (erwm--connection-objects connection))))

(defun erwm--dispatch (connection id opcode bytes index)
  "Handle event OPCODE for object ID, with arguments in BYTES at INDEX.
Record new objects on CONNECTION, then call the listener if any.
This does the job of ewc--event in ewc.el."
  (let* ((interface (erwm--object-interface connection id))
         (events (plist-get (erwm--interface interface) :events))
         (event (if (< opcode (length events))
                    (aref events opcode)
                  (error "erwm: Interface %S has no event %d"
                         interface opcode)))
         (arguments (erwm--decode-arguments bytes index (cdr event)))
         (listener (gethash (cons interface (car event))
                            (erwm--connection-listeners connection))))
    (erwm--record-server-objects connection (cdr event) arguments)
    (when listener
      (erwm--call-listener listener interface (car event)
                           (cl-list* connection id arguments)))))

(defun erwm--call-listener (listener interface event arguments)
  "Call LISTENER with ARGUMENTS for EVENT of INTERFACE.
An error in LISTENER becomes a warning, and the connection stays
open: a bug in a hook or in erwm's own policy must not end the
session, because river makes every window inert when the window
manager goes away.  ewc--filter in ewc.el shows every dispatch error
with `message' and goes on; erwm does that only for listeners."
  (condition-case error
      (apply listener arguments)
    (error (display-warning 'erwm (format "Listener for %s.%s failed: %s"
                                          interface event
                                          (error-message-string error))
                            :error))))

(defun erwm--receive (connection chunk)
  "Dispatch each complete event in CHUNK and keep the rest on CONNECTION.
Close CONNECTION when `erwm--dispatch-chunk' returns a reason.  The
reason becomes a warning, because an error that leaves a process
filter makes batch Emacs exit and makes interactive Emacs pause
\(`process-error-pause-time')."
  (let ((reason (erwm--dispatch-chunk connection chunk)))
    (when reason
      (erwm--disconnect connection)
      (display-warning 'erwm (format "Connection closed: %s" reason)
                       :error))))

(defun erwm--dispatch-chunk (connection chunk)
  "Dispatch each complete event in CHUNK on CONNECTION.
Keep an incomplete last event for the next chunk.  Return nil, or the
reason the connection must close.  An error outside a listener means
that the byte stream or the object table can no longer be trusted;
ewc--filter in ewc.el goes on after it, erwm closes.  The
compositor's own fatal error arrives as a throw to the tag
erwm--close from `erwm--on-display-error'."
  (catch 'erwm--close
    (condition-case error
        (progn
          (setf (erwm--connection-pending connection)
                (erwm--read-messages
                 (concat (erwm--connection-pending connection) chunk)
                 (lambda (id opcode bytes index)
                   (erwm--dispatch connection id opcode bytes index))))
          nil)
      (error (error-message-string error)))))

(defun erwm--filter (process chunk)
  "Pass CHUNK from PROCESS to its connection.
The connection is kept in a process property, as ewc.el keeps its
client (ewc--filter)."
  (erwm--receive (process-get process 'erwm-connection) chunk))

(defun erwm--sentinel (process event)
  "Warn once when PROCESS closes, unless erwm closed it.
EVENT says why it closed.  Then end the session, however it closed:
by erwm, by the compositor, or after a protocol error.  The
sentinel in ewc-connect of ewc.el shows every event; erwm stays quiet
when `erwm--disconnect' closed it."
  (unless (process-live-p process)
    (unless (process-get process 'erwm-closing)
      (display-warning 'erwm (format "Compositor connection closed: %s"
                                     (string-trim event))
                       :error))
    (erwm--end-session (process-get process 'erwm-connection))))

(defun erwm--disconnect (connection)
  "Close CONNECTION without the warning of `erwm--sentinel'."
  (let ((process (erwm--connection-process connection)))
    (process-put process 'erwm-closing t)
    (delete-process process)))

(defun erwm--on-display-error (connection _display object-id code message)
  "Close CONNECTION for the fatal error the compositor sent.
OBJECT-ID is the object that caused it, CODE and MESSAGE describe it.
The reason names the interface of the object, because CODE only has a
meaning within that interface; display_handle_error in libwayland
names it too.  This throws to the tag erwm--close instead of
signalling, because `erwm--call-listener' only warns about errors,
and this error ends the connection (wayland.xml, wl_display.error),
as in libwayland and ewc--on-wl-display-error in ewc.el."
  (throw 'erwm--close
         (format "erwm: Compositor error on %s %d, code %d: %s"
                 (gethash object-id (erwm--connection-objects connection)
                          "object")
                 object-id code message)))

(defun erwm--on-delete-id (connection _display id)
  "Forget object ID on CONNECTION, because the compositor released it.
As display_handle_delete_id in libwayland and
ewc--on-wl-display-delete-id in ewc.el."
  (erwm--forget-object connection id))

(defun erwm--socket-file (display)
  "Return the socket file of the Wayland DISPLAY name or file.
The Wayland book, Wire Format: a name lives in XDG_RUNTIME_DIR, an
absolute file name is used as it is.  connect_to_socket in libwayland
and ewc-connect in ewc.el follow the same rule."
  (if (file-name-absolute-p display)
      display
    (expand-file-name display
                      (or (getenv "XDG_RUNTIME_DIR")
                          (error "erwm: XDG_RUNTIME_DIR is not set")))))

(defun erwm--connect (&optional display)
  "Connect to the Wayland DISPLAY and return the connection.
DISPLAY defaults to the value of WAYLAND_DISPLAY.  When that is not
set, libwayland uses \"wayland-0\" (connect_to_socket) and ewc.el
uses \"wayland-1\" (ewc-connect).  erwm fails instead, so it
never talks to a compositor it did not mean, such as the one that
runs the session around a nested river.  The connection asks for
the registry at once, as ewc-start in ewc.el does."
  (unless (eq (byteorder) ?l)
    (error "erwm: Only little-endian hosts are supported"))
  (let* ((display (or display (getenv "WAYLAND_DISPLAY")
                      (error "erwm: WAYLAND_DISPLAY is not set")))
         (connection (erwm--connection-create :display display)))
    (setf (erwm--connection-process connection)
          (make-network-process :name "erwm" :family 'local
                                :service (erwm--socket-file display)
                                :coding 'binary :noquery t
                                :filter #'erwm--filter
                                :sentinel #'erwm--sentinel
                                :plist (list 'erwm-connection connection)))
    (puthash 1 'wl-display (erwm--connection-objects connection))
    (erwm--add-listener connection 'wl-display 'error #'erwm--on-display-error)
    (erwm--add-listener connection 'wl-display 'delete-id #'erwm--on-delete-id)
    (erwm--add-listener connection 'wl-registry 'global
                        #'erwm--on-registry-global)
    (erwm--add-listener connection 'wl-registry 'global-remove
                        #'erwm--on-registry-global-remove)
    (erwm--add-listener connection 'wl-callback 'done
                        #'erwm--on-callback-done)
    (setf (erwm--connection-registry connection)
          (erwm--send connection 1 'get-registry))
    connection))

;;;; Registry

;; Every river object comes from a global.  The compositor lists its
;; globals in wl_registry.global events, and the client binds the ones
;; it needs (wayland.xml, wl_registry).  A wl_display.sync sent after
;; get_registry marks the end of the first list.  ewc.el does the same
;; in ewc-start, ewc--on-wl-registry-global and ewc-sync.  The running
;; session never blocks: a callback runs when the answer comes
;; (`erwm--sync').  Only start and stop block, with a time limit
;; (`erwm--roundtrip').  Uses: Connection.  Used by: Window management.

(defun erwm--on-registry-global (connection _registry name interface
                                            version)
  "Record the global NAME of INTERFACE at VERSION on CONNECTION.
ewc--on-wl-registry-global in ewc.el binds wanted globals right here.
erwm only records them, so `erwm--bind' can fail loudly when a global
the caller needs never came."
  (puthash name (cons (erwm--wire-symbol interface) version)
           (erwm--connection-globals connection)))

(defun erwm--on-registry-global-remove (connection _registry name)
  "Forget the global NAME on CONNECTION.
An object bound to it stays valid until erwm destroys it (wayland.xml,
wl_registry.global_remove)."
  (remhash name (erwm--connection-globals connection)))

(defun erwm--bind (connection interface)
  "Bind the global of INTERFACE on CONNECTION and return the new id.
Bind at the lower of the compositor's version and the version in
`erwm--protocol-interfaces', as ewc--on-wl-registry-global in ewc.el
does.  ewc.el skips a global the compositor does not offer; erwm
fails, because the caller cannot work without it.  This is for
globals offered once, such as river_window_manager_v1."
  (erwm--bind-name connection
                   (or (erwm--global-name connection interface)
                       (error "erwm: The compositor offers no %S"
                              interface))))

(defun erwm--bind-offered (connection interface)
  "Bind the global of INTERFACE on CONNECTION if offered; return its id.
Return nil when the compositor does not offer it.  This is for an
extra that erwm can do without, as ewc.el treats every global."
  (when-let* ((name (erwm--global-name connection interface)))
    (erwm--bind-name connection name)))

(defun erwm--global-name (connection interface)
  "Return the name of the global of INTERFACE on CONNECTION, or nil."
  (cl-loop for name being the hash-keys
           of (erwm--connection-globals connection)
           using (hash-values entry)
           when (eq (car entry) interface)
           return name))

(defun erwm--bind-name (connection name)
  "Bind the global NAME on CONNECTION and return the new id.
The version is as in `erwm--bind'.  This is for a global the
compositor names, such as the wl_seat of a river seat."
  (pcase-let ((`(,interface . ,version)
               (gethash name (erwm--connection-globals connection))))
    (erwm--send connection (erwm--connection-registry connection) 'bind
                name (string-replace "-" "_" (symbol-name interface))
                (min version
                     (plist-get (erwm--interface interface) :version)))))

(defun erwm--sync (connection function)
  "Call FUNCTION when the compositor has handled all requests so far.
CONNECTION is the connection to wait on.  wl_display.sync is a
barrier, because the compositor answers in order (wayland.xml).
ewc-sync in ewc.el keeps FUNCTION on the callback object; erwm keeps
it on CONNECTION by callback id, for `erwm--on-callback-done'."
  (puthash (erwm--send connection 1 'sync) function
           (erwm--connection-callbacks connection)))

(defun erwm--on-callback-done (connection id _data)
  "Call and forget the function `erwm--sync' kept for callback ID.
CONNECTION holds the function.  The compositor then deletes the
callback, because wl_callback.done is a destructor (wayland.xml), and
`erwm--on-delete-id' frees the id.
ewc--on-wl-callback-done in ewc.el does the same job."
  (let ((function (or (gethash id (erwm--connection-callbacks connection))
                      (error "erwm: No function for callback %d" id))))
    (remhash id (erwm--connection-callbacks connection))
    (funcall function)))

(defun erwm--roundtrip (connection seconds)
  "Block until the compositor has handled every request on CONNECTION.
Signal an error when SECONDS pass first or the connection closes.
This is wl_display_roundtrip in libwayland with a time limit.  Use it
only at start and stop; the running session never blocks, see
`erwm--sync'.  Naming the process makes `accept-process-output'
return as soon as data comes: Info node `(elisp)Accepting Output'."
  (let ((done nil)
        (process (erwm--connection-process connection))
        (deadline (+ (float-time) seconds)))
    (erwm--sync connection (lambda () (setq done t)))
    (while (not done)
      (unless (process-live-p process)
        (error "erwm: The connection closed; see the warning above"))
      (when (> (float-time) deadline)
        (error "erwm: The compositor did not answer in %s seconds" seconds))
      (accept-process-output process 0.05))))

;;;; Window management

;; river's main loop, from the description of river_window_manager_v1
;; in river-window-management-v1.xml: river sends all new state, then
;; manage_start; the window manager changes window management state
;; and answers manage_finish.  river then sends window dimensions and
;; render_start; the window manager changes rendering state and
;; answers render_finish.  river 0.5 never times out the window manager
;; (only app configures have a timer, in river/WindowManager.zig), so
;; erwm always answers, even when one of its own functions fails.
;; Start and stop block for a few seconds at most; the loop never
;; blocks.  Uses: Registry.

(defconst erwm--answer-seconds 5
  "Seconds erwm waits for river at start and stop before it gives up.")

(defvar erwm--manage-functions (list #'erwm--manage-frames
                                     #'erwm--manage-workspaces
                                     #'erwm--manage-apps
                                     #'erwm--manage-placement
                                     #'erwm--manage-blocked-buffers
                                     #'erwm--manage-left-floats
                                     #'erwm--manage-focus
                                     #'erwm--manage-default-output
                                     #'erwm--manage-keys
                                     #'erwm--manage-operation)
  "Functions to call with the connection in each manage sequence.
They may change window management state and rendering state.  When
one fails, erwm still finishes the sequence.")

(defvar erwm--render-functions (list #'erwm--start-insertion)
  "Functions to call with the connection in each render sequence.
They may change rendering state only.  When one fails, erwm still
finishes the sequence.")

(defun erwm--start (&optional display)
  "Connect to river on DISPLAY and become its window manager.
DISPLAY is as in `erwm--connect'.  Return the connection.  This blocks
until river has answered, which is fine at start: a user starts erwm
once.  On any failure erwm closes the connection again and passes the
error on, so no half-started session stays behind.  The second
roundtrip lets river's unavailable event arrive before erwm returns."
  (let ((connection (erwm--connect display)))
    (condition-case error
        (progn
          (erwm--roundtrip connection erwm--answer-seconds)
          (erwm--add-manager-listeners connection)
          (erwm--add-app-listeners connection)
          (erwm--add-output-listeners connection)
          (erwm--add-key-listeners connection)
          (erwm--add-pointer-listeners connection)
          (erwm--add-input-listeners connection)
          (erwm--add-libinput-listeners connection)
          (erwm--add-layer-listeners connection)
          (erwm--add-head-listeners connection)
          (erwm--add-insertion-listeners connection)
          (erwm--tag-frames connection (erwm--emacs-frames))
          (setf (erwm--connection-manager connection)
                (erwm--bind connection 'river-window-manager-v1))
          (setf (erwm--connection-xkb-bindings connection)
                (erwm--bind connection 'river-xkb-bindings-v1))
          (setf (erwm--connection-layer-shell connection)
                (erwm--bind connection 'river-layer-shell-v1))
          (setf (erwm--connection-output-manager connection)
                (erwm--bind connection 'zwlr-output-manager-v1))
          (setf (erwm--connection-cursor-manager connection)
                (erwm--bind-offered connection 'wp-cursor-shape-manager-v1))
          (erwm--bind-offered connection 'river-input-manager-v1)
          (erwm--bind-offered connection 'river-libinput-config-v1)
          (setf (erwm--connection-input-method-manager connection)
                (erwm--bind-offered connection 'zwp-input-method-manager-v2))
          (setf (erwm--connection-workspace-manager connection)
                (erwm--bind-workspace-manager connection))
          (erwm--roundtrip connection erwm--answer-seconds)
          (setq erwm--connection connection)
          (add-hook 'window-state-change-functions #'erwm--on-window-change)
          (add-hook 'post-command-hook #'erwm--release-keyboard)
          (add-hook 'kill-emacs-hook #'erwm--exit-session)
          (add-hook 'kill-emacs-query-functions #'erwm--confirm-exit)
          (add-hook 'after-make-frame-functions #'erwm--float-new-frame)
          (advice-add 'save-buffers-kill-emacs :around #'erwm--note-restart)
          (erwm--start-clipboard)
          (erwm--set-up-session connection)
          (erwm--start-file-chooser)
          (erwm--start-server)
          connection)
      (error (erwm--disconnect connection)
             (signal (car error) (cdr error))))))

(defun erwm--add-manager-listeners (connection)
  "Listen on CONNECTION to the events that drive river's main loop."
  (erwm--add-listener connection 'river-window-manager-v1 'unavailable
                      #'erwm--on-unavailable)
  (erwm--add-listener connection 'river-window-manager-v1 'manage-start
                      #'erwm--on-manage-start)
  (erwm--add-listener connection 'river-window-manager-v1 'render-start
                      #'erwm--on-render-start)
  (erwm--add-listener connection 'river-window-manager-v1 'session-locked
                      #'erwm--on-session-locked)
  (erwm--add-listener connection 'river-window-manager-v1 'session-unlocked
                      #'erwm--on-session-unlocked))

(defun erwm--stop (connection)
  "Stop being river's window manager and close CONNECTION.
Send stop, wait until river has answered, then destroy, as
river_window_manager_v1.stop asks: river sends finished while it
handles stop (handleRequest in river/WindowManager.zig), so finished
has come before the answer.  river then makes every window inert, and
another window manager can take over."
  (let ((manager (erwm--connection-manager connection)))
    (unwind-protect
        (progn
          (erwm--send connection manager 'stop)
          (erwm--roundtrip connection erwm--answer-seconds)
          (erwm--send connection manager 'destroy))
      (erwm--disconnect connection))))

(defun erwm--on-manage-start (connection manager)
  "Call `erwm--manage-functions', then finish the manage sequence.
MANAGER is the river_window_manager_v1 object on CONNECTION.  erwm
sends manage_finish even when a function fails, because river would
wait for it forever (`erwm--call-each')."
  (unwind-protect
      (erwm--call-each erwm--manage-functions connection)
    (erwm--send connection manager 'manage-finish)))

(defun erwm--on-render-start (connection manager)
  "Call `erwm--render-functions', then finish the render sequence.
MANAGER is the river_window_manager_v1 object on CONNECTION.  As in
`erwm--on-manage-start', render_finish goes out even when a function
fails."
  (unwind-protect
      (erwm--call-each erwm--render-functions connection)
    (erwm--send connection manager 'render-finish)))

(defun erwm--call-each (functions connection)
  "Call each of FUNCTIONS with CONNECTION; a failure warns, the rest run.
A bug in one step, say placement, must not leave focus, keys and a
drag stale for as long as it fails.  The warning names the step, as
`erwm--call-listener' names the event."
  (dolist (function functions)
    (condition-case error
        (funcall function connection)
      (error (display-warning 'erwm (format "%s failed: %s" function
                                            (error-message-string error))
                              :error)))))

(defun erwm--destroy-object (connection id)
  "Destroy the river object ID on CONNECTION and forget it.
After closed or removed, river sends no more events for the object
and asks for this destroy to free its resources
\(river_window_v1.closed, river_output_v1.removed and
river_seat_v1.removed)."
  (erwm--send connection id 'destroy)
  (erwm--forget-object connection id))

(defun erwm--on-unavailable (_connection _manager)
  "Close the connection, because another window manager is running.
river then sends unavailable as the first and only event
\(river_window_manager_v1.unavailable; bind in
river/WindowManager.zig)."
  (throw 'erwm--close "erwm: Another window manager is running"))

;;;; App buffers

;; erwm keeps a record for each river window, and each app window gets
;; a buffer in `erwm-app-mode'.  river announces a window, its app_id,
;; title and pid before the next manage_start, so erwm makes the
;; buffer in that manage sequence and shows it with `display-buffer'.
;; That way `display-buffer-alist' decides where an app goes, and the
;; Emacs chain of display rules stays whole.  rau and reka make their
;; buffers the same way (rau-be.el, reka.el), EXWM too
;; (exwm-manage.el).  The windows of this Emacs's own frames get no
;; buffer.  Uses: Window management.

(cl-defstruct (erwm--window (:constructor erwm--window-create)
                            (:copier nil))
  "A river window and the facts erwm keeps about it.
The record owns these facts; the buffer of an app links back to it."
  (connection nil :documentation "The connection the window is on.")
  (id nil :documentation "Id of the river_window_v1 object.")
  (app-id nil :documentation "The app_id the app gave, or nil.")
  (title nil :documentation "The title the app gave, or nil.")
  (pid nil :documentation "The unreliable_pid river sent, or nil.")
  (parent nil :documentation "Id of the river window of its parent, or nil.")
  (size-hint nil
             :documentation "(MIN-WIDTH MIN-HEIGHT MAX-WIDTH MAX-HEIGHT).")
  (size nil :documentation "The (WIDTH . HEIGHT) river reported last, or nil.")
  (buffer nil :documentation "The app's buffer, once erwm made it.")
  (close-requested nil
                   :documentation "Non-nil when a close waits to be sent.")
  (frame nil :documentation "The Emacs frame this window shows, or nil.")
  (node nil :documentation "Id of the window's river_node_v1, once asked.")
  (box nil :documentation "The (X Y WIDTH HEIGHT) erwm sent last, or nil.")
  (told nil :documentation "Non-nil once erwm told it what it supports.")
  (fullscreen nil :documentation "Non-nil while the app should be fullscreen.")
  (fullscreen-output nil
                     :documentation "Id of its fullscreen output in river.")
  (passthrough nil
               :documentation "Non-nil when Emacs keys go to the app."))

(defvar-local erwm--app nil
  "The `erwm--window' record of the app this buffer shows.
It survives a change of major mode, so `erwm-app-mode-hook' and the
hooks of a mode a user picks for the buffer can read the app.")
(put 'erwm--app 'permanent-local t)

(defun erwm-app-id (&optional buffer-or-name)
  "Return the app id of the app shown in BUFFER-OR-NAME, or nil.
BUFFER-OR-NAME defaults to the current buffer.  The app id names the
program, such as \"foot\" or \"firefox\"; it is nil for a buffer that
shows no app, and for an app that gave none.  EXWM keeps the same
fact in exwm-class-name."
  (when-let* ((app (buffer-local-value
                    'erwm--app (window-normalize-buffer buffer-or-name))))
    (erwm--window-app-id app)))

(defun erwm-app-title (&optional buffer-or-name)
  "Return the window title of the app shown in BUFFER-OR-NAME, or nil.
BUFFER-OR-NAME defaults to the current buffer.  The title is the one
the app has now; it is nil for a buffer that shows no app.  EXWM keeps
the same fact in exwm-title."
  (when-let* ((app (buffer-local-value
                    'erwm--app (window-normalize-buffer buffer-or-name))))
    (erwm--window-title app)))

(defun erwm-app-pid (&optional buffer-or-name)
  "Return the pid of the app shown in BUFFER-OR-NAME, or nil.
BUFFER-OR-NAME defaults to the current buffer.  It is the
unreliable_pid river sends: pids are reused, so use it to read the
process, never to decide trust.  It is nil for a buffer that shows no
app.  EXWM gives the same fact with exwm-manage-get-pid."
  (when-let* ((app (buffer-local-value
                    'erwm--app (window-normalize-buffer buffer-or-name))))
    (erwm--window-pid app)))

(defconst erwm--app-placeholder "This app is shown in another Emacs window.\n"
  "The text of an app buffer; the app itself shows in its Emacs window.")

(defvar-local erwm--app-pending nil
  "Text inserted into this app buffer that has not gone to the app yet.")

(define-derived-mode erwm-app-mode special-mode "App"
  "Major mode for the buffer of an app window.
Killing the buffer asks the app to close, and the buffer goes away
once the app has closed.  Text inserted into the buffer, by `insert',
`yank' or any other command, goes into the app instead
\(`erwm--app-changed').  rau-mode in rau and exwm-mode in EXWM play
the same part."
  (setq buffer-read-only nil
        buffer-undo-list t)
  (add-hook 'window-buffer-change-functions #'erwm--keep-app-in-one-window
            nil t)
  (add-hook 'after-change-functions #'erwm--app-changed nil t)
  (add-hook 'kill-buffer-query-functions #'erwm--kill-buffer-query nil t))

(defun erwm--add-app-listeners (connection)
  "Listen on CONNECTION to new windows and to what apps say about them."
  (erwm--add-listener connection 'river-window-manager-v1 'window
                      #'erwm--on-window)
  (erwm--add-listener connection 'river-window-v1 'app-id
                      #'erwm--on-window-app-id)
  (erwm--add-listener connection 'river-window-v1 'title
                      #'erwm--on-window-title)
  (erwm--add-listener connection 'river-window-v1 'unreliable-pid
                      #'erwm--on-window-pid)
  (erwm--add-listener connection 'river-window-v1 'parent
                      #'erwm--on-window-parent)
  (erwm--add-listener connection 'river-window-v1 'dimensions-hint
                      #'erwm--on-window-size-hint)
  (erwm--add-listener connection 'river-window-v1 'dimensions
                      #'erwm--on-window-size)
  (erwm--add-listener connection 'river-window-v1 'fullscreen-requested
                      #'erwm--on-fullscreen-requested)
  (erwm--add-listener connection 'river-window-v1 'exit-fullscreen-requested
                      #'erwm--on-exit-fullscreen-requested)
  (erwm--add-listener connection 'river-window-v1 'closed
                      #'erwm--on-window-closed)
  (erwm--add-listener connection 'river-window-v1 'capture-sessions
                      #'erwm--on-window-captures))

(defun erwm--manage-apps (connection)
  "Give each new app on CONNECTION a buffer, and send requested closes.
This runs in a manage sequence, the only time river takes window
management requests such as close (river_window_v1.close).  An app
gets its buffer once it is mapped (`erwm--on-window-size'), because
only then are its size limits final; EWM decides at map for the same
reason (compute_open_floating in its compositor.rs)."
  (maphash (lambda (_id window)
             (erwm--tell-window connection window)
             (when (erwm--window-close-requested window)
               (setf (erwm--window-close-requested window) nil)
               (erwm--send connection (erwm--window-id window) 'close))
             (unless (or (erwm--window-buffer window)
                         (erwm--own-frame-p window)
                         (not (erwm--window-size window)))
               (erwm--show-new-app window)))
           (erwm--connection-windows connection)))

(defconst erwm--capabilities 4
  "The window capabilities erwm supports, as river's bit field.
Only fullscreen (4, river_window_v1.capabilities): erwm ignores
maximize, minimize and the window menu, so apps should not offer
buttons for them.")

(defun erwm--tell-window (connection window)
  "Tell the new WINDOW on CONNECTION once what erwm supports.
river tells every window that all capabilities work unless the window
manager says otherwise, and asks it to say so for each new window
\(river_window_v1.set_capabilities).  Unless `erwm-app-decorations'
is non-nil, erwm also asks the window to draw no title bar or border
of its own (river_window_v1.use_ssd); river then draws none either.
An app also gets the size 0 by 0, so it picks its own and maps
\(river_window_v1.propose_dimensions): river configures a new window
only after a proposal (manageFinish in river/Window.zig).  erwm's own
frames get their size from `erwm--place-frame' instead."
  (unless (erwm--window-told window)
    (let ((id (erwm--window-id window)))
      (erwm--send connection id 'set-capabilities erwm--capabilities)
      (unless erwm-app-decorations
        (erwm--send connection id 'use-ssd))
      (unless (erwm--own-frame-p window)
        (erwm--send connection id 'propose-dimensions 0 0)))
    (setf (erwm--window-told window) t)))

(defun erwm--show-new-app (window)
  "Make the buffer of the app WINDOW and show it with `display-buffer'.
By default it takes the selected window, as a new app does in EXWM,
or floats when it is a dialog (`erwm--new-app-action').  A
`display-buffer-alist' rule wins over that: match (category .
erwm-app) for a new app, or (derived-mode . erwm-app-mode) for any
app buffer.  rau also shows its new buffers with `display-buffer'.
The buffer knows its app before the mode runs, so `erwm-app-mode-hook'
can set up each app (`erwm-app-id'), as EXWM's
exwm-manage-finish-hook does."
  (let ((buffer (generate-new-buffer (erwm--app-buffer-name window))))
    (with-current-buffer buffer
      (setq erwm--app window)
      (erwm-app-mode)
      (let ((inhibit-modification-hooks t))
        (insert erwm--app-placeholder)))
    (setf (erwm--window-buffer window) buffer)
    (display-buffer buffer (erwm--new-app-action window))))

(defun erwm--new-app-action (window)
  "Return the `display-buffer' action for the new app WINDOW.
An app with a parent, such as a dialog, or with a fixed size
\(`erwm--fixed-size-p') floats (`erwm-display-buffer-floating'), as in
EWM (compute_open_floating in its compositor.rs), EXWM
\(exwm-manage--manage-window), rau (rau-be.el), mango
\(client_is_float_type in src/manage/client.c) and niri
\(Floating-Windows.md in its wiki); so does an app in
`erwm-floating-apps', such as a portal's dialog, which EWM floats too
and which comes with no parent.  A float opens at the size the app
picked, as in EWM (natural_open_size).  Any other app takes the
selected window.  This is only the ACTION argument, so a
`display-buffer-alist' rule still decides first, for any app."
  (if (or (erwm--window-parent window) (erwm--fixed-size-p window)
          (erwm--floating-app-p window))
      `((erwm-display-buffer-floating display-buffer-same-window)
        (category . erwm-app)
        (erwm-size . ,(erwm--window-size window)))
    '((display-buffer-same-window) (category . erwm-app))))

(defun erwm--app-in-list-p (window specs)
  "Return non-nil when the app WINDOW matches an entry of SPECS.
Each entry is matched as `erwm-app-match' matches, on WINDOW's buffer."
  (seq-some (lambda (spec)
              (funcall (apply #'erwm-app-match spec)
                       (erwm--window-buffer window)))
            specs))

(defun erwm--floating-app-p (window)
  "Return non-nil when the app WINDOW matches `erwm-floating-apps'."
  (erwm--app-in-list-p window erwm-floating-apps))

(defun erwm--fixed-size-p (window)
  "Return non-nil when the app WINDOW has a fixed height or width.
A fixed height has the same smallest and largest height, not 0, as EWM
and niri check (compute_open_floating).  A fixed width has the same
smallest and largest width, with both smallest sides set, as mango
checks (client_is_float_type).  EXWM asks for both sides
\(exwm--update-normal-hints)."
  (pcase (erwm--window-size-hint window)
    (`(,min-width ,min-height ,max-width ,max-height)
     (or (and (> min-height 0) (= min-height max-height))
         (and (> min-width 0) (> min-height 0) (= min-width max-width))))))

(defun erwm--own-frame-p (window)
  "Return non-nil when WINDOW is a frame of this Emacs.
river does not say which client a window belongs to, so erwm compares
the pid river sends with its own, as reka does (src/lib.rs)."
  (eql (erwm--window-pid window) (emacs-pid)))

(defun erwm--app-buffer-name (window)
  "Return the buffer name for the app WINDOW: \"TITLE - APP_ID\".
The title is cut to 40 characters, as in rau and reka."
  (let ((title (erwm--window-title window))
        (app-id (erwm--window-app-id window)))
    (if (and title app-id)
        (format "%s - %s" (truncate-string-to-width title 40) app-id)
      (or title app-id "app"))))

(defun erwm--rename-app-buffer (window)
  "Rename the buffer of the app WINDOW after its title and app_id."
  (when-let* ((buffer (erwm--window-buffer window)))
    (with-current-buffer buffer
      (rename-buffer (erwm--app-buffer-name window) t))))

(defun erwm--find-window (connection id)
  "Return the `erwm--window' record of the river window ID on CONNECTION."
  (gethash id (erwm--connection-windows connection)))

(defun erwm--on-window (connection _manager id)
  "Keep a record of the new river window ID on CONNECTION."
  (puthash id (erwm--window-create :connection connection :id id)
           (erwm--connection-windows connection)))

(defun erwm--on-window-app-id (connection id app-id)
  "Store APP-ID for the river window ID on CONNECTION."
  (let ((window (erwm--find-window connection id)))
    (setf (erwm--window-app-id window) app-id)
    (erwm--rename-app-buffer window)))

(defun erwm--on-window-title (connection id title)
  "Store TITLE for the river window ID on CONNECTION."
  (let ((window (erwm--find-window connection id)))
    (setf (erwm--window-title window) title)
    (erwm--rename-app-buffer window)))

(defun erwm--on-window-size (connection id width height)
  "Store the WIDTH and HEIGHT of the river window ID on CONNECTION.
river sends the first size once the window is mapped
\(river_window_v1.dimensions, river/Window.zig); a new app then asks
for a manage sequence, which gives it its buffer (`erwm--manage-apps')."
  (let ((window (erwm--find-window connection id)))
    (unless (or (erwm--window-size window) (erwm--own-frame-p window))
      (erwm--send connection (erwm--connection-manager connection)
                  'manage-dirty))
    (setf (erwm--window-size window) (cons width height))))

(defun erwm--on-window-pid (connection id pid)
  "Store PID for the river window ID on CONNECTION."
  (setf (erwm--window-pid (erwm--find-window connection id)) pid))

(defun erwm--on-fullscreen-requested (connection id _output)
  "Make the app of the river window ID on CONNECTION fullscreen.
erwm grants every request (owner's D6 choice).  The output the app
names is ignored: fullscreen goes to the output that shows the app's
Emacs window (`erwm--manage-placement'), because it is buffer state.
river starts a manage sequence after the event
\(river_window_v1.fullscreen_requested)."
  (setf (erwm--window-fullscreen (erwm--find-window connection id)) t))

(defun erwm--on-exit-fullscreen-requested (connection id)
  "End fullscreen for the app of the river window ID on CONNECTION."
  (setf (erwm--window-fullscreen (erwm--find-window connection id)) nil))

(defun erwm--on-window-parent (connection id parent)
  "Store PARENT, the parent of the river window ID on CONNECTION, or nil.
river sends it only when the window has a parent or loses one
\(river_window_v1.parent)."
  (setf (erwm--window-parent (erwm--find-window connection id)) parent))

(defun erwm--on-window-size-hint (connection id min-width min-height
                                             max-width max-height)
  "Store the size limits of the river window ID on CONNECTION.
MIN-WIDTH, MIN-HEIGHT, MAX-WIDTH and MAX-HEIGHT are logical pixels, 0
for no limit.  river sends them for each new window, before the manage
sequence that shows it (river_window_v1.dimensions_hint)."
  (setf (erwm--window-size-hint (erwm--find-window connection id))
        (list min-width min-height max-width max-height)))

(defun erwm--kill-app-buffer (buffer)
  "Kill the app BUFFER if it lives, without asking its app to close."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (setq erwm--app nil))
    (kill-buffer buffer)))

(defun erwm--on-window-closed (connection id)
  "Forget the river window ID on CONNECTION, kill its buffer, destroy it.
Its node goes too: river makes the node inert with the window
\(handleDestroy in river/Window.zig) but keeps it until the client
destroys it (WmNode.zig).  The node is erwm's id, so river answers
with delete_id, and `erwm--on-delete-id' frees it."
  (let* ((window (erwm--find-window connection id))
         (node (erwm--window-node window)))
    (remhash id (erwm--connection-windows connection))
    (erwm--kill-app-buffer (erwm--window-buffer window))
    (when node
      (erwm--send connection node 'destroy))
    (erwm--destroy-object connection id)))

(defun erwm--kill-buffer-query ()
  "Ask the app to close instead of killing its buffer now.
Return nil to keep the buffer while the app runs; river's closed event
kills it later.  rau and EXWM keep the buffer the same way."
  (if (and erwm--app
           (process-live-p (erwm--connection-process
                            (erwm--window-connection erwm--app))))
      (progn (erwm--request-close erwm--app)
             (message "erwm: Asked the app to close")
             nil)
    t))

;; Defined by `define-minor-mode' in the Commands section.
(defvar erwm-mode)

(defun erwm--end-session (connection)
  "Forget the erwm session on CONNECTION, which has closed.
Stop following Emacs windows, uncover blocked buffers, and kill the
app buffers: erwm no longer manages their apps, and a new session
gives each app a new buffer.
The sentinel runs this however the connection closed, also right
inside `erwm--disconnect': `delete-process' runs the sentinel at once
\(status_notify in process.c)."
  (when (eq connection erwm--connection)
    (remove-hook 'window-state-change-functions #'erwm--on-window-change)
    (remove-hook 'post-command-hook #'erwm--release-keyboard)
    (remove-hook 'kill-emacs-hook #'erwm--exit-session)
    (remove-hook 'kill-emacs-query-functions #'erwm--confirm-exit)
    (remove-hook 'after-make-frame-functions #'erwm--float-new-frame)
    (advice-remove 'save-buffers-kill-emacs #'erwm--note-restart)
    (erwm--stop-clipboard)
    (erwm--stop-file-chooser)
    (erwm--stop-server)
    (setq erwm--connection nil)
    (when erwm-mode
      (erwm-mode -1)))
  (mapc #'delete-overlay (erwm--connection-screencast-covers connection))
  (maphash (lambda (_id window)
             (erwm--kill-app-buffer (erwm--window-buffer window)))
           (erwm--connection-windows connection)))

(defun erwm--request-close (window)
  "Ask the app of WINDOW to close in the next manage sequence.
close is window management state, which river takes only in a manage
sequence, so erwm asks for one with manage_dirty."
  (let ((connection (erwm--window-connection window)))
    (setf (erwm--window-close-requested window) t)
    (erwm--send connection (erwm--connection-manager connection)
                'manage-dirty)))

;;;; Outputs and frames

;; erwm shows one Emacs frame on each output.  A frame is a river
;; window like any app, and Lisp cannot put a frame on an output, so
;; erwm places it: at the output's position, as large as the output,
;; below the apps.  Never fullscreen: river puts a fullscreen window
;; above all normal windows (river/WindowManager.zig), which would
;; hide the apps.  erwm knows a frame's window by the pid of this
;; Emacs plus a title token it gives the frame before river announces
;; it; rau matches a title prefix (rau-be.el), reka the pid
;; (src/lib.rs).  A floating frame (`erwm-display-buffer-floating')
;; is a river window too: erwm puts it where its frame parameter
;; erwm-floating says, above the tiles.  Child frames and tooltips are
;; popups or subsurfaces in this Emacs (pwaylfns.c), never river
;; windows.  Uses: App buffers.

(cl-defstruct (erwm--output (:constructor erwm--output-create)
                            (:copier nil))
  "A river output and the frame erwm shows on it."
  (id nil :documentation "Id of the river_output_v1 object.")
  (x 0 :documentation "Left edge, in river's logical coordinates.")
  (y 0 :documentation "Top edge, in river's logical coordinates.")
  (width 0 :documentation "Width in logical pixels.")
  (height 0 :documentation "Height in logical pixels.")
  (window nil :documentation "The `erwm--window' of its frame, or nil.")
  (frame-requested nil
                   :documentation "Non-nil while a new frame is on its way.")
  (layer nil :documentation "Id of its river_layer_shell_output_v1.")
  (free-area nil
             :documentation "(X Y WIDTH HEIGHT) that panels leave, or nil.")
  (captures 0 :documentation "Number of screen captures of this output.")
  (workspace-group nil
                   :documentation "Id of its river_workspace_group_v1, or nil.")
  (workspaces nil :documentation "(ID NAME ACTIVE) of each tab, as last sent."))

(defvar erwm--frame-token-count 0
  "Number of frame title tokens handed out, to keep them unique.")

(defun erwm--add-output-listeners (connection)
  "Listen on CONNECTION to outputs and seats."
  (erwm--add-listener connection 'river-window-manager-v1 'output
                      #'erwm--on-output)
  (erwm--add-listener connection 'river-output-v1 'position
                      #'erwm--on-output-position)
  (erwm--add-listener connection 'river-output-v1 'dimensions
                      #'erwm--on-output-dimensions)
  (erwm--add-listener connection 'river-output-v1 'removed
                      #'erwm--on-output-removed)
  (erwm--add-listener connection 'river-output-v1 'capture-sessions
                      #'erwm--on-output-captures)
  (erwm--add-listener connection 'river-layer-shell-output-v1
                      'non-exclusive-area #'erwm--on-free-area)
  (erwm--add-listener connection 'river-window-manager-v1 'seat
                      #'erwm--on-seat)
  (erwm--add-listener connection 'river-seat-v1 'removed
                      #'erwm--on-seat-removed)
  (erwm--add-listener connection 'river-seat-v1 'window-interaction
                      #'erwm--on-window-interaction)
  (erwm--add-listener connection 'river-workspace-v1 'activate-requested
                      #'erwm--on-workspace-activate))

(defun erwm--manage-frames (connection)
  "Show a frame of this Emacs on each output of CONNECTION, and focus it.
Frames come with outputs, as in rau and reka (rau-be.el, src/lib.rs),
but stay when an output goes (`erwm--hide-unshown-frames')."
  (maphash (lambda (_id window)
             (when (and (erwm--own-frame-p window)
                        (not (erwm--window-frame window)))
               (erwm--link-frame connection window)))
           (erwm--connection-windows connection))
  (maphash (lambda (_id output)
             (erwm--place-frame connection output))
           (erwm--connection-outputs connection))
  (maphash (lambda (_id window)
             (let ((frame (erwm--window-frame window)))
               (when (and frame (frame-live-p frame))
                 (erwm--place-floating-frame connection window))))
           (erwm--connection-windows connection))
  (erwm--hide-unshown-frames connection))

(defconst erwm--all-edges 15
  "The edges top 1, bottom 2, left 4 and right 8 of river_window_v1.")

(defun erwm--place-frame (connection output)
  "Show a frame over OUTPUT on CONNECTION, at the bottom of the stack.
The frame is tiled on all edges (river_window_v1.set_tiled), as rau's
output frames are (rau--new-outputframe-window): this Emacs then keeps
the size river gives it, while an untiled toplevel resizes itself to
keep its columns and lines when its font or scale changes
\(toplevel_size_dictated in pwaylfns.c), and grows past the output.
A zoomed frame (`erwm-fullscreen-toggle') is fullscreen instead.
When no frame is free for OUTPUT, ask for a new one."
  (let ((window (erwm--output-frame-window connection output)))
    (cond ((and window
                (erwm--fullscreen-frame-p (erwm--window-frame window)))
           (erwm--show-fullscreen connection window output))
          (window
           (erwm--leave-fullscreen connection window)
           (when (apply #'erwm--place-window window
                        (erwm--output-free-box output))
             (erwm--send connection (erwm--window-id window)
                         'set-tiled erwm--all-edges)
             (erwm--send connection (erwm--window-node-id window)
                         'place-bottom)))
          ((not (erwm--output-frame-requested output))
           (setf (erwm--output-frame-requested output) t)
           (run-at-time 0 nil #'erwm--make-frame connection)))))

(defun erwm--place-floating-frame (connection window)
  "Place WINDOW on CONNECTION in its box, on top, if it is a floating frame.
The box is in the frame parameter erwm-floating.  A float goes above
the tiles, as in rau (rau-be.el), because an app goes just above its
own frame (`erwm--show-app').  A new floating frame takes the
keyboard: erwm selects its window, and focus follows in this manage
sequence (`erwm--manage-focus').  EXWM focuses a new float too
\(exwm-floating--set-floating)."
  (let* ((frame (erwm--window-frame window))
         (box (frame-parameter frame 'erwm-floating))
         (new (not (erwm--window-box window))))
    (when box
      (erwm--use-minibuffer-under connection frame box))
    (when (and box (apply #'erwm--place-window window box))
      (erwm--send connection (erwm--window-node-id window) 'place-top)
      (erwm--set-floating-border connection window)
      (when new
        (select-window (frame-selected-window frame))))))

(defun erwm--use-minibuffer-under (connection frame box)
  "Give the floating FRAME the minibuffer of the monitor under its BOX.
CONNECTION knows the monitors.
A float has no minibuffer of its own, and Emacs gives it the one of
`default-minibuffer-frame' (make_frame_without_minibuffer in frame.c),
which may be on another monitor.  A frame without its own minibuffer
may change to another one later (store_frame_param in frame.c), so a
float that moves to another monitor follows it.  This also frees the
frame of a monitor that goes away: Emacs refuses to delete a frame
whose minibuffer another frame uses (delete_frame in frame.c).  A
float with a minibuffer of its own, such as one from \\[make-frame-command],
keeps it: its parameter is then t, not a window (make_frame in frame.c)."
  (when-let* (((windowp (frame-parameter frame 'minibuffer)))
              (under (erwm--frame-under connection box))
              (minibuffer (minibuffer-window under)))
    (unless (eq minibuffer (minibuffer-window frame))
      (set-frame-parameter frame 'minibuffer minibuffer))))

(defun erwm--set-floating-border (connection window)
  "Draw a border around the floating frame WINDOW on CONNECTION.
Its width is `erwm-floating-border-width' and its colour the
background of the face `erwm-floating-border'.  river draws a border
outside the window's box (river_window_v1.set_borders), so the app,
which covers the frame, leaves it visible.  A width of 0 draws none."
  (apply #'erwm--send connection (erwm--window-id window) 'set-borders
         erwm--all-edges erwm-floating-border-width
         (erwm--border-color (erwm--window-frame window))))

(defun erwm--border-color (frame)
  "Return river's (RED GREEN BLUE ALPHA) for the floating border on FRAME.
The colour is the background of `erwm-floating-border', else the
foreground of `window-divider'.  river takes 32-bit components and
Emacs gives 16-bit ones, so each is scaled by 65537; the alpha is
full."
  (let ((color (or (face-background 'erwm-floating-border frame t)
                   (face-foreground 'window-divider frame t))))
    (append (mapcar (lambda (value) (* value 65537))
                    (or (color-values-from-color-spec color)
                        (color-values color frame)))
            (list #xffffffff))))

(defun erwm--floating-box (output size position decoration)
  "Return the (X Y WIDTH HEIGHT) of a floating frame on OUTPUT.
SIZE is the (WIDTH . HEIGHT) its app should get, or nil for half the
output, as EXWM gives an app with no size (exwm-floating--set-floating).
DECORATION is the (WIDTH . HEIGHT) the frame adds around the body of
its window.  The frame is never larger than the area panels leave
on OUTPUT (`erwm--output-free-box'), as in EXWM.
POSITION is the (X . Y) of the frame on OUTPUT, or nil to center it
there."
  (let* ((area (erwm--output-free-box output))
         (area-width (nth 2 area))
         (area-height (nth 3 area))
         (width (min area-width
                     (+ (car decoration) (or (car size) (/ area-width 2)))))
         (height (min area-height
                      (+ (cdr decoration)
                         (or (cdr size) (/ area-height 2))))))
    (list (+ (nth 0 area)
             (or (car position) (/ (- area-width width) 2)))
          (+ (nth 1 area)
             (or (cdr position) (/ (- area-height height) 2)))
          width height)))

(defun erwm--frame-decoration (frame)
  "Return the (WIDTH . HEIGHT) FRAME adds around the body of its window.
That is the mode line, fringes and the like, in river's logical
pixels.  A floating frame has one window, its root window."
  (let ((edges (window-body-pixel-edges (frame-root-window frame)))
        (scale (erwm--frame-scale frame)))
    (cons (round (- (frame-pixel-width frame) (- (nth 2 edges) (nth 0 edges)))
                 scale)
          (round (- (frame-pixel-height frame) (- (nth 3 edges) (nth 1 edges)))
                 scale))))

(defun erwm--make-frame (connection)
  "Make a frame for an output on CONNECTION that has none.
A timer runs this outside the manage sequence, so `make-frame' and its
hooks never keep river waiting.  A toplevel frame does not wait for its
first configure in this Emacs, it only holds back drawing
\(pwaylterm.c), so this cannot block on river."
  (let* ((token (erwm--next-frame-token))
         (frame (make-frame (list (cons 'title token) (cons 'erwm-made t)))))
    (puthash token (cons frame nil)
             (erwm--connection-frame-tokens connection))))

(defun erwm--hide-unshown-frames (connection)
  "Hide each frame on CONNECTION that no output shows.
rau and reka delete the frame of an output that goes away.  erwm keeps
it, with its windows and tabs, for the next output that needs a frame
\(`erwm--free-frame-window'): a VT switch removes every output, as
wlroots destroys them while the session is paused.  A floating frame
goes with its buffer instead (`erwm-display-buffer-floating')."
  (let ((shown (cl-loop for output being the hash-values
                        of (erwm--connection-outputs connection)
                        collect (erwm--output-window output))))
    (maphash (lambda (_id window)
               (let ((frame (erwm--window-frame window)))
                 (when (and frame (not (memq window shown))
                            (not (frame-parameter frame 'erwm-floating)))
                   (erwm--hide-window connection window))))
             (erwm--connection-windows connection))))

(defun erwm--place-window (window x y width height)
  "Give WINDOW the box at X Y of WIDTH and HEIGHT, and show it.
Return non-nil when erwm sent the box, nil when it was sent before.
propose_dimensions is window management state, set_position and show
are rendering state, so all may go in a manage sequence
\(river-window-management-v1.xml).  The app may take another size.
A move alone proposes no size: the app would have to answer it, and
river may wait up to 100 ms for that (WindowManager.zig), so a drag
would lag."
  (pcase-let ((`(,old-x ,old-y ,old-width ,old-height)
               (erwm--window-box window))
              (connection (erwm--window-connection window))
              (id (erwm--window-id window)))
    (unless (and (eql x old-x) (eql y old-y)
                 (eql width old-width) (eql height old-height))
      (unless (and (eql width old-width) (eql height old-height))
        (erwm--send connection id 'propose-dimensions width height))
      (erwm--send connection (erwm--window-node-id window) 'set-position x y)
      (erwm--send connection id 'show)
      (setf (erwm--window-box window) (list x y width height)))))

(defun erwm--window-node-id (window)
  "Return the river_node_v1 of WINDOW, which places it on screen.
erwm asks for it once (river_window_v1.get_node)."
  (or (erwm--window-node window)
      (setf (erwm--window-node window)
            (erwm--send (erwm--window-connection window)
                        (erwm--window-id window) 'get-node))))

(defun erwm--output-frame-window (connection output)
  "Return the frame window shown on OUTPUT of CONNECTION.
When OUTPUT has none, or its frame's window has closed, take a frame
window that no output shows yet."
  (let ((window (erwm--output-window output)))
    (unless (and window (eq window (erwm--find-window
                                    connection (erwm--window-id window))))
      (setq window (erwm--free-frame-window connection))
      (setf (erwm--output-window output) window)
      (when window
        (setf (erwm--output-frame-requested output) nil)))
    window))

(defun erwm--free-frame-window (connection)
  "Return a frame window on CONNECTION that no output shows, or nil.
A floating frame is never free: it floats over an output."
  (let ((taken (cl-loop for output being the hash-values
                        of (erwm--connection-outputs connection)
                        collect (erwm--output-window output))))
    (cl-loop for window being the hash-values
             of (erwm--connection-windows connection)
             for frame = (erwm--window-frame window)
             when (and frame
                       (not (frame-parameter frame 'erwm-floating))
                       (not (memq window taken)))
             return window)))

(defun erwm--frame-window (connection frame)
  "Return the river window of FRAME on CONNECTION.
When erwm does not show FRAME, return the window of the first frame
that an output shows, or nil."
  (or (erwm--shown-frame-window connection frame)
      (cl-loop for output being the hash-values
               of (erwm--connection-outputs connection)
               thereis (erwm--output-window output))))

(defun erwm--shown-frame-window (connection frame)
  "Return the river window of FRAME on CONNECTION when erwm shows FRAME.
erwm shows a frame over an output, or floating where erwm placed it."
  (if (frame-parameter frame 'erwm-floating)
      (cl-loop for window being the hash-values
               of (erwm--connection-windows connection)
               when (and (eq (erwm--window-frame window) frame)
                         (erwm--window-box window))
               return window)
    (let ((output (erwm--frame-output connection frame)))
      (and output (erwm--output-window output)))))

(defun erwm--emacs-frames ()
  "Return the graphical top-level frames of this Emacs."
  (cl-remove-if-not (lambda (frame)
                      (and (display-graphic-p frame)
                           (not (frame-parent frame))
                           (not (frame-parameter frame 'tooltip))))
                    (frame-list)))

(defun erwm--float-new-frame (frame)
  "Float FRAME, made by the user or a package, at its own size.
An `after-make-frame-functions' function.  river shows a window only
once the window manager gives it a size (manageFinish in
river/Window.zig), and erwm finds its frames by title token, so
without this a frame from \\[make-frame-command], emacsclient -c or
ediff's control frame never showed.  It floats centred on the output
of the selected frame, like a dialog.  Frames erwm makes itself, child
frames and tooltips are left alone."
  (when-let* ((connection erwm--connection)
              ((not (frame-parameter frame 'erwm-made)))
              ((memq frame (erwm--emacs-frames)))
              (output (erwm--current-output connection)))
    (let ((scale (erwm--frame-scale frame)))
      (set-frame-parameter frame 'erwm-floating
                           (erwm--floating-box
                            output
                            (cons (round (frame-pixel-width frame) scale)
                                  (round (frame-pixel-height frame) scale))
                            nil '(0 . 0))))
    (erwm--tag-frames connection (list frame))))

(defun erwm--current-output (connection)
  "Return the output of CONNECTION that shows the selected frame.
When none does, as for a floating frame, return the first output."
  (or (erwm--frame-output connection (selected-frame))
      (cl-loop for output being the hash-values
               of (erwm--connection-outputs connection)
               return output)))

(defun erwm--tag-frames (connection frames)
  "Give each of FRAMES a title token that erwm can find on CONNECTION.
river reports a window's title, and the title is the only string an
Emacs frame can choose: its app_id is always Emacs (pwaylfns.c)."
  (dolist (frame frames)
    (let ((token (erwm--next-frame-token)))
      (puthash token (cons frame (frame-parameter frame 'title))
               (erwm--connection-frame-tokens connection))
      (set-frame-parameter frame 'title token))))

(defun erwm--next-frame-token ()
  "Return a new frame title token."
  (format "erwm-frame-%d" (cl-incf erwm--frame-token-count)))

(defun erwm--link-frame (connection window)
  "Link WINDOW on CONNECTION to the frame whose title token it shows.
Then give the frame its own title back."
  (let* ((tokens (erwm--connection-frame-tokens connection))
         (title (erwm--window-title window))
         (entry (and title (gethash title tokens))))
    (when entry
      (remhash title tokens)
      (setf (erwm--window-frame window) (car entry))
      (set-frame-parameter (car entry) 'title (cdr entry)))))

(defun erwm--on-output (connection _manager id)
  "Keep a record of the new river output ID on CONNECTION.
erwm also asks for its layer shell object, which reports the area
panels leave (`erwm--on-free-area'), as rau does (rau-be.el)."
  (puthash id (erwm--output-create
               :id id
               :layer (erwm--send connection
                                  (erwm--connection-layer-shell connection)
                                  'get-output id))
           (erwm--connection-outputs connection)))

(defun erwm--on-free-area (connection layer x y width height)
  "Store the area X Y WIDTH HEIGHT that panels leave on an output.
LAYER is the output's river_layer_shell_output_v1 on CONNECTION.  The
area is in river's global coordinates; river sends it when it
changes, before a manage sequence
\(river_layer_shell_output_v1.non_exclusive_area)."
  (cl-loop for output being the hash-values
           of (erwm--connection-outputs connection)
           when (eql (erwm--output-layer output) layer)
           do (setf (erwm--output-free-area output)
                    (list x y width height))))

(defun erwm--output-free-box (output)
  "Return the (X Y WIDTH HEIGHT) of OUTPUT that panels leave free.
Before river reports that area, the whole output.  rau, rijan and
ashrwm fall back the same way."
  (or (erwm--output-free-area output)
      (list (erwm--output-x output) (erwm--output-y output)
            (erwm--output-width output) (erwm--output-height output))))

(defun erwm--on-output-position (connection id x y)
  "Store the position X Y of the output ID on CONNECTION."
  (let ((output (gethash id (erwm--connection-outputs connection))))
    (setf (erwm--output-x output) x
          (erwm--output-y output) y)))

(defun erwm--on-output-dimensions (connection id width height)
  "Store the size WIDTH and HEIGHT of the output ID on CONNECTION."
  (let ((output (gethash id (erwm--connection-outputs connection))))
    (setf (erwm--output-width output) width
          (erwm--output-height output) height)))

(defun erwm--on-output-removed (connection id)
  "Forget the output ID on CONNECTION and destroy it with its layer object.
Its workspaces and their group go too.  These objects are erwm's ids,
so river answers each destroy with delete_id (`erwm--on-delete-id')."
  (let ((output (gethash id (erwm--connection-outputs connection))))
    (dolist (workspace (erwm--output-workspaces output))
      (erwm--send connection (car workspace) 'destroy))
    (when (erwm--output-workspace-group output)
      (erwm--send connection (erwm--output-workspace-group output) 'destroy))
    (erwm--send connection (erwm--output-layer output) 'destroy))
  (remhash id (erwm--connection-outputs connection))
  (erwm--destroy-object connection id))

(defun erwm--on-seat (connection _manager id)
  "Keep the new seat ID on CONNECTION, focus again, and bind its keys.
erwm also asks for its layer shell object, which tells when a panel
or launcher takes the keyboard, and binds the buttons that move
floats."
  (push id (erwm--connection-seats connection))
  (setf (erwm--connection-focused connection) nil)
  (puthash id (erwm--send connection (erwm--connection-layer-shell connection)
                          'get-seat id)
           (erwm--connection-layer-seats connection))
  (erwm--bind-keys connection id)
  (erwm--bind-pointer connection id))

(defun erwm--on-seat-removed (connection id)
  "Forget the seat ID on CONNECTION and destroy it with its objects."
  (setf (erwm--connection-seats connection)
        (delq id (erwm--connection-seats connection)))
  (erwm--unbind-keys connection id)
  (remhash id (erwm--connection-pointer-windows connection))
  (remhash id (erwm--connection-pointer-positions connection))
  (erwm--forget-cursor connection id)
  (when (eq id (car (erwm--connection-operation connection)))
    (setf (erwm--connection-operation connection) nil))
  (erwm--send connection (gethash id (erwm--connection-layer-seats connection))
              'destroy)
  (remhash id (erwm--connection-layer-seats connection))
  (erwm--destroy-object connection id))

(defun erwm--manage-default-output (connection)
  "Make the output of the selected frame on CONNECTION the default one.
Layer surfaces that name no output, such as a launcher, then open
where the user works.  rau picks the focused frame's output too
\(rau-be.el).  set_default is window management state, sent only
when the output changes (river_layer_shell_output_v1.set_default)."
  (let ((output (erwm--frame-output connection (selected-frame))))
    (when (and output (not (eql (erwm--output-id output)
                                (erwm--connection-default-output connection))))
      (erwm--send connection (erwm--output-layer output) 'set-default)
      (setf (erwm--connection-default-output connection)
            (erwm--output-id output)))))

;;;; Workspaces

;; Tabs are the workspaces (`erwm-mode-map').  A river that offers
;; river_workspace_manager_v1 shows them to bars through ext-workspace,
;; so erwm sends the tabs of each output's frame as one workspace group
;; per output.  Workspace N stays tab N: a moved tab only renames
;; workspaces.  A click in a bar selects the tab.  Every request but
;; destroy must be in a manage sequence, else river ends the connection
;; (river-workspace-v1.xml; ensureWindowing in river/WindowManager.zig).
;; Uses: Outputs and frames.

(defconst erwm--workspace-activate 1
  "The activate capability of river_workspace_v1.")

(defun erwm--bind-workspace-manager (connection)
  "Bind river_workspace_manager_v1 on CONNECTION, or say why erwm cannot.
River 0.5.2 lacks it; river main has it since commit dc654a4."
  (or (erwm--bind-offered connection 'river-workspace-manager-v1)
      (ignore
       (message "erwm: Workspaces off: this river has no \
river_workspace_manager_v1 (needs river newer than 0.5.2)"))))

(defun erwm--manage-workspaces (connection)
  "Send the tabs of each output's frame on CONNECTION as workspaces."
  (when (erwm--connection-workspace-manager connection)
    (maphash (lambda (_id output)
               (let* ((window (erwm--output-window output))
                      (frame (and window (erwm--window-frame window))))
                 (when (frame-live-p frame)
                   (erwm--sync-workspaces connection output
                                          (erwm--frame-tabs frame)))))
             (erwm--connection-outputs connection))))

(defun erwm--frame-tabs (frame)
  "Return (NAME ACTIVE) of each tab of FRAME, in order.
`tab-bar-tabs' names the current tab from the selected window, so
FRAME's own window is selected while it runs."
  (with-selected-window (frame-selected-window frame)
    (mapcar (lambda (tab)
              (list (alist-get 'name tab) (eq (car tab) 'current-tab)))
            (tab-bar-tabs frame))))

(defun erwm--sync-workspaces (connection output tabs)
  "Make the workspaces of OUTPUT on CONNECTION match TABS.
TABS is as `erwm--frame-tabs' returns.  Only changes are sent."
  (let ((workspaces (erwm--output-workspaces output)))
    (dolist (workspace (nthcdr (length tabs) workspaces))
      (erwm--send connection (car workspace) 'destroy))
    (setf (erwm--output-workspaces output)
          (cl-loop for tab in tabs
                   for number from 1
                   collect (erwm--sync-workspace
                            connection output number tab
                            (nth (1- number) workspaces))))))

(defun erwm--sync-workspace (connection output number tab workspace)
  "Send TAB, tab NUMBER of OUTPUT on CONNECTION, to WORKSPACE.
WORKSPACE is (ID NAME ACTIVE) as last sent; when nil, make it.
Return it as sent now."
  (pcase-let* ((`(,name ,active) tab)
               (`(,id ,sent-name ,sent-active)
                (or workspace
                    (list (erwm--make-workspace connection output number name)
                          name nil))))
    (unless (equal name sent-name)
      (erwm--send connection id 'set-name name))
    (unless (eq active sent-active)
      (erwm--send connection id 'set-state (if active 1 0)))
    (list id name active)))

(defun erwm--make-workspace (connection output number name)
  "Make workspace NUMBER named NAME in OUTPUT's group on CONNECTION.
Return its id.  Its coordinates are the one number NUMBER, the tab
number of `tab-bar-select-tab', so bars keep the tab order.  Its
identifier is the output and NUMBER: a tab name changes with its
buffer, and noctalia takes the name for identity when there is no
identifier (activeWorkspaceId in src/shell/bar/bar.cpp, v5.3.0).  The
identifier starts with a letter, because noctalia shows a leading
number of it as the label (numericWorkspaceId in
src/shell/bar/widgets/workspaces_widget.cpp)."
  (let ((id (erwm--send connection (erwm--workspace-group connection output)
                        'create-workspace
                        (format "erwm-%d-%d" (erwm--output-id output) number)
                        name erwm--workspace-activate))
        (coordinates (make-string 4 0)))
    (erwm--write-uint32 coordinates 0 number)
    (erwm--send connection id 'set-coordinates coordinates)
    id))

(defun erwm--workspace-group (connection output)
  "Return the workspace group of OUTPUT on CONNECTION; make it if none."
  (or (erwm--output-workspace-group output)
      (let ((group (erwm--send connection
                               (erwm--connection-workspace-manager connection)
                               'create-workspace-group 0)))
        (erwm--send connection group 'output-add (erwm--output-id output))
        (setf (erwm--output-workspace-group output) group))))

(defun erwm--on-workspace-activate (connection id)
  "Select the tab of workspace ID on CONNECTION, on its output's frame.
The frame is selected first, as a click on its own tab bar would."
  (cl-loop for output being the hash-values
           of (erwm--connection-outputs connection)
           for index = (cl-position id (erwm--output-workspaces output)
                                    :key #'car)
           when index
           do (let ((frame (erwm--window-frame (erwm--output-window output))))
                (select-window (frame-selected-window frame))
                (tab-bar-select-tab (1+ index)))))

;;;; Placing apps

;; An app shows over the body of one Emacs window that shows its
;; buffer: the selected window when it does, else the first one that
;; `get-buffer-window' finds.  The position is the frame's origin (where
;; erwm put the frame) plus the window's body edges.  Emacs counts
;; device pixels and river logical ones, so erwm divides by the display
;; scale.  The app may pick another size, so erwm clips it to the body
;; (set_clip_box).  An app whose buffer no window shows is hidden.
;; Emacs runs `window-state-change-functions' after a buffer, size or
;; selection change in a frame (Info node `(elisp)Window Hooks'); erwm
;; then asks river for a manage sequence and places what changed.  rau
;; and reka place apps the same way (rau-be.el, src/lib.rs).  Uses:
;; Outputs and frames.

(defun erwm--on-window-change (_frame)
  "Ask river for a manage sequence after an Emacs window change.
FRAME is the frame whose windows changed.  The request is cheap, and
river joins those that come before the sequence starts
\(handleRequest in river/WindowManager.zig sets a flag)."
  (when (and erwm--connection
             (process-live-p (erwm--connection-process erwm--connection)))
    (erwm--send erwm--connection (erwm--connection-manager erwm--connection)
                'manage-dirty)))

(defun erwm--manage-placement (connection)
  "Place each app on CONNECTION over its Emacs window, or hide it.
An app is hidden when no Emacs window on a frame that erwm shows
displays its buffer.  A fullscreen app covers the output of that
frame instead; when hidden it stays fullscreen in river, so showing
it again needs no resize.  This runs in every manage sequence, so it
walks the Emacs windows once (`erwm--app-windows') and asks each
frame's scale once: both calls build lists, and their garbage was most
of a sequence's."
  (let ((shown (erwm--app-windows))
        (scales nil))
    (maphash
     (lambda (_id window)
       (when (erwm--window-buffer window)
         (let* ((emacs-window (alist-get window shown))
                (frame (and emacs-window (window-frame emacs-window)))
                (frame-window (and frame (erwm--shown-frame-window
                                          connection frame))))
           (cond ((or (not frame-window)
                      (erwm--screencast-hidden-p connection window
                                                 frame-window))
                  (erwm--hide-window connection window))
                 ((erwm--fullscreen-app-p window emacs-window)
                  (erwm--show-fullscreen
                   connection window
                   (erwm--output-under
                    connection (erwm--window-box frame-window))))
                 (t
                  (erwm--leave-fullscreen connection window)
                  (erwm--show-app
                   connection window frame-window
                   (erwm--app-box emacs-window frame-window
                                  (with-memoization (alist-get frame scales)
                                    (erwm--frame-scale frame)))))))))
     (erwm--connection-windows connection))))

(defun erwm--keep-app-in-one-window (window)
  "Keep the app of this buffer in one Emacs window, after WINDOW got it.
A buffer-local `window-buffer-change-functions' function.  river shows
a window at one place only (river_window_v1), so a second Emacs window
showed only the placeholder text, and the app jumped to whichever of
the two was selected, also when the pointer crossed one with
`focus-follows-mouse'.  Now the selected window keeps the app when it
shows it, else WINDOW, which just got it; every other window goes back
to its previous buffer, one that no visible window shows.  So \\[split-window-below]
leaves the app where it was, and \\[switch-to-buffer] in another window
moves it there.  rau, reka and EXWM keep an app in one window too
\(rau.el, reka.el, exwm-layout.el).  A floating frame's window is left
to `erwm--manage-left-floats'."
  (when (eq (window-buffer window) (current-buffer))
    (let ((keeper (if (eq (window-buffer) (current-buffer))
                      (selected-window)
                    window))
          (switch-to-prev-buffer-skip 'visible))
      (dolist (other (get-buffer-window-list nil 'nomini 'visible))
        (unless (or (eq other keeper)
                    (frame-parameter (window-frame other) 'erwm-floating))
          (switch-to-prev-buffer other))))))

(defun erwm--app-windows ()
  "Return (APP . EMACS-WINDOW) for each app shown on a visible frame.
APP is an `erwm--window' record.  EMACS-WINDOW is the window that
`erwm--app-emacs-window' would pick, as `get-buffer-window' does
\(window_loop in window.c): the selected window, else the first one on
the selected frame, else the first one found from the selected window
on."
  (let ((frame (selected-frame))
        (found nil))
    (dolist (window (window-list-1 (selected-window) 'nomini 'visible))
      (when-let* ((app (buffer-local-value 'erwm--app (window-buffer window))))
        (let ((entry (assq app found)))
          (cond ((not entry)
                 (push (cons app window) found))
                ((and (eq (window-frame window) frame)
                      (not (eq (window-frame (cdr entry)) frame)))
                 (setcdr entry window))))))
    found))

(defun erwm--fullscreen-app-p (window emacs-window)
  "Return non-nil when the app WINDOW, shown in EMACS-WINDOW, is fullscreen now.
It is when its buffer wants fullscreen or its frame is zoomed, and the
frame may be fullscreen (`erwm--fullscreen-frame-p').  Otherwise it
shows in its window, so the user sees where the minibuffer acts
\(owner's choice), at the cost of a resize there and back."
  (and (or (erwm--window-fullscreen window)
           (frame-parameter (window-frame emacs-window) 'erwm-zoom))
       (not (erwm--minibuffer-covered-p (window-frame emacs-window)))))

(defun erwm--fullscreen-frame-p (frame)
  "Return non-nil when the zoomed FRAME may be fullscreen now.
Not while a minibuffer shows in it: then nothing in FRAME is
fullscreen, so its apps show tiled above it and the minibuffer is in
view.  Keys alone, such as a prefix key, change nothing."
  (and (frame-parameter frame 'erwm-zoom)
       (not (erwm--minibuffer-covered-p frame))))

(defun erwm--minibuffer-covered-p (frame)
  "Return non-nil when the active minibuffer shows in FRAME or its child.
A child frame made with override-redirect is a popup in this Emacs
\(pwayl_make_surface in pwaylfns.c), and river draws popups above
fullscreen windows (the popups layer in river/Scene.zig), so a
minibuffer there, as mini-frame can make, does not count."
  (let* ((window (active-minibuffer-window))
         (minibuffer-frame (and window (window-frame window))))
    (and minibuffer-frame
         (not (frame-parameter minibuffer-frame 'override-redirect))
         (eq (or (frame-parent minibuffer-frame) minibuffer-frame) frame))))

(defun erwm--show-fullscreen (connection window output)
  "Show WINDOW on CONNECTION fullscreen on OUTPUT.
WINDOW is an app, or the frame of a zoom (`erwm-fullscreen-toggle').
river owns the geometry and puts it in its fullscreen layer, above
the frames and the floats (river_window_v1.fullscreen), and shows
only the top fullscreen window of an output, so erwm raises it.  erwm
also tells the window, so it may change its looks (inform_fullscreen).
The box becomes the output's, so focus and hiding work as for any
shown app."
  (let ((id (erwm--window-id window))
        (shown (erwm--window-fullscreen-output window)))
    (unless (eql shown (erwm--output-id output))
      (erwm--send connection id 'fullscreen (erwm--output-id output))
      (unless shown
        (erwm--send connection id 'inform-fullscreen))
      (erwm--send connection (erwm--window-node-id window) 'place-top)
      (setf (erwm--window-fullscreen-output window) (erwm--output-id output)))
    (unless (erwm--window-box window)
      (erwm--send connection id 'show))
    (setf (erwm--window-box window)
          (list (erwm--output-x output) (erwm--output-y output)
                (erwm--output-width output) (erwm--output-height output)))))

(defun erwm--leave-fullscreen (connection window)
  "End river's fullscreen for the app WINDOW on CONNECTION, if it has it.
erwm forgets the box, so the size and position go out again in this
manage sequence, as river asks (river_window_v1.exit_fullscreen)."
  (when (erwm--window-fullscreen-output window)
    (let ((id (erwm--window-id window)))
      (erwm--send connection id 'exit-fullscreen)
      (erwm--send connection id 'inform-not-fullscreen))
    (setf (erwm--window-fullscreen-output window) nil
          (erwm--window-box window) nil)))

(defvar-local erwm--floating-size nil
  "The (WIDTH . HEIGHT) this buffer had when it last floated, or nil.")

(defun erwm--manage-left-floats (connection)
  "Delete each floating frame on CONNECTION whose app shows elsewhere now.
Showing a floating app in a tiled window tiles it (owner's choice);
the float would show only its placeholder text.  The buffer keeps the
float's size for the next float, as with `erwm-floating-toggle'.  A
timer deletes outside the manage sequence, as `erwm--make-frame' makes
frames there."
  (maphash (lambda (_id window)
             (let ((frame (erwm--window-frame window)))
               (when (and frame (frame-live-p frame)
                          (frame-parameter frame 'erwm-floating)
                          (erwm--left-float-p frame))
                 (erwm--retire-left-float frame))))
           (erwm--connection-windows connection)))

(defun erwm--retire-left-float (frame)
  "Keep the size of the floating FRAME with its buffer, and delete FRAME."
  (let ((box (frame-parameter frame 'erwm-floating)))
    (with-current-buffer (window-buffer (frame-first-window frame))
      (setq erwm--floating-size (cons (nth 2 box) (nth 3 box)))))
  (run-at-time 0 nil (lambda ()
                       (when (frame-live-p frame)
                         (delete-frame frame)))))

(defun erwm--left-float-p (frame)
  "Return non-nil when the app of the floating FRAME shows elsewhere now.
A floating frame has one window.  When another window shows the app's
buffer and is selected, the app moves there (`erwm--app-emacs-window')."
  (let* ((window (frame-first-window frame))
         (app (buffer-local-value 'erwm--app (window-buffer window)))
         (emacs-window (and app (erwm--app-emacs-window app))))
    (and emacs-window (not (eq emacs-window window)))))

(defun erwm--app-emacs-window (window)
  "Return the Emacs window that shows the buffer of the app WINDOW, or nil.
`get-buffer-window' prefers the selected window."
  (let ((buffer (erwm--window-buffer window)))
    (and (buffer-live-p buffer)
         (get-buffer-window buffer 'visible))))

(defun erwm--app-box (emacs-window frame-window scale)
  "Return the (X Y WIDTH HEIGHT) of the app shown in EMACS-WINDOW.
FRAME-WINDOW is the river window of its frame; its box gives the
frame's origin.  SCALE is the frame's `erwm--frame-scale'.  Each edge
is rounded to logical pixels on its own, so two Emacs windows that
touch give app boxes that touch too."
  (pcase-let ((`(,left ,top ,right ,bottom)
               (window-body-pixel-edges emacs-window))
              (`(,x ,y . ,_) (erwm--window-box frame-window)))
    (let ((left (round left scale))
          (top (round top scale)))
      (list (+ x left) (+ y top)
            (- (round right scale) left) (- (round bottom scale) top)))))

(defun erwm--frame-output (connection frame)
  "Return the output on CONNECTION that shows FRAME, or nil."
  (cl-loop for output being the hash-values
           of (erwm--connection-outputs connection)
           when (let ((window (erwm--output-window output)))
                  (and window (eq (erwm--window-frame window) frame)))
           return output))

(defun erwm--frame-scale (frame)
  "Return how many of FRAME's pixels make one logical pixel of river.
This Emacs lays frames out at the display scale, which only the
scale-factor monitor attribute reports; `frame-scale-factor' is
always 1 here (pwaylfns.c, frame.h)."
  (or (frame-monitor-attribute 'scale-factor frame) 1))

(defun erwm--show-app (connection window frame-window box)
  "Show the app WINDOW on CONNECTION in BOX, cut to it.
The app goes just above FRAME-WINDOW, the river window of its frame,
so a tile never covers a floating frame.  rau stacks its tiles the
same way (rau-be.el).
The app is tiled on all edges (river_window_v1.set_tiled), even in a
floating frame: it always covers a window of its own frame, so nothing
but that frame is right behind it.  river-scenefx.patch then gives it
the blurred wallpaper, not a blur of that frame."
  (when (erwm--place-window window (nth 0 box) (nth 1 box)
                            (nth 2 box) (nth 3 box))
    (erwm--send connection (erwm--window-id window) 'set-clip-box
                0 0 (nth 2 box) (nth 3 box))
    (erwm--send connection (erwm--window-id window) 'set-tiled
                erwm--all-edges)
    (erwm--send connection (erwm--window-node-id window) 'place-above
                (erwm--window-node-id frame-window))))

(defun erwm--manage-focus (connection)
  "Give keyboard focus on CONNECTION to the window the user looks at.
That is the app shown in the selected Emacs window, unless the
minibuffer is active or a global key holds the keyboard
\(`erwm--on-key-pressed'); otherwise it is the frame.  rau and reka
follow the same rule (rau.el, reka.el).  river never reports focus
back, so there is no echo loop.  focus_window is window management
state (river_seat_v1.focus_window).  While a layer surface holds the
keys alone, erwm sends nothing: river ignores the window manager's
focus requests until it sends focus_none (river_layer_shell_seat_v1).
A non-exclusive one, such as a launcher, keeps the keys until the user
acts in Emacs, because erwm sends focus only when its target changes
or the user clicks (`erwm--on-window-interaction'); rijan and ashrwm
follow the same rule."
  (let ((window (erwm--focus-target connection)))
    (when (and window
               (not (eq window (erwm--connection-focused connection)))
               (not (erwm--connection-layer-exclusive connection)))
      (dolist (seat (erwm--connection-seats connection))
        (erwm--send connection seat 'focus-window (erwm--window-id window)))
      (setf (erwm--connection-focused connection) window))))

(defun erwm--add-layer-listeners (connection)
  "Listen on CONNECTION to layer surfaces taking and giving back the keys."
  (erwm--add-listener connection 'river-layer-shell-seat-v1 'focus-exclusive
                      #'erwm--on-layer-focus-exclusive)
  (erwm--add-listener connection 'river-layer-shell-seat-v1
                      'focus-non-exclusive #'erwm--on-layer-focus-non-exclusive)
  (erwm--add-listener connection 'river-layer-shell-seat-v1 'focus-none
                      #'erwm--on-layer-focus-none))

(defun erwm--on-layer-focus-exclusive (connection _layer-seat)
  "Note on CONNECTION that a layer surface holds the keys alone."
  (setf (erwm--connection-layer-exclusive connection) t))

(defun erwm--on-layer-focus-non-exclusive (connection _layer-seat)
  "Note on CONNECTION that a layer surface no longer holds the keys alone.
It keeps them until the user acts in Emacs (`erwm--manage-focus')."
  (setf (erwm--connection-layer-exclusive connection) nil))

(defun erwm--on-layer-focus-none (connection _layer-seat)
  "Send erwm's focus again on CONNECTION: no layer surface has the keys.
river leaves focus to the window manager then; rau gives it back to the
last window too (rau-be.el)."
  (setf (erwm--connection-layer-exclusive connection) nil
        (erwm--connection-focused connection) nil))

(defun erwm--focus-target (connection)
  "Return the `erwm--window' that should have the keys on CONNECTION.
When Emacs has them, that is the frame of the active minibuffer, else
the selected frame.  A float borrows the minibuffer of the monitor
frame under it, so the two differ there.  Emacs turns each focus-in
into a switch to that frame, without asking where the frame's input
goes (internal-handle-focus-in in keyboard.c): with the keys on the
float, \\[execute-extended-command] in a float lost its minibuffer to
the float's window."
  (let ((app (buffer-local-value 'erwm--app
                                 (window-buffer (selected-window)))))
    (if (and app
             (erwm--window-box app)
             (not (erwm--emacs-has-keyboard-p connection))
             (eq (get-buffer-window (erwm--window-buffer app) 'visible)
                 (selected-window)))
        app
      (erwm--frame-window connection
                          (window-frame (or (active-minibuffer-window)
                                            (selected-window)))))))

(defun erwm--emacs-has-keyboard-p (connection)
  "Return non-nil while Emacs itself needs the keys on CONNECTION.
That is while a global key's command runs (`erwm--on-key-pressed')
or the minibuffer is active."
  (or (erwm--connection-keyboard-held connection)
      (active-minibuffer-window)))

(defun erwm--on-window-interaction (connection _seat id)
  "Select the Emacs window that shows the app ID the user clicked.
ID is a window on CONNECTION.  river does not move keyboard focus on
a click: it reports the click and leaves focus to the window manager
\(river_seat_v1.window_interaction).  Focus then follows the selected
window in the manage sequence that comes next.  erwm forgets which
window it focused, so a click sends focus again even to that window:
that is how a click takes the keys back from a launcher that holds
them non-exclusively."
  (setf (erwm--connection-focused connection) nil)
  (erwm--select-app-window connection id))

(defun erwm--select-app-window (connection id)
  "Select the Emacs window that shows the app ID on CONNECTION, if any."
  (let* ((window (erwm--find-window connection id))
         (emacs-window (and window (erwm--app-emacs-window window))))
    (when emacs-window
      (select-window emacs-window))))

(defun erwm--hide-window (connection window)
  "Hide WINDOW, an app or a frame, on CONNECTION, unless it is hidden."
  (when (erwm--window-box window)
    (erwm--send connection (erwm--window-id window) 'hide)
    (setf (erwm--window-box window) nil)))

;; river tells the window manager how many screen captures run for each
;; output and window, and follows the event with a manage sequence
;; (river_output_v1.capture_sessions, river_window_v1.capture_sessions).
;; It counts ext-image-copy-capture sessions only, which is what portal
;; screen sharing uses (river/Server.zig, handleNewCaptureSession).
;; Hiding a window takes it out of the output's capture, but not out of
;; a capture of the window itself, which reads its own scene
;; (Window.capture_scene).  niri blanks a window in the capture alone;
;; river has no such request, so the user loses sight of it too.

(defun erwm--on-output-captures (connection id count)
  "Store the COUNT of screen captures of the output ID on CONNECTION."
  (setf (erwm--output-captures (gethash id (erwm--connection-outputs
                                            connection)))
        count))

(defun erwm--on-window-captures (connection id count)
  "Say so when the blocked app ID on CONNECTION has COUNT captures.
It cannot be hidden from a capture of its own window."
  (let ((window (erwm--find-window connection id)))
    (when (and (> count 0) (erwm--screencast-blocked-p window))
      (message "erwm: %s is shared and cannot be hidden from it"
               (buffer-name (erwm--window-buffer window))))))

(defun erwm--screencast-blocked-p (window)
  "Return non-nil when the app WINDOW should stay out of a screencast.
It does when its buffer has `erwm-screencast-blocked' set or matches
`erwm-screencast-blocked-apps'."
  (and (erwm--window-buffer window)
       (or (buffer-local-value 'erwm-screencast-blocked
                               (erwm--window-buffer window))
           (erwm--app-in-list-p window erwm-screencast-blocked-apps))))

(defconst erwm--screencast-placeholder
  "This buffer is hidden while its monitor is shared.\n"
  "What a buffer kept out of a screencast shows instead of its text.")

(defun erwm--manage-blocked-buffers (connection)
  "Cover each blocked buffer in the windows of shared outputs on CONNECTION.
An Emacs frame is one river window, so river cannot hide one buffer
in it; erwm covers the text in that Emacs window (`erwm--cover-window').
A cover that still fits stays, the others go."
  (let ((old (erwm--connection-screencast-covers connection))
        (new nil))
    (dolist (window (erwm--blocked-buffer-windows connection))
      (push (or (seq-find (lambda (cover)
                            (and (eq (overlay-get cover 'window) window)
                                 (eq (overlay-buffer cover)
                                     (window-buffer window))))
                          old)
                (erwm--cover-window window))
            new))
    (dolist (cover old)
      (unless (memq cover new)
        (delete-overlay cover)))
    (setf (erwm--connection-screencast-covers connection) new)))

(defun erwm--blocked-buffer-windows (connection)
  "Return the Emacs windows on shared outputs of CONNECTION with a blocked buffer.
An app buffer is left out: its app hides in river instead
\(`erwm--screencast-hidden-p')."
  (cl-loop for window in (window-list-1 nil 'nomini 'visible)
           for buffer = (window-buffer window)
           when (and (buffer-local-value 'erwm-screencast-blocked buffer)
                     (not (buffer-local-value 'erwm--app buffer))
                     (erwm--frame-shared-p connection (window-frame window)))
           collect window))

(defun erwm--frame-shared-p (connection frame)
  "Return non-nil while the output of CONNECTION that shows FRAME is captured.
A floating frame counts on the output under it."
  (let ((output (or (erwm--frame-output connection frame)
                    (when-let* ((window (erwm--shown-frame-window
                                         connection frame))
                                (box (erwm--window-box window)))
                      (erwm--output-under connection box)))))
    (and output (> (erwm--output-captures output) 0))))

(defun erwm--cover-window (window)
  "Cover the buffer of WINDOW in WINDOW alone, and return the overlay.
The overlay spans the whole buffer and grows with it; its window
property keeps the text readable in other windows, Info node
`(elisp)Overlay Properties'."
  (with-current-buffer (window-buffer window)
    (save-restriction
      (widen)
      (let ((cover (make-overlay (point-min) (point-max) nil nil t)))
        (overlay-put cover 'window window)
        (overlay-put cover 'display erwm--screencast-placeholder)
        cover))))

(defun erwm--screencast-hidden-p (connection window frame-window)
  "Return non-nil when the app WINDOW on CONNECTION must hide while shared.
FRAME-WINDOW is the river window of the frame that shows it, and its
output is the one that matters."
  (and (erwm--screencast-blocked-p window)
       (let ((output (erwm--output-under
                      connection (erwm--window-box frame-window))))
         (and output (> (erwm--output-captures output) 0)))))

(defun erwm-screencast-block-toggle ()
  "Toggle whether the current buffer, or its app, stays out of a screencast."
  (interactive)
  (setq erwm-screencast-blocked (not erwm-screencast-blocked))
  (message "erwm: %s %s in a screencast" (buffer-name)
           (if erwm-screencast-blocked "stays out" "shows"))
  (when erwm--connection
    (erwm--send erwm--connection (erwm--connection-manager erwm--connection)
                'manage-dirty)))

;;;; Output configuration

;; river starts each output at scale 1 and leaves mode, scale and
;; position to clients of wlr-output-management (river/Output.zig,
;; river/OutputManager.zig), the protocol wlr-randr and kanshi speak.
;; erwm speaks it too, so a monitor gets a sharp scale with no outside
;; tool: the user's value from `erwm-output-config', else a guess from
;; its size (`erwm--guess-scale'), applied once when the monitor
;; appears.  The protocol is wlr-output-management-unstable-v1.xml in
;; protocol/.  EWM has the same option (ewm-output-config).  Uses:
;; Connection.

(cl-defstruct (erwm--head (:constructor erwm--head-create)
                          (:copier nil))
  "A monitor as wlr-output-management reports it."
  (id nil :documentation "Id of the zwlr_output_head_v1 object.")
  (name nil :documentation "Connector name, such as eDP-1.")
  (make nil :documentation "Manufacturer, or nil.")
  (model nil :documentation "Model, or nil.")
  (serial nil :documentation "Serial number, or nil.")
  (size '(0 . 0) :documentation "(WIDTH . HEIGHT) in millimetres; 0 unknown.")
  (enabled nil :documentation "Non-nil while the monitor is on.")
  (mode nil :documentation "Id of its current zwlr_output_mode_v1.")
  (scale 1.0 :documentation "Its current scale.")
  (handled nil :documentation "Non-nil once erwm set or kept its scale."))

(defun erwm--add-head-listeners (connection)
  "Listen on CONNECTION to the monitors wlr-output-management reports."
  (dolist (fact '((name . name) (make . make) (model . model)
                  (serial-number . serial) (current-mode . mode)
                  (scale . scale)))
    (erwm--add-listener connection 'zwlr-output-head-v1 (car fact)
                        (erwm--head-store (cdr fact))))
  (dolist (entry '((zwlr-output-manager-v1 head erwm--on-head)
                   (zwlr-output-manager-v1 done erwm--on-heads-done)
                   (zwlr-output-head-v1 physical-size erwm--on-head-size)
                   (zwlr-output-head-v1 enabled erwm--on-head-enabled)
                   (zwlr-output-head-v1 finished erwm--on-head-finished)
                   (zwlr-output-mode-v1 size erwm--on-mode-size)
                   (zwlr-output-mode-v1 finished erwm--on-mode-finished)
                   (zwlr-output-configuration-v1
                    succeeded erwm--end-output-change)
                   (zwlr-output-configuration-v1
                    failed erwm--on-output-change-failed)
                   (zwlr-output-configuration-v1
                    cancelled erwm--on-output-change-cancelled)))
    (erwm--add-listener connection (nth 0 entry) (nth 1 entry) (nth 2 entry))))

(defun erwm--on-head (connection _manager id)
  "Keep a record of the new monitor ID on CONNECTION."
  (puthash id (erwm--head-create :id id) (erwm--connection-heads connection)))

(defun erwm--head-store (slot)
  "Return a listener that stores its one value in SLOT of the monitor.
The monitor events name, make, model, serial_number, current_mode and
scale each carry one value (zwlr_output_head_v1)."
  (lambda (connection id value)
    (let ((head (gethash id (erwm--connection-heads connection))))
      (setf (cl-struct-slot-value 'erwm--head slot head) value))))

(defun erwm--on-head-size (connection id width height)
  "Store WIDTH and HEIGHT, in millimetres, of the monitor ID on CONNECTION."
  (setf (erwm--head-size (gethash id (erwm--connection-heads connection)))
        (cons width height)))

(defun erwm--on-head-enabled (connection id enabled)
  "Store whether the monitor ID on CONNECTION is on, from ENABLED."
  (setf (erwm--head-enabled (gethash id (erwm--connection-heads connection)))
        (/= enabled 0)))

(defun erwm--on-head-finished (connection id)
  "Forget the monitor ID on CONNECTION, which is gone, and release it.
It is the compositor's id, so erwm forgets it at once
\(zwlr_output_head_v1.finished)."
  (remhash id (erwm--connection-heads connection))
  (erwm--send connection id 'release)
  (erwm--forget-object connection id))

(defun erwm--on-mode-size (connection id width height)
  "Store WIDTH and HEIGHT, in pixels, of the mode ID on CONNECTION."
  (puthash id (cons width height) (erwm--connection-mode-sizes connection)))

(defun erwm--on-mode-finished (connection id)
  "Forget the mode ID on CONNECTION, which is gone, and release it."
  (remhash id (erwm--connection-mode-sizes connection))
  (erwm--send connection id 'release)
  (erwm--forget-object connection id))

(defun erwm--on-heads-done (connection _manager serial)
  "Keep SERIAL and give each new monitor on CONNECTION its scale.
SERIAL names the state a configuration builds on; river cancels one
made from an older state (zwlr_output_manager_v1.done)."
  (setf (erwm--connection-output-serial connection) serial)
  (unless (erwm--connection-output-change connection)
    (erwm--scale-new-heads connection)))

(defun erwm--scale-new-heads (connection)
  "Set the wanted scale of each monitor on CONNECTION that erwm has not handled.
A monitor whose scale is right already needs no configuration."
  (let ((changes nil))
    (maphash (lambda (_id head)
               (when (and (erwm--head-enabled head)
                          (not (erwm--head-handled head)))
                 (setf (erwm--head-handled head) t)
                 (let ((scale (erwm--wanted-scale connection head)))
                   (when (and scale
                              (> (abs (- scale (erwm--head-scale head))) 0.004))
                     (push (cons head scale) changes)))))
             (erwm--connection-heads connection))
    (when changes
      (erwm--apply-scales connection changes))))

(defun erwm--apply-scales (connection changes)
  "Ask river on CONNECTION to apply CHANGES, a list of (HEAD . SCALE).
A configuration must name every monitor, on or off, so erwm enables
each one that is on, as it is, and sets the scale only where CHANGES
asks (zwlr_output_configuration_v1)."
  (let ((configuration
         (erwm--send connection (erwm--connection-output-manager connection)
                     'create-configuration
                     (erwm--connection-output-serial connection))))
    (maphash (lambda (id head)
               (if (not (erwm--head-enabled head))
                   (erwm--send connection configuration 'disable-head id)
                 (let ((head-configuration
                        (erwm--send connection configuration 'enable-head id))
                       (scale (alist-get head changes)))
                   (when scale
                     (erwm--send connection head-configuration 'set-scale
                                 scale)))))
             (erwm--connection-heads connection))
    (erwm--send connection configuration 'apply)
    (setf (erwm--connection-output-change connection)
          (cons configuration (mapcar #'car changes)))))

(defun erwm--wanted-scale (connection head)
  "Return the scale HEAD on CONNECTION should have, or nil to keep it.
That is its :scale in `erwm-output-config', else the guess when
`erwm-output-guess-scale' is non-nil and its mode is known."
  (let ((setting (erwm--head-setting head))
        (pixels (gethash (erwm--head-mode head)
                         (erwm--connection-mode-sizes connection))))
    (or (plist-get setting :scale)
        (and erwm-output-guess-scale pixels
             (erwm--guess-scale (erwm--head-size head) pixels)))))

(defun erwm--head-long-name (head)
  "Return \"MAKE MODEL SERIAL\" of HEAD, which survives a move to another port.
Parts the monitor does not report are left out, so the result may be
empty."
  (string-join (delq nil (list (erwm--head-make head)
                               (erwm--head-model head)
                               (erwm--head-serial head)))
               " "))

(defun erwm--head-setting (head)
  "Return the plist of HEAD in `erwm-output-config', or nil.
An entry names the monitor by its connector, such as eDP-1, or by
\"MAKE MODEL SERIAL\", which survives a move to another port, as in
EWM (ewm-output-config)."
  (cdr (or (assoc (erwm--head-name head) erwm-output-config)
           (assoc (erwm--head-long-name head) erwm-output-config))))

(defun erwm--guess-scale (size pixels)
  "Return a scale for a monitor of SIZE millimetres showing PIXELS.
SIZE and PIXELS are (WIDTH . HEIGHT).  This is niri's rule, taken from
GNOME's Mutter (guess_monitor_scale in niri's src/utils/scale.rs):
aim at 135 pixels per inch below a 20 inch diagonal and 110 above,
then take the nearest step of 0.25 from 1 to 4 that leaves at least
800x480 logical pixels.  An unknown size gives 1."
  (let ((width-mm (car size)) (height-mm (cdr size))
        (width (car pixels)) (height (cdr pixels)))
    (if (or (zerop width-mm) (zerop height-mm))
        1.0
      (let* ((inches (/ (sqrt (+ (* width-mm width-mm) (* height-mm height-mm)))
                        25.4))
             (ideal (/ (/ (sqrt (+ (* width width) (* height height))) inches)
                       (if (< inches 20) 135.0 110.0)))
             (best 1.0))
        (cl-loop for step from 4 to 16
                 for scale = (/ step 4.0)
                 when (and (>= (* (round width scale) (round height scale))
                               (* 800 480))
                           (< (abs (- scale ideal)) (abs (- best ideal))))
                 do (setq best scale))
        best))))

(defun erwm--on-output-change-failed (connection configuration)
  "Destroy CONFIGURATION on CONNECTION and warn: river refused it."
  (display-warning 'erwm "River refused the monitor scale; see its log")
  (erwm--end-output-change connection configuration))

(defun erwm--on-output-change-cancelled (connection configuration)
  "Destroy CONFIGURATION on CONNECTION and try its monitors again.
river cancels a configuration made from an older state, for example
when a monitor came or went meanwhile; the next done event retries."
  (dolist (head (cdr (erwm--connection-output-change connection)))
    (setf (erwm--head-handled head) nil))
  (erwm--end-output-change connection configuration))

(defun erwm--end-output-change (connection configuration)
  "Destroy CONFIGURATION on CONNECTION, which river has answered."
  (erwm--send connection configuration 'destroy)
  (setf (erwm--connection-output-change connection) nil))

;;;###autoload
(defun erwm-output-set-scale (output scale)
  "Set the scale of the monitor OUTPUT to SCALE now.
OUTPUT is a connector name, such as \"eDP-1\"; interactively, erwm
offers the monitors that are on, and the current scale as default.
river may round SCALE.  For a scale at every start, use
`erwm-output-config'.  wlr-randr does the same from a shell."
  (interactive
   (let* ((heads (erwm--enabled-heads))
          (head (or (cdr (assoc (completing-read "Monitor: " heads nil t)
                                heads))
                    (user-error "erwm: No such monitor"))))
     (list (erwm--head-name head)
           (read-number "Scale: " (erwm--head-scale head)))))
  (let ((head (or (cdr (assoc output (erwm--enabled-heads)))
                  (user-error "erwm: No monitor %s is on" output))))
    (unless (> scale 0)
      (user-error "erwm: Scale must be above 0"))
    (when (erwm--connection-output-change erwm--connection)
      (user-error "erwm: A monitor change still waits for river"))
    (erwm--apply-scales erwm--connection (list (cons head scale)))))

(defun erwm--enabled-heads ()
  "Return (NAME . HEAD) for each monitor that is on.
Signal a user error when erwm does not run."
  (unless erwm--connection
    (user-error "erwm: Not running"))
  (cl-loop for head being the hash-values
           of (erwm--connection-heads erwm--connection)
           when (erwm--head-enabled head)
           collect (cons (erwm--head-name head) head)))

;;;; Input devices

;; river 0.5 sets no input options itself and has no riverctl: the
;; window manager sets them (river-input-management-v1.xml).  river
;; announces each real input device with its type and name; erwm looks
;; the device up in `erwm-input-config' and sends its settings when the
;; device is complete (done), so a device plugged in again is set up
;; again.  Requests here apply at once, outside manage sequences
;; (InputDevice.zig).  river never announces virtual devices, such as
;; wtype's keyboard (InputManager.zig).  EWM's option has the same shape
;; (ewm-input-config); rau and reka set no input options.

(cl-defstruct (erwm--input-device (:constructor erwm--input-device-create)
                                  (:copier nil))
  "An input device river announced, and what erwm knows of it."
  (id nil :documentation "Id of the river_input_device_v1 object.")
  (type nil :documentation "keyboard, pointer, touch or tablet.")
  (name nil :documentation "The name river gave, or nil.")
  (libinput nil :documentation "Id of its river_libinput_device_v1, or nil.")
  (facts nil :documentation "Plist of libinput facts, as :tap-current."))

(defconst erwm--input-types [keyboard pointer touch tablet]
  "The device type of each river_input_device_v1.type number.")

(defconst erwm--repeat-default '(40 . 400)
  "(RATE . DELAY) river gives a keyboard, in keys per second and ms.
From the repeat_rate and repeat_delay defaults in river/Keyboard.zig;
river sends no event with them, so erwm keeps them here to go back to.")

(defun erwm--add-input-listeners (connection)
  "Listen on CONNECTION to river's input devices."
  (erwm--add-listener connection 'river-input-manager-v1 'input-device
                      #'erwm--on-input-device)
  (erwm--add-listener connection 'river-input-device-v1 'type
                      #'erwm--on-input-device-type)
  (erwm--add-listener connection 'river-input-device-v1 'name
                      #'erwm--on-input-device-name)
  (erwm--add-listener connection 'river-input-device-v1 'done
                      #'erwm--on-input-device-done)
  (erwm--add-listener connection 'river-input-device-v1 'removed
                      #'erwm--on-input-device-removed))

(defun erwm--on-input-device (connection _manager id)
  "Keep a record of the new input device ID on CONNECTION."
  (puthash id (erwm--input-device-create :id id)
           (erwm--connection-input-devices connection)))

(defun erwm--find-input-device (connection id)
  "Return the `erwm--input-device' of the river object ID on CONNECTION."
  (gethash id (erwm--connection-input-devices connection)))

(defun erwm--on-input-device-type (connection id type)
  "Note the TYPE river gave the input device ID on CONNECTION."
  (setf (erwm--input-device-type (erwm--find-input-device connection id))
        (aref erwm--input-types type)))

(defun erwm--on-input-device-name (connection id name)
  "Note the NAME river gave the input device ID on CONNECTION."
  (setf (erwm--input-device-name (erwm--find-input-device connection id))
        name))

(defun erwm--on-input-device-done (connection id)
  "Set up the input device ID on CONNECTION, now river has described it."
  (erwm--configure-input-device connection
                                (erwm--find-input-device connection id)))

(defun erwm--on-input-device-removed (connection id)
  "Forget the input device ID on CONNECTION and destroy it, as river asks."
  (remhash id (erwm--connection-input-devices connection))
  (erwm--destroy-object connection id))

(defun erwm--input-device-kind (device)
  "Return the key of DEVICE's type in `erwm-input-config'.
A pointer that can tap is a touchpad, as Mutter and EWM decide
\(tap_finger_count > 0); any other pointer is a mouse."
  (if (eq (erwm--input-device-type device) 'pointer)
      (if (> (or (plist-get (erwm--input-device-facts device) :tap-support)
                 0)
             0)
          'touchpad
        'mouse)
    (erwm--input-device-type device)))

(defun erwm--input-settings (device)
  "Return the settings of DEVICE from `erwm-input-config', a plist.
An entry for its name wins over the entry for its kind, as in EWM."
  (or (cdr (assoc (erwm--input-device-name device) erwm-input-config))
      (alist-get (erwm--input-device-kind device) erwm-input-config)))

(defun erwm--configure-input-device (connection device)
  "Send DEVICE on CONNECTION its settings from `erwm-input-config'.
A setting that is left out goes back to river's default."
  (let ((settings (erwm--input-settings device))
        (id (erwm--input-device-id device)))
    (pcase (erwm--input-device-type device)
      ('keyboard
       (erwm--send connection id 'set-repeat-info
                   (erwm--input-number settings :repeat-rate #'natnump
                                       (car erwm--repeat-default))
                   (erwm--input-number settings :repeat-delay #'natnump
                                       (cdr erwm--repeat-default))))
      ('pointer
       (erwm--send connection id 'set-scroll-factor
                   (erwm--input-number settings :scroll-factor
                                       #'erwm--not-negative-p 1.0))))
    (when (erwm--input-device-libinput device)
      (erwm--configure-libinput connection device settings))))

(defun erwm--not-negative-p (value)
  "Return non-nil when VALUE is a number not below 0."
  (and (numberp value) (>= value 0)))

(defun erwm--input-number (settings property valid default)
  "Return PROPERTY of SETTINGS when VALID says yes, else DEFAULT.
A negative repeat or scroll factor is a fatal error for river
\(river_input_device_v1.error), and the repeat takes whole numbers, so
erwm warns about a bad value and sends DEFAULT."
  (let ((value (plist-get settings property)))
    (cond ((null value) default)
          ((funcall valid value) value)
          (t (display-warning
              'erwm (format "erwm-input-config: %S is not valid for %s"
                            value property))
             default))))

(defun erwm--configure-input-devices (connection)
  "Send every input device on CONNECTION its settings again."
  (maphash (lambda (_id device)
             (erwm--configure-input-device connection device))
           (erwm--connection-input-devices connection)))

;; libinput settings (river-libinput-config-v1.xml).  For each setting
;; river sends what the device supports, its default and its current
;; value, then done, and it sends current and done again after each
;; change.  erwm wants the user's value, else the device's default,
;; and sends a request only when that differs from the current value,
;; so removing a setting from `erwm-input-config' resets it.  river
;; links a libinput device to its input device only for a client that
;; holds that input device (LibinputDevice.zig), so erwm binds input
;; management first.  ropotamo sends raw libinput requests per device
;; type; ashrwm turns tap, natural scroll and dwt on where supported.

(defconst erwm--libinput-settings
  '((:tap tap set-tap ((nil . 0) (t . 1)))
    (:tap-button-map tap-button-map set-tap-button-map ((lrm . 0) (lmr . 1)))
    (:drag drag set-drag ((nil . 0) (t . 1)))
    (:natural-scroll natural-scroll set-natural-scroll ((nil . 0) (t . 1)))
    (:left-handed left-handed set-left-handed ((nil . 0) (t . 1)))
    (:middle-emulation middle-emulation set-middle-emulation
                       ((nil . 0) (t . 1)))
    (:dwt dwt set-dwt ((nil . 0) (t . 1)))
    (:accel-profile accel-profile set-accel-profile ((flat . 1) (adaptive . 2)))
    (:click-method click-method set-click-method
                   ((none . 0) (button-areas . 1) (clickfinger . 2)))
    (:scroll-method scroll-method set-scroll-method
                    ((none . 0) (two-finger . 1) (edge . 2)
                     (on-button-down . 4)))
    (:accel-speed accel-speed set-accel-speed speed))
  "Each libinput setting erwm sends: (PROPERTY FACT REQUEST VALUES).
PROPERTY is its key in `erwm-input-config', FACT names its default and
current events, REQUEST sets it, and VALUES maps each value to its
number in river-libinput-config-v1.xml, or is speed for a number from
-1 to 1 that travels as a double (`erwm--double-bytes').")

(defun erwm--add-libinput-listeners (connection)
  "Listen on CONNECTION to libinput devices and their facts."
  (erwm--add-listener connection 'river-libinput-device-v1 'input-device
                      #'erwm--on-libinput-input-device)
  (erwm--add-listener connection 'river-libinput-device-v1 'done
                      #'erwm--on-libinput-done)
  (erwm--add-listener connection 'river-libinput-device-v1 'removed
                      #'erwm--on-libinput-removed)
  (seq-doseq (entry (plist-get (erwm--interface 'river-libinput-device-v1)
                               :events))
    (when (string-match-p (rx (or "-support" "-default" "-current") eos)
                          (symbol-name (car entry)))
      (let ((event (car entry))
            (key (intern (concat ":" (symbol-name (car entry))))))
        (erwm--add-listener connection 'river-libinput-device-v1 event
                            (lambda (connection id value)
                              (erwm--note-libinput-fact
                               connection id key value))))))
  (dolist (result '(success unsupported invalid))
    (erwm--add-listener connection 'river-libinput-result-v1 result
                        (lambda (connection id)
                          (erwm--on-libinput-result connection id result)))))

(defun erwm--libinput-device (connection id)
  "Return the `erwm--input-device' of the libinput device ID on CONNECTION."
  (gethash id (erwm--connection-libinput-devices connection)))

(defun erwm--on-libinput-input-device (connection id input-device)
  "Link the libinput device ID on CONNECTION to its INPUT-DEVICE."
  (when-let* ((device (erwm--find-input-device connection input-device)))
    (setf (erwm--input-device-libinput device) id)
    (puthash id device (erwm--connection-libinput-devices connection))))

(defun erwm--note-libinput-fact (connection id key value)
  "Note VALUE under KEY for the libinput device ID on CONNECTION."
  (when-let* ((device (erwm--libinput-device connection id)))
    (setf (erwm--input-device-facts device)
          (plist-put (erwm--input-device-facts device) key value))))

(defun erwm--on-libinput-done (connection id)
  "Set up the libinput device ID on CONNECTION, now its facts are in."
  (when-let* ((device (erwm--libinput-device connection id)))
    (erwm--configure-input-device connection device)))

(defun erwm--on-libinput-removed (connection id)
  "Forget the libinput device ID on CONNECTION and destroy it."
  (when-let* ((device (erwm--libinput-device connection id)))
    (setf (erwm--input-device-libinput device) nil))
  (remhash id (erwm--connection-libinput-devices connection))
  (erwm--destroy-object connection id))

(defun erwm--configure-libinput (connection device settings)
  "Send DEVICE on CONNECTION each libinput setting that should change.
SETTINGS is its plist from `erwm-input-config'."
  (let ((facts (erwm--input-device-facts device)))
    (pcase-dolist (`(,property ,fact ,request ,values) erwm--libinput-settings)
      (let* ((current (erwm--libinput-fact facts fact "current" values))
             (default (erwm--libinput-fact facts fact "default" values))
             (wanted (if (eq values 'speed)
                         (erwm--input-number settings property
                                             #'erwm--speed-p default)
                       (erwm--libinput-wanted settings property values
                                              default))))
        (when (and current wanted (/= wanted current))
          (puthash (erwm--send connection (erwm--input-device-libinput device)
                               request (if (eq values 'speed)
                                           (erwm--double-bytes wanted)
                                         wanted))
                   (cons (erwm--input-device-name device) property)
                   (erwm--connection-libinput-results connection)))))))

(defun erwm--libinput-fact (facts fact kind values)
  "Return the KIND value of FACT in FACTS, KIND being default or current.
A speed comes as the bytes of a double (`erwm--bytes-double'); VALUES
is speed then, as in `erwm--libinput-settings'."
  (let ((value (plist-get facts (intern (format ":%s-%s" fact kind)))))
    (if (and value (eq values 'speed))
        (erwm--bytes-double value)
      value)))

(defun erwm--speed-p (value)
  "Return non-nil when VALUE is a pointer speed, a number from -1 to 1."
  (and (numberp value) (<= -1 value 1)))

(defun erwm--double-bytes (value)
  "Return VALUE as the 8 bytes of a little-endian IEEE-754 double.
river-libinput-config-v1.xml sends a double as such an array, native
endian, and erwm runs only on little-endian machines
\(`erwm--connect').  `frexp' gives VALUE = FRACTION * 2^EXPONENT with
FRACTION in [0.5, 1); the double keeps 2 * FRACTION - 1 in 52 bits and
EXPONENT + 1022 in 11.  VALUE is a speed, so it is never so small that
it needs the subnormal form."
  (let* ((value (float value))
         (bits (if (= value 0)
                   0
                 (pcase-let ((`(,fraction . ,exponent) (frexp (abs value))))
                   (logior (ash (+ exponent 1022) 52)
                           (- (truncate (ldexp fraction 53)) (ash 1 52))))))
         (bits (if (< (copysign 1.0 value) 0) (logior bits (ash 1 63)) bits)))
    (apply #'unibyte-string
           (cl-loop for byte below 8
                    collect (logand (ash bits (* -8 byte)) 255)))))

(defun erwm--bytes-double (bytes)
  "Return the little-endian IEEE-754 double in the 8 BYTES.
The reverse of `erwm--double-bytes'."
  (let* ((bits (cl-loop for byte below 8
                        sum (ash (aref bytes byte) (* 8 byte))))
         (exponent (logand (ash bits -52) #x7ff))
         (mantissa (logand bits (1- (ash 1 52))))
         (magnitude (if (= exponent 0)
                        (ldexp (float mantissa) -1074)
                      (ldexp (float (logior mantissa (ash 1 52)))
                             (- exponent 1075)))))
    (if (= 0 (logand bits (ash 1 63))) magnitude (- magnitude))))

(defun erwm--libinput-wanted (settings property values default)
  "Return the number PROPERTY of SETTINGS should have, else DEFAULT.
VALUES maps each allowed value to its number.  A value it lacks warns
and keeps DEFAULT, because an unknown number is a fatal error for
river (river_libinput_device_v1.error)."
  (if (not (plist-member settings property))
      default
    (let ((value (plist-get settings property)))
      (or (alist-get value values)
          (progn (display-warning
                  'erwm (format "erwm-input-config: %S is not valid for %s"
                                value property))
                 default)))))

(defun erwm--on-libinput-result (connection id result)
  "Report RESULT of the libinput request with result object ID.
CONNECTION keeps which device and setting it was for.  river frees the
object after this event, a destructor (delete_id follows)."
  (pcase-let ((`(,name . ,property)
               (gethash id (erwm--connection-libinput-results connection))))
    (remhash id (erwm--connection-libinput-results connection))
    (unless (eq result 'success)
      (message "erwm: %s: %s is %s" name property
               (if (eq result 'unsupported) "not supported" "not valid")))))

;;;; Clipboard

;; The kill ring and the Wayland clipboard stay in sync whatever has
;; the keyboard.  This Emacs reads the clipboard only when it yanks,
;; and only through wl_data_device, which needs focus (pwaylselect.c).
;; river offers data-control, which needs no focus but moves data
;; through file descriptors that erwm's Lisp client cannot pass.  So
;; erwm runs wl-clipboard's helpers: wl-paste --watch reports each new
;; clipboard, and wl-copy sets it.  This is EWM's push model
;; (ewm--handle-selection-changed in ewm.el): every copy lands in the
;; kill ring, which nothing ever empties.  The kill ring holds text,
;; as in Emacs without erwm; `yank-media' takes an image from the live
;; clipboard.  wl-clipboard-rs is best: it marks a password manager's
;; entry sensitive (wl-paste --help).

(defconst erwm--clipboard-script
  "if [ \"$CLIPBOARD_STATE\" = data ]; then base64 -w0; echo
else cat >/dev/null; fi"
  "Shell command wl-paste runs for each new clipboard with text.
It prints the text as one line of base64, so a newline in the text
cannot split it.  A sensitive entry, such as a password, and a
cleared clipboard print nothing.")

(defconst erwm--clipboard-max-bytes (* 20 1024 1024)
  "Largest clipboard text erwm keeps in the kill ring, in bytes.")

(defun erwm--helper-environment ()
  "Return `process-environment' with WAYLAND_DISPLAY set to erwm's display.
The clipboard helpers must talk to the river erwm manages, never to
a compositor the environment names, such as the one around a nested
river.  `erwm--end-session' stops the helpers before it forgets the
connection."
  (cons (concat "WAYLAND_DISPLAY="
                (erwm--connection-display erwm--connection))
        process-environment))

(defvar erwm--clipboard-saved nil
  "(CUT . PASTE): the interprogram functions before erwm took them.")

(defun erwm--start-clipboard ()
  "Start the clipboard sync, unless `erwm-clipboard' is nil.
Without wl-paste and wl-copy it says so, and erwm runs without it."
  (when erwm-clipboard
    (if (not (and (executable-find "wl-paste") (executable-find "wl-copy")))
        (message "erwm: Install wl-clipboard-rs to sync the clipboard")
      (setq erwm--clipboard-saved (cons interprogram-cut-function
                                        interprogram-paste-function)
            interprogram-cut-function #'erwm--clipboard-copy
            interprogram-paste-function #'ignore)
      (let ((process-environment (erwm--helper-environment)))
        (make-process :name "erwm-clipboard" :noquery t
                      :command (list "wl-paste" "--type" "text" "--watch"
                                     "sh" "-c" erwm--clipboard-script)
                      :connection-type 'pipe :coding 'binary
                      :filter #'erwm--clipboard-filter
                      :sentinel #'ignore)))))

(defun erwm--stop-clipboard ()
  "Stop the clipboard sync and give back the interprogram functions."
  (when-let* ((process (get-process "erwm-clipboard")))
    (delete-process process))
  (when erwm--clipboard-saved
    (setq interprogram-cut-function (car erwm--clipboard-saved)
          interprogram-paste-function (cdr erwm--clipboard-saved)
          erwm--clipboard-saved nil)))

(defun erwm--clipboard-filter (process chunk)
  "Add each clipboard entry that PROCESS reports in CHUNK to the kill ring.
A line may come in pieces.  The pieces wait in a process property and
are joined once the newline comes, so a large copy costs time in
proportion to its size: joining at each chunk took 6.6 s for 8 MB."
  (let ((start 0))
    (while-let ((end (string-search "\n" chunk start)))
      (erwm--clipboard-add
       (base64-decode-string
        (apply #'concat (nreverse (cons (substring chunk start end)
                                        (process-get process 'pending))))))
      (process-put process 'pending nil)
      (setq start (1+ end)))
    (when (< start (length chunk))
      (process-put process 'pending (cons (substring chunk start)
                                          (process-get process 'pending))))))

(defun erwm--clipboard-add (data)
  "Put DATA, UTF-8 text from the clipboard, at the front of the kill ring.
Empty text, text larger than `erwm--clipboard-max-bytes' and the
text already at the front are skipped; a kill from a buffer comes
back without its faces, so `equal' compares the text alone.  The
interprogram functions are off meanwhile, so the text does not go
back to the clipboard (EWM's echo guard)."
  (let ((text (decode-coding-string data 'utf-8)))
    (cond ((string-empty-p text))
          ((> (length data) erwm--clipboard-max-bytes)
           (message "erwm: %d bytes of clipboard text stay out of the kill ring"
                    (length data)))
          ((equal text (car kill-ring)))
          (t (let ((interprogram-cut-function nil)
                   (interprogram-paste-function nil))
               (kill-new text))))))

(defun erwm--clipboard-copy (text)
  "Put TEXT, the newest kill, on the Wayland clipboard with wl-copy.
wl-copy uses data-control, so this works whatever has the keyboard;
this Emacs alone could set the clipboard only with focus
\(pwaylselect.c).  The process gets 5 seconds."
  (let* ((process-environment (erwm--helper-environment))
         (process (make-process :name "erwm-copy" :noquery t
                                :command (list "wl-copy")
                                :connection-type 'pipe :coding 'binary
                                :sentinel #'ignore)))
    (process-send-string process (encode-coding-string text 'utf-8))
    (process-send-eof process)
    (run-at-time 5 nil (lambda ()
                         (when (process-live-p process)
                           (delete-process process))))))

;;;; Session setup

;; D-Bus services, such as the screen sharing portal, start with the
;; environment of the session bus and of systemd --user, not with
;; Emacs's.  river sets only WAYLAND_DISPLAY, and DISPLAY with
;; Xwayland, for the program it starts (main.zig).  So erwm names the
;; desktop and gives both its display, as gliver does in code and as
;; rau and ashrwm ask the user to do in river's init.  Without this,
;; xdg-desktop-portal picks no screen sharing backend.  The portal also
;; waits for graphical-session.target (Requisite in its unit file),
;; which erwm starts through a systemd scope.  erwm leaves a graphical
;; session that runs already alone, as niri-session refuses to start a
;; second niri: such a session belongs to another desktop, for example
;; the one around a nested river.

(declare-function dbus-setenv "dbus" (bus variable value))
(declare-function dbus-list-known-names "dbus" (bus))
(declare-function dbus-call-method "dbus"
                  (bus service path interface method &rest args))
(declare-function dbus-get-property "dbus"
                  (bus service path interface property))

(defconst erwm--desktop-names "erwm:river:wlroots"
  "XDG_CURRENT_DESKTOP for an erwm session.
xdg-desktop-portal tries each name in turn to pick its backends, from
erwm-portals.conf on (portals.conf(5)).  xdg-desktop-portal-wlr serves
river and wlroots (the UseIn line of its wlr.portal file).")

(defun erwm--set-up-session (connection)
  "Set up the desktop session for CONNECTION, unless another desktop has it.
Nothing happens when `erwm-session-setup' is nil.  When this Emacs runs
the session already, as after a new start of `erwm-mode', only the
environment goes out again.  The environment goes out before the
session starts, so the services it starts find it, as in mango
\(set_activation_env in its main.c).  A failure warns, and erwm runs
on without it."
  (when erwm-session-setup
    (condition-case error
        (progn
          ;; Without D-Bus support, dbus.el still loads, and
          ;; dbus-call-method signals dbus-error.
          (require 'dbus)
          (let ((owner (erwm--session-owner)))
            (cond ((erwm--unit-active-p (erwm--session-scope))
                   (erwm--export-environment connection))
                  (owner
                   (message "erwm: %s runs this graphical session; erwm \
leaves it alone, with no session setup, file chooser or server" owner))
                  (t (erwm--export-environment connection)
                     (erwm--start-session-scope)
                     (erwm--restart-portal)))))
      (dbus-error
       (display-warning
        'erwm (format "Portals and other D-Bus services may not find \
erwm: %s" (cadr error)))))))

(defun erwm--systemd-p ()
  "Return non-nil when systemd --user is on the session bus."
  (member "org.freedesktop.systemd1" (dbus-list-known-names :session)))

(defun erwm--systemd-call (method &rest arguments)
  "Call METHOD of systemd --user with ARGUMENTS and return its answer."
  (apply #'dbus-call-method :session "org.freedesktop.systemd1"
         "/org/freedesktop/systemd1" "org.freedesktop.systemd1.Manager"
         method arguments))

(defun erwm--unit-active-p (unit)
  "Return non-nil when systemd --user runs UNIT.
graphical-session.target is active while any graphical session runs
\(systemd.special(7))."
  (and (erwm--systemd-p)
       (equal (erwm--unit-property unit "ActiveState") "active")))

(defun erwm--unit-property (unit property)
  "Return PROPERTY of the systemd --user UNIT.
LoadUnit gives a unit's object even when it is not loaded, unlike
GetUnit (org.freedesktop.systemd1(5))."
  (dbus-get-property :session "org.freedesktop.systemd1"
                     (erwm--systemd-call "LoadUnit" unit)
                     "org.freedesktop.systemd1.Unit" property))

(defun erwm--session-owner ()
  "Return what runs the active graphical session, when it is not erwm.
That is the names of the units bound to graphical-session.target, or
\"Another desktop\" when the target is active and names none.  The
scope of an erwm session that ended does not count: apps its Emacs
started keep it alive, and it would keep every later erwm out."
  (when (erwm--unit-active-p "graphical-session.target")
    (let* ((bound (erwm--unit-property "graphical-session.target" "BoundBy"))
           (others (seq-remove (lambda (unit)
                                 (string-match-p
                                  (rx bos "erwm-session-" (+ digit) ".scope" eos)
                                  unit))
                               bound)))
      (cond (others (string-join others ", "))
            ((null bound) "Another desktop")))))

(defun erwm--restart-portal ()
  "Restart xdg-desktop-portal when it runs, so it reads erwm's environment.
A portal started before erwm, for example by an app early in the login
or in a session that ended, keeps the desktop name it started with and
picks its backends by it.  TryRestartUnit leaves a portal that does not
run alone (org.freedesktop.systemd1(5)).  gliver restarts the portals
at start as well (contrib/utils/xdg-desktop.scm)."
  (when (erwm--systemd-p)
    (erwm--systemd-call "TryRestartUnit" "xdg-desktop-portal.service"
                        "replace")))

(defun erwm--session-scope ()
  "Return the name of the systemd scope that holds this Emacs's session."
  (format "erwm-session-%d.scope" (emacs-pid)))

(defun erwm--start-session-scope ()
  "Put this Emacs in a systemd scope that starts graphical-session.target.
The target refuses a direct start, but a unit that binds to it starts
it (systemd.special(7); RefuseManualStart in systemd.unit(5)).  niri
and EWM bind their service to it, mango its own mango-session.target;
erwm needs no unit file, because a transient scope takes the same
dependencies, as systemd-run --scope -p does (owner's tty run,
2026-12-18).  graphical-session-pre.target comes first, as
systemd.special(7) asks.  The session lasts as long as Emacs: the
scope ends when Emacs exits, and the target with it
\(StopWhenUnneeded).  Apps that Emacs starts join the scope.  Without
systemd nothing happens."
  (when (erwm--systemd-p)
    (erwm--systemd-call
     "StartTransientUnit" (erwm--session-scope) "fail"
     `(:array
       (:struct "Description" (:variant "erwm session"))
       (:struct "PIDs" (:variant (:array :uint32 ,(emacs-pid))))
       (:struct "BindsTo" (:variant (:array "graphical-session.target")))
       (:struct "Before" (:variant (:array "graphical-session.target")))
       (:struct "Wants" (:variant (:array "graphical-session-pre.target")))
       (:struct "After" (:variant (:array "graphical-session-pre.target"))))
     '(:array :signature "(sa(sv))"))))

(defun erwm--session-variables (connection)
  "Return the (NAME . VALUE) pairs D-Bus services need for CONNECTION."
  `(("WAYLAND_DISPLAY" . ,(erwm--connection-display connection))
    ("XDG_CURRENT_DESKTOP" . ,(getenv "XDG_CURRENT_DESKTOP"))))

(defun erwm--export-environment (connection)
  "Give D-Bus services the display and desktop of CONNECTION.
XDG_CURRENT_DESKTOP keeps a value the user or the display manager set.
`dbus-setenv' updates the session bus, and systemd --user, when it
runs, gets the same through SetEnvironment, as
dbus-update-activation-environment --systemd does (its man page)."
  (unless (getenv "XDG_CURRENT_DESKTOP")
    (setenv "XDG_CURRENT_DESKTOP" erwm--desktop-names))
  (let ((variables (erwm--session-variables connection)))
    (pcase-dolist (`(,name . ,value) variables)
      (dbus-setenv :session name value))
    (when (erwm--systemd-p)
      (erwm--systemd-call "SetEnvironment"
                          (cons :array
                                (mapcar (pcase-lambda (`(,name . ,value))
                                          (concat name "=" value))
                                        variables))))))

;; The chooser needs the Emacs server; EWM runs Emacs as a daemon
;; (emacs --fg-daemon in its nix/service.nix), erwm starts the server.

(defvar server-process)
(declare-function server-running-p "server" (&optional name))
(declare-function server-start "server" (&optional leave-dead inhibit-prompt))

(defvar erwm--server-started nil
  "Non-nil when erwm started the Emacs server, so it stops it again.")

(defun erwm--erwm-desktop-p ()
  "Return non-nil when this Emacs runs in an erwm desktop.
XDG_CURRENT_DESKTOP names erwm then (`erwm--set-up-session' sets it).
Inside another desktop, as in a nested river, erwm leaves the services
of that desktop alone."
  (member "erwm" (split-string (or (getenv "XDG_CURRENT_DESKTOP") "") ":")))

(defun erwm--start-server ()
  "Start the Emacs server, when `erwm-server' says so.
A server this Emacs runs already is kept.  When another Emacs answers
on the server's name, erwm warns: emacsclient, and so the screen share
chooser, would reach that Emacs."
  (when (and erwm-server (erwm--erwm-desktop-p))
    (require 'server)
    (cond ((process-live-p server-process))
          ((eq (server-running-p) t)
           (display-warning
            'erwm "Another Emacs runs the server; emacsclient and the \
screen share chooser reach that Emacs"))
          (t (server-start)
             (setq erwm--server-started t)))))

(defun erwm--stop-server ()
  "Stop the Emacs server, if erwm started it."
  (when erwm--server-started
    (server-start t)
    (setq erwm--server-started nil)))

;;;; Screen sharing

;; xdg-desktop-portal-wlr asks a chooser program which monitor or
;; window to share.  With chooser_type dmenu it writes one line per
;; choice to the program and reads the chosen line back (OUTPUT
;; CHOOSER in xdg-desktop-portal-wlr(5); wlr_chooser in its
;; chooser.c).  erwm's chooser is Emacs itself, reached through
;; emacsclient, so the choice is a `completing-read' in the minibuffer.
;; The lines travel as base64, so no title can break the shell command.
;; Uses: Session setup.

(defconst erwm-screen-share-command
  "emacsclient --eval \"(erwm-choose-screen-share \\\"$(base64 -w0)\\\")\" \
| tr -d '\"' | base64 -d"
  "The chooser command that makes Emacs pick what to share.
Give it to xdg-desktop-portal-wlr in ~/.config/xdg-desktop-portal-wlr/erwm,
as chooser_cmd= followed by this text on one line, below the lines
[screencast] and chooser_type=dmenu (xdg-desktop-portal-wlr(5)).  The
Emacs server must run.  tr drops the quotes that emacsclient prints
around the answer.  The text has no semicolon, because the parser of
that file (inih) cuts a line there.")

(defun erwm-choose-screen-share (choices)
  "Ask which monitor or window to share, and return the answer.
CHOICES is the base64 of the lines xdg-desktop-portal-wlr offers, and
the answer is the base64 of the chosen line; `erwm-screen-share-command'
sets this up.  RET with no input takes the first line, and
\\[keyboard-quit] declines.  Without a chooser, xdg-desktop-portal-wlr
tries slurp, wmenu, wofi, rofi, bemenu, mew and fuzzel
\(wlr_chooser_default in its chooser.c)."
  (let ((lines (split-string (decode-coding-string
                              (base64-decode-string choices) 'utf-8)
                             "\n" t)))
    (base64-encode-string
     (encode-coding-string
      (completing-read "Share: " lines nil t nil nil (car lines)) 'utf-8)
     t)))

;;;; File chooser

;; Apps ask xdg-desktop-portal for an open or save dialog; with the
;; files in etc/ (README, "File chooser") the portal asks erwm, which
;; owns the D-Bus name of a FileChooser backend and answers with
;; `read-file-name' (org.freedesktop.impl.portal.FileChooser.xml).
;; dbus.el replies when the handler returns, so the prompt runs inside
;; the handler (dbus-handle-event); the portal waits as long as it
;; takes (G_MAXINT in its file-chooser.c), so every way out of the
;; prompt must still reply.  termfilechooser plays the same part with
;; a terminal file manager.  Uses: Session setup.

(declare-function dbus-register-service "dbus" (bus service &rest flags))
(declare-function dbus-unregister-service "dbus" (bus service))
(declare-function dbus-register-method "dbus"
                  (bus service path interface method handler
                       &optional dont-register-service))
(declare-function dbus-byte-array-to-string "dbus" (byte-array &optional _))
(declare-function url-hexify-string "url-util" (string &optional allowed))
(defvar url-path-allowed-chars)

(defconst erwm--file-chooser-service "org.freedesktop.impl.portal.desktop.erwm"
  "The D-Bus name of erwm's FileChooser backend, as in etc/erwm.portal.")

(defvar erwm--file-chooser-depth nil
  "Minibuffer depth of the file prompt that runs now, or nil.
A Close from the portal aborts that prompt (`erwm--file-chooser-close').")

(defun erwm--start-file-chooser ()
  "Answer the portal's file dialogs, when `erwm-file-chooser' says so.
Only in an erwm desktop (XDG_CURRENT_DESKTOP names erwm, as session
setup makes it): elsewhere, as in a nested river, the D-Bus name would
be taken on the other desktop's bus.  A failure warns."
  (when (and erwm-file-chooser (erwm--erwm-desktop-p))
    (condition-case error
        (progn
          (require 'dbus)
          (unless (eq (dbus-register-service
                       :session erwm--file-chooser-service :do-not-queue)
                      :primary-owner)
            (signal 'dbus-error '("another program owns the name")))
          (erwm--register-file-chooser-methods))
      (dbus-error
       (display-warning
        'erwm (format "File dialogs stay with other portals: %s"
                      (cadr error)))))))

(defun erwm--register-file-chooser-methods ()
  "Register the FileChooser methods and Request.Close on the session bus.
Close comes on the path of each request (its handle), so it is
registered for any path.  The portal loads the backend's properties
when it starts (G_DBUS_PROXY_FLAGS_NONE in its file-chooser.c), and
Emacs answers no call it has no handler for, so without GetAll the
portal would wait up to 25 s before its first dialog."
  (pcase-dolist (`(,interface ,method . ,handler)
                 '(("org.freedesktop.impl.portal.FileChooser" "OpenFile"
                    . erwm--file-chooser-open)
                   ("org.freedesktop.impl.portal.FileChooser" "SaveFile"
                    . erwm--file-chooser-save)
                   ("org.freedesktop.impl.portal.FileChooser" "SaveFiles"
                    . erwm--file-chooser-save-files)
                   ("org.freedesktop.DBus.Properties" "GetAll"
                    . erwm--file-chooser-properties)))
    (dbus-register-method :session erwm--file-chooser-service
                          "/org/freedesktop/portal/desktop"
                          interface method handler t))
  (dbus-register-method :session erwm--file-chooser-service nil
                        "org.freedesktop.impl.portal.Request" "Close"
                        #'erwm--file-chooser-close t))

(defun erwm--stop-file-chooser ()
  "Give up the file chooser's D-Bus name and its methods."
  (when (featurep 'dbus)
    (condition-case nil
        (dbus-unregister-service :session erwm--file-chooser-service)
      (dbus-error nil))))

(defun erwm--file-chooser-option (options key)
  "Return the value of KEY in OPTIONS, an a{sv} as dbus.el gives it."
  (car (cadr (assoc key options))))

(defun erwm--file-chooser-path (options key)
  "Return the file name in the ay option KEY of OPTIONS, or nil.
The portal ends such a name with a NUL byte."
  (when-let* ((bytes (erwm--file-chooser-option options key))
              (name (dbus-byte-array-to-string bytes)))
    (if (string-suffix-p "\0" name) (substring name 0 -1) name)))

(defun erwm--file-chooser-prompt (title default)
  "Return the prompt for a dialog with TITLE, else DEFAULT."
  (if (string-empty-p title) default (concat title ": ")))

(defun erwm--file-chooser-answer (read)
  "Return the portal's (response results) for the file names READ gives.
READ is a function that prompts and returns a list of file names.
\\[keyboard-quit] answers 1 (cancelled), an error 2 (failed): the
portal waits for an answer however the prompt ends.  The prompt may
come while another minibuffer is open."
  (condition-case nil
      (let ((enable-recursive-minibuffers t)
            (erwm--file-chooser-depth (1+ (minibuffer-depth))))
        (erwm--file-chooser-success (funcall read)))
    (quit (list :uint32 1 '(:array :signature "{sv}")))
    (error (list :uint32 2 '(:array :signature "{sv}")))))

(defun erwm--file-chooser-success (files)
  "Return the portal's answer for the chosen FILES: their file URIs."
  (require 'url-util)
  (list :uint32 0
        `(:array (:dict-entry
                  "uris"
                  (:variant
                   (:array ,@(mapcar (lambda (file)
                                       (concat "file://"
                                               (url-hexify-string
                                                (expand-file-name file)
                                                url-path-allowed-chars)))
                                     files)))))))

(defun erwm--file-chooser-open (_handle _app-id _parent title options)
  "Ask for the file or folder to open, for the portal's OpenFile.
TITLE and OPTIONS come from the app.  One file is returned even when
several are allowed (multiple): that is valid, and Emacs has no
built-in prompt for several files.  Filters are hints the spec lets
a chooser ignore."
  (let ((folder (erwm--file-chooser-path options "current_folder")))
    (erwm--file-chooser-answer
     (lambda ()
       (list (if (erwm--file-chooser-option options "directory")
                 (read-directory-name (erwm--file-chooser-prompt
                                       title "Open folder: ")
                                      folder nil t)
               (read-file-name (erwm--file-chooser-prompt title "Open: ")
                               folder nil t)))))))

(defun erwm--file-chooser-save (_handle _app-id _parent title options)
  "Ask where to save, for the portal's SaveFile.
TITLE and OPTIONS come from the app.  The prompt starts in the app's
folder with its suggested name (current_name), or at the file it
saves again (current_file)."
  (let* ((file (erwm--file-chooser-path options "current_file"))
         (folder (if file
                     (file-name-directory file)
                   (erwm--file-chooser-path options "current_folder")))
         (name (if file
                   (file-name-nondirectory file)
                 (erwm--file-chooser-option options "current_name"))))
    (erwm--file-chooser-answer
     (lambda ()
       (list (read-file-name (erwm--file-chooser-prompt title "Save as: ")
                             folder nil nil name))))))

(defun erwm--file-chooser-properties (_interface)
  "Answer Properties.GetAll: the backend interface has no properties.
dbus.el takes a list as the reply's arguments, so the one empty a{sv}
goes inside a list."
  '((:array :signature "{sv}")))

(defun erwm--file-chooser-save-files (&rest _)
  "Refuse the portal's SaveFiles (several files to one folder) for now.
Without an answer the app would wait for ever, so it gets 2 (failed)."
  (list :uint32 2 '(:array :signature "{sv}")))

(defun erwm--file-chooser-close ()
  "Answer the portal's Request.Close and end the file prompt that runs.
The reply goes out first (`:ignore', an empty reply); the prompt ends
from a timer, as a quit, so its request answers 1 (cancelled)."
  (run-at-time 0 nil #'erwm--abort-file-prompt erwm--file-chooser-depth)
  :ignore)

(defun erwm--abort-file-prompt (depth)
  "Abort the file prompt at minibuffer DEPTH, if it is the innermost one."
  (when (and depth (= depth (minibuffer-depth)))
    (abort-recursive-edit)))

;;;; Global keys

;; The keys of `erwm-mode-map' and `erwm-emacs-keys' reach Emacs even
;; while an app has the keyboard.  erwm asks river for a key binding
;; for each one (river-xkb-bindings-v1.xml).  river then sends such a
;; key to erwm instead of to the focused window, the Emacs frame
;; included, and erwm hands it to Emacs's command loop.  rau binds its
;; keys the same way (rau-bind-keys in rau.el), and EXWM grabs its
;; global prefix keys from X (exwm-input--grab-global-prefix-keys).
;; Uses: Outputs and frames.

(defconst erwm--modifier-bits '((shift . 1) (control . 4) (meta . 8)
                                (super . 64))
  "River's bit for each modifier this Emacs reads from the keyboard.
The bits are river_seat_v1.modifiers.  This Emacs reads Alt as meta
and Logo as super, and never makes hyper or alt
\(pwayl_keyboard_modifiers in pwaylterm.c).")

(defconst erwm--keysyms
  (append '((?\t . #xff09) (?\r . #xff0d) (?\e . #xff1b) (?\d . #xff08)
            (tab . #xff09) (return . #xff0d) (escape . #xff1b)
            (backspace . #xff08) (delete . #xffff) (pause . #xff13)
            (home . #xff50) (left . #xff51) (up . #xff52) (right . #xff53)
            (down . #xff54) (prior . #xff55) (next . #xff56) (end . #xff57)
            (print . #xff61) (insert . #xff63) (menu . #xff67)
            (iso-lefttab . #xfe20)
            (XF86MonBrightnessUp . #x1008ff02)
            (XF86MonBrightnessDown . #x1008ff03)
            (XF86AudioLowerVolume . #x1008ff11) (XF86AudioMute . #x1008ff12)
            (XF86AudioRaiseVolume . #x1008ff13) (XF86AudioPlay . #x1008ff14)
            (XF86AudioStop . #x1008ff15) (XF86AudioPrev . #x1008ff16)
            (XF86AudioNext . #x1008ff17) (XF86AudioMicMute . #x1008ffb2))
          (cl-loop for number from 1 to 35
                   collect (cons (intern (format "f%d" number))
                                 (+ #xffbd number))))
  "The keysym of each key that is not a plain character in Emacs.
TAB, RET, ESC and DEL are control characters in Emacs, but keys of
their own on the keyboard.  The symbols are the names this Emacs gives
the keys: lispy_function_keys in keyboard.c, and the xkb name for a
vendor key such as XF86AudioMute (modify_event_symbol in keyboard.c).
The values come from xkbcommon-keysyms.h.  rau keeps a table of the
same kind (rau--xkb-keysym-alist in rau.el).")

(defun erwm--add-key-listeners (connection)
  "Listen on CONNECTION to the keys river sends to erwm."
  (erwm--add-listener connection 'river-xkb-binding-v1 'pressed
                      #'erwm--on-key-pressed))

(defun erwm--global-keys ()
  "Return the first event of each key in `erwm-emacs-keys' and the map.
The map is `erwm-mode-map'.  Each event comes once, because river may
send one press to two bindings of the same key
\(river_xkb_binding_v1).  Emacs keeps a Meta key of a keymap under the
ESC prefix (`meta-prefix-char'), so erwm makes those Meta keys again,
as ewm--mode-map-entries in EWM does.  A key bound to nil is left out:
`keymap-unset' leaves such an entry behind."
  (let ((events (mapcar (lambda (key) (aref (key-parse key) 0))
                        (reverse erwm-emacs-keys))))
    (map-keymap
     (lambda (event binding)
       (if (and (eq event meta-prefix-char) (keymapp binding))
           (map-keymap (lambda (event binding)
                         (when binding
                           (push (event-apply-modifier event 'meta 27 "M-")
                                 events)))
                       binding)
         (when binding
           (push event events))))
     erwm-mode-map)
    (delete-dups (nreverse events))))

(defun erwm--river-key (event)
  "Return (KEYSYM . MODIFIERS) that river matches for the Emacs key EVENT.
Return nil when river has no such key, as for a mouse event.
`event-modifiers' comes first: it parses a symbol EVENT, which
`event-basic-type' needs.  river matches both the keysym of the bare
key and the one its modifiers make, so a key typed with Shift, such
as an upper case letter or an exclamation mark, works as Emacs writes
it (match in river/XkbBinding.zig).  rau--key-to-xkb in rau.el does
this job for `kbd' strings."
  (let* ((modifiers (event-modifiers event))
         (character (and (integerp event) (logand event (1- ?\A-\0))))
         (named (and character (assq character erwm--keysyms)))
         (keysym (erwm--keysym (if named character
                                 (event-basic-type event))))
         (mask (erwm--modifier-mask (if named
                                        (remq 'control modifiers)
                                      modifiers))))
    (and keysym mask (cons keysym mask))))

(defun erwm--keysym (key)
  "Return the keysym of KEY, a key without modifiers, or nil.
A Latin-1 character is its own keysym, and any other character is its
code point plus #x1000000 (xkbcommon-keysyms.h), as in
rau--utf32-to-keysym of rau.el.  xkbcommon also has older keysyms for
some characters, such as Cyrillic_a for U+0430; a keyboard layout that
uses one of those does not match."
  (or (alist-get key erwm--keysyms)
      (and (characterp key)
           (if (or (<= #x20 key #x7e) (<= #xa0 key #xff))
               key
             (+ key #x1000000)))))

(defun erwm--modifier-mask (modifiers)
  "Return river's modifier mask for the Emacs MODIFIERS, or nil.
Return nil when one of them has no river bit."
  (cl-loop for modifier in modifiers
           for bit = (alist-get modifier erwm--modifier-bits)
           unless bit return nil
           sum bit))

(defun erwm--bind-keys (connection seat)
  "Ask river on CONNECTION for a binding of each global key on SEAT.
A key that river cannot send gives a warning; it then works only
while Emacs has the keyboard.  `erwm--manage-keys' enables the new
bindings, because enable is window management state."
  (dolist (event (erwm--global-keys))
    (let ((key (erwm--river-key event)))
      (if (not key)
          (display-warning
           'erwm (format "%s works only while Emacs has the keyboard: \
river has no key for it"
                         (key-description (vector event))))
        (let ((id (erwm--send connection
                              (erwm--connection-xkb-bindings connection)
                              'get-xkb-binding seat (car key) (cdr key))))
          (puthash id (cons seat event) (erwm--connection-keys connection))
          (push id (erwm--connection-new-keys connection)))))))

(defun erwm--unbind-keys (connection seat)
  "Destroy the key bindings of SEAT on CONNECTION, which river removed.
river has made them inert.  They are erwm's ids, so river answers each
destroy with delete_id, and `erwm--on-delete-id' frees the id."
  (let ((keys (erwm--connection-keys connection)))
    (maphash (lambda (id key)
               (when (eq (car key) seat)
                 (remhash id keys)
                 (erwm--send connection id 'destroy)))
             keys)))

(defun erwm--manage-keys (connection)
  "Enable the key bindings on CONNECTION that are not enabled yet.
A binding whose seat went away before this manage sequence is gone
from the table, and erwm destroyed it already.  A binding that the key
state keeps off (`erwm--follow-key-state') is enabled later, when the
state changes."
  (erwm--follow-key-state connection)
  (let ((keys (erwm--connection-keys connection))
        (state (erwm--connection-key-state connection)))
    (dolist (id (erwm--connection-new-keys connection))
      (when-let* ((key (gethash id keys))
                  ((erwm--key-enabled-p state (cdr key))))
        (erwm--send connection id 'enable)))
    (setf (erwm--connection-new-keys connection) nil)))

(defun erwm--key-state (connection)
  "Return the key state of CONNECTION: locked, passthrough or nil.
Locked turns every binding off.  Passthrough turns the keys of
`erwm-emacs-keys' off, because the focused app takes them
\(`erwm--passthrough-p')."
  (cond ((erwm--connection-locked connection) 'locked)
        ((erwm--passthrough-p (erwm--focus-target connection)) 'passthrough)))

(defun erwm--passthrough-p (window)
  "Return non-nil when the river WINDOW gets the keys of `erwm-emacs-keys'.
It does when the user toggled that (`erwm-passthrough-toggle'), or
while it is fullscreen and `erwm-fullscreen-passthrough' is set.  EXWM
releases the keyboard of a fullscreen app the same way
\(exwm-layout-fullscreen-release-keyboard in exwm-layout.el); unlike
EXWM, erwm keeps no mode for it, because fullscreen decides."
  (and window
       (or (erwm--window-passthrough window)
           (erwm--fullscreen-passthrough-p window))))

(defun erwm--fullscreen-passthrough-p (window)
  "Return non-nil when WINDOW is fullscreen now and gets the keys."
  (and erwm-fullscreen-passthrough
       (erwm--window-fullscreen-output window)))

(defun erwm--prefix-key-p (event)
  "Return non-nil when EVENT is a key of `erwm-emacs-keys' only.
A key that `erwm-mode-map' binds too stays on in passthrough."
  (and (member event (mapcar (lambda (key) (aref (key-parse key) 0))
                             erwm-emacs-keys))
       (not (lookup-key erwm-mode-map (vector event)))))

(defun erwm--key-enabled-p (state event)
  "Return non-nil when the binding of EVENT is on in the key STATE."
  (pcase state
    ('locked nil)
    ('passthrough (not (erwm--prefix-key-p event)))
    (_ t)))

(defun erwm--follow-key-state (connection)
  "Turn key bindings on CONNECTION off or on as the key state asks.
While locked, river still matches bindings, and a match eats the key
\(matchXkbBinding in river/Seat.zig), so the lock screen would lose
erwm's keys.  rau only ignores such presses (rau-be.el); erwm
disables the bindings, and none stays on (owner's choice for v1).  In
passthrough only the keys of `erwm-emacs-keys' go off, so the app gets
them.  enable and disable are window management state
\(river_xkb_binding_v1)."
  (let ((old (erwm--connection-key-state connection))
        (new (erwm--key-state connection)))
    (unless (eq old new)
      (maphash (lambda (id key)
                 (let ((was (erwm--key-enabled-p old (cdr key)))
                       (now (erwm--key-enabled-p new (cdr key))))
                   (unless (or (eq was now)
                               (memq id (erwm--connection-new-keys connection)))
                     (erwm--send connection id (if now 'enable 'disable)))))
               (erwm--connection-keys connection))
      (setf (erwm--connection-key-state connection) new))))

(defun erwm--on-session-locked (connection _manager)
  "Note on CONNECTION that river locked the session.
river shows and focuses the lock screen itself (river/LockManager.zig);
erwm only turns its keys off in the manage sequence that follows."
  (setf (erwm--connection-locked connection) t))

(defun erwm--on-session-unlocked (connection _manager)
  "Note on CONNECTION that river unlocked the session.
river clears focus then, so erwm sends its focus target again; rau
restores focus too (rau-be.el)."
  (setf (erwm--connection-locked connection) nil
        (erwm--connection-focused connection) nil))

(defun erwm--on-key-pressed (connection id)
  "Hand the key of binding ID on CONNECTION to Emacs's command loop.
The key goes to the end of `unread-command-events' with t, so Emacs
records it as typed: Info node `(elisp)Event Input Misc'.  EXWM
does the same (exwm-input--unread-event).  The Emacs frame then holds
the keyboard until the key's command ends, so the rest of a key
sequence that starts with a prefix key reaches Emacs too.  river
waits for the manage sequence after the press before it sends more
keys (river_xkb_binding_v1.pressed), and that sequence gives the frame
focus (`erwm--manage-focus')."
  (let ((event (cdr (gethash id (erwm--connection-keys connection)))))
    (setq unread-command-events
          (append unread-command-events (list (cons t event))))
    (setf (erwm--connection-keyboard-held connection) t)))

(defun erwm--release-keyboard ()
  "Give the keyboard back once the command of a global key has ended.
`post-command-hook' runs this after each command.  The key's work
goes on while a key waits in `unread-command-events', while a prefix
argument waits for its command, inside a recursive edit, such as the
minibuffer, and while a transient keymap waits for its next key, as a
transient menu or `repeat-mode' sets up: `set-transient-map' and
transient.el push it on `overriding-terminal-local-map' and pop it
before the command that leaves.  A manage sequence then moves focus,
only when it changes.  rau gives focus back on the same conditions
\(rau--recover-focus-after-binding-pressed in rau.el); erwm adds the
prefix argument and the transient keymap."
  (when-let* ((connection erwm--connection)
              ((erwm--connection-keyboard-held connection))
              ((not (or unread-command-events prefix-arg
                        overriding-terminal-local-map
                        (> (recursion-depth) 0)))))
    (setf (erwm--connection-keyboard-held connection) nil)
    (unless (eq (erwm--focus-target connection)
                (erwm--connection-focused connection))
      (erwm--send connection (erwm--connection-manager connection)
                  'manage-dirty))))

;;;; Moving and resizing floats

;; A float moves while the user drags it with a button of
;; `erwm-floating-move-events', Super and the left button by default,
;; and grows or shrinks from the corner nearest to the pointer with a
;; button of `erwm-floating-resize-events'.  river does the dragging: erwm binds
;; the buttons on each seat (get_pointer_binding), starts a pointer
;; operation on a press over a float (op_start_pointer), and changes
;; the float's box by the total motion river reports (op_delta) until
;; the button is up (river-window-management-v1.xml).  rau moves and
;; resizes its floats the same way (rau--floating-on-move-start and
;; rau--floating-on-resize-start in rau-be.el), and EXWM's options are
;; exwm-input-move-event and exwm-input-resize-event.  Pointer
;; bindings live in the key binding table, so they are enabled, turned
;; off while locked and destroyed with their seat as keys are.
;; Uses: Global keys.

(defconst erwm--buttons '((mouse-1 . #x110) (mouse-2 . #x112)
                          (mouse-3 . #x111))
  "The Linux button code of each Emacs mouse button.
This Emacs numbers left, middle and right 1, 2 and 3 (pwaylterm.c);
the codes are BTN_LEFT, BTN_MIDDLE and BTN_RIGHT of
input-event-codes.h.")

(defun erwm--add-pointer-listeners (connection)
  "Listen on CONNECTION to the pointer and its operations."
  (erwm--add-listener connection 'river-seat-v1 'pointer-enter
                      #'erwm--on-pointer-enter)
  (erwm--add-listener connection 'river-seat-v1 'pointer-leave
                      #'erwm--on-pointer-leave)
  (erwm--add-listener connection 'river-seat-v1 'pointer-position
                      #'erwm--on-pointer-position)
  (erwm--add-listener connection 'river-pointer-binding-v1 'pressed
                      #'erwm--on-pointer-pressed)
  (erwm--add-listener connection 'river-seat-v1 'op-delta
                      #'erwm--on-op-delta)
  (erwm--add-listener connection 'river-seat-v1 'op-release
                      #'erwm--on-op-release)
  (erwm--add-listener connection 'river-seat-v1 'wl-seat
                      #'erwm--on-wl-seat)
  (erwm--add-listener connection 'wl-seat 'capabilities
                      #'erwm--on-seat-capabilities))

(defun erwm--river-button (event)
  "Return (BUTTON . MODIFIERS) that river matches for the mouse EVENT.
EVENT is a symbol such as M-s-down-mouse-1.  Return nil when river
has no such button or modifier.  `event-modifiers' comes first, as in
`erwm--river-key': it parses EVENT, which `event-basic-type' needs."
  (let* ((mask (erwm--modifier-mask (remq 'down (event-modifiers event))))
         (button (alist-get (event-basic-type event) erwm--buttons)))
    (and button mask (cons button mask))))

(defun erwm--bind-pointer (connection seat)
  "Ask river on CONNECTION to bind each move and resize button on SEAT.
A button that river cannot bind gives a warning."
  (dolist (event (append erwm-floating-move-events
                         erwm-floating-resize-events))
    (let ((button (erwm--river-button event)))
      (if (not button)
          (display-warning
           'erwm (format "%s cannot move or resize floats: river has no \
such button" event))
        (let ((id (erwm--send connection seat 'get-pointer-binding
                              (car button) (cdr button))))
          (puthash id (cons seat event) (erwm--connection-keys connection))
          (push id (erwm--connection-new-keys connection)))))))

(defun erwm--on-pointer-enter (connection seat window)
  "Note on CONNECTION that SEAT's pointer is over WINDOW.
With `focus-follows-mouse', select the Emacs window of an app that the
pointer enters, as EXWM does (exwm-input--on-EnterNotify).  Emacs
frames and the windows in them follow the pointer by themselves
\(`mouse-autoselect-window'; pwayl_mouse_position in pwaylterm.c),
because Emacs sees the pointer there; it never sees it over an app.
While Emacs needs the keys (`erwm--emacs-has-keyboard-p') hover waits,
so it cannot end a prompt.  Unlike a click (`erwm--on-window-interaction'),
hover does not take the keys back from a launcher."
  (puthash seat window (erwm--connection-pointer-windows connection))
  (when (and focus-follows-mouse
             (not (erwm--emacs-has-keyboard-p connection)))
    (let ((frame (erwm--window-frame (erwm--find-window connection window))))
      (if (and frame (frame-live-p frame))
          (erwm--select-frame-under-pointer frame)
        (erwm--select-app-window connection window)))))

(defun erwm--select-frame-under-pointer (frame)
  "Select the selected window of FRAME, which the pointer entered.
Emacs autoselects a window only when the pointer moves into another
window than the last it saw (select-window events in the C code), and
it sees no pointer over an app.  So back from an app, as a float, onto
the window the pointer left, nothing selected it.  A move on to another
window of FRAME autoselects as usual."
  (unless (eq frame (selected-frame))
    (select-window (frame-selected-window frame))))

(defun erwm--on-pointer-leave (connection seat)
  "Note on CONNECTION that SEAT's pointer is over no window."
  (remhash seat (erwm--connection-pointer-windows connection)))

(defun erwm--on-pointer-position (connection seat x y)
  "Note on CONNECTION that SEAT's pointer is at X and Y.
river sends this in a manage sequence whenever the pointer moved
\(pointer_position, since version 2)."
  (puthash seat (cons x y) (erwm--connection-pointer-positions connection)))

(defun erwm--window-float (window)
  "Return the floating frame of WINDOW, or nil.
WINDOW is a frame's own river window or an app shown in a frame."
  (let ((frame (or (erwm--window-frame window)
                   (when-let* ((emacs-window (erwm--app-emacs-window window)))
                     (window-frame emacs-window)))))
    (and (frame-live-p frame) (frame-parameter frame 'erwm-floating)
         frame)))

(defun erwm--on-pointer-pressed (connection id)
  "Begin to move or resize the float under the pointer of binding ID.
ID is on CONNECTION; its event says which (`erwm-floating-resize-events').
A press over a tile does nothing.  The operation starts in the manage
sequence that follows (`erwm--manage-operation'), because
op_start_pointer is window management state."
  (pcase-let* ((`(,seat . ,event) (gethash id (erwm--connection-keys
                                               connection)))
               (window (erwm--find-window
                        connection
                        (gethash seat (erwm--connection-pointer-windows
                                       connection))))
               (frame (and window (erwm--window-float window))))
    (when (and frame (not (erwm--connection-operation connection)))
      (setf (erwm--connection-operation connection)
            (list seat frame (frame-parameter frame 'erwm-floating) 'start
                  (if (memq event erwm-floating-resize-events)
                      'resize
                    'move))))))

(defun erwm--nearest-corner (box position)
  "Return (LEFT . TOP), the corner of BOX nearest to POSITION.
LEFT and TOP are non-nil for the left and top edges.  Without a
POSITION it is the bottom right corner, as in rau."
  (pcase-let ((`(,x ,y ,width ,height) box))
    (if position
        (cons (< (car position) (+ x (/ width 2)))
              (< (cdr position) (+ y (/ height 2))))
      (cons nil nil))))

(defun erwm--dragged-box (box kind dx dy)
  "Return BOX moved by DX and DY, or resized from a corner.
KIND is move, or the (LEFT . TOP) corner that a resize drags; the
opposite corner stays.  A size stays at least 1: river refuses a
negative one, and 0 lets the app pick its own (propose_dimensions)."
  (pcase-let ((`(,x ,y ,width ,height) box))
    (if (eq kind 'move)
        (list (+ x dx) (+ y dy) width height)
      (let ((new-width (max 1 (if (car kind) (- width dx) (+ width dx))))
            (new-height (max 1 (if (cdr kind) (- height dy) (+ height dy)))))
        (list (if (car kind) (- (+ x width) new-width) x)
              (if (cdr kind) (- (+ y height) new-height) y)
              new-width new-height)))))

(defun erwm--on-op-delta (connection seat dx dy)
  "Drag the float of SEAT's pointer operation on CONNECTION by DX and DY.
They are the motion since the operation started, so the box changes
from what it was then (`erwm--dragged-box').  The manage sequence
that follows places the frame (`erwm--place-floating-frame'), and its
app follows."
  (pcase (erwm--connection-operation connection)
    (`(,(pred (eq seat)) ,frame ,box ,_ ,kind)
     (when (frame-live-p frame)
       (set-frame-parameter frame 'erwm-floating
                            (erwm--dragged-box box kind dx dy))))))

(defun erwm--on-op-release (connection seat)
  "End SEAT's pointer operation on CONNECTION once its buttons are up.
river sends motion until erwm ends the operation in a manage sequence
\(op_end)."
  (when (eq seat (car (erwm--connection-operation connection)))
    (setf (nth 3 (erwm--connection-operation connection)) 'end)))

(defun erwm--manage-operation (connection)
  "Start or end the pointer operation on CONNECTION, as the pointer asked.
A resize drags the corner nearest to the pointer, found here because
the press may come before the pointer's position in the same batch of
events."
  (pcase (erwm--connection-operation connection)
    (`(,seat ,_ ,box start ,kind)
     (erwm--send connection seat 'op-start-pointer)
     (setf (nth 3 (erwm--connection-operation connection)) 'running)
     (when (eq kind 'resize)
       (setf (nth 4 (erwm--connection-operation connection))
             (erwm--nearest-corner
              box (gethash seat (erwm--connection-pointer-positions
                                 connection)))))
     (erwm--set-cursor connection seat
                       (erwm--drag-cursor
                        (nth 4 (erwm--connection-operation connection)))))
    (`(,seat ,_ ,_ end ,_)
     (erwm--send connection seat 'op-end)
     (erwm--set-cursor connection seat 'default)
     (setf (erwm--connection-operation connection) nil))))

;;;; Cursor shapes

;; A drag shows a grab or resize cursor through wp_cursor_shape_v1,
;; which needs the wl_seat of each river seat; the insertion code
;; binds the same wl_seat (`erwm--start-insertion').  Uses: Moving and
;; resizing floats.  Used by: Inserting text.

(defconst erwm--cursor-shapes '((default . 1) (grabbing . 17)
                                (ne-resize . 20) (nw-resize . 21)
                                (se-resize . 23) (sw-resize . 24))
  "The wp_cursor_shape_device_v1 number of each cursor shape erwm uses.")

(defun erwm--drag-cursor (kind)
  "Return the cursor shape for a drag of KIND.
KIND is move, or the (LEFT . TOP) corner a resize drags."
  (pcase kind
    ('move 'grabbing)
    ('(t . t) 'nw-resize)
    ('(nil . t) 'ne-resize)
    ('(t . nil) 'sw-resize)
    (_ 'se-resize)))

(defun erwm--on-wl-seat (connection seat name)
  "Bind the wl_seat global NAME of SEAT on CONNECTION.
Only when river offers cursor shapes or an input method: erwm needs
the wl_seat for its cursor and for `erwm--start-insertion' alone."
  (when (or (erwm--connection-cursor-manager connection)
            (erwm--connection-input-method-manager connection))
    (puthash (erwm--bind-name connection name) seat
             (erwm--connection-wl-seats connection))))

(defun erwm--on-seat-capabilities (connection wl-seat capabilities)
  "Make a cursor shape device once WL-SEAT on CONNECTION has a pointer.
A pointer is bit 1 of CAPABILITIES (wl_seat.capability); asking for
one without it is a protocol error."
  (let ((seat (gethash wl-seat (erwm--connection-wl-seats connection)))
        (cursors (erwm--connection-cursors connection)))
    (when (and seat (erwm--connection-cursor-manager connection)
               (/= 0 (logand capabilities 1))
               (not (gethash seat cursors)))
      (puthash seat (erwm--send connection
                                (erwm--connection-cursor-manager connection)
                                'get-pointer
                                (erwm--send connection wl-seat 'get-pointer))
               cursors))))

(defun erwm--set-cursor (connection seat shape)
  "Show the cursor SHAPE on SEAT of CONNECTION while no app has the pointer.
river shows the window manager's cursor then, as during a drag, and
keeps the last one it set, so erwm sets default again after a drag.
river ignores the serial the window manager sends (river_seat_v1)."
  (when-let* ((device (gethash seat (erwm--connection-cursors connection))))
    (erwm--send connection device 'set-shape 0
                (alist-get shape erwm--cursor-shapes))))

(defun erwm--forget-cursor (connection seat)
  "Destroy the cursor shape device of the removed SEAT on CONNECTION.
river answers with delete_id, as for key bindings.  The wl_seat and
its wl_pointer stay: their global is gone, so they are inert, and
their release needs a wl_seat version erwm does not check."
  (when-let* ((device (gethash seat (erwm--connection-cursors connection))))
    (erwm--send connection device 'destroy)
    (remhash seat (erwm--connection-cursors connection)))
  (let ((wl-seats (erwm--connection-wl-seats connection)))
    (maphash (lambda (wl-seat river-seat)
               (when (eq river-seat seat)
                 (remhash wl-seat wl-seats)))
             wl-seats)))

;;;; Inserting text

;; `erwm-insert-text' puts text into the focused app's text field the
;; way an input method such as fcitx5 does, through river's relay
;; between input methods and text inputs (river/InputRelay.zig).  No
;; key events are sent, so no key reaches an Emacs binding or an app
;; shortcut, and the clipboard stays as it is.  erwm makes the input
;; method for one insertion and destroys it after: river tells apps
;; about text input only while an input method exists
;; (InputRelay.focus), so the rest of the time nothing changes for
;; them, and fcitx5 or ibus can take the one slot.  EWM inserts as the
;; compositor and sends the whole text in one commit_string
;; (text_input.rs, commit_active); erwm cuts it into pieces, because
;; a Wayland message holds at most 4000 bytes of text
;; (input-method-unstable-v2.xml), and libwayland ends the connection
;; of an app that gets a longer one.  `erwm-read-text-field' reads
;; the field the same way, from the surrounding text river passes on,
;; which the app limits to 4000 bytes.  Uses: Wayland wire format,
;; Window management, Moving and resizing floats (the wl_seat).

(cl-defstruct (erwm--insertion (:constructor erwm--insertion-create)
                               (:copier nil))
  "Text on its way into the text field of the focused app, or a read."
  (text nil :documentation "The text to insert.")
  (field nil :documentation "The field whose text TEXT replaces, or nil.")
  (done-function nil :documentation "Called with nil or the problem.")
  (read-function nil
                 :documentation "Called with the field, for a read only.")
  (surrounding nil :documentation "(TEXT CURSOR ANCHOR), bytes, from river.")
  (content-type nil :documentation "(HINT . PURPOSE) from river.")
  (input-method nil :documentation "Id of its zwp_input_method_v2, once made.")
  (done-count 0 :documentation "Number of done events: a commit's serial.")
  (active nil :documentation "Non-nil while river says a text field is active.")
  (timer nil :documentation "Timer that gives up when no text field takes it."))

(defconst erwm--insert-seconds 2
  "Seconds erwm waits for a text field to take inserted text.")

(defconst erwm--commit-bytes 4000
  "Most bytes of text in one commit_string (input-method-unstable-v2.xml).")

(defun erwm-insert-text (text &optional field done-function)
  "Insert TEXT into the text field of the app that has the keyboard.
The app gets TEXT as text from an input method, not as keys or a
paste: no key reaches Emacs or the app's shortcuts, and the clipboard
stays as it is.  TEXT goes in once an app has the keyboard, so a
command run from the minibuffer or from a global key works too.
With FIELD, from `erwm-read-text-field', TEXT replaces the selected
text of FIELD, or all of FIELD's text when nothing was selected; erwm
does so only while the field still shows the same text.  This
returns at once.  DONE-FUNCTION, when non-nil, is called later with
nil when TEXT went in, or with the problem.  When no text field takes
TEXT within `erwm--insert-seconds', or another input method holds the
keyboard, erwm also says so in the echo area.  The app must support
text-input-v3; X11 apps cannot."
  (interactive "sInsert text: ")
  (when (string-search "\0" text)
    (error "erwm: Text with a null character cannot be inserted"))
  (erwm--start-text-input
   (erwm--insertion-create :text text :field field
                           :done-function done-function)))

(defun erwm-read-text-field (function)
  "Call FUNCTION with the text field of the app that has the keyboard.
FUNCTION gets a plist: :text is the text around the cursor, up to
4000 bytes, as much as the app sends, or nil when it sends none;
:cursor and :anchor are character positions in it, equal when
nothing is selected; :password is non-nil for a password field
\(text-input-unstable-v3.xml, content_hint and content_purpose).
Give the plist to `erwm-insert-text' to replace the text.  As there,
this returns at once, and a problem shows in the echo area."
  (erwm--start-text-input (erwm--insertion-create :read-function function)))

(defun erwm--start-text-input (insertion)
  "Make INSERTION wait for an app's text field on the running connection."
  (let ((connection (or erwm--connection (user-error "erwm: Not running"))))
    (cond ((not (erwm--connection-input-method-manager connection))
           (user-error "erwm: The compositor offers no input method"))
          ((erwm--connection-insertion connection)
           (user-error "erwm: The previous text is still on its way")))
    (setf (erwm--insertion-timer insertion)
          (run-at-time erwm--insert-seconds nil
                       #'erwm--give-up-insertion connection)
          (erwm--connection-insertion connection) insertion)
    (erwm--send connection (erwm--connection-manager connection)
                'manage-dirty)))

(defun erwm--app-focused-p (connection)
  "Return non-nil when an app, not an Emacs frame, has the keys on CONNECTION."
  (when-let* ((window (erwm--connection-focused connection)))
    (and (erwm--window-buffer window)
         (not (erwm--connection-locked connection))
         (not (erwm--connection-layer-exclusive connection)))))

(defun erwm--start-insertion (connection)
  "Make the input method for the waiting insertion on CONNECTION.
Only once an app has the keyboard: river applies focus when the manage
sequence ends (manageFinish in river/Seat.zig), before this render
sequence, and gives a new input method the focused window's text
input (InputRelay.newInputMethod).  Made while Emacs has the keyboard,
it would get Emacs's text input instead."
  (when-let* ((insertion (erwm--connection-insertion connection))
              ((not (erwm--insertion-input-method insertion)))
              ((erwm--app-focused-p connection))
              (wl-seat (cl-loop for wl-seat being the hash-keys
                                of (erwm--connection-wl-seats connection)
                                return wl-seat)))
    (setf (erwm--insertion-input-method insertion)
          (erwm--send connection
                      (erwm--connection-input-method-manager connection)
                      'get-input-method wl-seat))))

(defun erwm--add-insertion-listeners (connection)
  "Listen on CONNECTION to the input method of an insertion."
  (erwm--add-listener connection 'zwp-input-method-v2 'activate
                      #'erwm--on-input-method-activate)
  (erwm--add-listener connection 'zwp-input-method-v2 'deactivate
                      #'erwm--on-input-method-deactivate)
  (erwm--add-listener connection 'zwp-input-method-v2 'surrounding-text
                      #'erwm--on-input-method-surrounding-text)
  (erwm--add-listener connection 'zwp-input-method-v2 'content-type
                      #'erwm--on-input-method-content-type)
  (erwm--add-listener connection 'zwp-input-method-v2 'done
                      #'erwm--on-input-method-done)
  (erwm--add-listener connection 'zwp-input-method-v2 'unavailable
                      #'erwm--on-input-method-unavailable))

(defun erwm--insertion-of (connection input-method)
  "Return the insertion on CONNECTION that INPUT-METHOD serves, or nil.
Events can still come for the input method of an ended insertion."
  (let ((insertion (erwm--connection-insertion connection)))
    (and insertion
         (eql (erwm--insertion-input-method insertion) input-method)
         insertion)))

(defun erwm--on-input-method-activate (connection input-method)
  "Note that a text field is active for INPUT-METHOD on CONNECTION.
Like all input method state, it counts from the next done event
\(zwp_input_method_v2.activate)."
  (when-let* ((insertion (erwm--insertion-of connection input-method)))
    (setf (erwm--insertion-active insertion) t)))

(defun erwm--on-input-method-deactivate (connection input-method)
  "Note that no text field is active for INPUT-METHOD on CONNECTION."
  (when-let* ((insertion (erwm--insertion-of connection input-method)))
    (setf (erwm--insertion-active insertion) nil)))

(defun erwm--on-input-method-surrounding-text (connection input-method
                                                           text cursor anchor)
  "Keep the field's TEXT, CURSOR and ANCHOR for INPUT-METHOD on CONNECTION."
  (when-let* ((insertion (erwm--insertion-of connection input-method)))
    (setf (erwm--insertion-surrounding insertion) (list text cursor anchor))))

(defun erwm--on-input-method-content-type (connection input-method
                                                      hint purpose)
  "Keep the field's content HINT and PURPOSE for INPUT-METHOD on CONNECTION."
  (when-let* ((insertion (erwm--insertion-of connection input-method)))
    (setf (erwm--insertion-content-type insertion) (cons hint purpose))))

(defun erwm--on-input-method-done (connection input-method)
  "Act once a done event of INPUT-METHOD shows an active field.
CONNECTION holds the insertion, which reads the field or puts its
text in.  A commit's serial is the number of done events so far
\(zwp_input_method_v2.commit).  When Emacs has taken the keyboard
meanwhile, the active field may be Emacs's, so erwm gives up."
  (when-let* ((insertion (erwm--insertion-of connection input-method)))
    (cl-incf (erwm--insertion-done-count insertion))
    (when (erwm--insertion-active insertion)
      (let ((field (erwm--current-field insertion))
            (read-function (erwm--insertion-read-function insertion)))
        (cond ((not (erwm--app-focused-p connection))
               (erwm--end-insertion
                connection "erwm: Emacs took the keyboard; nothing done"))
              (read-function
               (erwm--end-insertion connection nil)
               (funcall read-function field))
              ((and (erwm--insertion-field insertion)
                    (not (equal field (erwm--insertion-field insertion))))
               (erwm--end-insertion
                connection "erwm: The text field changed; nothing replaced"))
              (t (erwm--commit-text connection insertion)
                 (erwm--end-insertion connection nil)))))))

(defun erwm--current-field (insertion)
  "Return the field river last described for INSERTION, as a plist.
river sends byte offsets (zwp_input_method_v2.surrounding_text); the
plist has character positions, as Lisp counts.  A field is a password
when its purpose is password or pin, or its hint asks to hide or not
to store the text (text-input-unstable-v3.xml)."
  (pcase-let ((`(,text ,cursor ,anchor) (erwm--insertion-surrounding insertion))
              (`(,hint . ,purpose) (erwm--insertion-content-type insertion)))
    (list :text text
          :cursor (and text (erwm--byte-to-char text cursor))
          :anchor (and text (erwm--byte-to-char text anchor))
          :password (and (or (memq purpose '(8 9))
                             (and hint (/= 0 (logand hint #xc0))))
                         t))))

(defun erwm--byte-to-char (text bytes)
  "Return the character position in TEXT that is BYTES bytes of UTF-8 in."
  (length (decode-coding-string
           (substring (encode-coding-string text 'utf-8) 0 bytes) 'utf-8)))

(defun erwm--on-input-method-unavailable (connection input-method)
  "Give up the insertion of INPUT-METHOD on CONNECTION.
river allows one input method per seat (InputRelay.newInputMethod)."
  (when (erwm--insertion-of connection input-method)
    (erwm--end-insertion
     connection "erwm: Another input method, such as fcitx5, is running")))

(defun erwm--give-up-insertion (connection)
  "Give up the insertion on CONNECTION: no text field took it in time."
  (when (and (eq connection erwm--connection)
             (erwm--connection-insertion connection))
    (erwm--end-insertion connection "erwm: No text field is active")))

(defun erwm--commit-text (connection insertion)
  "Send the text of INSERTION on CONNECTION, one commit for each piece.
When INSERTION replaces a field without a selection, the first commit
also deletes the field's text around the cursor.  A selection is left
to the app: a commit takes its place as typed text does."
  (let ((input-method (erwm--insertion-input-method insertion))
        (field (erwm--insertion-field insertion)))
    (when (and (plist-get field :text)
               (eql (plist-get field :cursor) (plist-get field :anchor)))
      (let ((text (plist-get field :text))
            (cursor (plist-get field :cursor)))
        (erwm--send connection input-method 'delete-surrounding-text
                    (string-bytes (substring text 0 cursor))
                    (string-bytes (substring text cursor)))))
    (dolist (piece (or (erwm--split-utf-8 (erwm--insertion-text insertion)
                                          erwm--commit-bytes)
                       (list "")))
      (erwm--send connection input-method 'commit-string piece)
      (erwm--send connection input-method 'commit
                  (erwm--insertion-done-count insertion)))))

(defun erwm--split-utf-8 (text bytes)
  "Return TEXT cut into pieces of at most BYTES bytes of UTF-8.
No piece splits a character.  `string-bytes' is the UTF-8 size of
Unicode text, and more for raw bytes, so a piece is never too long."
  (let ((pieces nil)
        (start 0))
    (while (< start (length text))
      (let* ((end (min (length text) (+ start bytes)))
             (excess (- (string-bytes (substring text start end)) bytes)))
        (while (> excess 0)
          (setq end (- end (max 1 (/ excess 4)))
                excess (- (string-bytes (substring text start end)) bytes)))
        (push (substring text start end) pieces)
        (setq start end)))
    (nreverse pieces)))

(defun erwm--end-insertion (connection problem)
  "Destroy the input method of the insertion on CONNECTION and forget it.
Say PROBLEM in the echo area when it is non-nil, and give it to the
insertion's done function."
  (let ((insertion (erwm--connection-insertion connection)))
    (cancel-timer (erwm--insertion-timer insertion))
    (when-let* ((input-method (erwm--insertion-input-method insertion)))
      (erwm--send connection input-method 'destroy))
    (setf (erwm--connection-insertion connection) nil)
    (when problem
      (message "%s" problem))
    (when-let* ((done-function (erwm--insertion-done-function insertion)))
      (funcall done-function problem))))

(defun erwm--app-changed (beg end _length)
  "Take the text inserted between BEG and END out of an app buffer.
It goes to the app later, once, whatever the number of inserts in the
command (`erwm--send-app-text'), and the buffer shows its placeholder
again, as after a delete.  This never signals an error: Emacs clears
a change hook that does (reset_var_on_error in insdel.c), and Emacs
runs it with change hooks off, so the buffer work here starts no
second call."
  (let ((text (buffer-substring-no-properties beg end)))
    (erase-buffer)
    (insert erwm--app-placeholder)
    (goto-char (min beg (point-max)))
    (unless (string-empty-p text)
      (unless erwm--app-pending
        (run-at-time 0 nil #'erwm--send-app-text (current-buffer)))
      (setq erwm--app-pending (concat erwm--app-pending text)))))

(defun erwm--send-app-text (buffer)
  "Insert the text waiting in the app BUFFER into the app.
The app takes it only when it has the keyboard, which follows the
selected window (`erwm--focus-target'), so BUFFER must show there:
`erwm-insert-text' goes to the focused app, never to a chosen one."
  (when (buffer-live-p buffer)
    (let ((text (buffer-local-value 'erwm--app-pending buffer)))
      (with-current-buffer buffer
        (setq erwm--app-pending nil))
      (unless (eq buffer (window-buffer (selected-window)))
        (user-error "erwm: Select the app's window to insert into it"))
      (erwm-insert-text text))))

;;;; Ending the session

;; river runs its init program once and never watches it
;; (river/main.zig), so a killed Emacs would leave river running with no
;; window manager.  `kill-emacs' therefore ends the river session too,
;; with river_window_manager_v1.exit_session, which river asks window
;; managers to use only when the user asks to exit.  `restart-emacs'
;; re-executes Emacs with the same arguments (files.el), so river and
;; the apps stay and erwm-mode starts again.  Uses: Window management.

(defvar erwm--restarting nil
  "Non-nil while `restart-emacs' shuts this Emacs down.")

(defun erwm--note-restart (function &optional arg restart)
  "Call FUNCTION, `save-buffers-kill-emacs', with ARG and RESTART.
`kill-emacs-hook' cannot see RESTART, so bind it for the hook."
  (let ((erwm--restarting restart))
    (funcall function arg restart)))

(defun erwm--confirm-exit ()
  "Ask before Emacs exits and ends the river session with every app.
A `kill-emacs-query-functions' function, which `save-buffers-kill-emacs'
runs, so \\[save-buffers-kill-terminal] asks too.  EXWM asks the same
through `confirm-kill-emacs' (exwm--confirm-kill-emacs); erwm leaves
that user option alone.  A restart keeps the session, so it asks
nothing."
  (or erwm--restarting
      (not erwm--connection)
      (yes-or-no-p "End the river session and close every app? ")))

(defun erwm--exit-session ()
  "End the river session, unless Emacs restarts; a `kill-emacs-hook' function.
The round trip lets river see the request before this Emacs exits;
river closing the connection first is the expected answer."
  (when (and erwm--connection (not erwm--restarting))
    (erwm--send erwm--connection
                (erwm--connection-manager erwm--connection) 'exit-session)
    (condition-case nil
        (erwm--roundtrip erwm--connection erwm--answer-seconds)
      (error nil))))

;;;; Commands

;; The user starts erwm with `erwm-mode', as EWM's ewm-mode did; loading
;; erwm changes nothing.  The mode's hook is the place to start
;; background programs with the session.  Uses: Window management.

(defconst erwm--floating-frame-parameters
  '((minibuffer . nil) (unsplittable . t) (tab-bar-lines . 0)
    (menu-bar-lines . 0) (tool-bar-lines . 0) (internal-border-width . 0)
    (left-fringe . 0) (right-fringe . 0) (vertical-scroll-bars . nil)
    (horizontal-scroll-bars . nil) (right-divider-width . 0)
    (bottom-divider-width . 0))
  "Frame parameters that make a floating frame no larger than its app.
With no bars, borders, fringes or scroll bars, the body of the
frame's window fills the frame, so the app covers it all and only the
app shows (owner's choice: a floating frame looks like the app).")

(defconst erwm--floating-window-parameters
  '((mode-line-format . none) (header-line-format . none)
    (tab-line-format . none))
  "Window parameters that hide every line around a floating app.
The value none hides a line whatever the buffer asks for
\(window_wants_mode_line in window.c).  EXWM hides the mode line of a
float whose app has no decorations the same way
\(exwm-floating--set-floating).")

;;;###autoload
(defun erwm-display-buffer-floating (buffer alist)
  "Show BUFFER in a new floating frame; a `display-buffer' action.
ALIST may give erwm-size, the (WIDTH . HEIGHT) of the app, and
erwm-position, the (X . Y) of the frame on its output, both in river's
logical pixels.  Without them the app gets half the output, centered.
The frame floats over the output of the selected frame, above the
tiles.  Return nil when erwm does not run.

The frame has no minibuffer and cannot be split, and it shows nothing
around its window: no bars, fringes or mode line
\(`erwm--floating-frame-parameters', `erwm--floating-window-parameters'),
so a floating app looks like the app alone.  Its window is dedicated
to BUFFER, so the frame goes away with BUFFER, as when the app closes.
Burying BUFFER, as `quit-window' and `bury-buffer' do, deletes the
frame too.  By default they would iconify it
\(`frame-auto-hide-function', called from window.el), but erwm
ignores the minimize request that follows, so the frame would stay on
screen.  EXWM makes its floating frames the same way
\(exwm-floating--set-floating).  `display-buffer-pop-up-frame' does
the work, so other looks come from `pop-up-frame-alist' and a
pop-up-frame-parameters entry, as for any frame that pops up; erwm's
own parameters win over theirs, and so do its window parameters over
those that ALIST asks for.  EWM binds `pop-up-frame-function'
the same way (ewm-display-buffer-floating)."
  (when-let* ((connection erwm--connection)
              (output (erwm--current-output connection)))
    (let* ((token (erwm--next-frame-token))
           (pop-up-frame-function
            (lambda () (make-frame (erwm--floating-parameters token))))
           (window (display-buffer-pop-up-frame
                    buffer
                    `((window-parameters
                       ,@(alist-get 'window-parameters alist)
                       ,@erwm--floating-window-parameters)
                      ,@alist (dedicated . t))))
           (frame (and window (window-frame window))))
      (when frame
        (puthash token (cons frame nil)
                 (erwm--connection-frame-tokens connection))
        (set-frame-parameter frame 'auto-hide-function
                             (lambda () (delete-frame frame)))
        (set-frame-parameter frame 'erwm-floating
                             (erwm--floating-box
                              output (alist-get 'erwm-size alist)
                              (alist-get 'erwm-position alist)
                              (erwm--frame-decoration frame))))
      window)))

;;;###autoload
(defun erwm-fullscreen-toggle ()
  "Make the selected window fullscreen, or end that.
For an app, fullscreen belongs to its buffer: the app covers the
output whenever a window shows its buffer, and leaving that buffer or
tab hides it until it shows again (owner's D6 choice).  For any other
buffer, the frame zooms: only the selected window stays, and the frame
covers the output; this is frame state.  Run again in a zoomed frame,
it brings the frame's windows back.  river's own fullscreen puts
either above panels and floats, as niri does."
  (interactive)
  (unless erwm--connection
    (user-error "erwm: Not running"))
  (cond ((frame-parameter nil 'erwm-zoom)
         (erwm--unzoom (selected-frame)))
        (erwm--app
         (setf (erwm--window-fullscreen erwm--app)
               (not (erwm--window-fullscreen erwm--app))))
        ((frame-parameter nil 'erwm-floating)
         (user-error "erwm: A floating frame cannot zoom"))
        (t
         (erwm--zoom (selected-frame))))
  (erwm--send erwm--connection (erwm--connection-manager erwm--connection)
              'manage-dirty))

(defun erwm--zoom (frame)
  "Keep the window layout of FRAME, and show only its selected window.
The layout lives in the frame parameter erwm-zoom; `erwm--unzoom'
brings it back.  An app shown in a zoomed frame is fullscreen too
\(`erwm--manage-placement'), because river shows only the top
fullscreen window of an output."
  (set-frame-parameter frame 'erwm-zoom (current-window-configuration frame))
  (delete-other-windows (frame-selected-window frame)))

(defun erwm--unzoom (frame)
  "Bring back the window layout FRAME had before its zoom."
  (let ((layout (frame-parameter frame 'erwm-zoom)))
    (set-frame-parameter frame 'erwm-zoom nil)
    (set-window-configuration layout)))

;;;###autoload
(defun erwm-passthrough-toggle ()
  "Pass the keys of `erwm-emacs-keys' to the app of this buffer, or end that.
The keys of `erwm-mode-map' still reach Emacs, so bind this command
there.  EXWM toggles its char-mode the same way
\(exwm-input-toggle-keyboard).  A fullscreen app already gets the keys
while `erwm-fullscreen-passthrough' is set, and this then fails, so the
state never changes without a sign."
  (interactive)
  (unless erwm--connection
    (user-error "erwm: Not running"))
  (unless erwm--app
    (user-error "erwm: Not an app buffer"))
  (when (erwm--fullscreen-passthrough-p erwm--app)
    (user-error "erwm: A fullscreen app gets the keys already"))
  (cl-callf not (erwm--window-passthrough erwm--app))
  (message "erwm: Passthrough %s"
           (if (erwm--window-passthrough erwm--app) "on" "off"))
  (erwm--send erwm--connection (erwm--connection-manager erwm--connection)
              'manage-dirty))

;;;###autoload
(defun erwm-floating-toggle ()
  "Float the buffer of the selected window, or tile it again.
A tiled buffer leaves its windows and floats; an app keeps the size it
had.  A floating buffer goes to the selected window of the frame under
it, and its floating frame goes away.  EXWM toggles in the same two
directions (exwm-floating-toggle-floating).  Unlike EXWM, tiling uses
`switch-to-buffer', not `display-buffer', so a `display-buffer-alist'
rule that floats the app cannot float it again at once."
  (interactive)
  (unless erwm--connection
    (user-error "erwm: Not running"))
  (if (frame-parameter nil 'erwm-floating)
      (erwm--tile-buffer (current-buffer))
    (erwm--float-buffer (current-buffer))))

(defun erwm--float-buffer (buffer)
  "Take BUFFER out of its windows and show it in a floating frame.
It floats at the size it had when it last floated (owner's choice).
The first time, an app floats at the size it has now, and any other
buffer gets the default size of `erwm-display-buffer-floating'."
  (let* ((app (buffer-local-value 'erwm--app buffer))
         (box (and app (erwm--window-box app)))
         (size (or (buffer-local-value 'erwm--floating-size buffer)
                   (and box (cons (nth 2 box) (nth 3 box))))))
    (replace-buffer-in-windows buffer)
    (unless (erwm-display-buffer-floating
             buffer (and size `((erwm-size . ,size))))
      (switch-to-buffer buffer)
      (user-error "erwm: No output to float on"))))

(defun erwm--tile-buffer (buffer)
  "Show BUFFER in the frame under its floating frame, and delete the float.
The float's frame is the selected one.  BUFFER keeps the float's size
for the next time it floats."
  (let* ((float (selected-frame))
         (box (frame-parameter float 'erwm-floating))
         (frame (or (erwm--frame-under erwm--connection box)
                    (user-error "erwm: No output frame to tile on"))))
    (with-current-buffer buffer
      (setq erwm--floating-size (cons (nth 2 box) (nth 3 box))))
    (select-window (frame-selected-window frame))
    (switch-to-buffer buffer)
    (delete-frame float)))

(defun erwm--frame-under (connection box)
  "Return the frame an output of CONNECTION shows under the middle of BOX.
BOX is (X Y WIDTH HEIGHT); see `erwm--output-under'."
  (let ((output (erwm--output-under connection box)))
    (and output (erwm--window-frame (erwm--output-window output)))))

(defun erwm--output-under (connection box)
  "Return the output of CONNECTION under the middle of BOX.
BOX is (X Y WIDTH HEIGHT).  Only outputs that show a frame count.
When none holds that point, return the first one that shows a frame."
  (let ((x (+ (nth 0 box) (/ (nth 2 box) 2)))
        (y (+ (nth 1 box) (/ (nth 3 box) 2)))
        (first nil))
    (or (cl-loop for output being the hash-values
                 of (erwm--connection-outputs connection)
                 when (erwm--output-window output)
                 do (setq first (or first output))
                 and when (and (<= (erwm--output-x output) x)
                               (< x (+ (erwm--output-x output)
                                       (erwm--output-width output)))
                               (<= (erwm--output-y output) y)
                               (< y (+ (erwm--output-y output)
                                       (erwm--output-height output))))
                 return output)
        first)))

;;;###autoload
(cl-defun erwm-app-match (&key app-id title)
  "Return a `display-buffer-alist' condition for the app APP-ID with TITLE.
APP-ID and TITLE are exact strings; one left out matches any.  The
condition holds only for app buffers.  It compares what the app told
river, not the buffer name, so a title that contains \" - \" cannot
confuse it.  The title is the one the app has when the condition is
checked, for a new app the one it opens with.  `buffer-match-p'
takes such a predicate as a condition.  EWM has a builder of the same
shape that takes regexps (ewm-surface-match)."
  (cl-check-type app-id (or null string))
  (cl-check-type title (or null string))
  (lambda (buffer-or-name &rest _)
    (when-let* ((app (buffer-local-value 'erwm--app
                                         (get-buffer buffer-or-name))))
      (and (or (null app-id) (equal app-id (erwm--window-app-id app)))
           (or (null title) (equal title (erwm--window-title app)))))))

(defun erwm--floating-parameters (token)
  "Return the parameters of a new floating frame with the title TOKEN.
They are erwm's own, then those of `pop-up-frame-alist' that erwm does
not set.  The frame keeps the first of two equal parameters but
reports the last (gui_display_get_arg in frame.c, pwaylfns.c), so
erwm leaves no two."
  (let ((own `((title . ,token) (erwm-made . t)
               ,@erwm--floating-frame-parameters)))
    (append own (cl-remove-if (lambda (parameter)
                                (assq (car-safe parameter) own))
                              pop-up-frame-alist))))

;;;###autoload
(define-minor-mode erwm-mode
  "Make Emacs the window manager of the river compositor it runs in.
River must be running and WAYLAND_DISPLAY must name its socket.  When
river refuses, or when the connection is lost later, the mode turns
itself off with a message that says why.  Turning it on while erwm
runs changes nothing."
  :global t
  :group 'erwm
  :keymap erwm-mode-map
  (if erwm-mode
      (unless erwm--connection
        (condition-case error
            (erwm--start)
          (error (setq erwm-mode nil)
                 (signal (car error) (cdr error)))))
    (when erwm--connection
      (erwm--stop erwm--connection))))

(provide 'erwm)
;;; erwm.el ends here
