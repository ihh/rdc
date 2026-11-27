% sandbox: hunters
% title: Hunters
% about: Creatures that crawl along their heading, turn at random, and catch the player they face.
% label: hunt_hunter = hunter
%
% Hunters after models/games/gems.pl: hunt(h(D)) crawls into the empty cell
% ahead at 2 a second and turns to any other of the eight headings, at 0.3
% a second each (rates on the bond toward its heading). One that faces the
% player catches them: the player becomes hunt(caught) for about three
% seconds and then gets up, and the CAUGHT meter counts the catches.
cell(hunt(K)) :- hunt_kind(K).
hunt_kind(h(D)) :- direction(D).
hunt_kind(caught).
core_thing(hunt(_)).

r(hunt(h(D)), empty, empty, hunt(h(D)), 2.0, D).
r(hunt(h(D)), X, hunt(h(E)), X, 0.3, D) :- direction(E), E \== D.
r(hunt(h(D)), player, hunt(h(D)), hunt(caught), 16.0, D) :- all_gain(caught, 1).
% back up in three seconds or so (1/24 on each of eight bonds)
r(hunt(caught), X, player, X, R) :- R is 1 / 24.

color(hunt(h(_)), '#e07ae6'). color(hunt(caught), '#7a3a3a').
icon(hunt(h(D)), 'lorc/ghost', [color('#2a0d2b'), face(D)]).
icon(hunt(caught), 'delapouite/person', [color('#5fd3e8'), turn(90)]).

meter(caught, stock(0, 0, 999)).
show(caught, number(2), 'CAUGHT', top_right).

paint(hunt_hunter, X, Y) :- read(X, Y, empty), random_between(0, 7, D), write(X, Y, hunt(h(D))).
overwrites(empty, hunt(h(_))).

% a new world: three hunters, away from the middle where the player starts
begin :-
    recall(core_size, N), C is N // 2,
    forall(between(1, 3, _),
           ( core_spot(1, 1, X, Y), abs(X - C) + abs(Y - C) > 6
           -> random_between(0, 7, D), write(X, Y, hunt(h(D))) ; true )).
