% A state wider than 64 bits (tests/test_wide.mjs, tests/test_wasm.mjs,
% tests/test_layout.mjs). A walker carries a health, a purse, a pack, a
% kind, an age, an experience count, a team, a mood, an id, a badge and a
% rank, 79 bits of fields; with the tag and the bits word 0 keeps free for
% the direction, the packed layout takes 84 bits in two words. The rules
% read and write fields in both words: a walker steps into an empty cell
% carrying every field and ages, eats food it steps on, heals from its
% pack, pays a trader, digs gold, fights walkers of other teams by rank and
% is promoted with age; a dead walker becomes food. Segments of a chain
% (two bond ports and a cargo) move carrying their bonds, so the bond
% fix-ups run on a two-word state, and two site reactions grow food and
% anger, one copying a walker's fields in both words.
cell(empty).
cell(food(N)) :- between(1, 3, N).
cell(w(Hp, Gold, Pack, Kind, Age, Xp, Team, Mood, Id, Badge, Rank)) :-
    between(0, 15, Hp), between(0, 63, Gold), between(0, 7, Pack), kind(Kind),
    between(0, 1023, Age), between(0, 65535, Xp), between(0, 7, Team), mood(Mood),
    between(0, 65535, Id), between(0, 4095, Badge), between(0, 15, Rank).
cell(seg(I, O, Cargo)) :- port(I), port(O), between(0, 255, Cargo).
kind(scout). kind(miner). kind(trader).
mood(calm). mood(angry).
port(null).
port(D) :- direction(D).

bond_dir(link, seg(I, _, _), I, in).
bond_dir(link, seg(_, O, _), O, out).

older(A, A1) :- A1 is min(1023, A + 1).

% a step into an empty cell, or onto food, which fills the pack
r(w(H, G, P, K, A, X, T, M, I, B, R), empty, empty, w(H, G, P, K, A1, X, T, M, I, B, R), 1.0, _) :- older(A, A1).
r(w(H, G, P, K, A, X, T, M, I, B, R), food(N), empty, w(H, G, P1, K, A, X, T, M, I, B, R), 0.5, _) :- P1 is min(7, P + N).
% eating from the pack heals
r(w(H, G, P, K, A, X, T, M, I, B, R), Y, w(H1, G, P1, K, A, X, T, M, I, B, R), Y, 0.3, _) :- P > 0, H < 15, H1 is H + 1, P1 is P - 1.
% a walker with gold to spare pays a trader
r(w(H, G, P, trader, A, X, T, M, I, B, R), w(H2, G2, P2, K2, A2, X2, T2, M2, I2, B2, R2),
  w(H, G1, P, trader, A, X, T, M, I, B, R), w(H2, G3, P2, K2, A2, X2, T2, M2, I2, B2, R2), 0.2, _) :-
    G2 >= 1, G < 63, G1 is G + 1, G3 is G2 - 1.
% a miner digs gold, faster at a higher rank
r(w(H, G, P, miner, A, X, T, M, I, B, R), Y, w(H, G1, P, miner, A, X, T, M, I, B, R), Y, Rate, _) :-
    G < 63, G1 is G + 1, Rate is 0.1 * (1 + R) / 16.
% an angry walker of rank 4 or more hurts a walker of another team, and calms
r(w(H, G, P, K, A, X, T, angry, I, B, R), w(H2, G2, P2, K2, A2, X2, T2, M2, I2, B2, R2),
  w(H, G, P, K, A, X, T, calm, I, B, R), w(H3, G2, P2, K2, A2, X2, T2, angry, I2, B2, R2), 0.4, _) :-
    R >= 4, T \== T2, H2 > 0, H3 is H2 - 1.
r(w(H, G, P, K, A, X, T, calm, I, B, R), Y, w(H, G, P, K, A, X, T, angry, I, B, R), Y, 0.05, _).
% promotion with age
r(w(H, G, P, K, A, X, T, M, I, B, R), Y, w(H, G, P, K, A, X, T, M, I, B, R1), Y, 0.02, _) :- A >= 500, R < 15, R1 is R + 1.
% a walker with no health left becomes food
r(w(0, _, _, _, _, _, _, _, _, _, _), Y, food(1), Y, 0.2, _).
% site reactions: food grows beside food, and a calm walker beside two or
% more angry ones grows angry (its other fields, in both words, copied)
r(empty, food(1), R) :- tally(food(_), N), N >= 2, R is 0.05 * N.
r(w(H, G, P, K, A, X, T, calm, I, B, R), w(H, G, P, K, A, X, T, angry, I, B, R), Rt) :-
    tally(w(_, _, _, _, _, _, _, angry, _, _, _), N), N >= 2, Rt is 0.1 * N.
% a segment moves into an empty cell carrying its bonds
r(seg(I, O, C), empty, empty, seg(_, _, C), 1.0, _) :- carry(home:link, neighbour:link), I = I, O = O.

color(empty, '#000000').
color(food(_), '#55aa33').
color(seg(_, _, _), '#7fd0ff').
color(w(_, _, _, K, _, _, _, _, _, _, _), C) :- ( K == scout -> C = '#aaccff' ; K == miner -> C = '#ccaa55' ; C = '#ff88cc' ).
