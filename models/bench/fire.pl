% Forest, grass, burning, ash on the square lattice, at rates spanning ten
% orders of magnitude (a stiff benchmark for the kernels, tools/kernel_bench.mjs).
% Rates per year from Wuyts and Sieber (2023, PNAS 120: e2211853120, Table 1),
% ignition phi N = 1 on 100 x 100 cells (1e-4 per cell). Per-cell rates are
% written per bond (divided by k = 4); spreading is per neighbour.
world(vn).
cell(f). cell(g). cell(b). cell(a).
per_cell(g, f, 2.0e-4).        % recruitment
per_cell(a, f, 2.0e-4).
per_cell(f, g, 2.0e-2).        % forest mortality
per_cell(b, a, 1.0e6).         % burn-out
per_cell(a, g, 5.0).           % regrowth
per_cell(g, b, 1.0e-4).        % ignition
X + Y => Z + Y @ R :- cell(Y), per_cell(X, Z, V), R is V / 4.
f + g => f + f @ 3.0e-2.         % forest seeds grass
f + a => f + f @ 3.0e-2.         % and ash
b + g => b + b @ 9.0e6.          % fire spreads into grass
b + f => b + b @ 1.11e5.         % and into forest
init(g, 1).
color(f, '#1f6b34'). color(g, '#c9d77a'). color(b, '#ff7a1a'). color(a, '#4a4a4a').
