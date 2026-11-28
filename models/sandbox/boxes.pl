% sandbox: boxes
% title: Boxes
% about: Crates the player pushes with the arrow keys.
% label: box(crate) = box
%
% Pushing after models/games/pusher.pl: an arrow toward a box gives it an
% impulse, box(imp(D)), and the player waits to follow, box(wait(D)). The
% impulse moves the box into the cell beyond if it is empty, and fizzles
% otherwise (50 a second on the bond toward the impulse); the waiting
% player then steps into the vacated cell, carrying its cursor, or stays
% if the box did not move. A box moves only into an empty cell, so it is
% never on a wall.
cell(box(K)) :- box_kind(K).
box_kind(crate).
box_kind(imp(D)) :- core_key_dir(_, D).
box_kind(wait(D)) :- core_key_dir(_, D).
core_thing(box(_)).

player + box(crate) => box(wait(D)) + box(imp(D)) @ R :- dir(D), core_key_dir(K, D), key(K, G), R = 10 * G.
box(imp(D)) + empty => empty + box(crate) @ 50.0 :- dir(D).
box(imp(D)) + X => box(crate) + X @ 50.0 :- dir(D), core_thing(X).
box(wait(D)) + empty => empty + player @ 50.0 :- dir(D), swap.
box(wait(D)) + X => player + X @ 50.0 :- dir(D), core_thing(X), X \= box(imp(_)).

color(box(crate), '#a0703a'). color(box(imp(_)), '#a0703a'). color(box(wait(_)), '#5fd3e8').
icon(box(crate), 'delapouite/wooden-crate', [color('#3b2a14')]).
icon(box(imp(_)), 'delapouite/wooden-crate', [color('#3b2a14')]).
icon(box(wait(_)), 'delapouite/person', [color('#0d2a30')]).

palette(box(crate)).
overwrites(box(crate), empty).

% a new world: six boxes
begin :- forall(between(1, 6, _), ( core_spot(1, 1, X, Y) -> write(X, Y, box(crate)) ; true )).
