% Gems: collect every gem in a generated cave while hunters roam it. You see
% only the cells around you (view/2), drawn as icons. Hunters crawl along
% their heading (a reaction calling their command) and turn at random; one that
% faces you catches you. WASD drops a stone that blocks them, from a small
% stock that refills slowly; stones crumble after ten seconds or so. Three
% lives.

cell(rock). cell(floor). cell(gem). cell(stone).
cell(player). cell(hurt).
cell(h(D)) :- direction(D).                     % a hunter heading D

% hunters turn at random, and catch the player they face
r(h(D), X, h(E), X, 0.3) :- cell(X), direction(E), E \== D.
r(h(D), player, h(D), hurt, 4.0) :- gain(lives, -1).

% stones crumble: 0.025 on each of a stone's four bonds, so 0.1 in all, and
% a stone lasts ten seconds on average (a wall, not a cage)
r(stone, X, floor, X, 0.025) :- cell(X).

color(rock, '#3a3f47'). color(floor, '#12161d'). color(gem, '#12161d').
color(stone, '#5b5348'). color(player, '#12161d').
color(hurt, '#5a1a1a'). color(h(_), '#12161d').

icon(player, 'delapouite/person', '#5fd3e8').
icon(gem, 'lorc/cut-diamond', '#7fd4ff').
icon(stone, 'lorc/stone-block', '#c9b99a').
icon(hurt, 'lorc/dread-skull', '#ff8080').
icon(h(_), 'lorc/ghost', '#e07ae6').

% --- game layer ---------------------------------------------------------

command(go(D), D, player, floor, floor, player) :- direction(D), move(player).
command(go(D), D, player, gem, floor, player) :- direction(D), gain(gems, 1), move(player).
command(crawl, D, h(D), floor, floor, h(D)) :- direction(D).
dir(h(D), D, 1). dir(h(_), _, 0).               % hunters act toward their heading
r(A, B, C, D, 0.5) :- A = h(_), command(crawl, _, A, B, C, D).   % 2 a unit, all on the heading's bond

command(drop(D), D, player, floor, player, stone) :- direction(D), gain(stones, -1).
palette(_) :- fail.                             % no free painting

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
drop_key(d, 0). drop_key(s, 1). drop_key(a, 2). drop_key(w, 3).
key(K, all([latest([up, down, left, right]), repeat(160, 80)]), keypress(player, go(D), D)) :- key_dir(K, D).
key(K, pressed, keypress(player, drop(D), D)) :- drop_key(K, D).

view(player, 7).

meter(gems, stock(0, 0, 999)).
meter(left, count(gem)).
meter(lives, stock(3, 0, 3)).
meter(stones, stock(3, 0, 3)).
show(gems, number(3), 'GEMS', top_left).
show(left, number(3), 'LEFT', top_right).
show(lives, pips(3, '#5fd3e8'), 'LIVES', bottom_left).
show(stones, pips(3, '#c9b99a'), 'STONES', bottom_right).

% a stone back in stock every four seconds; the endings; and a caught player
% back at the start (twenty checks a second)
happen(inf, stones, 0.25) :- gain(stones, 1).
happen(inf, lost, 20) :- measure(lives, V), V =< 0, finish('The hunters caught you').
happen(inf, won, 20) :- count_type(gem, 0), finish('Every gem collected').
happen(inf, respawn, 20) :-
    locate(player, X, Y), read(X, Y, hurt), write(X, Y, floor), write(2, 2, player), place(player, 2, 2).

% the cave: a border of rock, a clear corner to start in, and a scatter of
% rock, gems and hunters from a fixed hash of the coordinates
world_size(40, 40).
begin :- forall(( between(0, 39, X), between(0, 39, Y) ), ( cave(X, Y, S), write(X, Y, S) )).
begin :- place(player, 2, 2).
cave(X, Y, S) :-
    (   ( X =:= 0 ; Y =:= 0 ; X =:= 39 ; Y =:= 39 ) -> S = rock
    ;   X =:= 2, Y =:= 2 -> S = player
    ;   X =< 5, Y =< 5 -> S = floor
    ;   hash(X, Y, H), scatter(H, X, Y, S) ).
hash(X, Y, H) :- H is ((X * 7919 + Y * 104729 + X * Y * 31) xor (X * Y * Y)) mod 100.
scatter(H, _, _, rock) :- H < 22.
scatter(H, _, _, gem) :- H >= 22, H < 24.
scatter(H, X, Y, h(D)) :- H =:= 24, D is (X + Y) mod 4.
scatter(H, _, _, floor) :- H > 24.

include('../lib/game.pl').   % keypress/3

% --- learned agents (agent_training_plan.md) ----------------------------
drive(gem_seeker, player, []).      % gem_seeker plays the player's state, told nothing more
reward(player, gems).               % and is rewarded for each gem collected
