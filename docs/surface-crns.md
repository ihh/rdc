# Surface CRNs: importing simulator manifests

`tools/scrn_import.pl` turns models written for the surface chemical reaction
network simulator into rdc models.

`tools/scrn_import.pl` reads a manifest of the surface CRN simulator
(Clamons, Qian and Winfree 2020; the web version at
[dna.caltech.edu/Surface_CRN_Simulator](https://www.dna.caltech.edu/Surface_CRN_Simulator/srv/), the package at
[github.com/sclamons/surface_crns](https://github.com/sclamons/surface_crns)) and writes an rdc model and its initial
state:

    swipl tools/scrn_import.pl -- MANIFEST OUT    # OUT.pl and OUT.grid.json
    swipl rdc.pl -- OUT.pl OUTDIR

and `setGridByNames(sim, grid.grid)` (runtime) loads the initial state. It
reads the whole manifest format: transition rules with the rate in `(..)`
or `{..}` anywhere in the line (fractions and Python-style numbers such as
`.03` included), the initial state (whitespace- or comma-separated), the
colormap (with classes), `!INCLUDE`, comments, and the settings `geometry`
(square or hex) and `wrap`. Totalistic rules are not supported.

The simulator fires a unimolecular rule (r) A -> B at rate r per site, and a
bimolecular rule (r) A + B -> C + D at rate r per unordered adjacent pair
holding A and B (each orientation at rate r when A = B). rdc rates are per
oriented bond, so a bimolecular rule is written once, on bonds from A to B
(`A + B => C + D @ r`), and a unimolecular rule as r/k on each of a site's k
bonds (`A + X => B + X @ R :- num_dirs(K), R is r / K`). The importer writes
its reactions in this arrow syntax. The square grid
is the `vn` world. The hex grid (offset rows) is the axial `hex` world:
offset cell (x, y) is axial (x - floor(y/2) mod W, y), and with wrap the
sheared torus is the simulator's. Without wrap the grid is padded on the
right and at the bottom with an inert state `edge` that no rule reads, which
on the torus separates opposite sides exactly.

`make scrn` imports `models/scrn/*.txt` and runs `tests/test_scrn.mjs`:
every rate syntax and the per-bond rates; one A next to one B reacting by
t = 1 in 0.6305 of 4,000 runs (exact 1 - 1/e = 0.6321, sd 0.0076); and hex
adjacency with and without wrap, where every true neighbor of a marker is
reached and no other site is.

Writing the hex test found a bug in the kernel: the uniformized kernel for
non-directional models computed neighbors on an unsheared torus, so hex
worlds without direction weights wrapped vertically without the half-height shift
(still a hex torus, but not the rectangle the world declares). It now uses
the same neighbor code as the directional and clocked kernels.
