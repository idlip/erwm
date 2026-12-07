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

(provide 'erwm)
;;; erwm.el ends here
