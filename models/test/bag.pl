% A pushable bag of six slots, the shape spec/pipeline-queue.md asks of
% Pipeline: bag(S1, ..., S6, M), each slot an object or none, M its
% impulse. A runner pushes it, takes S1 into an empty hand (the rest move
% up) and puts what it holds in the first empty slot; the filled slots are
% copies. 16^6 x 5 = 83,886,080 bag states, which the compiler handles
% without listing: the slots are a product (types), the take and put
% rules read a few slots (the code lowering), the stall-like rule reads its
% whole neighbor (a symbolic union), and the bag's icon draws a pip per
% object through a sum of one-slot lookups (a class of each slot's values
% for the per-state icon table). It asks for --lower=auto itself
% (compile_option/1), so it compiles the same way in the viewer; make test
% checks it against the reference on sampled pairs.

compile_option(lower(auto)).

cell(floor). cell(wall).
cell(me(H, F)) :- held(H), dir4(F).                    % a runner holding H, facing F
cell(bag(S1, S2, S3, S4, S5, S6, M)) :- slot(S1), slot(S2), slot(S3), slot(S4), slot(S5), slot(S6), imp(M).
object(O) :- member(O, [stick, torch, key, food, gem, coin, rope, shield, bucket, pick, sword, bow, wand, map, lamp]).
held(none). held(O) :- object(O).
slot(none). slot(O) :- object(O).
imp(none). imp(D) :- dir4(D).
dir4(D) :- between(0, 3, D).

% pushing: a runner facing a bag at rest gives it an impulse
me(H, F) + bag(S1, S2, S3, S4, S5, S6, none) => me(H, F) + bag(S1, S2, S3, S4, S5, S6, F) @ R :- dir(F), key(push, G), R = 4 * G.
% a moving bag slides onto floor, and stops at anything else (the rule
% reads the whole neighbor)
bag(S1, S2, S3, S4, S5, S6, D) + floor => floor + bag(S1, S2, S3, S4, S5, S6, none) @ 20 :- dir(D).
bag(S1, S2, S3, S4, S5, S6, D) + X => bag(S1, S2, S3, S4, S5, S6, none) + X @ 20 :- dir(D), stops(X).
stops(wall). stops(me(_, _)). stops(bag(_, _, _, _, _, _, _)).
% taking: an empty hand takes S1, and the rest move up
me(none, F) + bag(S1, S2, S3, S4, S5, S6, none) => me(S1, F) + bag(S2, S3, S4, S5, S6, none, none) @ R :- dir(F), S1 \== none, key(take, G), R = 2 * G.
% putting: what the runner holds goes in the first empty slot
me(O, F) + bag(none, none, none, none, none, none, none) => me(none, F) + bag(O, none, none, none, none, none, none) @ R :- dir(F), O \== none, key(put, G), R = 2 * G.
me(O, F) + bag(S1, none, none, none, none, none, none) => me(none, F) + bag(S1, O, none, none, none, none, none) @ R :- dir(F), O \== none, S1 \== none, key(put, G), R = 2 * G.
me(O, F) + bag(S1, S2, none, none, none, none, none) => me(none, F) + bag(S1, S2, O, none, none, none, none) @ R :- dir(F), O \== none, S1 \== none, S2 \== none, key(put, G), R = 2 * G.
me(O, F) + bag(S1, S2, S3, none, none, none, none) => me(none, F) + bag(S1, S2, S3, O, none, none, none) @ R :- dir(F), O \== none, S1 \== none, S2 \== none, S3 \== none, key(put, G), R = 2 * G.
me(O, F) + bag(S1, S2, S3, S4, none, none, none) => me(none, F) + bag(S1, S2, S3, S4, O, none, none) @ R :- dir(F), O \== none, S1 \== none, S2 \== none, S3 \== none, S4 \== none, key(put, G), R = 2 * G.
me(O, F) + bag(S1, S2, S3, S4, S5, none, none) => me(none, F) + bag(S1, S2, S3, S4, S5, O, none) @ R :- dir(F), O \== none, S1 \== none, S2 \== none, S3 \== none, S4 \== none, S5 \== none, key(put, G), R = 2 * G.
% the runner walks the way it faces, and turns
me(H, F) + floor => floor + me(H, F) @ R :- dir(F), key(walk, G), R = 5 * G, swap.
me(H, F) + X => me(H, F2) + X @ R :- dir(F), num_dirs(K), F2 is (F + 1) mod K, key(turn, G), R = 3 * G.

color(floor, '#151b24'). color(wall, '#59606b'). color(me(_, _), '#5fd3e8'). color(bag(_, _, _, _, _, _, _), '#b08850').
icon(me(_, F), 'delapouite/person', [color('#0d2a30'), face(F)]).
icon(bag(_, _, _, _, _, _, _), 'lorc/knapsack', [color('#3b2a14')]).
% a pip per object held
icon(bag(S1, S2, S3, S4, S5, S6, _), 'delapouite/plain-circle', [color('#f0e0c0'), scale(0.1), at(X, -0.44)]) :-
    bag_count(S1, S2, S3, S4, S5, S6, N), between(1, N, K), X is -0.3 + 0.12 * (K - 1).
bag_count(S1, S2, S3, S4, S5, S6, N) :- in_bag(S1, A1), in_bag(S2, A2), in_bag(S3, A3), in_bag(S4, A4), in_bag(S5, A5), in_bag(S6, A6), N is A1 + A2 + A3 + A4 + A5 + A6.
in_bag(none, 0). in_bag(O, 1) :- object(O).

character(runner, me(none, 0)).
spawn(runner, 2, 2).
include('../lib/rows.pl').
world_size(8, 8).
begin :- rows(Rows), draw_rows(Rows).
rows(['########',
      '#      #',
      '#  {   #',
      '#      #',
      '#   }  #',
      '#      #',
      '#      #',
      '########']).
legend('#', wall). legend(' ', floor).
legend('{', bag(none, none, none, none, none, none, none)).
legend('}', bag(stick, food, none, none, none, none, none)).
