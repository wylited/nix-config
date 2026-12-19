;;; $DOOMDIR/packages.el -*- lexical-binding: t; no-byte-compile: t -*-

;; To install a package:
;;
;;   1. Declare them here in a `package!' statement,
;;   2. Run 'doom sync' in the shell,
;;   3. Restart Emacs.
;;
;; Use 'C-h f package\!' to look up documentation for the `package!' macro.


;; To install SOME-PACKAGE from MELPA, ELPA or emacsmirror:
;; (package! some-package)

;; To install a package directly from a remote git repo, you must specify a
;; `:recipe'. You'll find documentation on what `:recipe' accepts here:
;; https://github.com/radian-software/straight.el#the-recipe-format
;; (package! another-package
;;   :recipe (:host github :repo "username/repo"))

;; If the package you are trying to install does not contain a PACKAGENAME.el
;; file, or is located in a subdirectory of the repo, you'll need to specify
;; `:files' in the `:recipe':
;; (package! this-package
;;   :recipe (:host github :repo "username/repo"
;;            :files ("some-file.el" "src/lisp/*.el")))

;; If you'd like to disable a package included with Doom, you can do so here
;; with the `:disable' property:
;; (package! builtin-package :disable t)

;; You can override the recipe of a built in package without having to specify
;; all the properties for `:recipe'. These will inherit the rest of its recipe
;; from Doom or MELPA/ELPA/Emacsmirror:
;; (package! builtin-package :recipe (:nonrecursive t))
;; (package! builtin-package-2 :recipe (:repo "myfork/package"))

;; Specify a `:branch' to install a package from a particular branch or tag.
;; This is required for some packages whose default branch isn't 'master' (which
;; our package manager can't deal with; see radian-software/straight.el#279)
;; (package! builtin-package :recipe (:branch "develop"))

;; Use `:pin' to specify a particular commit to install.
;; (package! builtin-package :pin "1a2b3c4d5e")


;; Doom's packages are pinned to a specific commit and updated from release to
;; release. The `unpin!' macro allows you to unpin single packages...
;; (unpin! pinned-package)
;; ...or multiple packages
;; (unpin! pinned-package another-pinned-package)
;; ...Or *all* packages (NOT RECOMMENDED; will likely break things)
;; (unpin! t)

;; Org. org-modern itself comes in via the `+pretty` flag on :lang org.
(package! org-tidy)
;; Advised in caldav.org (8 :around/:override on private functions), so pin it:
;; a `doom upgrade' must be paired with a review of those advices.
(package! org-caldav :pin "30906b8c6eb213c540ba2d014cefdb5451f2a1f3")

;; Typst math previews in Org ($x$ inline, `$ x $` display) — local fork.
(package! org-typst-preview
  :recipe (:host github :repo "wylited/org-typst-preview"
           :local-repo "/Users/wyli/src/org-typst-preview"))
;; Typst export backend (for C-c C-e y y / .typ export).
(package! ox-typst)

;; Month calendar for Org, shown beside the agenda.  Same revision Doom's
;; `:app calendar' module pins.
(package! calfw :pin "24fa167af96a6e677aea7c6b9385f669b550ee2f")
(package! calfw-org :pin "24fa167af96a6e677aea7c6b9385f669b550ee2f")

;; Executive agenda grouping & fast Org queries.
(package! org-super-agenda)
(package! org-ql)
