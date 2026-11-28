% sandbox: photons
% title: Photons
% about: Particles that travel in straight lines and bounce off anything that is not empty.
% label: ph_photon = photon
%
% Photons (models/test/photons.pl): ph(ray, D) steps into the empty cell in
% its direction D (Moore directions, clockwise from east). Meeting
% anything else (a wall, a monomer, the player, another photon) it
% stalls, ph(stall, D), and scans the two cells either side of the blocked
% direction with two pair reactions (D -/+ 1 for a diagonal heading, its
% orthogonal components; D -/+ 2 for an orthogonal one); after the first
% scan it is ph(open, D) or ph(seen, D) for what it found there. Something
% on one side only turns it by two directions away from that side;
% something on both sides or neither (a corner, the tip of a lone
% obstacle) reverses it. No reaction makes or destroys a photon, so their
% number is conserved. (All four kinds share one skeleton, ph(Kind, D),
% which keeps the world's skeletons few; see core.pl.)
cell(ph(K, D)) :- member(K, [ray, stall, open, seen]), direction(D).
core_thing(ph(_, _)).

ph_speed(5.0).        % steps a second
ph_scan(40.0).        % a scan is quick: the stall is brief

ph_turn(D, K, E) :- E is (D + K) mod 8.
ph_sides(D, L, R) :- ( D mod 2 =:= 1 -> K = 1 ; K = 2 ), ph_turn(D, -K, L), ph_turn(D, K, R).
ph_bounce(D, L, R, E) :-
    (   L == w, R == o -> ph_turn(D, 2, E)
    ;   L == o, R == w -> ph_turn(D, -2, E)
    ;   ph_turn(D, 4, E) ).

% travel, and meeting anything that is not empty
ph(ray, D) + empty => empty + ph(ray, D) @ V :- dir(D), ph_speed(V).
ph(ray, D) + X => ph(stall, D) + X @ V :- dir(D), core_thing(X), ph_speed(V).
% the scan: the anticlockwise side, then the clockwise side and away; o
% for open (empty), w for anything else
ph(stall, D) + empty => ph(open, D) + empty @ S :- dir(Dir), ph_scan(S), ph_sides(D, Dir, _).
ph(stall, D) + X => ph(seen, D) + X @ S :- dir(Dir), core_thing(X), ph_scan(S), ph_sides(D, Dir, _).
ph(open, D) + empty => ph(ray, E) + empty @ S :- dir(Dir), ph_scan(S), ph_sides(D, _, Dir), ph_bounce(D, o, o, E).
ph(open, D) + X => ph(ray, E) + X @ S :- dir(Dir), core_thing(X), ph_scan(S), ph_sides(D, _, Dir), ph_bounce(D, o, w, E).
ph(seen, D) + empty => ph(ray, E) + empty @ S :- dir(Dir), ph_scan(S), ph_sides(D, _, Dir), ph_bounce(D, w, o, E).
ph(seen, D) + X => ph(ray, E) + X @ S :- dir(Dir), core_thing(X), ph_scan(S), ph_sides(D, _, Dir), ph_bounce(D, w, w, E).

color(ph(_, _), '#0b1018').
icon(ph(ray, _), 'delapouite/plain-circle', [color('#fff2a8'), scale(0.5)]).
icon(ph(K, _), 'delapouite/plain-circle', [color('#ff8a5c'), scale(0.5)]) :- K \== ray.   % stalled, scanning

% painting: a photon with a random heading on each empty cell the brush covers
paint(ph_photon, X, Y) :- read(X, Y, empty), random_between(0, 7, D), write(X, Y, ph(ray, D)).

% a new world: a dozen photons, headings at random
begin :- forall(between(1, 12, _), ( core_spot(1, 1, X, Y) -> random_between(0, 7, D), write(X, Y, ph(ray, D)) ; true )).
