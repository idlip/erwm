;;; erwm-test.el --- Tests for erwm -*- lexical-binding: t; -*-

;;; Commentary:

;; Run with: just test

;;; Code:

(require 'ert)
(require 'erwm)
(require 'erwm-protocol)
;; Loaded before any test stubs its functions: a first load inside a
;; stub would put the real ones back and reach the owner's bus.
(require 'dbus)

;; Tests run inside the owner's session: the clipboard helpers would
;; talk to its real compositor, so the sync is off for every test, and
;; clipboard tests stub the helpers.  The environment export would
;; point the owner's D-Bus services at a test socket, so it is off too,
;; and so is the file chooser, which would own a name on that bus, and
;; the server, whose socket would clash with the owner's Emacs.
(setq erwm-clipboard nil
      erwm-session-setup nil
      erwm-file-chooser nil
      erwm-server nil)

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
                  nil t nil "-Q" "--batch"
                  "-L" (file-name-directory erwm-test--source)
                  "--eval" (format "%S" form))
    (buffer-string)))

(defun erwm-test--object-bound-p (connection interface)
  "Return non-nil when CONNECTION holds an object of INTERFACE."
  (cl-loop for object-interface being the hash-values
           of (erwm--connection-objects connection)
           thereis (eq object-interface interface)))

(ert-deftest erwm-test-load-adds-no-hooks-or-advice ()
  "Loading erwm leaves the hooks and the advice of the session as they were."
  (should
   (equal "t"
          (erwm-test--fresh-emacs-output
           `(let* ((hooks '(kill-emacs-hook kill-emacs-query-functions
                            post-command-hook
                            window-state-change-functions
                            after-make-frame-functions
                            delete-frame-functions
                            kill-buffer-query-functions))
                   (snapshot (lambda ()
                               (list (mapcar #'symbol-value hooks)
                                     (advice--p (symbol-function
                                                 'save-buffers-kill-emacs)))))
                   (before (funcall snapshot)))
              (load ,erwm-test--source nil t)
              (princ (equal before (funcall snapshot))))))))

(ert-deftest erwm-test-default-keys ()
  "Every default key of `erwm-mode-map' is a key river can bind, and
runs a command, also one from erwm-utils before that file loads."
  (map-keymap
   (lambda (event command)
     (should (erwm--river-key event))
     (should (commandp command t)))
   erwm-mode-map)
  (should (eq (keymap-lookup erwm-mode-map "s-d") #'erwm-utils-launch))
  (should (eq (keymap-lookup erwm-mode-map "s-1") #'tab-bar-select-tab))
  (should (equal "t"
                 (erwm-test--fresh-emacs-output
                  `(progn (load ,erwm-test--source nil t)
                          (princ (and (commandp 'erwm-utils-launch)
                                      (not (featurep 'erwm-utils))
                                      t)))))))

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
                  (push (cl-list* id opcode (erwm--decode-arguments
                                             bytes index signature))
                        messages)))))
    (list (nreverse messages) rest)))

(ert-deftest erwm-test-decode-hand-written-message ()
  "Decoding the hand-written message gives its arguments."
  (should (equal (erwm-test--decode-all erwm-test--message
                                        erwm-test--signature)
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

(ert-deftest erwm-test-encode-refuses-long-message ()
  "A message longer than libwayland accepts signals an error."
  (should (= (length (erwm--encode-message 3 0 '(string)
                                           (list (make-string 4083 ?a))))
             4096))
  (should-error (erwm--encode-message 3 0 '(string)
                                      (list (make-string 4084 ?a)))))

(ert-deftest erwm-test-read-messages-keeps-incomplete-rest ()
  "Complete messages are read and a cut message is returned as the rest."
  (let ((bytes (concat erwm-test--message erwm-test--message
                       (substring erwm-test--message 0 12))))
    (should (equal (erwm-test--decode-all bytes erwm-test--signature)
                   (list '((7 2 -2 42 9 nil "firefox" nil)
                           (7 2 -2 42 9 nil "firefox" nil))
                         (substring erwm-test--message 0 12))))))

(ert-deftest erwm-test-typed-new-id ()
  "A new id with an interface is a plain 32-bit id on the wire."
  (let ((bytes (unibyte-string 1 0 0 0  0 0 12 0  5 0 0 0)))
    (should (equal (erwm--encode-message 1 0 '((new-id wl-callback)) '(5))
                   bytes))
    (should (equal (erwm-test--decode-all bytes '((new-id wl-callback)))
                   '(((1 0 5)) "")))))

(ert-deftest erwm-test-fixed-and-array ()
  "A fixed is a signed 24.8 number and an array is padded raw bytes."
  (let ((bytes (unibyte-string 4 0 0 0  1 0 28 0
                               #x80 #xfe #xff #xff
                               5 0 0 0  1 2 3 4 5 0 0 0
                               #x40 2 0 0))
        (signature '(fixed array fixed)))
    (should (equal (erwm--encode-message 4 1 signature
                                         (list -1.5 (unibyte-string 1 2 3 4 5)
                                               2.25))
                   bytes))
    (should (equal (erwm-test--decode-all bytes signature)
                   (list (list (list 4 1 -1.5 (unibyte-string 1 2 3 4 5) 2.25))
                         "")))))

;;; Protocol table

(defun erwm-test--table-message (interface kind opcode)
  "Return message OPCODE of INTERFACE in the table.
KIND is :requests or :events."
  (aref (plist-get (alist-get interface erwm--protocol-interfaces) kind)
        opcode))

(ert-deftest erwm-test-protocol-table-matches-xml ()
  "The table holds versions and signatures as the XML gives them."
  ;; wayland.xml:141-147: bind has a new_id with no interface.
  (should (equal (erwm-test--table-message 'wl-registry :requests 0)
                 '(bind uint string uint new-id)))
  ;; river-window-management-v1.xml:37 and :275, the seventh event.
  (should (equal (plist-get (alist-get 'river-window-manager-v1
                                       erwm--protocol-interfaces)
                            :version)
                 7))
  (should (equal (erwm-test--table-message 'river-window-manager-v1 :events 6)
                 '(window (new-id river-window-v1)))))

(ert-deftest erwm-test-bad-input-signals-error ()
  "A message size below the header and an unknown type signal errors."
  (dolist (bad-call
           (list (lambda () (erwm--read-messages
                             (unibyte-string 1 0 0 0  0 0 4 0) #'ignore))
                 (lambda () (erwm--encode-message 1 0 '(fd) '(3)))
                 (lambda () (erwm--decode-arguments erwm-test--message 8
                                                    '(fd)))
                 (lambda () (erwm--encode-message 1 0 '(int uint) '(1)))))
    (let ((condition (should-error (funcall bad-call))))
      (should (eq (car condition) 'error))
      (should (string-prefix-p "erwm: " (cadr condition))))))

;;; Connection

(defun erwm-test--wait (predicate)
  "Read process output until PREDICATE returns non-nil.
Give up with an error after 2 seconds."
  (with-timeout (2 (error "Timed out waiting for %S" predicate))
    (while (not (funcall predicate))
      (accept-process-output nil 0.05))))

(defun erwm-test--with-fake-compositor (body &optional respond)
  "Call BODY with a connection to a fake compositor.
BODY gets the connection and the compositor side of the socket.
RESPOND is as in `erwm-test--with-fake-server'."
  (erwm-test--with-fake-server
   respond
   (lambda (socket compositor)
     (let ((connection (erwm--connect socket)))
       (erwm-test--wait compositor)
       (unwind-protect (funcall body connection (funcall compositor))
         (erwm--disconnect connection))))))

(defun erwm-test--with-fake-server (respond body)
  "Run a fake compositor and call BODY with its socket file.
BODY also gets a function that returns the compositor side of the
newest client connection, once there is one.  That process keeps the
bytes it receives in its property `received'.  RESPOND, when non-nil,
is called with that process, the object id, the opcode, the bytes and
the argument index of each complete request, so it can answer."
  (let* ((directory (make-temp-file "erwm-test-" t))
         (socket (expand-file-name "wayland-test" directory))
         (compositor nil)
         (server (make-network-process
                  :name "erwm-test-compositor" :server t :family 'local
                  :service socket :coding 'binary :noquery t
                  :log (lambda (_server process _message)
                         (setq compositor process))
                  :filter (lambda (process chunk)
                            (erwm-test--compositor-filter process chunk
                                                          respond)))))
    (unwind-protect (funcall body socket (lambda () compositor))
      (when compositor (delete-process compositor))
      (delete-process server)
      (delete-directory directory t))))

(defun erwm-test--compositor-filter (process chunk respond)
  "Keep CHUNK in the `received' property of PROCESS.
Call RESPOND, when non-nil, on each complete request."
  (process-put process 'received (concat (process-get process 'received)
                                         chunk))
  (when respond
    (process-put process 'pending
                 (erwm--read-messages
                  (concat (process-get process 'pending) chunk)
                  (lambda (id opcode bytes index)
                    (funcall respond process id opcode bytes index))))))

(defun erwm-test--send-event (process object interface event &rest arguments)
  "Send EVENT of INTERFACE with ARGUMENTS for OBJECT from PROCESS.
The opcode and the argument types come from the protocol table."
  (let* ((events (plist-get (erwm--interface interface) :events))
         (opcode (cl-position event events :key #'car)))
    (process-send-string process
                         (erwm--encode-message object opcode
                                               (cdr (aref events opcode))
                                               arguments))))

(defun erwm-test--requests (compositor)
  "Return (OBJECT OPCODE) for each request COMPOSITOR has received."
  (let ((requests nil))
    (erwm--read-messages (or (process-get compositor 'received) "")
                         (lambda (id opcode _bytes _index)
                           (push (list id opcode) requests)))
    (nreverse requests)))

(defun erwm-test--fake-river (&optional mode)
  "Return a RESPOND function that answers like river.
It answers sync, offers river_window_manager_v1,
river_xkb_bindings_v1, river_layer_shell_v1, zwlr_output_manager_v1
wp_cursor_shape_manager_v1, river_input_manager_v1 and
river_libinput_config_v1, and answers stop with finished.  MODE `unavailable' answers bind with unavailable, as river
does when another window manager runs; MODE `no-manager' offers no
global at all."
  (let ((objects (list (cons 1 'wl-display))))
    (lambda (process id opcode bytes index)
      (let* ((interface (alist-get id objects))
             (request (aref (plist-get (erwm--interface interface)
                                       :requests)
                            opcode))
             (arguments (erwm--decode-arguments bytes index (cdr request))))
        (pcase (car request)
          ('sync
           (erwm-test--send-event process (car arguments) 'wl-callback 'done 0)
           (erwm-test--send-event process 1 'wl-display 'delete-id
                                  (car arguments)))
          ('get-registry
           (push (cons (car arguments) 'wl-registry) objects)
           (unless (eq mode 'no-manager)
             (erwm-test--send-event process (car arguments) 'wl-registry
                                    'global 7 "river_window_manager_v1" 6)
             (erwm-test--send-event process (car arguments) 'wl-registry
                                    'global 8 "river_xkb_bindings_v1" 3)
             (erwm-test--send-event process (car arguments) 'wl-registry
                                    'global 9 "river_layer_shell_v1" 1)
             (erwm-test--send-event process (car arguments) 'wl-registry
                                    'global 10 "zwlr_output_manager_v1" 4)
             (erwm-test--send-event process (car arguments) 'wl-registry
                                    'global 11 "wp_cursor_shape_manager_v1"
                                    2)
             (erwm-test--send-event process (car arguments) 'wl-registry
                                    'global 12 "river_input_manager_v1" 2)
             (erwm-test--send-event process (car arguments) 'wl-registry
                                    'global 13 "river_libinput_config_v1" 2)))
          ('bind
           (push (cons (nth 3 arguments) (erwm--wire-symbol (nth 1 arguments)))
                 objects)
           (when (and (eq mode 'unavailable)
                      (equal (nth 1 arguments) "river_window_manager_v1"))
             (erwm-test--send-event process (nth 3 arguments)
                                    'river-window-manager-v1 'unavailable)))
          ('stop
           (erwm-test--send-event process id 'river-window-manager-v1
                                  'finished)))))))

(defun erwm-test--received (compositor size)
  "Return the first SIZE bytes erwm sent to COMPOSITOR."
  (erwm-test--wait (lambda ()
                     (>= (length (process-get compositor 'received)) size)))
  (substring (process-get compositor 'received) 0 size))

(ert-deftest erwm-test-connect-asks-for-registry ()
  "Connecting sends get_registry, which makes the registry as id 2."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (should (equal (erwm--connection-registry connection) 2))
     (should (eq (erwm--object-interface connection 2) 'wl-registry))
     (should (equal (erwm-test--received compositor 12)
                    (unibyte-string 1 0 0 0  1 0 12 0  2 0 0 0))))))

(ert-deftest erwm-test-bind-and-server-made-object ()
  "Bind takes its interface from a string; an event can make an object."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (let ((calls nil))
       (should (equal (erwm--send connection 2 'bind
                                  7 "river_window_manager_v1" 6)
                      3))
       (should (equal (substring (erwm-test--received compositor 60) 12)
                      (concat (unibyte-string 2 0 0 0  0 0 48 0  7 0 0 0
                                              24 0 0 0)
                              "river_window_manager_v1"
                              (unibyte-string 0  6 0 0 0  3 0 0 0))))
       (erwm--add-listener connection 'river-window-manager-v1 'window
                           (lambda (_connection id window)
                             (push (list id window) calls)))
       (process-send-string compositor (unibyte-string 3 0 0 0  6 0 12 0
                                                       0 0 0 #xff))
       (erwm-test--wait (lambda () calls))
       (should (equal calls '((3 #xff000000))))
       (should (eq (erwm--object-interface connection #xff000000)
                   'river-window-v1))))))

(ert-deftest erwm-test-receive-joins-split-event ()
  "An event cut across two chunks is handled once, when complete."
  (let ((connection (erwm--connection-create))
        (calls nil))
    (puthash 1 'wl-display (erwm--connection-objects connection))
    (erwm--add-listener connection 'wl-display 'delete-id
                        (lambda (_connection _id deleted)
                          (push deleted calls)))
    (erwm--receive connection (unibyte-string 1 0 0 0  1))
    (should-not calls)
    (erwm--receive connection (unibyte-string 0 12 0  9 0 0 0))
    (should (equal calls '(9)))
    (should (equal (erwm--connection-pending connection) ""))))

(ert-deftest erwm-test-delete-id-frees-id ()
  "An id the compositor deletes is forgotten and handed out again."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (should (equal (erwm--send connection 1 'sync) 3))
     (process-send-string compositor (unibyte-string 1 0 0 0  1 0 12 0
                                                     3 0 0 0))
     (erwm-test--wait
      (lambda () (null (gethash 3 (erwm--connection-objects connection)))))
     (should (equal (erwm--send connection 1 'sync) 3)))))

(ert-deftest erwm-test-send-checks-arguments ()
  "A bad request signals an error and takes no object id.
The compositor refuses a new id that skips one, so a failed request
must leave the next id unchanged."
  (erwm-test--with-fake-compositor
   (lambda (connection _compositor)
     (dolist (bad-call
              (list (lambda () (erwm--send connection 1 'no-such-request))
                    (lambda () (erwm--send connection 1 'sync 42))
                    (lambda () (erwm--send connection 2 'bind 7 "wl_seat"))))
       (should (string-prefix-p "erwm: "
                                (cadr (should-error (funcall bad-call))))))
     (should-error (erwm--send connection 2 'bind "seven" "wl_seat" 1))
     (should (equal (erwm--send connection 1 'sync) 3))
     (should (= (hash-table-count (erwm--connection-objects connection))
                3)))))

(ert-deftest erwm-test-registry-globals-and-bind ()
  "Globals are recorded and removed; bind uses the lower version.
Binding a global the compositor does not offer fails."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (should-error (erwm--bind connection 'river-window-manager-v1))
     (process-send-string
      compositor
      (concat (erwm--encode-message 2 0 '(uint string uint)
                                    '(7 "river_window_manager_v1" 9))
              (erwm--encode-message 2 0 '(uint string uint)
                                    '(8 "river_xkb_bindings_v1" 1))))
     (erwm-test--wait
      (lambda () (gethash 8 (erwm--connection-globals connection))))
     (should (equal (erwm--bind connection 'river-window-manager-v1) 3))
     (should (equal (erwm--bind connection 'river-xkb-bindings-v1) 4))
     (should (equal (substring (erwm-test--received compositor 108) 12)
                    (concat (erwm--encode-message
                             2 0 '(uint string uint new-id)
                             '(7 "river_window_manager_v1" 7 3))
                            (erwm--encode-message
                             2 0 '(uint string uint new-id)
                             '(8 "river_xkb_bindings_v1" 1 4)))))
     (process-send-string compositor
                          (erwm--encode-message 2 1 '(uint) '(7)))
     (erwm-test--wait
      (lambda () (null (gethash 7 (erwm--connection-globals connection)))))
     (let ((condition (should-error
                       (erwm--bind connection 'river-window-manager-v1))))
       (should (string-search "offers no" (cadr condition)))))))

(ert-deftest erwm-test-sync-calls-function-once ()
  "The sync function runs on done, and is then forgotten."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (let ((calls 0))
       (erwm--sync connection (lambda () (cl-incf calls)))
       (should (equal (substring (erwm-test--received compositor 24) 12)
                      (unibyte-string 1 0 0 0  0 0 12 0  3 0 0 0)))
       (process-send-string compositor
                            (erwm--encode-message 3 0 '(uint) '(0)))
       (erwm-test--wait (lambda () (= calls 1)))
       (should (zerop (hash-table-count
                       (erwm--connection-callbacks connection))))))))

(ert-deftest erwm-test-bad-events-close-connection ()
  "A compositor error or an event for an unknown object or opcode closes erwm.
Each gives one warning that names the cause."
  (pcase-dolist (`(,event ,cause)
                 (list (list (unibyte-string 1 0 0 0  0 0 24 0  2 0 0 0
                                             0 0 0 0  4 0 0 0  ?b ?a ?d 0)
                             "Compositor error on wl-registry 2, code 0: bad")
                       (list (unibyte-string 99 0 0 0  0 0 8 0)
                             "Unknown object 99")
                       (list (unibyte-string 1 0 0 0  9 0 8 0)
                             "Interface wl-display has no event 9")))
    (let ((warnings nil))
      (cl-letf (((symbol-function 'display-warning)
                 (lambda (_type message level &rest _)
                   (push (cons level message) warnings))))
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (process-send-string compositor event)
           (erwm-test--wait
            (lambda ()
              (not (process-live-p (erwm--connection-process connection)))))))
        (accept-process-output nil 0.1))
      (should (= (length warnings) 1))
      (should (eq (caar warnings) :error))
      (should (string-search cause (cdar warnings))))))

(ert-deftest erwm-test-listener-error-keeps-connection ()
  "An error in a listener gives a warning, and the connection stays open.
The next event still reaches its listener."
  (let ((warnings nil)
        (calls 0))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message level &rest _)
                 (push (cons level message) warnings))))
      (erwm-test--with-fake-compositor
       (lambda (connection compositor)
         (erwm--add-listener connection 'wl-display 'delete-id
                             (lambda (&rest _)
                               (cl-incf calls)
                               (error "Bug in a hook")))
         (process-send-string compositor
                              (concat (erwm--encode-message 1 1 '(uint) '(7))
                                      (erwm--encode-message 1 1 '(uint) '(8))))
         (erwm-test--wait (lambda () (= calls 2)))
         (should (process-live-p (erwm--connection-process connection)))
         (should (= (length warnings) 2))
         (should (eq (caar warnings) :error))
         (should (string-search "wl-display.delete-id failed: Bug in a hook"
                                (cdar warnings))))))))

(ert-deftest erwm-test-sentinel-warns-only-on-lost-connection ()
  "Losing the compositor warns once; closing on purpose does not."
  (let ((warnings nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (&rest arguments) (push arguments warnings))))
      (erwm-test--with-fake-compositor
       (lambda (connection compositor)
         (delete-process compositor)
         (erwm-test--wait (lambda () warnings))
         (should-not (process-live-p (erwm--connection-process connection)))))
      (should (= (length warnings) 1))
      (setq warnings nil)
      (erwm-test--with-fake-compositor #'ignore)
      (accept-process-output nil 0.1)
      (should-not warnings))))

(ert-deftest erwm-test-connection-checks ()
  "Unknown events, used-up ids, no runtime directory and big endian fail."
  (should-error (erwm--add-listener (erwm--connection-create)
                                    'wl-display 'no-such-event #'ignore))
  (should-error (erwm--add-object (erwm--connection-create :next-id #xff000000)
                                  'wl-callback))
  (let ((process-environment (cons "XDG_RUNTIME_DIR=/run/test"
                                   process-environment)))
    (should (equal (erwm--socket-file "wayland-1") "/run/test/wayland-1")))
  (should (equal (erwm--socket-file "/tmp/socket") "/tmp/socket"))
  (let ((process-environment (cons "XDG_RUNTIME_DIR" process-environment)))
    (should-error (erwm--socket-file "wayland-1")))
  (cl-letf (((symbol-function 'byteorder) (lambda () ?B)))
    (let ((condition (should-error (erwm--connect "/tmp/unused"))))
      (should (string-search "little-endian" (cadr condition))))))

;;; Window management

(defvar erwm-test--bound-by nil
  "The units the stub bus reports as bound to graphical-session.target.")

(defmacro erwm-test--with-stub-bus (calls systemd &rest body)
  "Run BODY with D-Bus stubbed, pushing each call that changes state onto
CALLS.  SYSTEMD nil means no systemd --user on the bus; t means systemd
with no unit active; a list names the units that are active.  dbus is
loaded already (top of this file), so erwm's require cannot put the
real functions back."
  (declare (indent 2))
  `(let ((systemd ,systemd))
     (cl-letf (((symbol-function 'dbus-setenv)
                (lambda (bus name value) (push (list bus name value) ,calls)))
               ((symbol-function 'dbus-list-known-names)
                (lambda (_bus) (and systemd '("org.freedesktop.systemd1"))))
               ((symbol-function 'dbus-call-method)
                (lambda (&rest args)
                  (if (equal (nth 4 args) "LoadUnit")
                      (concat "/unit/" (nth 5 args))
                    (push args ,calls))))
               ((symbol-function 'dbus-get-property)
                (lambda (_bus _service path _interface property)
                  (pcase property
                    ("BoundBy" erwm-test--bound-by)
                    ("ActiveState"
                     (if (and (listp systemd)
                              (member (string-remove-prefix "/unit/" path)
                                      systemd))
                         "active"
                       "inactive"))))))
       ,@body)))

(ert-deftest erwm-test-start-and-stop ()
  "Start binds the window manager and exports the environment; stop
sends stop, then destroy."
  (erwm-test--with-fake-server
   (erwm-test--fake-river)
   (lambda (socket compositor)
     (let* ((calls nil)
            (chooser nil)
            (connection (let ((erwm-session-setup t)
                              (process-environment
                               (list "XDG_CURRENT_DESKTOP=erwm")))
                          (cl-letf (((symbol-function
                                      'erwm--start-file-chooser)
                                     (lambda () (push 'chooser chooser)))
                                    ((symbol-function 'erwm--start-server)
                                     (lambda () (push 'server chooser))))
                            (erwm-test--with-stub-bus calls t
                              (erwm--start socket)))))
            (manager (erwm--connection-manager connection)))
       (should (member (list :session "WAYLAND_DISPLAY" socket) calls))
       (should (equal chooser '(server chooser)))
       (should (gethash '(river-seat-v1 . op-delta)
                        (erwm--connection-listeners connection)))
       (should (erwm--connection-cursor-manager connection))
       (should (erwm-test--object-bound-p connection 'river-input-manager-v1))
       (should (gethash '(river-input-device-v1 . done)
                        (erwm--connection-listeners connection)))
       (should (erwm-test--object-bound-p connection 'river-libinput-config-v1))
       (dolist (event '((river-libinput-device-v1 . tap-current)
                        (river-libinput-device-v1 . input-device)
                        (river-libinput-device-v1 . done)
                        (river-libinput-device-v1 . removed)
                        (river-libinput-result-v1 . unsupported)))
         (should (gethash event (erwm--connection-listeners connection))))
       (should (eq (erwm--object-interface connection manager)
                   'river-window-manager-v1))
       (should (eq erwm--connection connection))
       (should (memq #'erwm--on-window-change window-state-change-functions))
       (should (memq #'erwm--release-keyboard post-command-hook))
       (erwm--stop connection)
       (should-not erwm--connection)
       (should-not (memq #'erwm--on-window-change
                         window-state-change-functions))
       (should-not (memq #'erwm--release-keyboard post-command-hook))
       (should-not (process-live-p (erwm--connection-process connection)))
       (erwm-test--wait (lambda ()
                          (member (list manager 1)
                                  (erwm-test--requests (funcall compositor)))))
       (should (equal (erwm-test--requests (funcall compositor))
                      (list '(1 1) '(1 0) '(2 0) '(2 0) '(2 0) '(2 0) '(2 0)
                            '(2 0) '(2 0) '(1 0)
                            (list manager 0) '(1 0) (list manager 1))))))))

(ert-deftest erwm-test-mode-starts-and-stops ()
  "`erwm-mode' starts erwm on river and stops it again.
It turns itself off when the start fails or river goes away."
  (cl-letf (((symbol-function 'display-warning) #'ignore))
    (dolist (case '(stop lost))
      (erwm-test--with-fake-server
       (erwm-test--fake-river)
       (lambda (socket compositor)
         (let ((process-environment (cons (concat "WAYLAND_DISPLAY=" socket)
                                          process-environment)))
           (erwm-mode 1)
           (should erwm-mode)
           (should erwm--connection)
           ;; A second start would get river's unavailable and fail.
           (let ((running erwm--connection))
             (erwm-mode 1)
             (should erwm-mode)
             (should (eq erwm--connection running)))
           (if (eq case 'stop)
               (erwm-mode -1)
             (delete-process (funcall compositor))
             (erwm-test--wait (lambda () (not erwm-mode))))
           (should-not erwm-mode)
           (should-not erwm--connection)))))
    (erwm-test--with-fake-server
     (erwm-test--fake-river 'no-manager)
     (lambda (socket _compositor)
       (let ((process-environment (cons (concat "WAYLAND_DISPLAY=" socket)
                                        process-environment)))
         (should-error (erwm-mode 1))
         (should-not erwm-mode))))))

(ert-deftest erwm-test-start-fails-cleanly ()
  "A failed start signals an error and leaves no connection behind.
It fails when river offers no window manager global, and when another
window manager runs."
  (pcase-dolist (`(,mode ,error-text ,warning-text)
                 '((no-manager "offers no river-window-manager-v1" nil)
                   (unavailable "connection closed"
                                "Another window manager is running")))
    (let ((warnings nil))
      (cl-letf (((symbol-function 'display-warning)
                 (lambda (_type message &rest _) (push message warnings))))
        (erwm-test--with-fake-server
         (erwm-test--fake-river mode)
         (lambda (socket _compositor)
           (should (string-search error-text
                                  (cadr (should-error (erwm--start socket)))))
           (should-not (get-process "erwm")))))
      (if warning-text
          (should (and (= (length warnings) 1)
                       (string-search warning-text (car warnings))))
        (should-not warnings)))))

(ert-deftest erwm-test-sequences-always-finish ()
  "Manage and render sequences finish even when an erwm function fails.
Each failure gives a warning, and the functions after it still run."
  (let* ((warnings nil)
         (ran nil)
         (erwm--manage-functions (list (lambda (_) (error "Bug in manage"))
                                       (lambda (_) (setq ran t))))
         (erwm--render-functions (list (lambda (_) (error "Bug in render")))))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings))))
      (erwm-test--with-fake-compositor
       (lambda (connection compositor)
         (let ((manager (erwm-test--manager connection)))
           (erwm-test--send-event compositor manager
                                  'river-window-manager-v1 'manage-start)
           (erwm-test--send-event compositor manager
                                  'river-window-manager-v1 'render-start)
           (erwm-test--wait (lambda ()
                              (member (list manager 4)
                                      (erwm-test--requests compositor))))
           (should (member (list manager 2) (erwm-test--requests compositor)))
           (should (= (length warnings) 2))
           (should (string-search "Bug in manage" (cadr warnings)))
           (should (string-search "Bug in render" (car warnings)))
           (should ran)))))))

(defun erwm-test--manager (connection)
  "Bind a window manager on CONNECTION and listen as `erwm--start' does.
Return the manager's id."
  (let ((manager (erwm--send connection 2 'bind
                             7 "river_window_manager_v1" 6)))
    (setf (erwm--connection-manager connection) manager)
    (setf (erwm--connection-xkb-bindings connection)
          (erwm--send connection 2 'bind 8 "river_xkb_bindings_v1" 3))
    (setf (erwm--connection-layer-shell connection)
          (erwm--send connection 2 'bind 9 "river_layer_shell_v1" 1))
    (setf (erwm--connection-output-manager connection)
          (erwm--send connection 2 'bind 10 "zwlr_output_manager_v1" 4))
    (erwm--add-manager-listeners connection)
    (erwm--add-app-listeners connection)
    (erwm--add-output-listeners connection)
    (erwm--add-key-listeners connection)
    (erwm--add-layer-listeners connection)
    (erwm--add-head-listeners connection)
    manager))

(defun erwm-test--opcode (interface request)
  "Return the opcode of REQUEST of INTERFACE in the protocol table."
  (cl-position request (plist-get (erwm--interface interface) :requests)
               :key #'car))

(ert-deftest erwm-test-destroy-what-river-is-done-with ()
  "erwm destroys a closed window and a removed output and seat.
Their ids are river's to reuse, so erwm forgets them and does not keep
them as free client ids."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (let ((manager (erwm-test--manager connection))
           (objects '((#xff000001 window river-window-v1 closed)
                      (#xff000002 output river-output-v1 removed)
                      (#xff000003 seat river-seat-v1 removed))))
       (pcase-dolist (`(,id ,announce ,interface ,event) objects)
         (erwm-test--send-event compositor manager 'river-window-manager-v1
                                announce id)
         (erwm-test--send-event compositor id interface event))
       (pcase-dolist (`(,id ,_ ,interface ,_) objects)
         (let ((destroy (list id (erwm-test--opcode interface 'destroy))))
           (erwm-test--wait (lambda ()
                              (member destroy
                                      (erwm-test--requests compositor)))))
         (should-not (gethash id (erwm--connection-objects connection))))
       (should-not (erwm--connection-free-ids connection))))))

(ert-deftest erwm-test-closed-window-destroys-its-node ()
  "A closed window's node is destroyed, and its id waits for delete_id."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (let ((manager (erwm-test--manager connection))
           (id #xff000001))
       (erwm-test--send-event compositor manager 'river-window-manager-v1
                              'window id)
       (erwm-test--wait (lambda () (erwm--find-window connection id)))
       (let ((node (erwm--window-node-id (erwm--find-window connection id))))
         (erwm-test--send-event compositor id 'river-window-v1 'closed)
         (erwm-test--wait
          (lambda ()
            (member (list node (erwm-test--opcode 'river-node-v1 'destroy))
                    (erwm-test--requests compositor))))
         (should (gethash node (erwm--connection-objects connection)))
         (should-not (memq node (erwm--connection-free-ids connection))))))))

(ert-deftest erwm-test-roundtrip-has-time-limit ()
  "A roundtrip without an answer signals an error after its time limit."
  (erwm-test--with-fake-compositor
   (lambda (connection _compositor)
     (with-timeout (3 (error "The roundtrip did not stop"))
       (should (string-search "did not answer"
                              (cadr (should-error
                                     (erwm--roundtrip connection 0.2)))))))))

;;; App buffers

(defun erwm-test--announce-window (compositor manager id app-id title
                                              &optional pid)
  "Announce window ID of the app APP-ID with TITLE from COMPOSITOR.
PID defaults to 1, which is never this Emacs.  Then start a manage
sequence on MANAGER, as river does once all new state is sent, and
map the window (`erwm-test--map-window')."
  (erwm-test--send-event compositor manager 'river-window-manager-v1
                         'window id)
  (erwm-test--send-event compositor id 'river-window-v1 'unreliable-pid
                         (or pid 1))
  (erwm-test--send-event compositor id 'river-window-v1 'app-id app-id)
  (erwm-test--send-event compositor id 'river-window-v1 'title title)
  (erwm-test--send-event compositor manager 'river-window-manager-v1
                         'manage-start)
  (erwm-test--map-window compositor manager id))

(defun erwm-test--map-window (compositor manager id)
  "Send the first size of window ID from COMPOSITOR, then manage on MANAGER.
river sends it once the app maps (river_window_v1.dimensions)."
  (erwm-test--send-event compositor id 'river-window-v1 'dimensions 400 300)
  (erwm-test--send-event compositor manager 'river-window-manager-v1
                         'manage-start))

(defun erwm-test--app-buffers ()
  "Return the live buffers in `erwm-app-mode'."
  (cl-remove-if-not (lambda (buffer)
                      (eq (buffer-local-value 'major-mode buffer)
                          'erwm-app-mode))
                    (buffer-list)))

(defun erwm-test--kill-app-buffers ()
  "Kill every app buffer without asking any app to close."
  (dolist (buffer (erwm-test--app-buffers))
    (with-current-buffer buffer
      (setq erwm--app nil))
    (kill-buffer buffer)))

(ert-deftest erwm-test-new-app-gets-buffer ()
  "A new app gets a buffer named after it, shown with `display-buffer'.
A `display-buffer-alist' rule for (category . erwm-app) decides where."
  (let* ((shown nil)
         (display-buffer-alist
          `(((category . erwm-app)
             ,(lambda (buffer alist)
                (push buffer shown)
                (display-buffer-same-window buffer alist))))))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (erwm-test--announce-window compositor
                                       (erwm-test--manager connection)
                                       #xff000001 "foot" "~/projects")
           (erwm-test--wait (lambda () shown))
           (should (equal (buffer-name (car shown)) "~/projects - foot"))
           (should (eq (buffer-local-value 'major-mode (car shown))
                       'erwm-app-mode))
           (should (eq (window-buffer (selected-window)) (car shown)))))
      (erwm-test--kill-app-buffers))))

(ert-deftest erwm-test-lost-connection-kills-app-buffers ()
  "When river goes away, erwm kills the app buffers of that session."
  (let ((warnings nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (&rest arguments) (push arguments warnings))))
      (unwind-protect
          (erwm-test--with-fake-compositor
           (lambda (connection compositor)
             (erwm-test--announce-window compositor
                                         (erwm-test--manager connection)
                                         #xff000001 "foot" "shell")
             (erwm-test--wait (lambda () (get-buffer "shell - foot")))
             (delete-process compositor)
             (erwm-test--wait (lambda () (not (get-buffer "shell - foot"))))
             (should (= (length warnings) 1))))
        (erwm-test--kill-app-buffers)))))

(ert-deftest erwm-test-new-window-told-capabilities-once ()
  "Each new window learns once that erwm supports fullscreen only.
It is also asked once to draw no decorations, unless
`erwm-app-decorations' lets it draw its own."
  (dolist (decorations '(nil t))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (erwm-app-decorations decorations))
             (erwm-test--announce-window compositor manager #xff000001
                                         "foot" "shell")
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'manage-start)
             (erwm-test--wait (lambda ()
                                (= 3 (cl-count
                                      (list manager
                                            (erwm-test--opcode
                                             'river-window-manager-v1
                                             'manage-finish))
                                      (erwm-test--requests compositor)
                                      :test #'equal))))
             (should (equal (erwm-test--request-arguments
                             compositor #xff000001 'river-window-v1
                             'set-capabilities)
                            '((4))))
             (should (equal (erwm-test--request-arguments
                             compositor #xff000001 'river-window-v1
                             'use-ssd)
                            (if decorations nil '(())))))))
      (erwm-test--kill-app-buffers))))

(ert-deftest erwm-test-title-renames-buffer ()
  "A new title renames the app's buffer."
  (unwind-protect
      (erwm-test--with-fake-compositor
       (lambda (connection compositor)
         (erwm-test--announce-window compositor
                                     (erwm-test--manager connection)
                                     #xff000001 "foot" "one")
         (erwm-test--wait (lambda () (get-buffer "one - foot")))
         (erwm-test--send-event compositor #xff000001 'river-window-v1
                                'title "two")
         (erwm-test--wait (lambda () (get-buffer "two - foot")))
         (should-not (get-buffer "one - foot"))))
    (erwm-test--kill-app-buffers)))

(ert-deftest erwm-test-own-frame-gets-no-buffer ()
  "A window with the pid of this Emacs is one of its frames: no buffer."
  (unwind-protect
      (erwm-test--with-fake-compositor
       (lambda (connection compositor)
         (let ((manager (erwm-test--manager connection))
               (finish nil))
           (setq finish (list manager (erwm-test--opcode
                                       'river-window-manager-v1
                                       'manage-finish)))
           (erwm-test--announce-window compositor manager #xff000001
                                       "Emacs" "frame" (emacs-pid))
           (erwm-test--wait (lambda ()
                              (member finish
                                      (erwm-test--requests compositor))))
           (should-not (erwm-test--app-buffers))
           (should (erwm--find-window connection #xff000001)))))
    (erwm-test--kill-app-buffers)))

(ert-deftest erwm-test-kill-buffer-closes-app ()
  "Killing an app's buffer asks the app to close in the next manage sequence.
The buffer stays until river says the window has closed."
  (unwind-protect
      (erwm-test--with-fake-compositor
       (lambda (connection compositor)
         (let* ((manager (erwm-test--manager connection))
                (id #xff000001)
                (close (list id (erwm-test--opcode 'river-window-v1 'close)))
                (dirty (list manager (erwm-test--opcode
                                      'river-window-manager-v1
                                      'manage-dirty))))
           (erwm-test--announce-window compositor manager id "foot" "shell")
           (erwm-test--wait (lambda () (get-buffer "shell - foot")))
           (should-not (kill-buffer "shell - foot"))
           (should (get-buffer "shell - foot"))
           (erwm-test--wait (lambda ()
                              (member dirty (erwm-test--requests compositor))))
           (should-not (member close (erwm-test--requests compositor)))
           (erwm-test--send-event compositor manager 'river-window-manager-v1
                                  'manage-start)
           (erwm-test--wait (lambda ()
                              (member close (erwm-test--requests compositor))))
           (erwm-test--send-event compositor id 'river-window-v1 'closed)
           (erwm-test--wait (lambda () (not (get-buffer "shell - foot"))))
           (should-not (erwm--find-window connection id)))))
    (erwm-test--kill-app-buffers)))

;;; Outputs and frames

(defun erwm-test--request-arguments (compositor id interface request)
  "Return the arguments of each REQUEST of INTERFACE on object ID.
They come from what COMPOSITOR has received, oldest first."
  (let* ((requests (plist-get (erwm--interface interface) :requests))
         (opcode (cl-position request requests :key #'car))
         (signature (cdr (aref requests opcode)))
         (found nil))
    (erwm--read-messages (or (process-get compositor 'received) "")
                         (lambda (object number bytes index)
                           (when (and (= object id) (= number opcode))
                             (push (erwm--decode-arguments bytes index
                                                           signature)
                                   found))))
    (nreverse found)))

(defun erwm-test--announce-frame (connection compositor manager id)
  "Announce window ID as the selected frame of this Emacs, from COMPOSITOR.
erwm gives the frame a title token on CONNECTION first, and the window
shows it, as river would.  Return the token."
  (erwm--tag-frames connection (list (selected-frame)))
  (let ((token (frame-parameter (selected-frame) 'title)))
    (erwm-test--announce-window compositor manager id "Emacs" token
                                (emacs-pid))
    token))

(ert-deftest erwm-test-frame-found-by-title-token ()
  "A window with this Emacs's pid and a frame's title token is that frame.
The frame then gets its own title back."
  (let ((old-title (frame-parameter (selected-frame) 'title)))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection)))
             (should (string-prefix-p "erwm-frame-"
                                      (erwm-test--announce-frame
                                       connection compositor manager
                                       #xff000001)))
             (erwm-test--wait (lambda ()
                                (let ((window (erwm--find-window
                                               connection #xff000001)))
                                  (and window (erwm--window-frame window)))))
             (should (eq (erwm--window-frame
                          (erwm--find-window connection #xff000001))
                         (selected-frame)))
             (should (equal (frame-parameter (selected-frame) 'title)
                            old-title)))))
      (set-frame-parameter (selected-frame) 'title old-title))))

(ert-deftest erwm-test-frame-covers-output ()
  "The frame covers its output at the bottom of the stack and gets focus.
A manage sequence without changes sends nothing again; a new output
size is proposed again."
  (let ((old-title (frame-parameter (selected-frame) 'title)))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (output #xff000001)
                 (seat #xff000002)
                 (frame #xff000003))
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'output output)
             (erwm-test--send-event compositor output 'river-output-v1
                                    'position 100 50)
             (erwm-test--send-event compositor output 'river-output-v1
                                    'dimensions 1280 720)
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'seat seat)
             (erwm-test--announce-frame connection compositor manager frame)
             (erwm-test--wait (lambda ()
                                (erwm-test--request-arguments
                                 compositor seat 'river-seat-v1
                                 'focus-window)))
             (let ((node (erwm--window-node
                          (erwm--find-window connection frame))))
               (should (equal (erwm-test--request-arguments
                               compositor frame 'river-window-v1
                               'propose-dimensions)
                              '((1280 720))))
               (should (equal (erwm-test--request-arguments
                               compositor node 'river-node-v1 'set-position)
                              '((100 50))))
               (should (erwm-test--request-arguments
                        compositor node 'river-node-v1 'place-bottom))
               ;; Tiled on all edges, so Emacs keeps river's size.
               (should (equal (erwm-test--request-arguments
                               compositor frame 'river-window-v1 'set-tiled)
                              '((15))))
               (should (erwm-test--request-arguments
                        compositor frame 'river-window-v1 'show))
               (should (equal (erwm-test--request-arguments
                               compositor seat 'river-seat-v1 'focus-window)
                              (list (list frame))))
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'manage-start)
               (erwm-test--send-event compositor output 'river-output-v1
                                      'dimensions 1920 1080)
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'manage-start)
               (erwm-test--wait (lambda ()
                                  (= (length (erwm-test--request-arguments
                                              compositor frame
                                              'river-window-v1
                                              'propose-dimensions))
                                     2)))
               (should (equal (erwm-test--request-arguments
                               compositor frame 'river-window-v1
                               'propose-dimensions)
                              '((1280 720) (1920 1080))))
               (should (equal (erwm-test--request-arguments
                               compositor seat 'river-seat-v1 'focus-window)
                              (list (list frame))))))))
      (set-frame-parameter (selected-frame) 'title old-title))))

(ert-deftest erwm-test-output-without-frame-gets-one ()
  "An output with no free frame makes erwm ask for a new frame, once.
The frame gets a title token, so erwm can find its window later."
  (let ((made nil))
    (cl-letf (((symbol-function 'make-frame)
               (lambda (parameters)
                 (push parameters made)
                 (selected-frame))))
      (erwm-test--with-fake-compositor
       (lambda (connection compositor)
         (let ((manager (erwm-test--manager connection)))
           (erwm-test--send-event compositor manager 'river-window-manager-v1
                                  'output #xff000001)
           (erwm-test--send-event compositor manager 'river-window-manager-v1
                                  'manage-start)
           (erwm-test--send-event compositor manager 'river-window-manager-v1
                                  'manage-start)
           (erwm-test--wait (lambda () made))
           (accept-process-output nil 0.1)
           (should (= (length made) 1))
           (let ((token (alist-get 'title (car made))))
             (should (alist-get 'erwm-made (car made)))
             (should (string-prefix-p "erwm-frame-" token))
             (should (gethash token (erwm--connection-frame-tokens
                                     connection))))))))))

(ert-deftest erwm-test-frame-of-removed-output-is-hidden ()
  "erwm hides the frame of an output that goes away, and never deletes it.
The next output shows the same frame again, as after a VT switch, even
when erwm made the frame and Emacs has others."
  (let ((deleted nil)
        (made nil)
        (old-made (frame-parameter (selected-frame) 'erwm-made)))
    (set-frame-parameter (selected-frame) 'erwm-made t)
    (unwind-protect
        (cl-letf (((symbol-function 'delete-frame)
                   (lambda (frame &rest _) (push frame deleted)))
                  ((symbol-function 'make-frame)
                   (lambda (&rest _) (push t made) (selected-frame)))
                  ((symbol-function 'erwm--emacs-frames)
                   (lambda () (list (selected-frame) 'other-frame))))
          (erwm-test--remove-and-add-output (lambda () deleted)
                                            (lambda () made)))
      (set-frame-parameter (selected-frame) 'erwm-made old-made))))

(defun erwm-test--remove-and-add-output (deleted made)
  "Show the selected frame on an output, remove it, then add another.
DELETED and MADE return the frames deleted and made so far."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (let ((manager (erwm-test--manager connection))
           (frame #xff000003))
       (erwm-test--send-event compositor manager 'river-window-manager-v1
                              'window frame)
       (erwm-test--send-event compositor frame 'river-window-v1
                              'unreliable-pid (emacs-pid))
       (erwm-test--send-event compositor manager 'river-window-manager-v1
                              'output #xff000001)
       (erwm-test--wait (lambda () (erwm--find-window connection frame)))
       (setf (erwm--window-frame (erwm--find-window connection frame))
             (selected-frame))
       (erwm-test--send-event compositor manager 'river-window-manager-v1
                              'manage-start)
       (erwm-test--wait (lambda ()
                          (erwm-test--request-arguments
                           compositor frame 'river-window-v1 'show)))
       (erwm-test--send-event compositor #xff000001 'river-output-v1 'removed)
       (erwm-test--send-event compositor manager 'river-window-manager-v1
                              'manage-start)
       (erwm-test--wait (lambda ()
                          (erwm-test--request-arguments
                           compositor frame 'river-window-v1 'hide)))
       (erwm-test--send-event compositor manager 'river-window-manager-v1
                              'output #xff000005)
       (erwm-test--send-event compositor manager 'river-window-manager-v1
                              'manage-start)
       (erwm-test--wait (lambda ()
                          (= 2 (length (erwm-test--request-arguments
                                        compositor frame 'river-window-v1
                                        'show)))))
       (accept-process-output nil 0.1)
       (should-not (funcall deleted))
       (should-not (funcall made))
       (should (= 1 (length (erwm-test--request-arguments
                             compositor frame 'river-window-v1 'hide))))))))

;;; Workspaces

(ert-deftest erwm-test-workspaces-follow-tabs ()
  "Each tab is a workspace, and erwm sends only what changed.
A new workspace gets its name, its tab number as coordinates and the
activate capability.  A removed tab destroys the last workspace."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (let ((output (erwm--output-create :id #xff000002)))
       (setf (erwm--connection-workspace-manager connection)
             (erwm--send connection 2 'bind 14 "river_workspace_manager_v1" 1))
       (erwm--sync-workspaces connection output '(("a" t) ("b" nil)))
       (pcase-let ((group (erwm--output-workspace-group output))
                   (`((,first . ,_) (,second . ,_))
                    (erwm--output-workspaces output)))
         (erwm--sync-workspaces connection output '(("a" t) ("c" nil)))
         (erwm--sync-workspaces connection output '(("a" nil) ("c" t)))
         (erwm--sync-workspaces connection output '(("a" t)))
         (cl-flet ((sent (id interface request)
                     (erwm-test--request-arguments compositor id interface
                                                   request)))
           (erwm-test--wait
            (lambda () (= 3 (length (sent first 'river-workspace-v1
                                          'set-state)))))
           (should (equal (sent group 'river-workspace-group-v1 'output-add)
                          '((#xff000002))))
           (should (equal (sent group 'river-workspace-group-v1
                                'create-workspace)
                          `((,first ,(format "erwm-%d-1" #xff000002) "a" 1)
                            (,second ,(format "erwm-%d-2" #xff000002)
                                     "b" 1))))
           (should (equal (sent first 'river-workspace-v1 'set-coordinates)
                          (list (list (unibyte-string 1 0 0 0)))))
           (should (equal (sent second 'river-workspace-v1 'set-coordinates)
                          (list (list (unibyte-string 2 0 0 0)))))
           (should-not (sent first 'river-workspace-v1 'set-name))
           (should (equal (sent first 'river-workspace-v1 'set-state)
                          '((1) (0) (1))))
           (should (equal (sent second 'river-workspace-v1 'set-name)
                          '(("c"))))
           (should (equal (sent second 'river-workspace-v1 'set-state)
                          '((1))))
           (should (equal (sent second 'river-workspace-v1 'destroy)
                          '(nil)))
           (should (equal (mapcar #'car (erwm--output-workspaces output))
                          (list first)))))))))

(ert-deftest erwm-test-workspace-activate-selects-the-tab ()
  "A click on a workspace in a bar selects that tab of the output's frame."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (let ((output (erwm--output-create
                    :id #xff000002
                    :window (erwm--window-create :frame (selected-frame)))))
       (erwm-test--manager connection)
       (setf (erwm--connection-workspace-manager connection)
             (erwm--send connection 2 'bind 14 "river_workspace_manager_v1" 1))
       (puthash #xff000002 output (erwm--connection-outputs connection))
       (unwind-protect
           (progn
             (tab-bar-new-tab)
             (tab-bar-select-tab 1)
             (erwm--manage-workspaces connection)
             (should (= 2 (length (erwm--output-workspaces output))))
             (erwm-test--send-event
              compositor (car (nth 1 (erwm--output-workspaces output)))
              'river-workspace-v1 'activate-requested)
             (erwm-test--wait (lambda () (= 1 (tab-bar--current-tab-index)))))
         (tab-bar-close-other-tabs))))))

(ert-deftest erwm-test-workspaces-off-says-why ()
  "Without river_workspace_manager_v1, erwm binds nothing and says why."
  (erwm-test--with-fake-compositor
   (lambda (connection _compositor)
     (let ((messages nil))
       (cl-letf (((symbol-function 'message)
                  (lambda (format &rest arguments)
                    (push (apply #'format-message format arguments)
                          messages))))
         (should-not (erwm--bind-workspace-manager connection)))
       (should (string-search "newer than 0.5.2" (car messages)))))))

;;; Placing apps

(ert-deftest erwm-test-app-placed-over-its-window ()
  "An app covers the body of the Emacs window that shows its buffer.
It is cut to the body and goes just above its frame.  When no window
shows its buffer it is hidden, and it shows again when one does."
  (let ((old-title (frame-parameter (selected-frame) 'title))
        (old-buffer (window-buffer (selected-window))))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (output #xff000001)
                 (app #xff000004))
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'output output)
             (erwm-test--send-event compositor output 'river-output-v1
                                    'position 100 50)
             (erwm-test--send-event compositor output 'river-output-v1
                                    'dimensions 1280 720)
             (erwm-test--announce-frame connection compositor manager
                                        #xff000003)
             (erwm-test--announce-window compositor manager app "foot"
                                         "shell")
             (erwm-test--wait (lambda ()
                                (erwm-test--request-arguments
                                 compositor app 'river-window-v1
                                 'set-clip-box)))
             (let* ((edges (window-body-pixel-edges (selected-window)))
                    (width (- (nth 2 edges) (nth 0 edges)))
                    (height (- (nth 3 edges) (nth 1 edges)))
                    (node (erwm--window-node
                           (erwm--find-window connection app))))
               (should (eq (window-buffer (selected-window))
                           (get-buffer "shell - foot")))
               (should (equal (erwm-test--request-arguments
                               compositor app 'river-window-v1
                               'propose-dimensions)
                              (list (list 0 0) (list width height))))
               (should (equal (erwm-test--request-arguments
                               compositor node 'river-node-v1 'set-position)
                              (list (list (+ 100 (nth 0 edges))
                                          (+ 50 (nth 1 edges))))))
               (should (equal (erwm-test--request-arguments
                               compositor app 'river-window-v1
                               'set-clip-box)
                              (list (list 0 0 width height))))
               ;; Tiled on all edges: only its own frame is behind it.
               (should (equal (erwm-test--request-arguments
                               compositor app 'river-window-v1 'set-tiled)
                              '((15))))
               (should (equal (erwm-test--request-arguments
                               compositor node 'river-node-v1 'place-above)
                              (list (list (erwm--window-node
                                           (erwm--find-window
                                            connection #xff000003))))))
               (set-window-buffer (selected-window) old-buffer)
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'manage-start)
               (erwm-test--wait (lambda ()
                                  (erwm-test--request-arguments
                                   compositor app 'river-window-v1 'hide)))
               (set-window-buffer (selected-window)
                                  (get-buffer "shell - foot"))
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'manage-start)
               (erwm-test--wait (lambda ()
                                  (= 2 (length (erwm-test--request-arguments
                                                compositor app
                                                'river-window-v1
                                                'show)))))))))
      (set-frame-parameter (selected-frame) 'title old-title)
      (erwm-test--kill-app-buffers)
      (set-window-buffer (selected-window) old-buffer))))

(ert-deftest erwm-test-app-box-uses-display-scale ()
  "An app's box is in river's logical pixels: Emacs pixels over the scale."
  (let ((old-title (frame-parameter (selected-frame) 'title))
        (old-buffer (window-buffer (selected-window))))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (app #xff000004))
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'output
                                    #xff000001)
             (erwm-test--send-event compositor #xff000001 'river-output-v1
                                    'position 100 50)
             (erwm-test--announce-frame connection compositor manager
                                        #xff000003)
             (erwm-test--announce-window compositor manager app "foot"
                                         "shell")
             (erwm-test--wait (lambda () (get-buffer "shell - foot")))
             ;; At scale 2, edges 1 and 6 round to 0 and 3: width 3.
             ;; Rounding the width 5 on its own would give 2.
             (cl-letf (((symbol-function 'frame-monitor-attribute)
                        (lambda (attribute &rest _)
                          (and (eq attribute 'scale-factor) 2)))
                       ((symbol-function 'window-body-pixel-edges)
                        (lambda (&rest _) '(1 1 6 6))))
               (should (equal (erwm--app-box
                               (selected-window)
                               (erwm--find-window connection #xff000003)
                               (erwm--frame-scale (selected-frame)))
                              '(100 50 3 3)))))))
      (set-frame-parameter (selected-frame) 'title old-title)
      (erwm-test--kill-app-buffers)
      (set-window-buffer (selected-window) old-buffer))))

;;; Floating frames

(ert-deftest erwm-test-floating-box ()
  "A floating frame holds its app's size plus its decoration.
Without a size the app gets half the output; without a position the
frame is centered.  The frame is never larger than the output."
  (let ((output (erwm--output-create :x 100 :y 50 :width 1000 :height 600))
        (decoration '(10 . 30)))
    (should (equal (erwm--floating-box output '(300 . 200) nil decoration)
                   '(445 235 310 230)))
    (should (equal (erwm--floating-box output nil nil decoration)
                   '(345 185 510 330)))
    (should (equal (erwm--floating-box output '(300 . 200) '(20 . 40)
                                       decoration)
                   '(120 90 310 230)))
    (should (equal (erwm--floating-box output '(2000 . 2000) nil decoration)
                   '(100 50 1000 600)))))

(ert-deftest erwm-test-display-buffer-floating ()
  "The floating action pops up a frame that goes away with its buffer.
erwm's frame and window parameters win over the user's, so the
frame shows only the app.  The title token is kept to find the frame's
river window, and the frame's box holds the app size.  Without erwm
running the action declines."
  (let* ((made nil)
         (frame (selected-frame))
         (window (selected-window))
         (old-buffer (window-buffer window))
         (buffer (generate-new-buffer "float"))
         (connection (erwm--connection-create))
         (pop-up-frame-alist '((minibuffer . t) (left-fringe . 8)
                                (alpha . 90))))
    (puthash 1 (erwm--output-create :x 100 :y 50 :width 1000 :height 600)
             (erwm--connection-outputs connection))
    (unwind-protect
        (cl-letf (((symbol-function 'make-frame)
                   (lambda (parameters) (push parameters made) frame))
                  ((symbol-function 'erwm--frame-decoration)
                   (lambda (_frame) '(10 . 30))))
          (let ((erwm--connection nil))
            (should-not (erwm-display-buffer-floating buffer nil))
            (should-not made))
          (let ((erwm--connection connection))
            (should (eq (display-buffer buffer
                                        '(erwm-display-buffer-floating
                                          (erwm-size . (300 . 200))
                                          (window-parameters
                                           (mode-line-format . "m")
                                           (no-other-window . t))))
                        window)))
          (let* ((parameters (car made))
                 (token (alist-get 'title parameters)))
            (should (equal (cdr parameters)
                           '((erwm-made . t) (minibuffer . nil)
                             (unsplittable . t) (tab-bar-lines . 0)
                             (menu-bar-lines . 0) (tool-bar-lines . 0)
                             (internal-border-width . 0) (left-fringe . 0)
                             (right-fringe . 0) (vertical-scroll-bars . nil)
                             (horizontal-scroll-bars . nil)
                             (right-divider-width . 0)
                             (bottom-divider-width . 0) (alpha . 90))))
            (should (equal (gethash token (erwm--connection-frame-tokens
                                           connection))
                           (cons frame nil))))
          (should (window-dedicated-p window))
          (should (equal (mapcar (lambda (name) (window-parameter window name))
                                 '(mode-line-format header-line-format
                                   tab-line-format no-other-window))
                         '(none none none t)))
          (should (equal (frame-parameter frame 'erwm-floating)
                         '(445 235 310 230)))
          (let ((deleted nil))
            (cl-letf (((symbol-function 'delete-frame)
                       (lambda (frame &rest _) (setq deleted frame))))
              (funcall (frame-parameter frame 'auto-hide-function)))
            (should (eq deleted frame))))
      (set-frame-parameter frame 'auto-hide-function nil)
      (set-frame-parameter frame 'erwm-floating nil)
      (set-window-dedicated-p window nil)
      (dolist (name '(mode-line-format header-line-format tab-line-format
                       no-other-window))
        (set-window-parameter window name nil))
      (set-window-buffer window old-buffer)
      (kill-buffer buffer))))

(defun erwm-test--announce-app (compositor manager id parent size-hint)
  "Announce window ID from COMPOSITOR with PARENT and SIZE-HINT.
PARENT is a window id or nil; SIZE-HINT is the list of the four
dimensions_hint numbers.  Then start a manage sequence on MANAGER."
  (erwm-test--send-event compositor manager 'river-window-manager-v1
                         'window id)
  (erwm-test--send-event compositor id 'river-window-v1 'unreliable-pid 1)
  (erwm-test--send-event compositor id 'river-window-v1 'app-id "app")
  (erwm-test--send-event compositor id 'river-window-v1 'title
                         (format "%x" id))
  (when parent
    (erwm-test--send-event compositor id 'river-window-v1 'parent parent))
  (apply #'erwm-test--send-event compositor id 'river-window-v1
         'dimensions-hint size-hint)
  (erwm-test--send-event compositor manager 'river-window-manager-v1
                         'manage-start)
  (erwm-test--map-window compositor manager id))

(ert-deftest erwm-test-dialogs-float-by-default ()
  "A new app with a parent or a fixed size floats; others take a window.
A fixed size becomes the float's size.  A `display-buffer-alist' rule
still decides first."
  (dolist (alist-rule '(nil t))
    (let ((floated nil)
          (old-buffer (window-buffer (selected-window)))
          (display-buffer-alist
           (and alist-rule '(((category . erwm-app)
                              (display-buffer-same-window))))))
      (unwind-protect
          (cl-letf (((symbol-function 'erwm-display-buffer-floating)
                     (lambda (buffer alist)
                       (push (cons (buffer-name buffer)
                                   (alist-get 'erwm-size alist))
                             floated)
                       nil)))
            (erwm-test--with-fake-compositor
             (lambda (connection compositor)
               (let ((manager (erwm-test--manager connection)))
                 (erwm-test--announce-app compositor manager #xff000001
                                          nil '(0 0 0 0))
                 (erwm-test--announce-app compositor manager #xff000002
                                          #xff000001 '(0 0 0 0))
                 (erwm-test--announce-app compositor manager #xff000003
                                          nil '(400 300 400 300))
                 (erwm-test--announce-app compositor manager #xff000004
                                          nil '(400 300 800 600))
                 (erwm-test--wait (lambda () (get-buffer "ff000004 - app")))
                 (should (equal (reverse floated)
                                (and (not alist-rule)
                                     '(("ff000002 - app" 400 . 300)
                                       ("ff000003 - app" 400 . 300)))))))))
        (erwm-test--kill-app-buffers)
        (set-window-buffer (selected-window) old-buffer)))))

(ert-deftest erwm-test-fixed-size-floats ()
  "A fixed height floats, as in EWM and niri, and so does a fixed width
with both smallest sides set, as in mango; a size that may change does
not."
  (cl-flet ((fixed (hint) (erwm--fixed-size-p
                           (erwm--window-create :size-hint hint))))
    (should (fixed '(400 300 400 300)))
    (should (fixed '(0 300 0 300)))
    (should (fixed '(400 300 400 0)))
    (should-not (fixed '(400 0 400 0)))
    (should-not (fixed '(400 300 800 600)))
    (should-not (fixed '(0 0 0 0)))))

(ert-deftest erwm-test-new-frame-floats ()
  "A frame made by the user floats at its own size, centred, with a
token; erwm's own frames, frames erwm does not show and frames made
while erwm does not run are left alone."
  (let* ((frame (selected-frame))
         (old-title (frame-parameter frame 'title))
         (connection (erwm--connection-create))
         (shown nil))
    (puthash 1 (erwm--output-create :x 100 :y 50 :width 1000 :height 600)
             (erwm--connection-outputs connection))
    (unwind-protect
        (cl-letf (((symbol-function 'erwm--emacs-frames)
                   (lambda () shown))
                  ((symbol-function 'frame-pixel-width) (lambda (_) 400))
                  ((symbol-function 'frame-pixel-height) (lambda (_) 300)))
          (let ((erwm--connection connection))
            (erwm--float-new-frame frame)
            (should-not (frame-parameter frame 'erwm-floating))
            (setq shown (list frame))
            (set-frame-parameter frame 'erwm-made t)
            (erwm--float-new-frame frame)
            (should-not (frame-parameter frame 'erwm-floating))
            (set-frame-parameter frame 'erwm-made nil))
          (let ((erwm--connection nil))
            (erwm--float-new-frame frame)
            (should-not (frame-parameter frame 'erwm-floating)))
          (let ((erwm--connection connection))
            (erwm--float-new-frame frame))
          (should (equal (frame-parameter frame 'erwm-floating)
                         '(400 200 400 300)))
          (should (equal (gethash (frame-parameter frame 'title)
                                  (erwm--connection-frame-tokens connection))
                         (cons frame old-title))))
      (set-frame-parameter frame 'erwm-floating nil)
      (set-frame-parameter frame 'erwm-made nil)
      (set-frame-parameter frame 'title old-title))))

(ert-deftest erwm-test-float-uses-minibuffer-under-it ()
  "A float takes the minibuffer of the monitor frame under its box.
It changes only when that is another minibuffer, and not without a
frame under it."
  (let ((set nil)
        (under 'monitor-frame)
        (current 'other-minibuffer)
        (own nil))
    (cl-letf (((symbol-function 'frame-parameter)
               (lambda (_frame _name) (or own (selected-window))))
              ((symbol-function 'erwm--frame-under)
               (lambda (_connection box) (and (equal box '(0 0 10 10)) under)))
              ((symbol-function 'minibuffer-window)
               (lambda (frame)
                 (if (eq frame 'monitor-frame) 'monitor-minibuffer current)))
              ((symbol-function 'set-frame-parameter)
               (lambda (frame name value) (push (list frame name value) set))))
      (erwm--use-minibuffer-under nil 'float '(0 0 10 10))
      (should (equal set '((float minibuffer monitor-minibuffer))))
      (setq current 'monitor-minibuffer)
      (erwm--use-minibuffer-under nil 'float '(0 0 10 10))
      (should (= 1 (length set)))
      (setq current 'other-minibuffer)
      (erwm--use-minibuffer-under nil 'float '(50 50 10 10))
      (should (= 1 (length set)))
      ;; A frame with a minibuffer of its own keeps it.
      (setq own t)
      (erwm--use-minibuffer-under nil 'float '(0 0 10 10))
      (should (= 1 (length set))))))

(ert-deftest erwm-test-new-app-waits-for-map ()
  "A new app picks its own size, and gets its buffer once mapped.
erwm proposes 0 by 0, makes no buffer before the first size, and then
asks for the manage sequence that makes it.  Its size is final then."
  (let ((old-buffer (window-buffer (selected-window))))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (app #xff000004)
                 (dirty nil))
             (setq dirty (list manager (erwm-test--opcode
                                        'river-window-manager-v1
                                        'manage-dirty)))
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'window app)
             (erwm-test--send-event compositor app 'river-window-v1
                                    'app-id "foot")
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'manage-start)
             (erwm-test--wait (lambda ()
                                (erwm-test--request-arguments
                                 compositor app 'river-window-v1
                                 'propose-dimensions)))
             (should (equal (erwm-test--request-arguments
                             compositor app 'river-window-v1
                             'propose-dimensions)
                            '((0 0))))
             (should-not (erwm--window-buffer
                          (erwm--find-window connection app)))
             (should-not (member dirty (erwm-test--requests compositor)))
             (erwm-test--map-window compositor manager app)
             (erwm-test--wait (lambda ()
                                (erwm--window-buffer
                                 (erwm--find-window connection app))))
             (should (member dirty (erwm-test--requests compositor)))
             (should (equal (erwm--window-size
                             (erwm--find-window connection app))
                            '(400 . 300))))))
      (erwm-test--kill-app-buffers)
      (set-window-buffer (selected-window) old-buffer))))

(ert-deftest erwm-test-floating-apps ()
  "An app in `erwm-floating-apps' floats with no parent or fixed size;
by default the GTK portal's dialogs and picture-in-picture do."
  (let ((erwm-floating-apps (eval (car (get 'erwm-floating-apps
                                            'standard-value)))))
    (pcase-dolist (`(,app-id ,title ,floats)
                   '(("xdg-desktop-portal-gtk" "Open File" t)
                     ("zenity" "Type your password" t)
                     ("librewolf" "Picture-in-Picture" t)
                     ("foot" "foot" nil)))
      (let* ((buffer (generate-new-buffer "app"))
             (window (erwm--window-create :app-id app-id :title title
                                          :buffer buffer)))
        (unwind-protect
            (progn
              (with-current-buffer buffer (setq erwm--app window))
              (should (eq (and (erwm--floating-app-p window) t) floats))
              (should (eq (eq (caar (erwm--new-app-action window))
                              'erwm-display-buffer-floating)
                          floats)))
          (kill-buffer buffer))))))

(ert-deftest erwm-test-app-id-and-title ()
  "The app id, title and pid of a buffer's app are public; a buffer that
shows no app has none.  `erwm-app-mode-hook' already sees the app, and
the app stays known when the buffer changes its major mode."
  (let* ((window (erwm--window-create :app-id "foot" :title "shell" :pid 42))
         (seen nil)
         (erwm-app-mode-hook (list (lambda () (push (erwm-app-id) seen))))
         (buffer nil))
    (cl-letf (((symbol-function 'display-buffer) #'ignore))
      (erwm--show-new-app window))
    (setq buffer (erwm--window-buffer window))
    (unwind-protect
        (progn
          (should (equal seen '("foot")))
          (should (equal (erwm-app-id buffer) "foot"))
          (should (equal (erwm-app-title (buffer-name buffer)) "shell"))
          (should (equal (erwm-app-pid buffer) 42))
          (with-current-buffer buffer
            (fundamental-mode)
            (should (equal (erwm-app-title) "shell")))
          (with-temp-buffer
            (should-not (erwm-app-id))
            (should-not (erwm-app-title))
            (should-not (erwm-app-pid))))
      (erwm--kill-app-buffer buffer))))

(ert-deftest erwm-test-app-match ()
  "`erwm-app-match' matches an app by its exact app id and title.
It needs no regexp, ignores other buffers, takes a buffer name too,
and refuses a key that is not a string."
  (let ((app (generate-new-buffer "video - mpv"))
        (plain (generate-new-buffer "mpv")))
    (unwind-protect
        (progn
          (with-current-buffer app
            (setq erwm--app (erwm--window-create :app-id "mpv"
                                                 :title "video")))
          (pcase-dolist (`(,condition ,buffer ,expected)
                         `((,(erwm-app-match :app-id "mpv") ,app t)
                           (,(erwm-app-match :app-id "mp") ,app nil)
                           (,(erwm-app-match :title "video") ,app t)
                           (,(erwm-app-match :app-id "mpv" :title "audio")
                            ,app nil)
                           (,(erwm-app-match :app-id "mpv") ,plain nil)
                           (,(erwm-app-match :app-id "mpv")
                            ,(buffer-name app) t)))
            (should (eq (and (buffer-match-p condition buffer
                                             '(nil (category . erwm-app)))
                             t)
                        expected)))
          (should-error (erwm-app-match :app-id 'mpv)
                        :type 'wrong-type-argument))
      (kill-buffer app)
      (kill-buffer plain))))

(ert-deftest erwm-test-frame-under ()
  "The frame under a float is the one on the output under its middle.
When no output holds that point, the first output's frame is used."
  (let ((connection (erwm--connection-create)))
    (puthash 1 (erwm--output-create :x 0 :y 0 :width 1000 :height 800
                                    :window (erwm--window-create
                                             :frame 'left))
             (erwm--connection-outputs connection))
    (puthash 2 (erwm--output-create :x 1000 :y 0 :width 1000 :height 800
                                    :window (erwm--window-create
                                             :frame 'right))
             (erwm--connection-outputs connection))
    (should (eq (erwm--frame-under connection '(1200 100 300 200)) 'right))
    (should (eq (erwm--frame-under connection '(850 100 300 200)) 'right))
    (should (eq (erwm--frame-under connection '(700 100 300 200)) 'left))
    (should (eq (erwm--frame-under connection '(-900 100 300 200)) 'left))
    (should-not (erwm--frame-under (erwm--connection-create)
                                   '(0 0 10 10)))))

(defmacro erwm-test--with-toggle (floated &rest body)
  "Run BODY with erwm running on a fake connection with one output.
`erwm-display-buffer-floating' pushes (BUFFER . ALIST) onto the list
FLOATED and shows the buffer in the selected window, and
`delete-frame' pushes the frame onto FLOATED.  The selected window
and frame get back their buffer and parameters."
  (declare (indent 1))
  `(let* ((window (selected-window))
          (old-buffer (window-buffer window))
          (erwm--connection (erwm--connection-create)))
     (puthash 1 (erwm--output-create :width 1280 :height 720
                                     :window (erwm--window-create
                                              :frame (selected-frame)))
              (erwm--connection-outputs erwm--connection))
     (unwind-protect
         (cl-letf (((symbol-function 'erwm-display-buffer-floating)
                    (lambda (buffer alist)
                      (push (cons buffer alist) ,floated)
                      (set-window-buffer window buffer)
                      window))
                   ((symbol-function 'delete-frame)
                    (lambda (frame &rest _) (push frame ,floated))))
           ,@body)
       (set-frame-parameter nil 'erwm-floating nil)
       (set-window-buffer window old-buffer))))

(ert-deftest erwm-test-floating-toggle-floats ()
  "Toggling a tiled app floats it at its size; other buffers at the default.
The buffer leaves its tiled windows first."
  (let ((floated nil)
        (app (generate-new-buffer "video - mpv"))
        (plain (generate-new-buffer "notes")))
    (with-current-buffer app
      (setq erwm--app (erwm--window-create :box '(5 6 300 200))))
    (unwind-protect
        (erwm-test--with-toggle floated
          (cl-letf (((symbol-function 'replace-buffer-in-windows)
                     (lambda (buffer) (push (list 'replaced buffer) floated))))
            (dolist (buffer (list app plain))
              (set-window-buffer (selected-window) buffer)
              (with-current-buffer buffer
                (erwm-floating-toggle))))
          (should (equal (reverse floated)
                         `((replaced ,app) (,app (erwm-size . (300 . 200)))
                           (replaced ,plain) (,plain)))))
      (kill-buffer app)
      (kill-buffer plain))))

(ert-deftest erwm-test-floating-toggle-keeps-buffer-when-float-fails ()
  "When the buffer cannot float, it comes back to the selected window.
The command then says why."
  (let ((floated nil)
        (buffer (generate-new-buffer "notes")))
    (unwind-protect
        (erwm-test--with-toggle floated
          (cl-letf (((symbol-function 'erwm-display-buffer-floating)
                     #'ignore))
            (set-window-buffer (selected-window) buffer)
            (with-current-buffer buffer
              (should-error (erwm-floating-toggle) :type 'user-error))
            (should (eq (window-buffer (selected-window)) buffer))))
      (kill-buffer buffer))))

(ert-deftest erwm-test-floating-toggle-tiles ()
  "Toggling a floating buffer shows it on the frame under it, then
deletes the float.  Without erwm the command refuses."
  (let ((floated nil)
        (buffer (generate-new-buffer "notes")))
    (unwind-protect
        (progn
          (let ((erwm--connection nil))
            (should (equal (cadr (should-error (erwm-floating-toggle)
                                               :type 'user-error))
                           "erwm: Not running")))
          (erwm-test--with-toggle floated
            (set-frame-parameter nil 'erwm-floating '(10 20 300 200))
            (with-current-buffer buffer
              (erwm-floating-toggle))
            (should (eq (window-buffer (selected-window)) buffer))
            (should (equal floated (list (selected-frame))))
            (should (equal (buffer-local-value 'erwm--floating-size buffer)
                           '(300 . 200)))))
      (kill-buffer buffer))))

(ert-deftest erwm-test-floating-toggle-remembers-size ()
  "A buffer floats again at the size it had as a float, not as a tile."
  (let ((floated nil)
        (app (generate-new-buffer "video - mpv")))
    (with-current-buffer app
      (setq erwm--app (erwm--window-create :box '(5 6 300 200)))
      (setq erwm--floating-size '(640 . 480)))
    (unwind-protect
        (erwm-test--with-toggle floated
          (cl-letf (((symbol-function 'replace-buffer-in-windows) #'ignore))
            (set-window-buffer (selected-window) app)
            (with-current-buffer app
              (erwm-floating-toggle)))
          (should (equal floated `((,app (erwm-size . (640 . 480)))))))
      (kill-buffer app))))

(ert-deftest erwm-test-floating-frame-above-tiles ()
  "A floating frame goes in its box on top; its app goes just above it.
A new floating frame takes the keyboard once and gets a border, and
the minibuffer of the monitor under it.  It never shows an output,
and erwm never retires it."
  (let ((erwm-floating-border-width 3)
        (minibuffer-boxes nil)
        (old-title (frame-parameter (selected-frame) 'title))
        (old-buffer (window-buffer (selected-window)))
        (float-window (frame-selected-window (selected-frame)))
        (selected 0)
        (made nil)
        (deleted nil))
    (set-frame-parameter (selected-frame) 'erwm-floating '(10 20 300 200))
    (set-frame-parameter (selected-frame) 'erwm-made t)
    (set-face-background 'erwm-floating-border "#102030")
    (unwind-protect
        (cl-letf (((symbol-function 'make-frame)
                   (lambda (parameters) (push parameters made) nil))
                  ((symbol-function 'delete-frame)
                   (lambda (frame &rest _) (push frame deleted)))
                  ((symbol-function 'erwm--use-minibuffer-under)
                   (lambda (_connection _frame box)
                     (push box minibuffer-boxes)))
                  ((symbol-function 'erwm--emacs-frames)
                   (lambda () (list (selected-frame) 'other-frame)))
                  ((symbol-function 'select-window)
                   (let ((select-window (symbol-function 'select-window)))
                     (lambda (window &rest arguments)
                       (when (eq window float-window)
                         (cl-incf selected))
                       (apply select-window window arguments)))))
          (erwm-test--with-fake-compositor
           (lambda (connection compositor)
             (let* ((manager (erwm-test--manager connection))
                    (output #xff000001)
                    (frame #xff000003)
                    (app #xff000004))
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'output output)
               (erwm-test--send-event compositor output 'river-output-v1
                                      'dimensions 1280 720)
               (erwm-test--announce-frame connection compositor manager frame)
               (erwm-test--announce-window compositor manager app "foot"
                                           "shell")
               (erwm-test--wait (lambda ()
                                  (erwm-test--request-arguments
                                   compositor app 'river-window-v1
                                   'set-clip-box)))
               (let ((frame-node (erwm--window-node
                                  (erwm--find-window connection frame)))
                     (app-node (erwm--window-node
                                (erwm--find-window connection app)))
                     (edges (window-body-pixel-edges (selected-window))))
                 (should (equal (erwm-test--request-arguments
                                 compositor frame 'river-window-v1
                                 'propose-dimensions)
                                '((300 200))))
                 (should (equal (erwm-test--request-arguments
                                 compositor frame-node 'river-node-v1
                                 'set-position)
                                '((10 20))))
                 (should (erwm-test--request-arguments
                          compositor frame-node 'river-node-v1 'place-top))
                 (should (equal (erwm-test--request-arguments
                                 compositor app-node 'river-node-v1
                                 'set-position)
                                (list (list (+ 10 (nth 0 edges))
                                            (+ 20 (nth 1 edges))))))
                 (should (equal (erwm-test--request-arguments
                                 compositor app-node 'river-node-v1
                                 'place-above)
                                (list (list frame-node))))
                 ;; The app in a float is tiled too; the floating frame is
                 ;; not, so river-scenefx blurs what is behind it live.
                 (should (equal (erwm-test--request-arguments
                                 compositor app 'river-window-v1 'set-tiled)
                                '((15))))
                 (should-not (erwm-test--request-arguments
                              compositor frame 'river-window-v1 'set-tiled)))
               (should (= selected 1))
               (should (member '(10 20 300 200) minibuffer-boxes))
               (should (equal (erwm-test--request-arguments
                               compositor frame 'river-window-v1
                               'set-borders)
                              (list (list 15 3 (* 4112 65537) (* 8224 65537)
                                          (* 12336 65537) #xffffffff))))
               ;; A float that moves keeps the keyboard where it is.
               (set-frame-parameter (selected-frame) 'erwm-floating
                                    '(30 40 300 200))
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'manage-start)
               (erwm-test--wait
                (lambda ()
                  (member '(30 40) (erwm-test--request-arguments
                                    compositor
                                    (erwm--window-node
                                     (erwm--find-window connection frame))
                                    'river-node-v1 'set-position))))
               (erwm-test--wait (lambda () made))
               (accept-process-output nil 0.1)
               (should-not deleted)
               (should (= selected 1))))))
      (set-face-background 'erwm-floating-border 'unspecified)
      (set-frame-parameter (selected-frame) 'erwm-floating nil)
      (set-frame-parameter (selected-frame) 'erwm-made nil)
      (set-frame-parameter (selected-frame) 'title old-title)
      (erwm-test--kill-app-buffers)
      (set-window-buffer (selected-window) old-buffer))))

(ert-deftest erwm-test-left-float-goes-away ()
  "A floating frame goes away once its app shows in another window.
It stays while the app shows in it, and a float of a plain buffer
stays too.  The buffer keeps the float's size."
  (let ((deleted nil)
        (app (generate-new-buffer "video - mpv"))
        (plain (generate-new-buffer "notes"))
        (config (current-window-configuration))
        (connection (erwm--connection-create)))
    (puthash 1 (erwm--window-create :frame (selected-frame))
             (erwm--connection-windows connection))
    (with-current-buffer app
      (setq erwm--app (erwm--window-create :buffer app)))
    (set-frame-parameter nil 'erwm-floating '(10 20 300 200))
    (unwind-protect
        (cl-letf (((symbol-function 'delete-frame)
                   (lambda (frame &rest _) (push frame deleted))))
          (delete-other-windows)
          (dolist (buffer (list app plain))
            (set-window-buffer (selected-window) buffer)
            (erwm--manage-left-floats connection)
            (select-window (split-window))
            (unless (eq buffer app)
              (erwm--manage-left-floats connection))
            (accept-process-output nil 0.05)
            (should-not deleted)
            (delete-other-windows))
          ;; A tiled frame stays when its app moves to a split.
          (set-frame-parameter nil 'erwm-floating nil)
          (set-window-buffer (selected-window) app)
          (select-window (split-window))
          (erwm--manage-left-floats connection)
          (accept-process-output nil 0.05)
          (should-not deleted)
          (delete-other-windows)
          (set-frame-parameter nil 'erwm-floating '(10 20 300 200))
          (should (memq #'erwm--manage-left-floats erwm--manage-functions))
          (set-window-buffer (selected-window) app)
          (select-window (split-window))
          (erwm--manage-left-floats connection)
          (erwm-test--wait (lambda () deleted))
          (should (equal deleted (list (selected-frame))))
          (should (equal (buffer-local-value 'erwm--floating-size app)
                         '(300 . 200))))
      (set-frame-parameter nil 'erwm-floating nil)
      (set-window-configuration config)
      (kill-buffer app)
      (kill-buffer plain))))

;;; Layer shell

(ert-deftest erwm-test-frame-covers-free-area ()
  "Each output and seat gets a layer shell object; the frame covers the area
panels leave.  Layer surfaces open on the selected frame's output, set
once.  Removing a seat or an output destroys its layer object."
  (let ((old-title (frame-parameter (selected-frame) 'title)))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let* ((manager (erwm-test--manager connection))
                  (layer-shell (erwm--connection-layer-shell connection))
                  (output #xff000001)
                  (seat #xff000002)
                  (frame #xff000003))
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'output output)
             (erwm-test--send-event compositor output 'river-output-v1
                                    'dimensions 1280 720)
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'seat seat)
             (erwm-test--wait (lambda ()
                                (erwm-test--request-arguments
                                 compositor layer-shell
                                 'river-layer-shell-v1 'get-seat)))
             (let ((layer (erwm--output-layer
                           (gethash output (erwm--connection-outputs
                                            connection)))))
               (should (equal (cdr (car (erwm-test--request-arguments
                                         compositor layer-shell
                                         'river-layer-shell-v1 'get-output)))
                              (list output)))
               (erwm-test--send-event compositor layer
                                      'river-layer-shell-output-v1
                                      'non-exclusive-area 0 30 1280 690)
               (erwm-test--announce-frame connection compositor manager frame)
               (erwm-test--wait (lambda ()
                                  (erwm-test--request-arguments
                                   compositor frame 'river-window-v1
                                   'propose-dimensions)))
               (should (equal (erwm-test--request-arguments
                               compositor frame 'river-window-v1
                               'propose-dimensions)
                              '((1280 690))))
               (should (equal (erwm-test--request-arguments
                               compositor
                               (erwm--window-node
                                (erwm--find-window connection frame))
                               'river-node-v1 'set-position)
                              '((0 30))))
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'manage-start)
               (erwm-test--wait (lambda ()
                                  (= 2 (cl-count
                                        (list manager
                                              (erwm-test--opcode
                                               'river-window-manager-v1
                                               'manage-finish))
                                        (erwm-test--requests compositor)
                                        :test #'equal))))
               (should (= 1 (length (erwm-test--request-arguments
                                     compositor layer
                                     'river-layer-shell-output-v1
                                     'set-default))))
               (let ((layer-seat (gethash seat (erwm--connection-layer-seats
                                                connection))))
                 (should layer-seat)
                 (erwm-test--send-event compositor seat 'river-seat-v1
                                        'removed)
                 (erwm-test--send-event compositor output 'river-output-v1
                                        'removed)
                 (erwm-test--wait (lambda ()
                                    (erwm-test--request-arguments
                                     compositor layer
                                     'river-layer-shell-output-v1
                                     'destroy)))
                 (should (erwm-test--request-arguments
                          compositor layer-seat
                          'river-layer-shell-seat-v1 'destroy)))))))
      (set-frame-parameter (selected-frame) 'title old-title))))

(ert-deftest erwm-test-layer-surface-keeps-focus ()
  "erwm leaves the keys with a layer surface that holds them.
An exclusive one keeps them until focus_none; a non-exclusive one
until the user clicks a window."
  (let ((old-title (frame-parameter (selected-frame) 'title))
        (old-config (current-window-configuration)))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (seat #xff000002)
                 (frame #xff000003)
                 (app #xff000004))
             (cl-flet ((focuses ()
                         (erwm-test--request-arguments
                          compositor seat 'river-seat-v1 'focus-window))
                       (finishes ()
                         (cl-count (list manager (erwm-test--opcode
                                                  'river-window-manager-v1
                                                  'manage-finish))
                                   (erwm-test--requests compositor)
                                   :test #'equal))
                       (layer-event (event)
                         (erwm-test--send-event
                          compositor (gethash seat (erwm--connection-layer-seats
                                                    connection))
                          'river-layer-shell-seat-v1 event)))
               (cl-flet ((manage ()
                           (let ((before (finishes)))
                             (erwm-test--send-event compositor manager
                                                    'river-window-manager-v1
                                                    'manage-start)
                             (erwm-test--wait (lambda ()
                                                (> (finishes) before))))))
                 (erwm-test--send-event compositor manager
                                        'river-window-manager-v1 'output
                                        #xff000001)
                 (erwm-test--send-event compositor manager
                                        'river-window-manager-v1 'seat seat)
                 (erwm-test--announce-frame connection compositor manager
                                            frame)
                 (erwm-test--announce-window compositor manager app "foot"
                                             "shell")
                 (erwm-test--wait (lambda () (equal (car (last (focuses)))
                                                    (list app))))
                 (let ((count (length (focuses)))
                       (app-window (selected-window)))
                   ;; Exclusive: no focus request, even when the target
                   ;; changes.
                   (layer-event 'focus-exclusive)
                   (select-window (split-window))
                   (switch-to-buffer "*scratch*")
                   (manage)
                   (should (= count (length (focuses))))
                   ;; focus_none: erwm sends its focus again, even to
                   ;; the window it had before.
                   (select-window app-window)
                   (layer-event 'focus-none)
                   (manage)
                   (should (= (1+ count) (length (focuses))))
                   (should (equal (car (last (focuses))) (list app)))
                   ;; Non-exclusive: kept until the user acts; a click,
                   ;; even on the focused app, takes the keys back.
                   (setq count (length (focuses)))
                   (layer-event 'focus-non-exclusive)
                   (manage)
                   (should (= count (length (focuses))))
                   (erwm-test--send-event compositor seat 'river-seat-v1
                                          'window-interaction app)
                   (manage)
                   (should (= (1+ count) (length (focuses))))
                   (should (equal (car (last (focuses))) (list app)))
                   ;; From exclusive to non-exclusive: a click works again.
                   (setq count (length (focuses)))
                   (layer-event 'focus-exclusive)
                   (layer-event 'focus-non-exclusive)
                   (erwm-test--send-event compositor seat 'river-seat-v1
                                          'window-interaction app)
                   (manage)
                   (should (= (1+ count) (length (focuses))))))))))
      (set-frame-parameter (selected-frame) 'title old-title)
      (erwm-test--kill-app-buffers)
      (set-window-configuration old-config))))

(ert-deftest erwm-test-float-centred-in-free-area ()
  "A float is centred in the area panels leave, not on the whole output."
  (let ((output (erwm--output-create :x 0 :y 0 :width 1000 :height 600
                                     :free-area '(0 40 1000 560))))
    (should (equal (erwm--floating-box output '(400 . 200) nil '(0 . 0))
                   '(300 220 400 200)))))

;;; Output configuration

(ert-deftest erwm-test-guess-scale ()
  "The scale guess follows niri's rule and its test monitors.
Sizes in millimetres for 16:9 screens of the named diagonal."
  (pcase-dolist (`(,size ,pixels ,expected)
                 '(((598 . 336) (3840 . 2160) 1.5)    ; 27" 4K
                   ((553 . 311) (3840 . 2160) 1.5)    ; 25" 4K, ideal 1.60
                   ((509 . 286) (3840 . 2160) 1.75)   ; 23" 4K, ideal 1.74
                   ((509 . 286) (1920 . 1080) 1.0)    ; 23" 1080p
                   ((65 . 130) (720 . 1440) 1.5)      ; Librem 5: 2 is too small
                   ((302 . 189) (2880 . 1800) 1.75)   ; 14" laptop: 135 dpi aim
                   ((0 . 0) (1920 . 1080) 1.0)        ; size unknown
                   ((0 . 300) (1920 . 1080) 1.0)))    ; half unknown
    (should (equal (list size pixels (erwm--guess-scale size pixels))
                   (list size pixels expected)))))

(ert-deftest erwm-test-head-setting ()
  "A monitor's setting is found by connector or by make, model and serial."
  (let ((head (erwm--head-create :name "DP-1" :make "Dell" :model "U2722D"
                                 :serial "ABC123")))
    (let ((erwm-output-config '(("DP-1" :scale 1.25))))
      (should (equal (erwm--head-setting head) '(:scale 1.25))))
    (let ((erwm-output-config '(("Dell U2722D ABC123" :scale 2))))
      (should (equal (erwm--head-setting head) '(:scale 2))))
    (let ((erwm-output-config '(("HDMI-A-1" :scale 2))))
      (should-not (erwm--head-setting head)))))

(defun erwm-test--announce-heads (compositor connection serial)
  "Announce a 27 inch 4K monitor eDP-1, on, and a second monitor, off.
Then send done with SERIAL from COMPOSITOR to CONNECTION."
  (let ((manager (erwm--connection-output-manager connection)))
    (erwm-test--send-event compositor manager 'zwlr-output-manager-v1
                           'head #xff000020)
    (erwm-test--send-event compositor #xff000020 'zwlr-output-head-v1
                           'name "eDP-1")
    (erwm-test--send-event compositor #xff000020 'zwlr-output-head-v1
                           'physical-size 598 336)
    (erwm-test--send-event compositor #xff000020 'zwlr-output-head-v1
                           'mode #xff000021)
    (erwm-test--send-event compositor #xff000021 'zwlr-output-mode-v1
                           'size 3840 2160)
    (erwm-test--send-event compositor #xff000020 'zwlr-output-head-v1
                           'current-mode #xff000021)
    (erwm-test--send-event compositor #xff000020 'zwlr-output-head-v1
                           'enabled 1)
    (erwm-test--send-event compositor #xff000020 'zwlr-output-head-v1
                           'scale 1.0)
    (erwm-test--send-event compositor manager 'zwlr-output-manager-v1
                           'head #xff000030)
    (erwm-test--send-event compositor #xff000030 'zwlr-output-head-v1
                           'name "HDMI-A-1")
    (erwm-test--send-event compositor #xff000030 'zwlr-output-head-v1
                           'enabled 0)
    (erwm-test--send-event compositor manager 'zwlr-output-manager-v1
                           'done serial)))

(defun erwm-test--output-configurations (compositor connection)
  "Return the (ID SERIAL) of each create_configuration COMPOSITOR got."
  (erwm-test--request-arguments compositor
                                (erwm--connection-output-manager connection)
                                'zwlr-output-manager-v1
                                'create-configuration))

(ert-deftest erwm-test-new-monitor-gets-its-scale ()
  "A new monitor gets its scale in a configuration that names every monitor.
The guess applies without a setting, a setting wins over it, and with
the guess off and no setting erwm sends nothing.  A monitor is handled
once; a cancelled configuration is tried again at the next done."
  (pcase-dolist (`(,config ,guess ,expected)
                 '((nil t 1.5) ((("eDP-1" :scale 1.25)) t 1.25) (nil nil nil)
                   ;; A monitor at the wanted scale needs no configuration.
                   ((("eDP-1" :scale 1.0)) t nil)))
    (let ((erwm-output-config config)
          (erwm-output-guess-scale guess))
      (erwm-test--with-fake-compositor
       (lambda (connection compositor)
         (erwm-test--manager connection)
         (erwm-test--announce-heads compositor connection 7)
         (if (not expected)
             (progn (accept-process-output nil 0.1)
                    (should-not (erwm-test--output-configurations
                                 compositor connection)))
           (erwm-test--wait (lambda ()
                              (erwm-test--output-configurations compositor
                                                                connection)))
           (let* ((configuration (car (car (erwm-test--output-configurations
                                            compositor connection))))
                  (enabled (erwm-test--request-arguments
                            compositor configuration
                            'zwlr-output-configuration-v1 'enable-head)))
             (erwm-test--wait (lambda ()
                                (erwm-test--request-arguments
                                 compositor configuration
                                 'zwlr-output-configuration-v1 'apply)))
             (should (equal (cdr (car (erwm-test--output-configurations
                                       compositor connection)))
                            '(7)))
             (should (equal (mapcar #'cadr enabled) '(#xff000020)))
             (should (equal (erwm-test--request-arguments
                             compositor configuration
                             'zwlr-output-configuration-v1 'disable-head)
                            '((#xff000030))))
             (should (equal (erwm-test--request-arguments
                             compositor (car (car enabled))
                             'zwlr-output-configuration-head-v1 'set-scale)
                            (list (list expected))))
             ;; Cancelled: destroyed, and tried again at the next done.
             (erwm-test--send-event compositor configuration
                                    'zwlr-output-configuration-v1 'cancelled)
             (erwm-test--send-event compositor
                                    (erwm--connection-output-manager
                                     connection)
                                    'zwlr-output-manager-v1 'done 8)
             (erwm-test--wait (lambda ()
                                (= 2 (length (erwm-test--output-configurations
                                              compositor connection)))))
             (should (erwm-test--request-arguments
                      compositor configuration
                      'zwlr-output-configuration-v1 'destroy))
             ;; Succeeded: no third configuration at the next done.
             (let ((second (car (nth 1 (erwm-test--output-configurations
                                        compositor connection)))))
               (erwm-test--send-event compositor second
                                      'zwlr-output-configuration-v1
                                      'succeeded)
               (erwm-test--send-event compositor
                                      (erwm--connection-output-manager
                                       connection)
                                      'zwlr-output-manager-v1 'done 9)
               (erwm-test--wait (lambda ()
                                  (erwm-test--request-arguments
                                   compositor second
                                   'zwlr-output-configuration-v1 'destroy)))
               (accept-process-output nil 0.1)
               (should (= 2 (length (erwm-test--output-configurations
                                     compositor connection))))))))))))

(ert-deftest erwm-test-output-set-scale ()
  "The command sets a monitor's scale now, through one configuration.
It refuses without erwm, for a monitor that is off or unknown, for a
scale of 0, and while a change still waits for river."
  (let ((erwm--connection nil))
    (should (equal (cadr (should-error (erwm-output-set-scale "eDP-1" 2)
                                       :type 'user-error))
                   "erwm: Not running")))
  (let ((erwm-output-config nil)
        (erwm-output-guess-scale t))
    (erwm-test--with-fake-compositor
     (lambda (connection compositor)
       (erwm-test--manager connection)
       (erwm-test--announce-heads compositor connection 7)
       (erwm-test--wait (lambda ()
                          (erwm-test--output-configurations compositor
                                                            connection)))
       (let ((erwm--connection connection))
         (should (equal (cadr (should-error (erwm-output-set-scale "eDP-1" 2)
                                            :type 'user-error))
                        "erwm: A monitor change still waits for river"))
         (erwm-test--send-event compositor
                                (car (car (erwm-test--output-configurations
                                           compositor connection)))
                                'zwlr-output-configuration-v1 'succeeded)
         (erwm-test--wait (lambda ()
                            (not (erwm--connection-output-change connection))))
         (dolist (bad '(("HDMI-A-1" 2) ("DP-9" 2) ("eDP-1" 0)))
           (should-error (apply #'erwm-output-set-scale bad)
                         :type 'user-error))
         (erwm-output-set-scale "eDP-1" 2)
         (erwm-test--wait (lambda ()
                            (= 2 (length (erwm-test--output-configurations
                                          compositor connection)))))
         (let* ((configuration (car (nth 1 (erwm-test--output-configurations
                                             compositor connection))))
                (head-configuration
                 (car (car (erwm-test--request-arguments
                            compositor configuration
                            'zwlr-output-configuration-v1 'enable-head)))))
           (erwm-test--wait (lambda ()
                              (erwm-test--request-arguments
                               compositor head-configuration
                               'zwlr-output-configuration-head-v1
                               'set-scale)))
           (should (equal (erwm-test--request-arguments
                           compositor head-configuration
                           'zwlr-output-configuration-head-v1 'set-scale)
                          '((2.0))))))))))

;;; Clipboard

(defun erwm-test--clipboard-line (text)
  "Return the watcher's line for TEXT, as the script prints it."
  (concat (base64-encode-string (encode-coding-string text 'utf-8) t) "\n"))

(ert-deftest erwm-test-clipboard-into-kill-ring ()
  "Each new clipboard text goes to the front of the kill ring.
A line may come in pieces.  Empty text, text that is too large and a
repeat of the front are left out.  The text never goes back out."
  (let* ((kill-ring nil)
         (kill-ring-yank-pointer nil)
         (sent nil)
         (interprogram-cut-function (lambda (text) (push text sent)))
         (process (make-pipe-process :name "erwm-test-pipe" :noquery t))
         (line (erwm-test--clipboard-line "héllo\nworld")))
    (unwind-protect
        (progn
          (erwm--clipboard-filter process (substring line 0 3))
          (erwm--clipboard-filter process (substring line 3 6))
          (should-not kill-ring)
          (erwm--clipboard-filter process (substring line 6))
          (should (equal kill-ring '("héllo\nworld")))
          (erwm--clipboard-filter
           process (concat line (erwm-test--clipboard-line "")))
          (should (equal kill-ring '("héllo\nworld")))
          (let ((erwm--clipboard-max-bytes 4))
            (erwm--clipboard-filter
             process (erwm-test--clipboard-line "too long")))
          (should (equal kill-ring '("héllo\nworld")))
          (erwm--clipboard-filter process (erwm-test--clipboard-line "next"))
          (should (equal kill-ring '("next" "héllo\nworld")))
          (should-not sent))
      (delete-process process)
      (when-let* ((buffer (process-buffer process)))
        (kill-buffer buffer)))))

(ert-deftest erwm-test-clipboard-echo-of-a-kill ()
  "A kill that comes back from the clipboard without faces is no new entry."
  (let ((kill-ring nil)
        (kill-ring-yank-pointer nil)
        (interprogram-cut-function nil)
        (interprogram-paste-function nil))
    (kill-new (propertize "hello" 'face 'bold))
    (erwm--clipboard-add "hello")
    (should (= 1 (length kill-ring)))))

(defmacro erwm-test--with-stub-processes (made &rest body)
  "Run BODY with process functions stubbed; MADE collects each process.
Each element is (COMMAND ENVIRONMENT SENT-DATA)."
  (declare (indent 1))
  `(let ((process (make-symbol "process")))
     (cl-letf (((symbol-function 'make-process)
                (lambda (&rest arguments)
                  (push (list (plist-get arguments :command)
                              process-environment nil)
                        ,made)
                  process))
               ((symbol-function 'process-send-string)
                (lambda (_process data)
                  (setf (nth 2 (car ,made)) data)))
               ((symbol-function 'process-send-eof) #'ignore)
               ((symbol-function 'run-at-time) #'ignore))
       ,@body)))

(ert-deftest erwm-test-kill-goes-to-clipboard ()
  "A kill goes out with wl-copy on erwm's display, as UTF-8."
  (let ((made nil)
        (erwm--connection (erwm--connection-create :display "wayland-river")))
    (erwm-test--with-stub-processes made
      (erwm--clipboard-copy "héllo"))
    (pcase-let ((`((,command ,environment ,data)) made))
      (should (equal command '("wl-copy")))
      (should (equal data (encode-coding-string "héllo" 'utf-8)))
      (should (equal (car environment) "WAYLAND_DISPLAY=wayland-river")))))

(ert-deftest erwm-test-clipboard-start-and-stop ()
  "The sync starts a watcher on erwm's display and takes the interprogram
functions; stopping gives them back.  Without the tools, or with
`erwm-clipboard' nil, nothing changes."
  (let* ((erwm--connection (erwm--connection-create :display "wayland-river"))
         (interprogram-cut-function #'gui-select-text)
         (interprogram-paste-function #'gui-selection-value)
         (made nil))
    (erwm-test--with-stub-processes made
      (cl-letf (((symbol-function 'executable-find) #'ignore))
        (let ((erwm-clipboard t))
          (erwm--start-clipboard)))
      (let ((erwm-clipboard nil))
        (erwm--start-clipboard))
      (should-not made)
      (should (eq interprogram-cut-function #'gui-select-text))
      (cl-letf (((symbol-function 'executable-find) (lambda (_) t)))
        (let ((erwm-clipboard t))
          (erwm--start-clipboard))))
    (should (equal (car (car made))
                   (list "wl-paste" "--type" "text" "--watch"
                         "sh" "-c" erwm--clipboard-script)))
    (should (equal (car (nth 1 (car made))) "WAYLAND_DISPLAY=wayland-river"))
    (should (eq interprogram-cut-function #'erwm--clipboard-copy))
    (should (eq interprogram-paste-function #'ignore))
    (erwm--stop-clipboard)
    (should (eq interprogram-cut-function #'gui-select-text))
    (should (eq interprogram-paste-function #'gui-selection-value))))

;;; Session setup

(defun erwm-test--systemd-call (method &rest arguments)
  "Return the D-Bus call of systemd's METHOD with ARGUMENTS, as stubbed."
  (append (list :session "org.freedesktop.systemd1"
                "/org/freedesktop/systemd1"
                "org.freedesktop.systemd1.Manager" method)
          arguments))

(defconst erwm-test--scope-call
  (erwm-test--systemd-call
   "StartTransientUnit" (format "erwm-session-%d.scope" (emacs-pid)) "fail"
   `(:array
     (:struct "Description" (:variant "erwm session"))
     (:struct "PIDs" (:variant (:array :uint32 ,(emacs-pid))))
     (:struct "BindsTo" (:variant (:array "graphical-session.target")))
     (:struct "Before" (:variant (:array "graphical-session.target")))
     (:struct "Wants" (:variant (:array "graphical-session-pre.target")))
     (:struct "After" (:variant (:array "graphical-session-pre.target"))))
   '(:array :signature "(sa(sv))"))
  "The call that puts this Emacs in its session scope.")

(ert-deftest erwm-test-export-environment ()
  "erwm gives the session bus and systemd its display and desktop name.
A desktop name the user set is kept; without systemd only the bus is
told; with `erwm-session-setup' nil nothing happens."
  (let ((connection (erwm--connection-create :display "wayland-river"))
        (calls nil))
    (let ((process-environment (list "XDG_CURRENT_DESKTOP")))
      (erwm-test--with-stub-bus calls t
        (erwm--set-up-session connection))
      (should-not calls)
      (should-not (getenv "XDG_CURRENT_DESKTOP"))
      (erwm-test--with-stub-bus calls t
        (let ((erwm-session-setup t))
          (erwm--set-up-session connection)))
      (should (equal (getenv "XDG_CURRENT_DESKTOP") "erwm:river:wlroots")))
    (should (equal (reverse calls)
                   `((:session "WAYLAND_DISPLAY" "wayland-river")
                     (:session "XDG_CURRENT_DESKTOP" "erwm:river:wlroots")
                     ,(erwm-test--systemd-call
                       "SetEnvironment"
                       '(:array "WAYLAND_DISPLAY=wayland-river"
                                "XDG_CURRENT_DESKTOP=erwm:river:wlroots"))
                     ,erwm-test--scope-call
                     ,(erwm-test--systemd-call
                       "TryRestartUnit" "xdg-desktop-portal.service"
                       "replace"))))
    (setq calls nil)
    (let ((process-environment (list "XDG_CURRENT_DESKTOP=sway")))
      (erwm-test--with-stub-bus calls nil
        (let ((erwm-session-setup t))
          (erwm--set-up-session connection))))
    (should (equal (reverse calls)
                   '((:session "WAYLAND_DISPLAY" "wayland-river")
                     (:session "XDG_CURRENT_DESKTOP" "sway"))))))

(ert-deftest erwm-test-session-of-another-desktop ()
  "With a graphical session active already, erwm changes nothing.
That session belongs to another desktop, as around a nested river."
  (let ((connection (erwm--connection-create :display "wayland-river"))
        (process-environment (list "XDG_CURRENT_DESKTOP"))
        (calls nil))
    (erwm-test--with-stub-bus calls (list "graphical-session.target")
      (let ((erwm-session-setup t)
            (inhibit-message t))
        (erwm--set-up-session connection)))
    (should-not calls)
    (should-not (getenv "XDG_CURRENT_DESKTOP"))))

(ert-deftest erwm-test-session-owner-named-and-stale-scope-ignored ()
  "erwm names the unit of another desktop and leaves its session alone.
The scope of an erwm session that ended does not count: erwm sets the
session up again."
  (let ((connection (erwm--connection-create :display "wayland-river"))
        (process-environment (list "XDG_CURRENT_DESKTOP"))
        (calls nil)
        (said nil))
    (cl-letf (((symbol-function 'message)
               (lambda (format &rest arguments)
                 (push (apply #'format-message format arguments) said))))
      (let ((erwm-test--bound-by '("erwm-session-1.scope" "ewm.service")))
        (erwm-test--with-stub-bus calls (list "graphical-session.target")
          (let ((erwm-session-setup t))
            (erwm--set-up-session connection)))))
    (should-not calls)
    (should (string-prefix-p "erwm: ewm.service runs this" (car said)))
    (let ((erwm-test--bound-by '("erwm-session-1.scope")))
      (erwm-test--with-stub-bus calls (list "graphical-session.target")
        (let ((erwm-session-setup t))
          (erwm--set-up-session connection))))
    (should (equal (getenv "XDG_CURRENT_DESKTOP") "erwm:river:wlroots"))
    (should (member erwm-test--scope-call calls))))

(ert-deftest erwm-test-session-of-this-emacs ()
  "A new start of erwm in the Emacs that runs the session sends the
environment again, and starts no second scope."
  (let ((connection (erwm--connection-create :display "wayland-river"))
        (process-environment (list "XDG_CURRENT_DESKTOP=erwm"))
        (calls nil))
    (erwm-test--with-stub-bus calls
        (list "graphical-session.target"
              (format "erwm-session-%d.scope" (emacs-pid)))
      (let ((erwm-session-setup t))
        (erwm--set-up-session connection)))
    (should (equal (reverse calls)
                   `((:session "WAYLAND_DISPLAY" "wayland-river")
                     (:session "XDG_CURRENT_DESKTOP" "erwm")
                     ,(erwm-test--systemd-call
                       "SetEnvironment"
                       '(:array "WAYLAND_DISPLAY=wayland-river"
                                "XDG_CURRENT_DESKTOP=erwm")))))))

(ert-deftest erwm-test-export-environment-warns ()
  "A D-Bus failure warns, and erwm starts anyway."
  (let ((connection (erwm--connection-create :display "wayland-river"))
        (process-environment (list "XDG_CURRENT_DESKTOP=erwm"))
        (warnings nil))
    (cl-letf (((symbol-function 'dbus-list-known-names)
               (lambda (&rest _) (signal 'dbus-error '("No session bus"))))
              ((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings))))
      (let ((erwm-session-setup t))
        (erwm--set-up-session connection)))
    (should (equal warnings '("Portals and other D-Bus services may not \
find erwm: No session bus")))))

;;; Input devices

(defun erwm-test--announce-input (connection id type name)
  "Announce input device ID on CONNECTION with TYPE and NAME, as river does."
  (erwm--on-input-device connection nil id)
  (erwm--on-input-device-type connection id type)
  (erwm--on-input-device-name connection id name)
  (erwm--on-input-device-done connection id))

(ert-deftest erwm-test-keyboard-repeat ()
  "A keyboard gets its repeat from its name entry, else its kind's entry,
else river's own default; a bad value warns and keeps the default."
  (let ((connection (erwm--connection-create))
        (sent nil)
        (warnings nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings))))
      (erwm-test--with-stub-send sent
        (let ((erwm-input-config nil))
          (erwm-test--announce-input connection 20 0 "kbd"))
        (let ((erwm-input-config '((keyboard :repeat-rate 50))))
          (erwm-test--announce-input connection 21 0 "kbd"))
        (let ((erwm-input-config '((keyboard :repeat-rate 50)
                                   ("kbd" :repeat-delay 300))))
          (erwm-test--announce-input connection 22 0 "kbd"))
        (let ((erwm-input-config '((keyboard :repeat-rate -5
                                             :repeat-delay 2.5))))
          (erwm-test--announce-input connection 23 0 "kbd"))))
    (should (equal (reverse sent)
                   '((20 set-repeat-info 40 400)
                     (21 set-repeat-info 50 400)
                     (22 set-repeat-info 40 300)
                     (23 set-repeat-info 40 400))))
    (should (= (length warnings) 2))))

(ert-deftest erwm-test-pointer-scroll-factor ()
  "A pointer gets its scroll factor; a touch device gets nothing."
  (let ((connection (erwm--connection-create))
        (erwm-input-config '((mouse :scroll-factor 0.5)))
        (sent nil))
    (erwm-test--with-stub-send sent
      (erwm-test--announce-input connection 20 1 "mouse")
      (erwm-test--announce-input connection 21 2 "screen"))
    (should (equal sent '((20 set-scroll-factor 0.5))))))

(ert-deftest erwm-test-input-config-applies-at-once ()
  "Setting `erwm-input-config' sends every device its settings again;
a removed device is destroyed and forgotten."
  (let ((connection (erwm--connection-create))
        (old (default-toplevel-value 'erwm-input-config))
        (sent nil))
    (unwind-protect
        (erwm-test--with-stub-send sent
          (erwm-test--announce-input connection 20 0 "kbd")
          (let ((erwm--connection connection))
            (customize-set-variable 'erwm-input-config
                                    '((keyboard :repeat-rate 30))))
          (should (equal (car sent) '(20 set-repeat-info 30 400)))
          (erwm--on-input-device-removed connection 20)
          (should (equal (car sent) '(20 destroy)))
          (should-not (erwm--find-input-device connection 20)))
      (set-default-toplevel-value 'erwm-input-config old))))

(defun erwm-test--announce-libinput (connection id input-device facts)
  "Announce libinput device ID of INPUT-DEVICE on CONNECTION with FACTS.
FACTS is a plist such as (:tap-support 1 :tap-current 0), sent as
river sends it, then done."
  (erwm--on-libinput-input-device connection id input-device)
  (cl-loop for (key value) on facts by #'cddr
           do (erwm--note-libinput-fact connection id key value))
  (erwm--on-libinput-done connection id))

(defconst erwm-test--touchpad-facts
  '(:tap-support 1 :tap-default 0 :tap-current 0
    :natural-scroll-support 1 :natural-scroll-default 0
    :natural-scroll-current 0
    :dwt-support 1 :dwt-default 0 :dwt-current 0
    :accel-profiles-support 3 :accel-profile-default 2
    :accel-profile-current 2)
  "Facts of a touchpad as river reports them: tap, natural scrolling and
dwt off.")

(ert-deftest erwm-test-touchpad-defaults ()
  "A touchpad gets erwm's default: tap, natural scroll and dwt are sent;
the accel profile already has the wanted value."
  (let ((connection (erwm--connection-create))
        (erwm-input-config (eval (car (get 'erwm-input-config
                                           'standard-value))))
        (sent nil))
    (erwm-test--with-stub-send sent
      (erwm-test--announce-input connection 20 1 "Touchpad")
      (erwm-test--announce-libinput connection 40 20
                                    erwm-test--touchpad-facts))
    (should (equal (seq-filter (lambda (request) (eq (car request) 40)) sent)
                   '((40 set-dwt 1) (40 set-natural-scroll 1) (40 set-tap 1))))
    (should (equal (gethash 103 (erwm--connection-libinput-results
                                 connection))
                   '("Touchpad" . :tap)))
    (should (equal (gethash 104 (erwm--connection-libinput-results
                                 connection))
                   '("Touchpad" . :natural-scroll)))))

(ert-deftest erwm-test-libinput-reset-and-validate ()
  "A setting left out goes back to the default; an unknown value warns
and sends nothing; a mouse takes the mouse entry, and a setting the
device lacks (no current value from river) is not sent."
  (let ((connection (erwm--connection-create))
        (sent nil)
        (warnings nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings))))
      (erwm-test--with-stub-send sent
        (let ((erwm-input-config '((touchpad :accel-profile fast))))
          (erwm-test--announce-input connection 20 1 "Touchpad")
          (erwm-test--announce-libinput
           connection 40 20
           (plist-put (copy-sequence erwm-test--touchpad-facts)
                      :tap-current 1)))
        (let ((erwm-input-config '((mouse :accel-profile flat :dwt t))))
          (erwm-test--announce-input connection 21 1 "Mouse")
          (erwm-test--announce-libinput
           connection 41 21 '(:tap-support 0 :accel-profile-default 2
                              :accel-profile-current 2)))))
    (should (member '(40 set-tap 0) sent))
    (should-not (assq 'set-accel-profile
                      (mapcar #'cdr (seq-filter (lambda (request)
                                                  (eq (car request) 40))
                                                sent))))
    (should (member '(41 set-accel-profile 1) sent))
    (should-not (assq 'set-dwt (mapcar #'cdr sent)))
    (should (equal warnings '("erwm-input-config: fast is not valid for \
:accel-profile")))))

(ert-deftest erwm-test-double-bytes ()
  "Doubles travel as river's arrays: the bytes match Python's
struct.pack('<d', VALUE), and decoding gives the value back."
  (pcase-dolist (`(,value ,hex)
                 '((0.5 "000000000000e03f") (-1.0 "000000000000f0bf")
                   (0.0 "0000000000000000") (0.6 "333333333333e33f")
                   (-0.25 "000000000000d0bf") (1.0 "000000000000f03f")
                   (0.1 "9a9999999999b93f") (-0.0 "0000000000000080")))
    (let ((bytes (erwm--double-bytes value)))
      (should (equal (mapconcat (lambda (byte) (format "%02x" byte)) bytes "")
                     hex))
      (should (eql (erwm--bytes-double bytes) value)))))

(ert-deftest erwm-test-accel-speed ()
  "A speed is sent as a double when it differs from the current one; a
speed out of range warns and keeps the default."
  (let ((connection (erwm--connection-create))
        (sent nil)
        (warnings nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings))))
      (erwm-test--with-stub-send sent
        (let ((erwm-input-config '((mouse :accel-speed 0.6))))
          (erwm-test--announce-input connection 20 1 "Mouse")
          (erwm-test--announce-libinput
           connection 40 20 (list :accel-speed-default (erwm--double-bytes 0)
                                  :accel-speed-current (erwm--double-bytes 0))))
        (let ((erwm-input-config '((mouse :accel-speed 0.6))))
          (erwm-test--announce-input connection 21 1 "Mouse")
          (erwm-test--announce-libinput
           connection 41 21
           (list :accel-speed-default (erwm--double-bytes 0)
                 :accel-speed-current (erwm--double-bytes 0.6))))
        (let ((erwm-input-config '((mouse :accel-speed 2))))
          (erwm-test--announce-input connection 22 1 "Mouse")
          (erwm-test--announce-libinput
           connection 42 22
           (list :accel-speed-default (erwm--double-bytes 0)
                 :accel-speed-current (erwm--double-bytes 0.5))))))
    (should (member (list 40 'set-accel-speed (erwm--double-bytes 0.6)) sent))
    (should-not (assq 41 sent))
    (should (member (list 42 'set-accel-speed (erwm--double-bytes 0.0)) sent))
    (should (equal warnings '("erwm-input-config: 2 is not valid for \
:accel-speed")))))

(ert-deftest erwm-test-libinput-result ()
  "A refused setting is reported with its device; success is silent; a
removed libinput device is destroyed and unlinked."
  (let ((connection (erwm--connection-create))
        (sent nil)
        (messages nil))
    (puthash 90 '("Touchpad" . :dwt)
             (erwm--connection-libinput-results connection))
    (puthash 91 '("Touchpad" . :tap)
             (erwm--connection-libinput-results connection))
    (cl-letf (((symbol-function 'message)
               (lambda (format &rest arguments)
                 (push (apply #'format format arguments) messages))))
      (erwm--on-libinput-result connection 90 'unsupported)
      (erwm--on-libinput-result connection 91 'success))
    (should (equal messages '("erwm: Touchpad: :dwt is not supported")))
    (should (= 0 (hash-table-count (erwm--connection-libinput-results
                                    connection))))
    (erwm-test--with-stub-send sent
      (erwm-test--announce-input connection 20 1 "Touchpad")
      (erwm--on-libinput-input-device connection 40 20)
      (erwm--on-libinput-removed connection 40))
    (should (equal (car sent) '(40 destroy)))
    (should-not (erwm--input-device-libinput
                 (erwm--find-input-device connection 20)))
    (should-not (erwm--libinput-device connection 40))))

;;; Screen sharing

(ert-deftest erwm-test-choose-screen-share ()
  "The chooser offers xdg-desktop-portal-wlr's lines and returns the
chosen one, both as base64 of UTF-8; the first line is the default."
  (let* ((lines "Monitor: WL-1 Wayland\nWindow: \"Notes\" — ü (abc12)\n")
         (asked nil)
         (answer
          (cl-letf (((symbol-function 'completing-read)
                     (lambda (prompt collection _predicate require-match
                                     _initial _history default)
                       (setq asked (list prompt (copy-sequence collection)
                                         require-match default))
                       (cadr collection))))
            (erwm-choose-screen-share
             (base64-encode-string (encode-coding-string lines 'utf-8) t)))))
    (should (equal asked '("Share: "
                           ("Monitor: WL-1 Wayland"
                            "Window: \"Notes\" — ü (abc12)")
                           t "Monitor: WL-1 Wayland")))
    (should (equal (decode-coding-string (base64-decode-string answer)
                                         'utf-8)
                   "Window: \"Notes\" — ü (abc12)"))))

;;; File chooser

(defconst erwm-test--folder-option '("current_folder" ((47 116 109 112 0)))
  "The option current_folder \"/tmp\" as dbus.el gives it over the wire.")

(defmacro erwm-test--with-stub-prompts (asked &rest body)
  "Run BODY with the file prompts answering \"/tmp/a b/é.txt\".
Each prompt's arguments go onto ASKED, after its name."
  (declare (indent 1))
  `(cl-letf (((symbol-function 'read-file-name)
              (lambda (&rest arguments)
                (push (cons 'read-file-name arguments) ,asked)
                "/tmp/a b/é.txt"))
             ((symbol-function 'read-directory-name)
              (lambda (&rest arguments)
                (push (cons 'read-directory-name arguments) ,asked)
                "/tmp/dir/")))
     ,@body))

(ert-deftest erwm-test-file-chooser-open ()
  "OpenFile asks with the app's title in its folder and returns the
file as a URI; a folder dialog asks for a directory."
  (let ((asked nil))
    (erwm-test--with-stub-prompts asked
      (should (equal (erwm--file-chooser-open
                      "/h" "app" "" "Open File"
                      (list erwm-test--folder-option '("multiple" (t))))
                     '(:uint32 0 (:array (:dict-entry
                                          "uris"
                                          (:variant
                                           (:array
                                            "file:///tmp/a%20b/%C3%A9.txt")))))))
      (should (equal (car asked) '(read-file-name "Open File: " "/tmp" nil t)))
      (erwm--file-chooser-open "/h" "app" "" "" '(("directory" (t))))
      (should (equal (car asked)
                     '(read-directory-name "Open folder: " nil nil t))))))

(ert-deftest erwm-test-file-chooser-save ()
  "SaveFile starts in the app's folder with its suggested name, or at
the file it saves again."
  (let ((asked nil))
    (erwm-test--with-stub-prompts asked
      (erwm--file-chooser-save "/h" "app" "" "Save"
                               (list '("current_name" ("doc.txt"))
                                     erwm-test--folder-option))
      (should (equal (car asked)
                     '(read-file-name "Save: " "/tmp" nil nil "doc.txt")))
      (erwm--file-chooser-save
       "/h" "app" "" ""
       '(("current_file" ((47 116 109 112 47 120 46 111 114 103 0)))))
      (should (equal (car asked)
                     '(read-file-name "Save as: " "/tmp/" nil nil "x.org"))))))

(ert-deftest erwm-test-file-chooser-always-answers ()
  "C-g answers 1, an error 2 and SaveFiles 2, so the app never waits
for ever; the prompt may open inside another minibuffer."
  (let ((recursive nil))
    ;; A quit that escaped would leave the app waiting; ERT does not
    ;; count an escaping quit as a failure, so catch it here.
    (should (equal (condition-case nil
                       (erwm--file-chooser-answer
                        (lambda ()
                          (setq recursive enable-recursive-minibuffers)
                          (signal 'quit nil)))
                     (quit 'escaped))
                   '(:uint32 1 (:array :signature "{sv}"))))
    (should recursive))
  (should (equal (erwm--file-chooser-answer (lambda () (error "Broken")))
                 '(:uint32 2 (:array :signature "{sv}"))))
  (should (equal (erwm--file-chooser-save-files "/h" "app" "" "" nil)
                 '(:uint32 2 (:array :signature "{sv}")))))

(ert-deftest erwm-test-file-chooser-close ()
  "Close replies at once and aborts only the innermost file prompt."
  (let ((timers nil)
        (aborted 0))
    (cl-letf (((symbol-function 'run-at-time)
               (lambda (&rest arguments) (push arguments timers)))
              ((symbol-function 'abort-recursive-edit)
               (lambda () (cl-incf aborted)))
              ((symbol-function 'minibuffer-depth) (lambda () 2)))
      (let ((erwm--file-chooser-depth 2))
        (should (eq (erwm--file-chooser-close) :ignore)))
      (should (equal timers '((0 nil erwm--abort-file-prompt 2))))
      (erwm--abort-file-prompt 2)
      (erwm--abort-file-prompt 1)
      (erwm--abort-file-prompt nil))
    (should (= aborted 1))))

(ert-deftest erwm-test-file-chooser-start ()
  "erwm owns the backend's name only in an erwm desktop, with the
option on; it registers the three methods and Close for any path; a
name taken by another program gives a warning and no methods."
  (let ((registered nil)
        (owner :primary-owner)
        (warnings nil))
    (cl-letf (((symbol-function 'dbus-register-service)
               (lambda (&rest _) owner))
              ((symbol-function 'dbus-register-method)
               (lambda (_bus _service path interface method &rest _)
                 (push (list path interface method) registered)))
              ((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings))))
      (let ((erwm-file-chooser t)
            (process-environment (list "XDG_CURRENT_DESKTOP=ewm")))
        (erwm--start-file-chooser))
      (let ((erwm-file-chooser nil)
            (process-environment (list "XDG_CURRENT_DESKTOP=erwm")))
        (erwm--start-file-chooser))
      (should-not registered)
      (let ((erwm-file-chooser t)
            (process-environment
             (list "XDG_CURRENT_DESKTOP=erwm:river:wlroots")))
        (erwm--start-file-chooser)
        (should (equal (reverse registered)
                       '(("/org/freedesktop/portal/desktop"
                          "org.freedesktop.impl.portal.FileChooser" "OpenFile")
                         ("/org/freedesktop/portal/desktop"
                          "org.freedesktop.impl.portal.FileChooser" "SaveFile")
                         ("/org/freedesktop/portal/desktop"
                          "org.freedesktop.impl.portal.FileChooser" "SaveFiles")
                         ("/org/freedesktop/portal/desktop"
                          "org.freedesktop.DBus.Properties" "GetAll")
                         (nil "org.freedesktop.impl.portal.Request" "Close"))))
        (should (equal (erwm--file-chooser-properties
                        "org.freedesktop.impl.portal.FileChooser")
                       '((:array :signature "{sv}"))))
        (setq registered nil
              owner :exists)
        (erwm--start-file-chooser)
        (should-not registered)
        (should (equal warnings '("File dialogs stay with other portals: \
another program owns the name")))))))

(ert-deftest erwm-test-end-session-stops-file-chooser ()
  "The file chooser gives up its name and the server stops when the
session ends."
  (let* ((connection (erwm--connection-create))
         (erwm--connection connection)
         (stopped nil))
    (cl-letf (((symbol-function 'erwm--stop-file-chooser)
               (lambda () (push 'chooser stopped)))
              ((symbol-function 'erwm--stop-server)
               (lambda () (push 'server stopped)))
              ((symbol-function 'erwm--stop-clipboard) #'ignore))
      (erwm--end-session connection))
    (should (equal (sort stopped #'string<) '(chooser server)))
    (should-not erwm--connection)))

(ert-deftest erwm-test-server ()
  "erwm starts the server only in an erwm desktop and only when no
server runs; another Emacs's server gives a warning; erwm stops only
a server it started."
  (require 'server)
  (let ((started nil)
        (warnings nil)
        (running nil)
        (erwm--server-started nil))
    (cl-letf (((symbol-function 'server-start)
               (lambda (&optional leave-dead &rest _)
                 (push (if leave-dead 'stop 'start) started)))
              ((symbol-function 'server-running-p) (lambda (&rest _) running))
              ((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings))))
      (let ((server-process nil))
        (let ((erwm-server t)
              (process-environment (list "XDG_CURRENT_DESKTOP=ewm")))
          (erwm--start-server))
        (let ((erwm-server nil)
              (process-environment (list "XDG_CURRENT_DESKTOP=erwm")))
          (erwm--start-server))
        (erwm--stop-server)
        (should-not started)
        (let ((erwm-server t)
              (process-environment (list "XDG_CURRENT_DESKTOP=erwm")))
          ;; This Emacs serves already (as from the user's init): kept.
          (cl-letf (((symbol-function 'process-live-p) (lambda (_) t)))
            (erwm--start-server))
          (should-not started)
          (should-not warnings)
          (setq running t)
          (erwm--start-server)
          (should (= (length warnings) 1))
          (should-not started)
          (setq running nil)
          (erwm--start-server)
          (should (equal started '(start)))
          (erwm--stop-server)
          (should (equal started '(stop start)))
          (erwm--stop-server)
          (should (equal started '(stop start))))))))

(ert-deftest erwm-test-kill-emacs-ends-session ()
  "Killing Emacs asks river to end the session and waits for it; a
restart (`restart-emacs') or no erwm session does not; the hook and the
advice stand while erwm runs."
  (let ((connection (erwm--connection-create :manager 5))
        (steps nil))
    (cl-letf (((symbol-function 'erwm--send)
               (lambda (_connection id request &rest _)
                 (push (list 'send id request) steps)))
              ((symbol-function 'erwm--roundtrip)
               (lambda (&rest _) (push 'roundtrip steps)
                 (error "Connection closed"))))
      (let ((erwm--connection nil))
        (erwm--exit-session))
      (let ((erwm--connection connection)
            (erwm--restarting t))
        (erwm--exit-session))
      (should-not steps)
      (let ((erwm--connection connection))
        (erwm--exit-session))
      (should (equal (reverse steps) '((send 5 exit-session) roundtrip))))
    ;; The advice sets the flag only for a restart, and only inside the call.
    (let ((seen nil))
      (erwm--note-restart (lambda (&rest _) (push erwm--restarting seen)) nil t)
      (erwm--note-restart (lambda (&rest _) (push erwm--restarting seen)) nil nil)
      (should (equal seen '(nil t)))
      (should-not erwm--restarting))))

(ert-deftest erwm-test-exit-asks-first ()
  "Exiting Emacs asks before it ends the session; a restart or no erwm
session asks nothing, and a no keeps Emacs running."
  (let ((asked 0)
        (answer nil))
    (cl-letf (((symbol-function 'yes-or-no-p)
               (lambda (_prompt) (cl-incf asked) answer)))
      (let ((erwm--connection nil))
        (should (erwm--confirm-exit)))
      (let ((erwm--connection (erwm--connection-create))
            (erwm--restarting t))
        (should (erwm--confirm-exit)))
      (should (= asked 0))
      (let ((erwm--connection (erwm--connection-create)))
        (should-not (erwm--confirm-exit))
        (setq answer t)
        (should (erwm--confirm-exit)))
      (should (= asked 2)))))

(ert-deftest erwm-test-session-wires-the-exit ()
  "Start puts the exit hook and the restart advice on; ending the
session takes them off again."
  (erwm-test--with-fake-server
   (erwm-test--fake-river)
   (lambda (socket _compositor)
     (let ((started (erwm--start socket)))
       (should (memq #'erwm--exit-session kill-emacs-hook))
       (should (memq #'erwm--confirm-exit kill-emacs-query-functions))
       (should (memq #'erwm--float-new-frame after-make-frame-functions))
       (should (advice-member-p #'erwm--note-restart
                                'save-buffers-kill-emacs))
       (erwm--stop started)
       (should-not (memq #'erwm--float-new-frame after-make-frame-functions))
       (should-not (memq #'erwm--exit-session kill-emacs-hook))
       (should-not (memq #'erwm--confirm-exit kill-emacs-query-functions))
       (should-not (advice-member-p #'erwm--note-restart
                                    'save-buffers-kill-emacs))))))

;;; Moving floats

(defmacro erwm-test--with-stub-send (sent &rest body)
  "Run BODY with `erwm--send' pushing (ID REQUEST . ARGUMENTS) onto SENT.
Each request answers a new id, as a request that makes an object does."
  (declare (indent 1))
  `(let ((next-id 100))
     (cl-letf (((symbol-function 'erwm--send)
                (lambda (_connection id request &rest arguments)
                  (push (cons id (cons request arguments)) ,sent)
                  (setq next-id (1+ next-id)))))
       ,@body)))

(ert-deftest erwm-test-river-button ()
  "An Emacs mouse event becomes river's button code and modifier mask."
  (should (equal (erwm--river-button 's-down-mouse-1) '(#x110 . 64)))
  (should (equal (erwm--river-button 'M-s-down-mouse-1) '(#x110 . 72)))
  (should (equal (erwm--river-button 's-down-mouse-2) '(#x112 . 64)))
  (should (equal (erwm--river-button 's-down-mouse-3) '(#x111 . 64)))
  (should-not (erwm--river-button 'H-down-mouse-1))
  (should-not (erwm--river-button 's-down-mouse-9)))

(ert-deftest erwm-test-bind-pointer ()
  "A new seat binds each move and resize button; one river lacks gives a
warning.  The bindings join the key table, so they are enabled as keys
are."
  (let ((connection (erwm--connection-create))
        (erwm-floating-move-events '(M-s-down-mouse-1 H-down-mouse-1))
        (erwm-floating-resize-events '(s-down-mouse-3))
        (sent nil)
        (warnings nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings)))
              ((symbol-function 'erwm--bind-keys) #'ignore))
      (erwm-test--with-stub-send sent
        (erwm--on-seat connection nil 7)))
    (should (member '(7 get-pointer-binding #x110 72) sent))
    (should (member '(7 get-pointer-binding #x111 64) sent))
    (should (equal (gethash 102 (erwm--connection-keys connection))
                   '(7 . M-s-down-mouse-1)))
    (should (equal (gethash 103 (erwm--connection-keys connection))
                   '(7 . s-down-mouse-3)))
    (should (equal (erwm--connection-new-keys connection) '(103 102)))
    (should (equal warnings '("H-down-mouse-1 cannot move or resize floats: \
river has no such button")))))

(ert-deftest erwm-test-move-float ()
  "A pressed move button over a float drags it; over a tile it does
nothing.  The press may land on the frame or on the app it shows."
  (let* ((connection (erwm--connection-create))
         (frame (selected-frame))
         (old-box (frame-parameter frame 'erwm-floating))
         (old-buffer (window-buffer (selected-window)))
         (buffer (get-buffer-create "erwm-test-app"))
         (sent nil))
    (puthash 9 (erwm--window-create :connection connection :id 9
                                    :frame frame)
             (erwm--connection-windows connection))
    (puthash 10 (erwm--window-create :connection connection :id 10
                                     :buffer buffer)
             (erwm--connection-windows connection))
    (puthash 50 '(7 . s-down-mouse-1) (erwm--connection-keys connection))
    (puthash 7 77 (erwm--connection-cursors connection))
    (switch-to-buffer buffer)
    (unwind-protect
        (erwm-test--with-stub-send sent
          (set-frame-parameter frame 'erwm-floating nil)
          (erwm--on-pointer-enter connection 7 9)
          (erwm--on-pointer-pressed connection 50)
          (should-not (erwm--connection-operation connection))
          (set-frame-parameter frame 'erwm-floating '(100 50 400 300))
          (erwm--on-pointer-enter connection 7 10)
          (erwm--on-pointer-pressed connection 50)
          (erwm--manage-operation connection)
          (should (equal sent '((77 set-shape 0 17) (7 op-start-pointer))))
          ;; A second press while the drag runs changes nothing.
          (erwm--on-pointer-pressed connection 50)
          (should (eq (nth 3 (erwm--connection-operation connection))
                      'running))
          (erwm--on-op-delta connection 7 10 -5)
          (erwm--on-op-delta connection 7 30 20)
          (erwm--on-op-delta connection 8 1 1)
          (should (equal (frame-parameter frame 'erwm-floating)
                         '(130 70 400 300)))
          (erwm--manage-operation connection)
          (should (= (length sent) 2))
          (erwm--on-op-release connection 7)
          (erwm--manage-operation connection)
          (should (equal (seq-take sent 2) '((77 set-shape 0 1) (7 op-end))))
          (should-not (erwm--connection-operation connection))
          (erwm--on-pointer-leave connection 7)
          (erwm--on-pointer-pressed connection 50)
          (should-not (erwm--connection-operation connection)))
      (set-frame-parameter frame 'erwm-floating old-box)
      (switch-to-buffer old-buffer)
      (kill-buffer buffer))))

(ert-deftest erwm-test-resize-float ()
  "A resize button drags the float's corner nearest to the pointer, and
the opposite corner stays; the size never falls below 1, which river
needs.  The pointer's position may come after the press."
  (let* ((connection (erwm--connection-create))
         (frame (selected-frame))
         (old-box (frame-parameter frame 'erwm-floating))
         (erwm-floating-resize-events '(s-down-mouse-3))
         (sent nil))
    (puthash 9 (erwm--window-create :connection connection :id 9
                                    :frame frame)
             (erwm--connection-windows connection))
    (puthash 51 '(7 . s-down-mouse-3) (erwm--connection-keys connection))
    (puthash 7 77 (erwm--connection-cursors connection))
    (unwind-protect
        (erwm-test--with-stub-send sent
          (set-frame-parameter frame 'erwm-floating '(100 50 400 300))
          (erwm--on-pointer-enter connection 7 9)
          (erwm--on-pointer-pressed connection 51)
          (erwm--on-pointer-position connection 7 480 330)
          (erwm--manage-operation connection)
          (erwm--on-op-delta connection 7 30 -20)
          (should (equal (frame-parameter frame 'erwm-floating)
                         '(100 50 430 280)))
          (erwm--on-op-delta connection 7 -500 -400)
          (should (equal (frame-parameter frame 'erwm-floating)
                         '(100 50 1 1)))
          (should (member '(77 set-shape 0 23) sent))
          (erwm--on-op-release connection 7)
          (erwm--manage-operation connection)
          ;; Near the top left corner: that corner moves, the bottom
          ;; right one stays.
          (set-frame-parameter frame 'erwm-floating '(100 50 400 300))
          (erwm--on-pointer-position connection 7 110 60)
          (erwm--on-pointer-pressed connection 51)
          (erwm--manage-operation connection)
          (erwm--on-op-delta connection 7 30 20)
          (should (equal (frame-parameter frame 'erwm-floating)
                         '(130 70 370 280)))
          (erwm--on-op-delta connection 7 500 500)
          (should (equal (frame-parameter frame 'erwm-floating)
                         '(499 349 1 1)))
          (should (equal (car sent) '(77 set-shape 0 21))))
      (set-frame-parameter frame 'erwm-floating old-box))))

(ert-deftest erwm-test-nearest-corner ()
  "The corner is the one in the pointer's quarter of the box."
  (let ((box '(100 50 400 300)))
    (should (equal (erwm--nearest-corner box '(110 . 60)) '(t . t)))
    (should (equal (erwm--nearest-corner box '(490 . 60)) '(nil . t)))
    (should (equal (erwm--nearest-corner box '(110 . 340)) '(t . nil)))
    (should (equal (erwm--nearest-corner box '(490 . 340)) '(nil . nil)))
    (should (equal (erwm--nearest-corner box nil) '(nil . nil)))))

(ert-deftest erwm-test-removed-seat-ends-operation ()
  "A seat that goes away takes its pointer operation with it, so erwm
never ends an operation on a seat river has destroyed."
  (let ((connection (erwm--connection-create))
        (sent nil))
    (puthash 7 9 (erwm--connection-pointer-windows connection))
    (puthash 7 '(1 . 2) (erwm--connection-pointer-positions connection))
    (puthash 7 77 (erwm--connection-cursors connection))
    (puthash 30 7 (erwm--connection-wl-seats connection))
    (setf (erwm--connection-operation connection)
          (list 7 (selected-frame) '(0 0 10 10) 'running 'move))
    (erwm-test--with-stub-send sent
      (erwm--on-seat-removed connection 7)
      (erwm--manage-operation connection))
    (should-not (erwm--connection-operation connection))
    (should-not (gethash 7 (erwm--connection-pointer-windows connection)))
    (should-not (gethash 7 (erwm--connection-pointer-positions connection)))
    (should (member '(77 destroy) sent))
    (should-not (gethash 7 (erwm--connection-cursors connection)))
    (should-not (gethash 30 (erwm--connection-wl-seats connection)))
    (should-not (assq 'op-end (mapcar #'cdr sent)))))

(ert-deftest erwm-test-move-proposes-no-size ()
  "A move alone sends position, not size; a new size sends both."
  (let ((window (erwm--window-create :id 9 :node 33 :box '(0 0 100 100)))
        (sent nil))
    (erwm-test--with-stub-send sent
      (erwm--place-window window 10 10 100 100))
    (should-not (assq 'propose-dimensions (mapcar #'cdr sent)))
    (should (member '(33 set-position 10 10) sent))
    (setq sent nil)
    (erwm-test--with-stub-send sent
      (erwm--place-window window 10 10 200 100))
    (should (member '(9 propose-dimensions 200 100) sent))))

(ert-deftest erwm-test-pointer-listeners ()
  "erwm listens to the pointer events and ends operations in the manage
sequence."
  (let ((connection (erwm--connection-create)))
    (erwm--add-pointer-listeners connection)
    (pcase-dolist (`(,interface ,event ,function)
                   '((river-seat-v1 pointer-enter erwm--on-pointer-enter)
                     (river-seat-v1 pointer-leave erwm--on-pointer-leave)
                     (river-seat-v1 pointer-position
                                    erwm--on-pointer-position)
                     (river-seat-v1 wl-seat erwm--on-wl-seat)
                     (wl-seat capabilities erwm--on-seat-capabilities)
                     (river-pointer-binding-v1 pressed
                                               erwm--on-pointer-pressed)
                     (river-seat-v1 op-delta erwm--on-op-delta)
                     (river-seat-v1 op-release erwm--on-op-release)))
      (should (eq (gethash (cons interface event)
                           (erwm--connection-listeners connection))
                  function))))
  (should (memq #'erwm--manage-operation erwm--manage-functions)))

(ert-deftest erwm-test-cursor-device ()
  "erwm binds a seat's wl_seat only when river offers cursor shapes, and
makes one cursor device once the seat has a pointer."
  (let ((connection (erwm--connection-create :registry 2))
        (sent nil))
    (puthash 12 '(wl-seat . 9) (erwm--connection-globals connection))
    (erwm-test--with-stub-send sent
      (erwm--on-wl-seat connection 7 12))
    (should-not sent)
    (setf (erwm--connection-cursor-manager connection) 40)
    (erwm-test--with-stub-send sent
      (erwm--on-wl-seat connection 7 12)
      (erwm--on-seat-capabilities connection 101 2)
      (should (= (length sent) 1))
      (erwm--on-seat-capabilities connection 101 3)
      (erwm--on-seat-capabilities connection 101 3))
    (should (equal (reverse sent)
                   (list (list 2 'bind 12 "wl_seat"
                               (min 9 (plist-get (erwm--interface 'wl-seat)
                                                 :version)))
                         '(101 get-pointer)
                         '(40 get-pointer 102))))
    (should (equal (gethash 7 (erwm--connection-cursors connection)) 103))))

(ert-deftest erwm-test-drag-cursor ()
  "A move grabs; a resize shows the arrow of its corner."
  (should (eq (erwm--drag-cursor 'move) 'grabbing))
  (should (eq (erwm--drag-cursor '(t . t)) 'nw-resize))
  (should (eq (erwm--drag-cursor '(nil . t)) 'ne-resize))
  (should (eq (erwm--drag-cursor '(t . nil)) 'sw-resize))
  (should (eq (erwm--drag-cursor '(nil . nil)) 'se-resize)))

(ert-deftest erwm-test-bind-offered ()
  "An extra global is bound when offered, and skipped otherwise."
  (let ((connection (erwm--connection-create :registry 2))
        (sent nil))
    (erwm-test--with-stub-send sent
      (should-not (erwm--bind-offered connection
                                      'wp-cursor-shape-manager-v1))
      (puthash 11 '(wp-cursor-shape-manager-v1 . 1)
               (erwm--connection-globals connection))
      (should (erwm--bind-offered connection 'wp-cursor-shape-manager-v1)))
    (should (equal sent '((2 bind 11 "wp_cursor_shape_manager_v1" 1))))))

;;; Fullscreen

(ert-deftest erwm-test-fullscreen-is-buffer-state ()
  "A fullscreen app covers the output of its frame while shown.
Hidden, it stays fullscreen in river; shown again, it needs no new
fullscreen request.  Ending fullscreen sends size and position again."
  (let ((old-title (frame-parameter (selected-frame) 'title))
        (old-buffer (window-buffer (selected-window))))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (output #xff000001)
                 (app #xff000004))
             (cl-flet ((count (request)
                         (length (erwm-test--request-arguments
                                  compositor app 'river-window-v1 request)))
                       (finish-count ()
                         (cl-count (list manager (erwm-test--opcode
                                                  'river-window-manager-v1
                                                  'manage-finish))
                                   (erwm-test--requests compositor)
                                   :test #'equal))
                       (manage ()
                         (erwm-test--send-event compositor manager
                                                'river-window-manager-v1
                                                'manage-start)))
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'output output)
               (erwm-test--send-event compositor output 'river-output-v1
                                      'position 100 50)
               (erwm-test--send-event compositor output 'river-output-v1
                                      'dimensions 1280 720)
               (erwm-test--announce-frame connection compositor manager
                                          #xff000003)
               (erwm-test--announce-window compositor manager app "foot"
                                           "shell")
               (erwm-test--wait (lambda () (= 1 (count 'show))))
               (erwm-test--send-event compositor app 'river-window-v1
                                      'fullscreen-requested nil)
               (manage)
               (erwm-test--wait (lambda () (= 1 (count 'fullscreen))))
               (should (equal (erwm-test--request-arguments
                               compositor app 'river-window-v1 'fullscreen)
                              (list (list output))))
               (should (= 1 (count 'inform-fullscreen)))
               (should (equal (erwm--window-box
                               (erwm--find-window connection app))
                              '(100 50 1280 720)))
               (set-window-buffer (selected-window) old-buffer)
               (manage)
               (erwm-test--wait (lambda () (= 1 (count 'hide))))
               (set-window-buffer (selected-window)
                                  (get-buffer "shell - foot"))
               (manage)
               (erwm-test--wait (lambda () (= 2 (count 'show))))
               (should (= 1 (count 'fullscreen)))
               (should (= 0 (count 'exit-fullscreen)))
               ;; Keys alone, such as a prefix key, leave the app in view.
               (setf (erwm--connection-keyboard-held connection) t)
               (let ((finishes (finish-count)))
                 (manage)
                 (erwm-test--wait (lambda () (> (finish-count) finishes))))
               (should (= 1 (count 'hide)))
               (setf (erwm--connection-keyboard-held connection) nil)
               ;; A minibuffer in its frame shows the app in its
               ;; window, so the user sees where it acts; after, it is
               ;; fullscreen again.
               (cl-letf (((symbol-function 'active-minibuffer-window)
                          (lambda () (minibuffer-window))))
                 (manage)
                 (erwm-test--wait (lambda () (= 1 (count 'exit-fullscreen))))
                 (erwm-test--wait (lambda ()
                                    (= 3 (count 'propose-dimensions)))))
               (should (= 1 (count 'hide)))
               (manage)
               (erwm-test--wait (lambda () (= 2 (count 'fullscreen))))
               (should (= 2 (count 'inform-fullscreen)))
               (let ((erwm--connection connection))
                 (with-current-buffer "shell - foot"
                   (erwm-fullscreen-toggle)))
               (erwm-test--wait
                (lambda ()
                  (member (list manager (erwm-test--opcode
                                         'river-window-manager-v1
                                         'manage-dirty))
                          (erwm-test--requests compositor))))
               ;; Size and position go out even when the tile box
               ;; equals the output box the app had while fullscreen.
               (cl-letf (((symbol-function 'erwm--app-box)
                          (lambda (&rest _) '(100 50 1280 720))))
                 (manage)
                 (erwm-test--wait (lambda ()
                                    (= 2 (count 'exit-fullscreen))))
                 (erwm-test--wait (lambda ()
                                    (= 4 (count 'propose-dimensions)))))
               (should (= 2 (count 'inform-not-fullscreen)))))))
      (set-frame-parameter (selected-frame) 'title old-title)
      (erwm-test--kill-app-buffers)
      (set-window-buffer (selected-window) old-buffer))))

(ert-deftest erwm-test-fullscreen-toggle-and-requests ()
  "The command refuses without erwm, and in a floating frame.
An app's own requests set and clear fullscreen."
  (let ((erwm--connection nil))
    (should (equal (cadr (should-error (erwm-fullscreen-toggle)
                                       :type 'user-error))
                   "erwm: Not running")))
  (let ((erwm--connection (erwm--connection-create)))
    (unwind-protect
        (with-temp-buffer
          (set-frame-parameter nil 'erwm-floating '(0 0 10 10))
          (should (equal (cadr (should-error (erwm-fullscreen-toggle)
                                             :type 'user-error))
                         "erwm: A floating frame cannot zoom")))
      (set-frame-parameter nil 'erwm-floating nil))
    (let ((window (erwm--window-create :id 9)))
      (puthash 9 window (erwm--connection-windows erwm--connection))
      (erwm--on-fullscreen-requested erwm--connection 9 nil)
      (should (erwm--window-fullscreen window))
      (erwm--on-exit-fullscreen-requested erwm--connection 9)
      (should-not (erwm--window-fullscreen window)))))

(ert-deftest erwm-test-emacs-has-keyboard ()
  "Emacs has the keys during a global key's command or in the minibuffer."
  (let ((connection (erwm--connection-create)))
    (should-not (erwm--emacs-has-keyboard-p connection))
    (cl-letf (((symbol-function 'active-minibuffer-window)
               (lambda () (selected-window))))
      (should (erwm--emacs-has-keyboard-p connection)))
    (setf (erwm--connection-keyboard-held connection) t)
    (should (erwm--emacs-has-keyboard-p connection))))

(ert-deftest erwm-test-fullscreen-yields-only-to-its-minibuffer ()
  "A fullscreen app leaves fullscreen only for a minibuffer in its frame.
Not without a minibuffer, not for one in another frame, which keeps a
video on another output in view, and not for one in a popup frame,
which river draws above it."
  (let ((window (erwm--window-create :fullscreen t))
        (plain (erwm--window-create)))
    (should (erwm--fullscreen-app-p window (selected-window)))
    (should-not (erwm--fullscreen-app-p plain (selected-window)))
    (cl-letf (((symbol-function 'active-minibuffer-window)
               (lambda () (minibuffer-window))))
      (should-not (erwm--fullscreen-app-p window (selected-window)))
      ;; A zoomed frame leaves fullscreen too, so its apps show.
      (unwind-protect
          (progn
            (set-frame-parameter nil 'erwm-zoom t)
            (should-not (erwm--fullscreen-frame-p (selected-frame))))
        (set-frame-parameter nil 'erwm-zoom nil))
      (should-not (erwm--minibuffer-covered-p 'other-frame))
      ;; A minibuffer in a child frame counts for its parent frame.
      (cl-letf (((symbol-function 'frame-parent) (lambda (&rest _) 'parent)))
        (should (erwm--minibuffer-covered-p 'parent)))
      (unwind-protect
          (progn
            (set-frame-parameter nil 'override-redirect t)
            (should (erwm--fullscreen-app-p window (selected-window))))
        (set-frame-parameter nil 'override-redirect nil)))))

(ert-deftest erwm-test-zoom-frame ()
  "On a buffer that is not an app, the command zooms the frame.
Only the selected window stays and the frame goes fullscreen; an app
shown there is fullscreen too.  Run again, the layout comes back and
the frame leaves fullscreen and is placed again."
  (let ((old-title (frame-parameter (selected-frame) 'title))
        (old-config (current-window-configuration))
        (notes (generate-new-buffer "notes")))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (output #xff000001)
                 (frame #xff000003)
                 (erwm--connection connection))
             (cl-flet ((count (id request)
                         (length (erwm-test--request-arguments
                                  compositor id 'river-window-v1 request)))
                       (manage ()
                         (erwm-test--send-event compositor manager
                                                'river-window-manager-v1
                                                'manage-start)))
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'output output)
               (erwm-test--send-event compositor output 'river-output-v1
                                      'dimensions 1280 720)
               (erwm-test--announce-frame connection compositor manager frame)
               (erwm-test--wait (lambda () (= 1 (count frame 'show))))
               (delete-other-windows)
               (switch-to-buffer notes)
               (split-window)
               (with-current-buffer notes
                 (erwm-fullscreen-toggle))
               (should (= 1 (length (window-list))))
               (manage)
               (erwm-test--wait (lambda () (= 1 (count frame 'fullscreen))))
               (should (equal (erwm-test--request-arguments
                               compositor frame 'river-window-v1 'fullscreen)
                              (list (list output))))
               ;; With its minibuffer open, the zoomed frame leaves
               ;; fullscreen, and takes it again after.
               (cl-letf (((symbol-function 'active-minibuffer-window)
                          (lambda () (minibuffer-window))))
                 (manage)
                 (erwm-test--wait (lambda () (= 1 (count frame
                                                         'exit-fullscreen)))))
               (manage)
               (erwm-test--wait (lambda () (= 2 (count frame 'fullscreen))))
               ;; An app shown in the zoomed frame is fullscreen too.
               (erwm-test--announce-window compositor manager #xff000004
                                           "foot" "shell")
               (erwm-test--wait (lambda () (= 1 (count #xff000004
                                                       'fullscreen))))
               ;; river shows only the top fullscreen window: the app
               ;; goes above the zoomed frame.
               (should (erwm-test--request-arguments
                        compositor
                        (erwm--window-node (erwm--find-window connection
                                                              #xff000004))
                        'river-node-v1 'place-top))
               ;; In a zoomed frame the command unzooms, even on an app.
               (with-current-buffer "shell - foot"
                 (erwm-fullscreen-toggle))
               (should-not (erwm--window-fullscreen
                            (erwm--find-window connection #xff000004)))
               (should (= 2 (length (window-list))))
               (manage)
               (erwm-test--wait (lambda () (= 2 (count frame
                                                       'exit-fullscreen))))
               (erwm-test--wait
                (lambda () (= 3 (count frame 'propose-dimensions))))))))
      (set-frame-parameter (selected-frame) 'title old-title)
      (set-frame-parameter (selected-frame) 'erwm-zoom nil)
      (erwm-test--kill-app-buffers)
      (set-window-configuration old-config)
      (kill-buffer notes))))

(ert-deftest erwm-test-border-color-falls-back ()
  "Without a background on its face, the border takes the divider colour."
  (let ((old (face-foreground 'window-divider)))
    (unwind-protect
        (progn
          (set-face-foreground 'window-divider "#010203")
          (should (equal (erwm--border-color (selected-frame))
                         (list (* #x0101 65537) (* #x0202 65537)
                               (* #x0303 65537) #xffffffff))))
      (set-face-foreground 'window-divider old))))

(ert-deftest erwm-test-focus-goes-to-the-minibuffer-frame ()
  "While the minibuffer is active, the keys go to the frame that shows it,
not to the selected frame, such as a float that borrows it."
  (let ((connection (erwm--connection-create))
        (asked nil)
        (minibuffer nil))
    (cl-letf (((symbol-function 'active-minibuffer-window)
               (lambda () minibuffer))
              ((symbol-function 'window-frame)
               (lambda (window)
                 (if (eq window 'monitor-minibuffer) 'monitor-frame 'float)))
              ((symbol-function 'erwm--frame-window)
               (lambda (_connection frame) (push frame asked) frame)))
      (with-temp-buffer
        (should (eq (erwm--focus-target connection) 'float))
        (setq minibuffer 'monitor-minibuffer)
        (should (eq (erwm--focus-target connection) 'monitor-frame))))))

(ert-deftest erwm-test-focus-follows-selected-window ()
  "Keys go to the app in the selected window, else to the frame.
A click on an app selects the Emacs window that shows it."
  (let ((old-title (frame-parameter (selected-frame) 'title))
        (old-buffer (window-buffer (selected-window)))
        (old-config (current-window-configuration)))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (seat #xff000002)
                 (frame #xff000003)
                 (app #xff000004))
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'output
                                    #xff000001)
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'seat seat)
             (erwm-test--announce-frame connection compositor manager frame)
             (erwm-test--announce-window compositor manager app "foot"
                                         "shell")
             (erwm-test--wait (lambda ()
                                (erwm-test--request-arguments
                                 compositor seat 'river-seat-v1
                                 'focus-window)))
             (should (equal (car (last (erwm-test--request-arguments
                                        compositor seat 'river-seat-v1
                                        'focus-window)))
                            (list app)))
             (let ((app-window (selected-window))
                   (other (split-window)))
               (select-window other)
               (switch-to-buffer old-buffer)
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'manage-start)
               (erwm-test--wait (lambda ()
                                  (equal (car (last
                                               (erwm-test--request-arguments
                                                compositor seat 'river-seat-v1
                                                'focus-window)))
                                         (list frame))))
               (erwm-test--send-event compositor seat 'river-seat-v1
                                      'window-interaction app)
               (erwm-test--wait (lambda ()
                                  (eq (selected-window) app-window)))))))
      (set-frame-parameter (selected-frame) 'title old-title)
      (erwm-test--kill-app-buffers)
      (set-window-configuration old-config))))

(ert-deftest erwm-test-window-change-asks-for-manage ()
  "An Emacs window change asks river for a manage sequence."
  (erwm-test--with-fake-compositor
   (lambda (connection compositor)
     (let* ((manager (erwm-test--manager connection))
            (erwm--connection connection)
            (dirty (list manager (erwm-test--opcode 'river-window-manager-v1
                                                    'manage-dirty))))
       (erwm--on-window-change (selected-frame))
       (erwm-test--wait (lambda ()
                          (member dirty (erwm-test--requests compositor))))))))

;;; Global keys

(ert-deftest erwm-test-river-key ()
  "An Emacs key becomes the keysym and modifier mask river matches.
TAB, RET, ESC and DEL are keys of their own.  A key river cannot send
gives nil.  Keysym values from xkbcommon-keysyms.h."
  (pcase-dolist (`(,key ,expected)
                 '(("C-x" (#x78 . 4)) ("M-x" (#x78 . 8)) ("s-N" (#x6e . 65))
                   ("s-!" (#x21 . 64)) ("M-TAB" (#xff09 . 8))
                   ("s-RET" (#xff0d . 64)) ("DEL" (#xff08 . 0))
                   ("C-s-<left>" (#xff51 . 68)) ("<f5>" (#xffc2 . 0))
                   ("<XF86AudioRaiseVolume>" (#x1008ff13 . 0))
                   ("é" (#xe9 . 0)) ("s-ф" (#x1000444 . 64))
                   ("H-a" nil) ("s-<mouse-1>" nil) ("<no-such-key>" nil)))
    (should (equal (cons key (erwm--river-key (aref (key-parse key) 0)))
                   (cons key expected)))))

(ert-deftest erwm-test-global-keys ()
  "The first key of each sequence in the map and the option is global.
The map is `erwm-mode-map', the option `erwm-emacs-keys'.  Meta keys
of the map count too, though Emacs keeps them under ESC.  A key unset
to nil does not.  A key in both places comes once."
  (let ((erwm-mode-map (define-keymap "s-d" #'ignore "M-x" #'ignore
                         "C-c a" #'ignore "s-q" #'ignore))
        (erwm-emacs-keys '("C-x" "M-x" "C-c b")))
    (keymap-unset erwm-mode-map "s-q")
    (should (equal (sort (mapcar (lambda (event)
                                   (key-description (vector event)))
                                 (erwm--global-keys))
                         #'string<)
                   '("C-c" "C-x" "M-x" "s-d")))))

(ert-deftest erwm-test-default-emacs-keys-reach-emacs ()
  "Each default key of `erwm-emacs-keys' is a key river can send."
  (let ((erwm-mode-map (make-sparse-keymap)))
    (should (equal (mapcar #'erwm--river-key (erwm--global-keys))
                   '((#x78 . 4) (#x68 . 4) (#x78 . 8) (#x3a . 8)
                     (#x26 . 8))))))

(defun erwm-test--key-bindings (compositor connection)
  "Return (ID KEYSYM MODIFIERS) of each binding COMPOSITOR got on CONNECTION.
The list is sorted by keysym."
  (sort (mapcar (lambda (arguments) (cdr arguments))
                (erwm-test--request-arguments
                 compositor (erwm--connection-xkb-bindings connection)
                 'river-xkb-bindings-v1 'get-xkb-binding))
        (lambda (a b) (< (nth 1 a) (nth 1 b)))))

(ert-deftest erwm-test-global-keys-reach-emacs ()
  "Each global key gets a river binding per seat, enabled when managing.
A pressed key goes to the end of `unread-command-events'.  A key river
cannot send gives a warning.  A removed seat's bindings are destroyed."
  (let ((erwm-mode-map (define-keymap "s-d" #'ignore "M-x" #'ignore
                         "H-a" #'ignore))
        (erwm-emacs-keys nil)
        (unread-command-events (list ?a))
        (warnings nil))
    (cl-letf (((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings))))
      (erwm-test--with-fake-compositor
       (lambda (connection compositor)
         (let ((manager (erwm-test--manager connection))
               (seat #xff000001))
           (erwm-test--send-event compositor manager 'river-window-manager-v1
                                  'seat seat)
           (erwm-test--send-event compositor manager 'river-window-manager-v1
                                  'manage-start)
           (erwm-test--wait (lambda ()
                              (member (list manager 2)
                                      (erwm-test--requests compositor))))
           (let ((bindings (erwm-test--key-bindings compositor connection)))
             (should (equal (mapcar #'cdr bindings) '((#x64 64) (#x78 8))))
             (dolist (binding bindings)
               (should (erwm-test--request-arguments
                        compositor (car binding) 'river-xkb-binding-v1
                        'enable)))
             (should (equal warnings
                            '("H-a works only while Emacs has the \
keyboard: river has no key for it")))
             (erwm-test--send-event compositor (car (nth 1 bindings))
                                    'river-xkb-binding-v1 'pressed)
             (erwm-test--wait (lambda () (cdr unread-command-events)))
             (should (equal unread-command-events (list ?a (cons t ?\M-x))))
             (erwm-test--send-event compositor seat 'river-seat-v1 'removed)
             (dolist (binding bindings)
               (erwm-test--wait (lambda ()
                                  (erwm-test--request-arguments
                                   compositor (car binding)
                                   'river-xkb-binding-v1 'destroy))))
             (should (zerop (hash-table-count
                             (erwm--connection-keys connection)))))))))))

(defun erwm-test--last-focus (compositor seat)
  "Return the window id of the last focus_window COMPOSITOR got on SEAT."
  (car (car (last (erwm-test--request-arguments compositor seat
                                                'river-seat-v1
                                                'focus-window)))))

(ert-deftest erwm-test-global-key-holds-keyboard ()
  "A global key gives the frame the keys until the key's command ends.
A prefix argument or a key still waiting keeps them with the frame.
Then a manage sequence gives them back to the app."
  (let ((erwm-mode-map (define-keymap "C-x" #'ignore))
        (erwm-emacs-keys nil)
        (unread-command-events nil)
        (old-title (frame-parameter (selected-frame) 'title)))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let* ((manager (erwm-test--manager connection))
                  (seat #xff000002)
                  (frame #xff000003)
                  (app #xff000004)
                  (dirty (list manager
                               (erwm-test--opcode 'river-window-manager-v1
                                                  'manage-dirty)))
                  (dirty-before nil))
             (cl-flet ((dirty-count ()
                         (cl-count dirty (erwm-test--requests compositor)
                                   :test #'equal)))
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'output
                                    #xff000001)
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'seat seat)
             (erwm-test--announce-frame connection compositor manager frame)
             (erwm-test--announce-window compositor manager app "foot"
                                         "shell")
             (erwm-test--wait (lambda ()
                                (eql (erwm-test--last-focus compositor seat)
                                     app)))
             ;; Focus would not change, so no manage sequence is asked.
             ;; The map asked for one already (`erwm--on-window-size').
             (setq dirty-before (dirty-count))
             (setf (erwm--connection-keyboard-held connection) t)
             (let ((erwm--connection connection))
               (erwm--release-keyboard))
             (erwm-test--send-event
              compositor (car (car (erwm-test--key-bindings compositor
                                                            connection)))
              'river-xkb-binding-v1 'pressed)
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'manage-start)
             (erwm-test--wait (lambda ()
                                (eql (erwm-test--last-focus compositor seat)
                                     frame)))
             (should (= dirty-before (dirty-count)))
             (let ((erwm--connection connection))
               (erwm--release-keyboard)
               (should (erwm--connection-keyboard-held connection))
               (setq unread-command-events nil)
               (let ((prefix-arg '(4)))
                 (erwm--release-keyboard))
               (cl-letf (((symbol-function 'recursion-depth) (lambda () 1)))
                 (erwm--release-keyboard))
               (let ((overriding-terminal-local-map (make-sparse-keymap)))
                 (erwm--release-keyboard))
               (should (erwm--connection-keyboard-held connection))
               (erwm--release-keyboard))
             (should-not (erwm--connection-keyboard-held connection))
             (erwm-test--wait (lambda () (> (dirty-count) dirty-before)))
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'manage-start)
             (erwm-test--wait (lambda ()
                                (eql (erwm-test--last-focus compositor seat)
                                     app)))))))
      (set-frame-parameter (selected-frame) 'title old-title)
      (erwm-test--kill-app-buffers))))

(ert-deftest erwm-test-keys-off-while-locked ()
  "Every key binding is off while the session is locked, on again after.
Each change goes out once; a binding made while locked waits for the
unlock.  The unlock sends focus again."
  (let ((erwm-mode-map (define-keymap "s-d" #'ignore))
        (erwm-emacs-keys nil))
    (erwm-test--with-fake-compositor
     (lambda (connection compositor)
       (let ((manager (erwm-test--manager connection)))
         (cl-flet* ((finishes ()
                      (cl-count (list manager (erwm-test--opcode
                                               'river-window-manager-v1
                                               'manage-finish))
                                (erwm-test--requests compositor)
                                :test #'equal))
                    (manage ()
                      (let ((before (finishes)))
                        (erwm-test--send-event compositor manager
                                               'river-window-manager-v1
                                               'manage-start)
                        (erwm-test--wait (lambda ()
                                           (> (finishes) before)))))
                    (count (binding request)
                      (length (erwm-test--request-arguments
                               compositor binding 'river-xkb-binding-v1
                               request))))
           (erwm-test--send-event compositor manager 'river-window-manager-v1
                                  'seat #xff000001)
           (manage)
           (let ((first (car (car (erwm-test--key-bindings compositor
                                                           connection)))))
             (should (= 1 (count first 'enable)))
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'session-locked)
             (manage)
             (manage)
             (should (= 1 (count first 'disable)))
             ;; A seat that appears while locked gets bindings that stay
             ;; off until the unlock.
             (erwm-test--send-event compositor manager
                                    'river-window-manager-v1 'seat #xff000002)
             (manage)
             (let ((second (car (car (cl-remove first
                                                (erwm-test--key-bindings
                                                 compositor connection)
                                                :key #'car)))))
               (should (= 0 (count second 'enable)))
               (setf (erwm--connection-focused connection) 'something)
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1
                                      'session-unlocked)
               (manage)
               (should (= 2 (count first 'enable)))
               (should (= 1 (count second 'enable)))
               (should-not (erwm--connection-focused connection))))))))))

(ert-deftest erwm-test-hover-selects-app-window-only-when-asked ()
  "The pointer entering an app selects its window with `focus-follows-mouse'.
Not without the option, and not while Emacs needs the keys.  Unlike a
click, hover keeps what erwm last focused."
  (let ((old-config (current-window-configuration))
        (connection (erwm--connection-create))
        (buffer (generate-new-buffer " *erwm-hover*"))
        (focus-follows-mouse t))
    (unwind-protect
        (progn
          (puthash 10 (erwm--window-create :connection connection :id 10
                                           :buffer buffer)
                   (erwm--connection-windows connection))
          (let ((first (selected-window))
                (app-window (split-window)))
            (set-window-buffer app-window buffer)
            (setf (erwm--connection-focused connection) 'kept)
            (let ((focus-follows-mouse nil))
              (erwm--on-pointer-enter connection 7 10))
            (should (eq (selected-window) first))
            (setf (erwm--connection-keyboard-held connection) t)
            (erwm--on-pointer-enter connection 7 10)
            (should (eq (selected-window) first))
            (setf (erwm--connection-keyboard-held connection) nil)
            (erwm--on-pointer-enter connection 7 10)
            (should (eq (selected-window) app-window))
            (should (eq (erwm--connection-focused connection) 'kept))
            (select-window first)
            (erwm--on-window-interaction connection 7 10)
            (should (eq (selected-window) app-window))
            (should-not (erwm--connection-focused connection))))
      (kill-buffer buffer)
      (set-window-configuration old-config))))

(ert-deftest erwm-test-hover-onto-a-frame-selects-it ()
  "The pointer entering another Emacs frame selects that frame's window,
as Emacs does not when the pointer comes back from an app.  The
selected frame stays as it is."
  (let ((connection (erwm--connection-create))
        (focus-follows-mouse t)
        (selected nil)
        (current 'float-frame))
    (puthash 3 (erwm--window-create :connection connection :id 3
                                    :frame 'monitor-frame)
             (erwm--connection-windows connection))
    (cl-letf (((symbol-function 'frame-live-p) (lambda (_frame) t))
              ((symbol-function 'selected-frame) (lambda () current))
              ((symbol-function 'frame-selected-window)
               (lambda (frame) (list 'window-of frame)))
              ((symbol-function 'select-window)
               (lambda (window &rest _) (push window selected))))
      (erwm--on-pointer-enter connection 7 3)
      (should (equal selected '((window-of monitor-frame))))
      (setq current 'monitor-frame)
      (erwm--on-pointer-enter connection 7 3)
      (should (= (length selected) 1)))))

(ert-deftest erwm-test-passthrough-turns-emacs-keys-off ()
  "A passthrough or fullscreen app takes the keys of `erwm-emacs-keys'.
The keys of `erwm-mode-map' stay on, also when a key is in both.  The
toggle fails while a fullscreen app has the keys already."
  (let ((erwm-mode-map (define-keymap "s-d" #'ignore "C-h" #'ignore))
        (erwm-emacs-keys '("C-x" "C-h"))
        (erwm-fullscreen-passthrough t)
        (old-title (frame-parameter (selected-frame) 'title))
        (old-buffer (window-buffer (selected-window))))
    (unwind-protect
        (erwm-test--with-fake-compositor
         (lambda (connection compositor)
           (let ((manager (erwm-test--manager connection))
                 (app #xff000004))
             (cl-flet* ((finishes ()
                          (cl-count (list manager (erwm-test--opcode
                                                   'river-window-manager-v1
                                                   'manage-finish))
                                    (erwm-test--requests compositor)
                                    :test #'equal))
                        (manage ()
                          (let ((before (finishes)))
                            (erwm-test--send-event
                             compositor manager 'river-window-manager-v1
                             'manage-start)
                            (erwm-test--wait (lambda ()
                                               (> (finishes) before)))))
                        (key (keysym)
                          (car (seq-find (lambda (binding)
                                           (= keysym (nth 1 binding)))
                                         (erwm-test--key-bindings
                                          compositor connection))))
                        (count (keysym request)
                          (length (erwm-test--request-arguments
                                   compositor (key keysym)
                                   'river-xkb-binding-v1 request)))
                        (toggle ()
                          (let ((erwm--connection connection))
                            (with-current-buffer (get-buffer "shell - foot")
                              (erwm-passthrough-toggle)))))
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'output
                                      #xff000001)
               (erwm-test--send-event compositor manager
                                      'river-window-manager-v1 'seat
                                      #xff000002)
               (erwm-test--announce-frame connection compositor manager
                                          #xff000003)
               (erwm-test--announce-window compositor manager app "foot"
                                           "shell")
               (manage)
               (should (= 1 (count ?x 'enable)))
               (toggle)
               (manage)
               (should (= 1 (count ?x 'disable)))
               (should (= 0 (count ?d 'disable)))
               (should (= 0 (count ?h 'disable)))
               (toggle)
               (manage)
               (should (= 2 (count ?x 'enable)))
               (erwm-test--send-event compositor app 'river-window-v1
                                      'fullscreen-requested nil)
               (manage)
               (manage)
               (should (= 2 (count ?x 'disable)))
               (should-error (toggle) :type 'user-error)
               (setq erwm-fullscreen-passthrough nil)
               (manage)
               (should (= 3 (count ?x 'enable)))))))
      (set-frame-parameter (selected-frame) 'title old-title)
      (set-window-buffer (selected-window) old-buffer)
      (erwm-test--kill-app-buffers))))

(ert-deftest erwm-test-keys-of-removed-seat-never-enabled ()
  "A binding whose seat goes before the next manage sequence is not enabled.
erwm destroyed it already, and river ends the connection on a request
to a destroyed object."
  (let ((erwm-mode-map (define-keymap "s-d" #'ignore))
        (erwm-emacs-keys nil))
    (erwm-test--with-fake-compositor
     (lambda (connection compositor)
       (let ((manager (erwm-test--manager connection))
             (seat #xff000001))
         (erwm-test--send-event compositor manager 'river-window-manager-v1
                                'seat seat)
         (erwm-test--send-event compositor seat 'river-seat-v1 'removed)
         (erwm-test--send-event compositor manager 'river-window-manager-v1
                                'manage-start)
         (erwm-test--wait (lambda ()
                            (member (list manager 2)
                                    (erwm-test--requests compositor))))
         (let ((binding (car (car (erwm-test--key-bindings compositor
                                                           connection)))))
           (should (erwm-test--request-arguments
                    compositor binding 'river-xkb-binding-v1 'destroy))
           (should-not (erwm-test--request-arguments
                        compositor binding 'river-xkb-binding-v1
                        'enable))))))))

(ert-deftest erwm-test-split-utf-8 ()
  "Pieces stay within the byte limit, keep whole characters and join back."
  (let* ((clef (string #x1D11E))
         (text (concat (make-string 9 ?a) "é中" clef "b")))
    (should (equal (erwm--split-utf-8 text 4)
                   (list "aaaa" "aaaa" "aé" "中" clef "b")))
    (should (equal (erwm--split-utf-8 (make-string 9000 ?a) 4000)
                   (list (make-string 4000 ?a) (make-string 4000 ?a)
                         (make-string 1000 ?a))))
    (should-not (erwm--split-utf-8 "" 4000))))

(defun erwm-test--insertion-connection (&optional focused)
  "Return a connection with an input method manager and the wl_seat 101.
FOCUSED is the window erwm gave the keys, by default an app."
  (let ((connection (erwm--connection-create :manager 5)))
    (setf (erwm--connection-input-method-manager connection) 50
          (erwm--connection-focused connection)
          (or focused (erwm--window-create :buffer (current-buffer))))
    (puthash 101 7 (erwm--connection-wl-seats connection))
    connection))

(defmacro erwm-test--with-messages (messages &rest body)
  "Run BODY with `message' pushing each text onto MESSAGES."
  (declare (indent 1))
  `(cl-letf (((symbol-function 'message)
              (lambda (format &rest arguments)
                (push (apply #'format-message format arguments) ,messages))))
     ,@body))

(ert-deftest erwm-test-insert-text-refuses ()
  "Without erwm, an input method, a free slot or with a null, nothing waits."
  (let ((erwm--connection nil))
    (should-error (erwm-insert-text "a") :type 'user-error))
  (let ((erwm--connection (erwm-test--insertion-connection)))
    (setf (erwm--connection-input-method-manager erwm--connection) nil)
    (should-error (erwm-insert-text "a") :type 'user-error)
    (setf (erwm--connection-input-method-manager erwm--connection) 50
          (erwm--connection-insertion erwm--connection)
          (erwm--insertion-create :text "x"))
    (should-error (erwm-insert-text "a") :type 'user-error)
    (setf (erwm--connection-insertion erwm--connection) nil)
    (should-error (erwm-insert-text "a\0b"))
    (should-not (erwm--connection-insertion erwm--connection))))

(ert-deftest erwm-test-insert-text-waits-for-a-manage-sequence ()
  "Inserting keeps the text and asks river for a manage sequence."
  (let* ((erwm--connection (erwm-test--insertion-connection))
         (sent nil))
    (erwm-test--with-stub-send sent
      (erwm-insert-text "hello"))
    (let ((insertion (erwm--connection-insertion erwm--connection)))
      (unwind-protect
          (progn
            (should (equal (erwm--insertion-text insertion) "hello"))
            (should (equal sent '((5 manage-dirty)))))
        (cancel-timer (erwm--insertion-timer insertion))))))

(ert-deftest erwm-test-input-method-only-while-an-app-has-the-keys ()
  "The input method is made once, and only while an app has the keys."
  (let* ((frame-window (erwm--window-create))
         (connection (erwm-test--insertion-connection frame-window))
         (sent nil))
    (setf (erwm--connection-insertion connection)
          (erwm--insertion-create :text "hello"))
    (erwm-test--with-stub-send sent
      (erwm--start-insertion connection)
      (should-not sent)
      (setf (erwm--connection-focused connection)
            (erwm--window-create :buffer (current-buffer))
            (erwm--connection-locked connection) t)
      (erwm--start-insertion connection)
      (should-not sent)
      (setf (erwm--connection-locked connection) nil
            (erwm--connection-layer-exclusive connection) t)
      (erwm--start-insertion connection)
      (should-not sent)
      (setf (erwm--connection-layer-exclusive connection) nil)
      (erwm--start-insertion connection)
      (erwm--start-insertion connection))
    (should (equal sent '((50 get-input-method 101))))
    (should (= (erwm--insertion-input-method
                (erwm--connection-insertion connection))
               101))))

(defun erwm-test--run-insertion (text events &optional connection)
  "Feed EVENTS to the input method 60 of an insertion of TEXT.
TEXT may also be an `erwm--insertion'.  EVENTS are listener
functions, called with the connection and 60.
Return (SENT MESSAGES INSERTION-LEFT TIMER-LEFT): requests in order,
messages, the insertion still waiting, if any, and whether its timer
still runs."
  (let* ((connection (or connection (erwm-test--insertion-connection)))
         (sent nil)
         (messages nil)
         (timer (run-at-time 60 nil #'ignore)))
    (setf (erwm--connection-insertion connection)
          (if (erwm--insertion-p text)
              (progn (setf (erwm--insertion-input-method text) 60
                           (erwm--insertion-timer text) timer)
                     text)
            (erwm--insertion-create :text text :input-method 60
                                    :timer timer)))
    (erwm-test--with-stub-send sent
      (erwm-test--with-messages messages
        (dolist (event events)
          (funcall event connection 60))))
    (let ((left (erwm--connection-insertion connection))
          (running (and (memq timer timer-list) t)))
      (cancel-timer timer)
      (list (reverse sent) messages left running))))

(ert-deftest erwm-test-insertion-commits-after-done ()
  "An active field at done gets the text in pieces, then the input method goes."
  (let ((result (erwm-test--run-insertion
                 (make-string 4001 ?a)
                 (list #'erwm--on-input-method-done
                       #'erwm--on-input-method-activate
                       #'erwm--on-input-method-done))))
    (should (equal (car result)
                   (list (list 60 'commit-string (make-string 4000 ?a))
                         '(60 commit 2)
                         '(60 commit-string "a")
                         '(60 commit 2)
                         '(60 destroy))))
    (should-not (nth 1 result))
    (should-not (nth 2 result))
    (should-not (nth 3 result))))

(ert-deftest erwm-test-insertion-waits-for-an-active-field ()
  "No commit for a field that deactivated, or for another input method."
  (let ((result (erwm-test--run-insertion
                 "hello"
                 (list #'erwm--on-input-method-activate
                       #'erwm--on-input-method-deactivate
                       #'erwm--on-input-method-done
                       (lambda (connection _id)
                         (erwm--on-input-method-activate connection 61)
                         (erwm--on-input-method-done connection 61))))))
    (should-not (car result))
    (should (nth 2 result))
    (should (nth 3 result))))

(ert-deftest erwm-test-insertion-gives-up-when-emacs-has-the-keys ()
  "When Emacs took the keys, the active field may be Emacs's: no commit."
  (let ((result (erwm-test--run-insertion
                 "hello"
                 (list #'erwm--on-input-method-activate
                       #'erwm--on-input-method-done)
                 (erwm-test--insertion-connection (erwm--window-create)))))
    (should (equal (car result) '((60 destroy))))
    (should (equal (nth 1 result)
                   '("erwm: Emacs took the keyboard; nothing done")))
    (should-not (nth 2 result))))

(ert-deftest erwm-test-insertion-unavailable-and-timeout ()
  "Another input method, or no field in time, ends the insertion with a message."
  (let ((result (erwm-test--run-insertion
                 "hello" (list #'erwm--on-input-method-unavailable))))
    (should (equal (car result) '((60 destroy))))
    (should (string-match-p "Another input method" (car (nth 1 result))))
    (should-not (nth 2 result)))
  (let* ((erwm--connection (erwm-test--insertion-connection))
         (result (erwm-test--run-insertion
                  "hello"
                  (list (lambda (connection _id)
                          (erwm--give-up-insertion connection)))
                  erwm--connection)))
    (should (equal (car result) '((60 destroy))))
    (should (equal (nth 1 result) '("erwm: No text field is active"))))
  (let* ((erwm--connection nil)
         (result (erwm-test--run-insertion
                  "hello"
                  (list (lambda (connection _id)
                          (erwm--give-up-insertion connection))))))
    (should-not (car result))
    (should (nth 2 result))))

(ert-deftest erwm-test-wl-seat-for-input-method ()
  "The wl_seat is bound for the input method alone; no cursor device then."
  (let ((connection (erwm--connection-create :registry 2))
        (sent nil))
    (puthash 12 '(wl-seat . 9) (erwm--connection-globals connection))
    (setf (erwm--connection-input-method-manager connection) 50)
    (erwm-test--with-stub-send sent
      (erwm--on-wl-seat connection 7 12)
      (erwm--on-seat-capabilities connection 101 3))
    (should (equal (mapcar #'cadr sent) '(bind)))))

(defun erwm-test--field-events (text cursor anchor &optional hint purpose)
  "Return events that show the active field TEXT, then done.
CURSOR and ANCHOR are bytes; HINT and PURPOSE default to 0."
  (list #'erwm--on-input-method-activate
        (lambda (connection id)
          (erwm--on-input-method-surrounding-text connection id
                                                  text cursor anchor))
        (lambda (connection id)
          (erwm--on-input-method-content-type connection id
                                              (or hint 0) (or purpose 0)))
        #'erwm--on-input-method-done))

(defun erwm-test--read-field (events)
  "Return the field a read gets from EVENTS, and the requests sent."
  (let* ((field 'none)
         (result (erwm-test--run-insertion
                  (erwm--insertion-create
                   :read-function (lambda (read) (setq field read)))
                  events)))
    (list field (car result))))

(ert-deftest erwm-test-read-text-field ()
  "A read gets the field in characters, then the input method goes."
  (should (equal (erwm-test--read-field
                  (erwm-test--field-events "café x" 6 3))
                 '((:text "café x" :cursor 5 :anchor 3 :password nil)
                   ((60 destroy)))))
  (should (equal (car (erwm-test--read-field
                       (list #'erwm--on-input-method-activate
                             #'erwm--on-input-method-done)))
                 '(:text nil :cursor nil :anchor nil :password nil))))

(ert-deftest erwm-test-read-text-field-password ()
  "A password or pin purpose, or a hide or sensitive hint, is a password."
  (dolist (type '((0 . 8) (0 . 9) (#x40 . 0) (#x80 . 0)))
    (should (eq (plist-get (car (erwm-test--read-field
                                 (erwm-test--field-events
                                  "x" 1 1 (car type) (cdr type))))
                           :password)
                t)))
  (should-not (plist-get (car (erwm-test--read-field
                               (erwm-test--field-events "x" 1 1 #x3f 7)))
                         :password)))

(defun erwm-test--replace (text field events)
  "Replace FIELD with TEXT through EVENTS.
Return (SENT PROBLEMS): the requests and what the done function got."
  (let* ((problems nil)
         (result (erwm-test--run-insertion
                  (erwm--insertion-create
                   :text text :field field
                   :done-function (lambda (problem) (push problem problems)))
                  events)))
    (list (car result) problems)))

(ert-deftest erwm-test-replace-whole-field ()
  "Without a selection the field's text goes before the new text comes."
  (should (equal (erwm-test--replace
                  "new" '(:text "café x" :cursor 5 :anchor 5 :password nil)
                  (erwm-test--field-events "café x" 6 6))
                 '(((60 delete-surrounding-text 6 1)
                    (60 commit-string "new")
                    (60 commit 1)
                    (60 destroy))
                   (nil))))
  (should (equal (car (erwm-test--replace
                       "" '(:text "ab" :cursor 0 :anchor 0 :password nil)
                       (erwm-test--field-events "ab" 0 0)))
                 '((60 delete-surrounding-text 0 2)
                   (60 commit-string "")
                   (60 commit 1)
                   (60 destroy)))))

(ert-deftest erwm-test-replace-selection ()
  "A selection is left to the commit, which takes its place."
  (should (equal (car (erwm-test--replace
                       "new" '(:text "café x" :cursor 5 :anchor 3 :password nil)
                       (erwm-test--field-events "café x" 6 3)))
                 '((60 commit-string "new") (60 commit 1) (60 destroy))))
  (should (equal (car (erwm-test--replace
                       "new" '(:text nil :cursor nil :anchor nil :password nil)
                       (list #'erwm--on-input-method-activate
                             #'erwm--on-input-method-done)))
                 '((60 commit-string "new") (60 commit 1) (60 destroy)))))

(ert-deftest erwm-test-replace-changed-field ()
  "A field that changed since the read is left as it is."
  (let ((inhibit-message t))
    (should (equal (erwm-test--replace
                    "new" '(:text "café x" :cursor 5 :anchor 5 :password nil)
                    (erwm-test--field-events "café y" 6 6))
                   '(((60 destroy))
                     ("erwm: The text field changed; nothing replaced"))))))

(defun erwm-test--with-app-buffer (function)
  "Call FUNCTION in an app buffer shown in the selected window.
Return the texts `erwm-insert-text' got meanwhile."
  (let ((buffer (generate-new-buffer "*erwm-app*"))
        (sent nil))
    (unwind-protect
        (save-window-excursion
          (with-current-buffer buffer
            (erwm-app-mode)
            (let ((inhibit-modification-hooks t))
              (insert erwm--app-placeholder)))
          (switch-to-buffer buffer)
          (cl-letf (((symbol-function 'erwm-insert-text)
                     (lambda (text &rest _) (push text sent))))
            (with-current-buffer buffer
              (funcall function))
            (accept-process-output nil 0.05))
          (nreverse sent))
      (kill-buffer buffer))))

(ert-deftest erwm-test-app-buffer-insert-goes-to-the-app ()
  "Inserts in one command reach the app as one text; the buffer is unchanged."
  (let (contents)
    (should (equal (erwm-test--with-app-buffer
                    (lambda ()
                      (insert "a")
                      (insert "é" "b")
                      (setq contents (buffer-string))))
                   '("aéb")))
    (should (equal contents erwm--app-placeholder))))

(ert-deftest erwm-test-app-buffer-yank-goes-to-the-app ()
  "`yank' and `insert-for-yank' put text into the app."
  (let ((kill-ring nil))
    (kill-new "yanked")
    (should (equal (erwm-test--with-app-buffer
                    (lambda ()
                      (yank)
                      (should (equal (buffer-string) erwm--app-placeholder))))
                   '("yanked")))
    (should (equal (erwm-test--with-app-buffer
                    (lambda () (insert-for-yank "more")))
                   '("more")))))

(ert-deftest erwm-test-app-buffer-other-changes-restore-the-placeholder ()
  "A delete or replace sends nothing and leaves the placeholder."
  (let (contents)
    (should-not (erwm-test--with-app-buffer
                 (lambda ()
                   (delete-region 1 5)
                   (push (buffer-string) contents)
                   (goto-char 1)
                   (re-search-forward "app")
                   (replace-match "")
                   (push (buffer-string) contents)
                   (erase-buffer)
                   (push (buffer-string) contents))))
    (should (equal contents (make-list 3 erwm--app-placeholder)))))

(ert-deftest erwm-test-app-buffer-keeps-working-after-many-changes ()
  "The hook stays: later inserts still go to the app."
  (should (equal (erwm-test--with-app-buffer
                  (lambda ()
                    (delete-region 1 3)
                    (insert "x")
                    (accept-process-output nil 0.05)
                    (insert "y")))
                 '("x" "y"))))

(ert-deftest erwm-test-app-buffer-refuses-when-not-in-the-selected-window ()
  "Text for an app that is not in the selected window goes nowhere."
  (let ((buffer (generate-new-buffer "*erwm-app*"))
        (sent nil))
    (unwind-protect
        (cl-letf (((symbol-function 'erwm-insert-text)
                   (lambda (text &rest _) (push text sent))))
          (with-current-buffer buffer
            (erwm-app-mode)
            (insert "x"))
          (should-error (erwm--send-app-text buffer) :type 'user-error)
          (should-not sent)
          (should-not (buffer-local-value 'erwm--app-pending buffer))
          (should (equal (with-current-buffer buffer (buffer-string))
                         erwm--app-placeholder)))
      (kill-buffer buffer))))

(ert-deftest erwm-test-app-buffer-is-writable-without-undo ()
  "An app buffer takes inserts, and keeps no undo list for its placeholder."
  (let ((buffer (generate-new-buffer "*erwm-app*")))
    (unwind-protect
        (with-current-buffer buffer
          (should-not (eq buffer-undo-list t))
          (erwm-app-mode)
          (should-not buffer-read-only)
          (should (eq buffer-undo-list t)))
      (kill-buffer buffer))))

(ert-deftest erwm-test-app-buffer-killed-before-the-text-is-sent ()
  "Text for an app buffer that is gone is dropped without an error."
  (let ((buffer (generate-new-buffer "*erwm-app*")))
    (with-current-buffer buffer
      (erwm-app-mode)
      (insert "x"))
    (kill-buffer buffer)
    (should-not (erwm--send-app-text buffer))))

(defun erwm-test--blocked-setup (&optional captures)
  "Return (CONNECTION WINDOW FRAME-WINDOW BUFFER) with an app on a shared output.
The output has CAPTURES screen captures, none by default."
  (let* ((connection (erwm--connection-create))
         (buffer (generate-new-buffer "TITLE - app"))
         (window (erwm--window-create :id 5 :buffer buffer :app-id "app"
                                      :title "TITLE" :box '(0 0 10 10)))
         (frame-window (erwm--window-create :box '(0 0 100 100)))
         (output (erwm--output-create :id 10 :width 100 :height 100
                                      :window frame-window
                                      :captures (or captures 0))))
    (puthash 10 output (erwm--connection-outputs connection))
    (with-current-buffer buffer
      (setq erwm--app window))
    (list connection window frame-window buffer)))

(ert-deftest erwm-test-capture-counts-are-stored ()
  "river's capture count lands on the output; a window's count is no slot."
  (let ((connection (erwm--connection-create))
        (messages nil))
    (puthash 10 (erwm--output-create :id 10) (erwm--connection-outputs connection))
    (puthash 5 (erwm--window-create :id 5) (erwm--connection-windows connection))
    (cl-letf (((symbol-function 'message)
               (lambda (&rest arguments) (push arguments messages))))
      (erwm--on-output-captures connection 10 2)
      (erwm--on-window-captures connection 5 1))
    (should (= (erwm--output-captures (gethash 10 (erwm--connection-outputs
                                                   connection)))
               2))
    (should-not messages)))

(ert-deftest erwm-test-screencast-blocked-by-flag-or-list ()
  "An app is blocked by its buffer's flag or an entry of the option."
  (pcase-let ((`(,_ ,window ,_ ,buffer) (erwm-test--blocked-setup)))
    (unwind-protect
        (progn
          (should-not (erwm--screencast-blocked-p window))
          (with-current-buffer buffer (setq erwm-screencast-blocked t))
          (should (erwm--screencast-blocked-p window))
          (with-current-buffer buffer (setq erwm-screencast-blocked nil))
          (let ((erwm-screencast-blocked-apps '((:app-id "app"))))
            (should (erwm--screencast-blocked-p window)))
          (let ((erwm-screencast-blocked-apps '((:app-id "other"))))
            (should-not (erwm--screencast-blocked-p window)))
          (setf (erwm--window-buffer window) nil)
          (should-not (erwm--screencast-blocked-p window)))
      (kill-buffer buffer))))

(ert-deftest erwm-test-blocked-app-hides-only-while-its-output-is-shared ()
  "A blocked app hides while its output has a capture, not otherwise."
  (dolist (case '((0 nil) (1 t) (3 t)))
    (pcase-let ((`(,connection ,window ,frame-window ,buffer)
                 (erwm-test--blocked-setup (car case))))
      (unwind-protect
          (let ((erwm-screencast-blocked-apps '((:app-id "app"))))
            (should (eq (erwm--screencast-hidden-p connection window
                                                   frame-window)
                        (cadr case))))
        (kill-buffer buffer))))
  (pcase-let ((`(,connection ,window ,frame-window ,buffer)
               (erwm-test--blocked-setup 1)))
    (unwind-protect
        (should-not (erwm--screencast-hidden-p connection window frame-window))
      (kill-buffer buffer))))

(ert-deftest erwm-test-app-in-one-window ()
  "An app buffer stays in one window: a split leaves it in the selected
window, a switch in another window moves it there, and the window that
loses it shows a buffer no window shows.  Floats are left alone."
  (let ((app (generate-new-buffer "app"))
        (spare (generate-new-buffer "spare")))
    (with-current-buffer app (erwm-app-mode))
    (save-window-excursion
      (unwind-protect
          (let* ((top (selected-window))
                 (bottom (progn (set-window-buffer top app)
                                (split-window top)))
                 (side (split-window top nil 'right)))
            ;; side shows spare, which bottom showed before app.
            (set-window-buffer bottom spare)
            (set-window-buffer bottom app)
            (set-window-buffer side spare)
            (with-current-buffer app
              (erwm--keep-app-in-one-window bottom))
            (should (eq (window-buffer top) app))
            (should-not (memq (window-buffer bottom) (list app spare)))
            (set-window-buffer bottom app)
            (select-window bottom)
            (with-current-buffer app
              (erwm--keep-app-in-one-window bottom))
            (should (eq (window-buffer bottom) app))
            (should-not (eq (window-buffer top) app))
            ;; A run for a window that no longer shows the app does
            ;; nothing, though two windows show it.
            (set-window-buffer top app)
            (select-window side)
            (with-current-buffer app
              (erwm--keep-app-in-one-window side))
            (should (eq (window-buffer top) app))
            (should (eq (window-buffer bottom) app))
            (cl-letf (((symbol-function 'frame-parameter)
                       (lambda (_frame name) (eq name 'erwm-floating))))
              (with-current-buffer app
                (erwm--keep-app-in-one-window top)))
            (should (eq (window-buffer top) app))
            (should (eq (window-buffer bottom) app))
            (should (memq #'erwm--keep-app-in-one-window
                          (buffer-local-value 'window-buffer-change-functions
                                              app))))
        (kill-buffer app)
        (kill-buffer spare)))))

(ert-deftest erwm-test-app-windows-pick-as-get-buffer-window ()
  "The one walk over windows picks the window `get-buffer-window' picks:
the selected one when it shows the app, else the first one found."
  (let* ((app (erwm--window-create :id 1))
         (buffer (generate-new-buffer "app"))
         (old-buffer (window-buffer (selected-window))))
    (with-current-buffer buffer
      (setq erwm--app app))
    (save-window-excursion
      (unwind-protect
          (let* ((top (selected-window))
                 (middle (split-window top))
                 (bottom (split-window middle)))
            (set-window-buffer middle buffer)
            (set-window-buffer bottom buffer)
            (select-window bottom)
            (should (eq (alist-get app (erwm--app-windows)) bottom))
            (select-window top)
            (should (eq (alist-get app (erwm--app-windows))
                        (get-buffer-window buffer 'visible)))
            (should (eq (alist-get app (erwm--app-windows)) middle))
            (set-window-buffer middle old-buffer)
            (set-window-buffer bottom old-buffer)
            (should-not (erwm--app-windows)))
        (kill-buffer buffer)))))

(ert-deftest erwm-test-placement-uses-the-frame-scale ()
  "The placement sequence turns Emacs pixels into river's at the frame's
scale: edges 2 and 12 at scale 2 give a box 5 wide."
  (pcase-let ((`(,connection ,window ,frame-window ,buffer)
               (erwm-test--blocked-setup))
              (placed nil))
    (unwind-protect
        (progn
          (puthash 5 window (erwm--connection-windows connection))
          (cl-letf (((symbol-function 'erwm--app-windows)
                     (lambda () (list (cons window (selected-window)))))
                    ((symbol-function 'erwm--shown-frame-window)
                     (lambda (&rest _) frame-window))
                    ((symbol-function 'frame-monitor-attribute)
                     (lambda (attribute &rest _)
                       (and (eq attribute 'scale-factor) 2)))
                    ((symbol-function 'window-body-pixel-edges)
                     (lambda (&rest _) '(2 2 12 12)))
                    ((symbol-function 'erwm--show-app)
                     (lambda (_connection _window _frame-window box)
                       (setq placed box))))
            (erwm--manage-placement connection))
          (should (equal placed '(1 1 5 5))))
      (kill-buffer buffer))))

(ert-deftest erwm-test-placement-hides-a-blocked-app ()
  "The placement sequence hides a blocked app on a shared output."
  (pcase-let ((`(,connection ,window ,frame-window ,buffer)
               (erwm-test--blocked-setup 1))
              (hidden nil))
    (unwind-protect
        (let ((erwm-screencast-blocked-apps '((:app-id "app"))))
          (puthash 5 window (erwm--connection-windows connection))
          (cl-letf (((symbol-function 'erwm--app-windows)
                     (lambda () (list (cons window (selected-window)))))
                    ((symbol-function 'erwm--shown-frame-window)
                     (lambda (&rest _) frame-window))
                    ((symbol-function 'erwm--hide-window)
                     (lambda (_connection hidden-window)
                       (push hidden-window hidden))))
            (erwm--manage-placement connection))
          (should (equal hidden (list window))))
      (kill-buffer buffer))))

(ert-deftest erwm-test-shared-blocked-window-says-so ()
  "A blocked app that is captured itself cannot hide; erwm says so."
  (pcase-let ((`(,connection ,window ,_ ,buffer) (erwm-test--blocked-setup))
              (messages nil))
    (unwind-protect
        (let ((erwm-screencast-blocked-apps '((:app-id "app"))))
          (puthash 5 window (erwm--connection-windows connection))
          (cl-letf (((symbol-function 'message)
                     (lambda (format &rest arguments)
                       (push (apply #'format-message format arguments)
                             messages))))
            (erwm--on-window-captures connection 5 0)
            (should-not messages)
            (erwm--on-window-captures connection 5 1))
          (should (equal messages
                         '("erwm: TITLE - app is shared and cannot be hidden from it"))))
      (kill-buffer buffer))))

(ert-deftest erwm-test-screencast-toggle ()
  "The toggle flips the flag of any buffer and asks for a manage sequence."
  (let ((buffer (generate-new-buffer "notes"))
        (sent nil)
        (inhibit-message t))
    (unwind-protect
        (with-current-buffer buffer
          (let ((erwm--connection (erwm--connection-create :manager 5)))
            (erwm-test--with-stub-send sent
              (erwm-screencast-block-toggle)
              (should erwm-screencast-blocked)
              (erwm-screencast-block-toggle)
              (should-not erwm-screencast-blocked)))
          (should (equal sent '((5 manage-dirty) (5 manage-dirty)))))
      (kill-buffer buffer))))

(ert-deftest erwm-test-blocked-buffer-is-covered-while-shared ()
  "A blocked buffer is covered in its window while its output is shared.
The cover stays the same overlay while it fits, goes when sharing
ends, and goes when the session ends.  A blocked app buffer is left
to river."
  (let* ((connection (erwm--connection-create))
         (output (erwm--output-create :id 10 :captures 1))
         (secret (generate-new-buffer "secret"))
         (app (generate-new-buffer "app"))
         (old-buffer (window-buffer (selected-window))))
    (unwind-protect
        (cl-letf (((symbol-function 'erwm--frame-output)
                   (lambda (_connection _frame) output)))
          (with-current-buffer secret
            (insert "password")
            (setq erwm-screencast-blocked t))
          (with-current-buffer app
            (setq erwm-screencast-blocked t
                  erwm--app (erwm--window-create)))
          (set-window-buffer (selected-window) app)
          (erwm--manage-blocked-buffers connection)
          (should-not (erwm--connection-screencast-covers connection))
          (set-window-buffer (selected-window) secret)
          (erwm--manage-blocked-buffers connection)
          (let ((cover (car (erwm--connection-screencast-covers connection))))
            (should (eq (overlay-buffer cover) secret))
            (should (eq (overlay-get cover 'window) (selected-window)))
            (should (equal (overlay-get cover 'display)
                           erwm--screencast-placeholder))
            (with-current-buffer secret
              (goto-char (point-max))
              (insert "!"))
            (should (= (overlay-end cover) (with-current-buffer secret
                                              (point-max))))
            (erwm--manage-blocked-buffers connection)
            (should (equal (erwm--connection-screencast-covers connection)
                           (list cover)))
            (setf (erwm--output-captures output) 0)
            (erwm--manage-blocked-buffers connection)
            (should-not (overlay-buffer cover))
            (should-not (erwm--connection-screencast-covers connection)))
          (setf (erwm--output-captures output) 1)
          (erwm--manage-blocked-buffers connection)
          (let ((cover (car (erwm--connection-screencast-covers connection))))
            (erwm--end-session connection)
            (should-not (overlay-buffer cover))))
      (set-window-buffer (selected-window) old-buffer)
      (kill-buffer secret)
      (kill-buffer app))))

(provide 'erwm-test)
;;; erwm-test.el ends here
