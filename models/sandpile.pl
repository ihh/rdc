% The Bak-Tang-Wiesenfeld sandpile (the Abelian sandpile). Grains fall slowly
% on random cells; a cell holding four or more topples, giving one grain to
% each of its four neighbours, which may topple in turn: an avalanche.
%
% c(Height, Owed): Height grains lie on the cell, and Owed are still to be
% handed over by a toppling in progress, one for each direction below Owed.
% A toppling is thus five reactions, each within two cells: one that sets
% four grains aside, and four that hand them on. The pile is Abelian (the
% order of topplings does not change where the grains end up), so breaking a
% toppling into steps, and letting topplings overlap, leaves the same final
% pile as toppling whole cells one at a time (tests/test_sandpile.mjs
% checks this, cell by cell, against a direct implementation).
%
% Grains leave the board only at sinks. The board is a torus, so init/2
% scatters some; paint a frame of them for the usual open boundary. A cell
% can hold 15 grains and refuses more until it has handed some on. Slow
% driving never comes near that, but a board started with six or more grains
% on every cell can jam.
world(vn).
cell(sink).
cell(c(Height, Owed)) :- between(0, 15, Height), between(0, 4, Owed).

% slow driving: a grain falls on a cell at rest
c(H, 0) => c(H1, 0) @ 0.0001 :- H < 4, H1 is H + 1.
% a cell with four or more grains topples: it sets four aside...
c(H, 0) => c(H1, 4) @ 1000 :- H >= 4, H1 is H - 4.
% ...and hands them over, one in each direction, to a neighbour or a sink
c(H, Owed) + c(J, O) => c(H, D) + c(J1, O) @ 1000 :-
    dir(D), Owed is D + 1, J < 15, J1 is J + 1.
c(H, Owed) + sink => c(H, D) + sink @ 1000 :- dir(D), Owed is D + 1.

color(sink, '#000000').
color(c(H, 0), C) :- H < 4, nth0(H, ['#0f2440', '#1f5a85', '#5fb0b7', '#f2dfa0'], C).
color(c(_, _), '#ff5a36').                    % toppling
init(sink, 1). init(c(1, 0), 15). init(c(2, 0), 40). init(c(3, 0), 44).
palette(sink). palette(c(0, 0)). palette(c(3, 0)).
