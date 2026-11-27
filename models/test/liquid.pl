% A liquid that keeps together (tests/test_liquid.mjs): on the Moore world,
% a liquid cell evaporates at a rate proportional to the share of its eight
% neighbours that are not liquid (tally/2, a site reaction), so a cell
% deep in a drop never does, a cell on the surface sometimes does, and a
% lone droplet soon does; vapour condenses back at a rate proportional to
% its liquid neighbours. Liquid also diffuses, now and then, into free
% space, and vapour wanders fast. Small drops evaporate and large ones grow
% from the vapour, so the liquid gathers into fewer, rounder drops.
world(moore).
cell(empty). cell(liquid). cell(vapour).

% (condensation much faster than evaporation: a vapour cell usually has few
% liquid neighbours, and with equal rates the liquid would all evaporate)
evaporation(1.0).
condensation(16.0).

r(liquid, vapour, R) :- tally(liquid, N), evaporation(E), R is E * (8 - N) / 8.
r(vapour, liquid, R) :- tally(liquid, N), condensation(C), R is C * N / 8.
% diffusion: liquid seldom, vapour often (swapping with free space)
r(liquid, empty, empty, liquid, 0.02).
r(vapour, empty, empty, vapour, 1.0).

color(empty, '#0b1018'). color(liquid, '#4f8fe8'). color(vapour, '#9fc6ff').
