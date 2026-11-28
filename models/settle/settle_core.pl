% Shelter and patrols. Cells are c(Ground, Animal).
%   Ground  hut | wild(L): L = 0..3 is a 'home' gradient spreading out from
%           huts (3 next to a hut, fading with distance). Huts never change;
%           the map places them.
%   Animal  none | deer | wolf | gatherer(out) | gatherer(back)
%           | hunter(out) | hunter(back)
% Huts keep wolves out, and a wolf attacking someone in a hut succeeds at
% shield/1 times the usual rate. Gatherers roam and return: an outbound
% gatherer drifts down the home gradient and forages on wild ground, which
% turns it back; a returning gatherer carries the food up the gradient and
% can give birth only in a hut, which sends it out again. So every birth
% costs a round trip outside. Hunters are a fraction of births; they kill adjacent wolves; outbound
% hunters drift down the home gradient and turn back at its edge, returning
% hunters climb it and turn out again at home, so they patrol the band
% around the settlement. A variant sets patrol(false): hunters wander.
% Rates are per oriented bond.
cell(c(G, A)) :- terrain(G), animal(A).
terrain(hut).
terrain(wild(L)) :- between(0, 3, L).
animal(none). animal(deer). animal(wolf). animal(gatherer(out)). animal(gatherer(back)). animal(gatherer(rest)).
animal(hunter(out)). animal(hunter(back)).
human(gatherer(_)). human(hunter(_)).
level(hut, 4).
level(wild(L), L).

% home gradient on wild ground
c(wild(L), X) + c(hut, Y) => c(wild(3), X) + c(hut, Y) @ R :- L < 3, rate(scent, R).
c(wild(L), X) + c(wild(L2), Y) => c(wild(L1), X) + c(wild(L2), Y) @ R :- L1 is L2 - 1, L1 > L, rate(scent, R).
c(wild(L), X) + B => c(wild(L1), X) + B @ R :- L > 0, L1 is L - 1, rate(scent_fade, R).

% deer: wild ground only
c(wild(L), deer) + c(wild(M), none) => c(wild(L), deer) + c(wild(M), deer) @ R :- rate(deer_birth, R).
c(G, deer) + B => c(G, none) + B @ R :- rate(deer_death, R).
c(G, deer) + c(H, deer) => c(G, none) + c(H, deer) @ R :- rate(deer_crowd, R).
c(wild(L), deer) + c(wild(M), none) => c(wild(L), none) + c(wild(M), deer) @ R :- rate(deer_move, R).

% wolves: wild ground only; eating on wild ground is reproducing; a kill in a
% hut leaves the hut empty, at the shielded rate
c(wild(L), wolf) + c(wild(M), deer) => c(wild(L), wolf) + c(wild(M), wolf) @ R :- rate(wolf_eats_deer, R).
c(wild(L), wolf) + c(wild(M), H) => c(wild(L), wolf) + c(wild(M), wolf) @ R :- human(H), attack(H, R).
c(wild(L), wolf) + c(hut, H) => c(wild(L), wolf) + c(hut, none) @ R :- human(H), attack(H, R0), shield(S), R is R0 * S.
attack(gatherer(_), R) :- rate(wolf_eats_gatherer, R).
attack(hunter(_), R) :- rate(wolf_eats_hunter, R).
c(G, wolf) + B => c(G, none) + B @ R :- rate(wolf_death, R).
c(G, wolf) + c(H, wolf) => c(G, none) + c(H, wolf) @ R :- rate(wolf_crowd, R).
c(wild(L), wolf) + c(wild(M), none) => c(wild(L), none) + c(wild(M), wolf) @ R :- rate(wolf_move, R).

% gatherers: forage outside, breed at home
c(wild(L), gatherer(out)) + B => c(wild(L), gatherer(back)) + B @ R :- rate(forage, R).
c(hut, gatherer(back)) + c(G, none) => c(hut, gatherer(Next)) + c(G, Child) @ R :- after_birth(Next),
    terrain(G), rate(birth, R0), hunter_fraction(F),
    ( Child = gatherer(out), R is R0 * (1 - F) ; Child = hunter(out), R is R0 * F ), R > 0.
c(G, H) + B => c(G, none) + B @ R :- human(H), rate(human_death, R).
c(G, gatherer(P)) + c(G2, none) => c(G, none) + c(G2, gatherer(P)) @ R :- terrain(G), terrain(G2), level(G, LA), level(G2, LB), gatherer_step(P, LA, LB, R).
% people step past one another (no queueing at doors), at the walking rate
c(G, H1) + c(G2, H2) => c(G, H2) + c(G2, H1) @ R :- human(H1), human(H2), H1 \== H2, passing(R).
passing(R) :- pass(true), rate(gatherer_move, R).
% resting at home (a variant: after_birth(rest) and a leave rate)
after_birth(N) :- rest(true) -> N = rest ; N = out.
c(hut, gatherer(rest)) + B => c(hut, gatherer(out)) + B @ R :- rate(leave, R).
gatherer_step(rest, _, _, 0) :- fail.
gatherer_step(out, LA, LB, R) :- rate(gatherer_move, R0), ( LB =< LA -> R = R0 ; R is R0 * 0.25 ).
gatherer_step(back, LA, LB, R) :- rate(gatherer_move, R0), ( LB >= LA -> R = R0 ; R is R0 * 0.25 ).

% hunters
c(G, hunter(P)) + c(G2, wolf) => c(G, hunter(P)) + c(G2, none) @ R :- rate(hunter_kills, R).
c(G, hunter(P)) + c(G2, none) => c(G, none) + c(G2, hunter(P)) @ R :- terrain(G), terrain(G2), level(G, LA), level(G2, LB), hunter_step(P, LA, LB, R).
hunter_step(_, _, _, R) :- patrol(false), rate(hunter_move, R).
hunter_step(out, LA, LB, R) :- patrol(true), rate(hunter_move, R0), ( LB =< LA -> R = R0 ; R is R0 * 0.25 ).
hunter_step(back, LA, LB, R) :- patrol(true), rate(hunter_move, R0), ( LB >= LA -> R = R0 ; R is R0 * 0.25 ).
c(wild(0), hunter(out)) + B => c(wild(0), hunter(back)) + B @ R :- patrol(true), rate(turn, R).
c(G, hunter(back)) + B => c(G, hunter(out)) + B @ R :- patrol(true), level(G, L), L >= 3, rate(turn, R).

rate(scent, 0.5).          rate(scent_fade, 0.02).
rate(deer_birth, 0.15).    rate(deer_death, 0.02).   rate(deer_crowd, 0.05).  rate(deer_move, 0.2).
rate(wolf_eats_deer, 0.2). rate(wolf_eats_gatherer, 0.1). rate(wolf_eats_hunter, 0.03).
rate(wolf_death, 0.03).    rate(wolf_crowd, 0.1).    rate(wolf_move, 0.3).
rate(forage, 0.1).        rate(birth, 0.3).         rate(human_death, 0.005).
rate(gatherer_move, 0.4).  rate(leave, 0.05).
rate(hunter_kills, 0.5).   rate(hunter_move, 0.4).   rate(turn, 0.05).

color(c(hut, none), '#8a6a3a').
color(c(wild(L), none), rgb(R, G, B)) :- R is 20 + 6*L, G is 26 + 6*L, B is 18 + 2*L.
color(c(_, deer), '#b07a46').
color(c(_, wolf), '#9aa3b5').
color(c(_, gatherer(_)), '#ffd27a').
color(c(_, hunter(_)), '#ff5a3c').
init(c(wild(0), none), 70). init(c(wild(0), deer), 20). init(c(wild(0), wolf), 6). init(c(wild(0), gatherer(out)), 4).
