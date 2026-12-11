;; -*- lexical-binding: t; -*-

(TeX-add-style-hook
 "erratum"
 (lambda ()
   (TeX-add-to-alist 'LaTeX-provided-class-options
                     '(("aastex701" "trackchanges" "twocolumn")))
   (TeX-add-to-alist 'LaTeX-provided-package-options
                     '(("graphicx" "") ("multirow" "") ("hyperref" "") ("xcolor" "")))
   (add-to-list 'LaTeX-verbatim-macros-with-braces-local "href")
   (add-to-list 'LaTeX-verbatim-macros-with-braces-local "hyperimage")
   (add-to-list 'LaTeX-verbatim-macros-with-braces-local "hyperbaseurl")
   (add-to-list 'LaTeX-verbatim-macros-with-braces-local "nolinkurl")
   (add-to-list 'LaTeX-verbatim-macros-with-braces-local "url")
   (add-to-list 'LaTeX-verbatim-macros-with-braces-local "path")
   (add-to-list 'LaTeX-verbatim-macros-with-delims-local "path")
   (TeX-run-style-hooks
    "latex2e"
    "aastex701"
    "aastex70110"
    "graphicx"
    "multirow"
    "hyperref"
    "xcolor")
   (TeX-add-symbols
    '("Secref" 1)
    '("Tabref" 1)
    '("Figref" 1)
    '("Eqref" 1)
    '("todo" 1))
   (LaTeX-add-labels
    "fig:grid_success"
    "fig:HRD"
    "fig:multipanel"
    "fig:B"
    "fig:xi_M")
   (LaTeX-add-bibliographies
    "erratum_CHE_GRB_progenitors.bib"))
 :latex)

