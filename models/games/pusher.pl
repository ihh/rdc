% Pusher: push every box onto a goal while wanderers roam the floor.
% The game layer (lib/rd_game.pl) binds the player's cursor to the arrow keys;
% a push is an impulse given to the box, which then moves if the cell beyond
% it is free, and the player follows into the vacated cell (a reaction that
% moves the cursor with move/2). Wanderers take the
% player's own kind of walking command at random; one that bumps into the
% player catches them. Three lives; WASD drops a block, from a small stock,
% to fence the wanderers out.

cell(wall).
cell(c(G, O)) :- tile(G), obj(O).
tile(plain). tile(goal).
obj(none). obj(box). obj(player). obj(walker). obj(caught). obj(block).
obj(imp(D)) :- direction(D).        % a box carrying an impulse toward D
obj(wait(D)) :- direction(D).       % the player, waiting to follow in direction D

dir(c(_, imp(D)), D, 1).
dir(c(_, wait(D)), D, 1).
dir(c(_, walker), _, 1).
dir(_, _, 0).                       % everything else starts no reaction

% the impulse moves the box, or fizzles if the cell beyond is occupied
r(c(G, imp(_)), c(H, none), c(G, none), c(H, box), 12.5).
r(c(G, imp(_)), X, c(G, box), X, 12.5) :- blocks(X).

% the player follows into the vacated cell, or stays if the box did not move
r(c(G, wait(_)), c(H, none), c(G, none), c(H, player), 12.5) :- move(player).
r(c(G, wait(_)), X, c(G, player), X, 12.5) :- settled(X).

% a wanderer next to the player catches them
r(c(G, walker), c(H, player), c(G, walker), c(H, caught), 1.0) :- gain(lives, -1).

blocks(wall).
blocks(c(T, O)) :- tile(T), obj(O), O \== none.
settled(wall).
settled(c(T, box)) :- tile(T).
settled(c(T, walker)) :- tile(T).
settled(c(T, block)) :- tile(T).

color(wall, '#59606b').
color(c(plain, none), '#151b24').
color(c(goal, none), '#2c4a3a').
color(c(goal, box), '#f2c14e').
color(c(goal, imp(_)), '#f2c14e').
color(c(_, box), '#a0703a').
color(c(_, imp(_)), '#a0703a').
color(c(_, player), '#5fd3e8').
color(c(_, wait(_)), '#5fd3e8').
color(c(_, walker), '#d46ad8').
color(c(_, caught), '#ff4d4d').
color(c(_, block), '#151b24').

icon(wall, 'delapouite/brick-wall', '#8a919c').
icon(c(_, box), 'delapouite/wooden-crate', '#3b2a14').
icon(c(_, imp(_)), 'delapouite/wooden-crate', '#3b2a14').
icon(c(_, player), 'delapouite/person', '#0d2a30').
icon(c(_, wait(_)), 'delapouite/person', '#0d2a30').
icon(c(_, walker), 'lorc/ghost', '#2a0d2b').
icon(c(_, caught), 'lorc/dread-skull', '#2a0000').
icon(c(_, block), 'lorc/stone-block', '#c9b99a').
icon(c(goal, none), 'lorc/targeting', '#4f8a6a').

% --- game layer ---------------------------------------------------------

% painting (the tool layer): add walls, boxes and wanderers on empty floor
palette(wall). palette(c(plain, box)). palette(c(plain, walker)). palette(c(plain, none)).
tool(_, brush).
tool_radius(_, 0, 2, 0).
overwrites(c(_, none), X) :- X \== wall.       % clear anything but walls
overwrites(wall, c(_, none)).
overwrites(c(G, _), c(G, none)).                % objects go on empty floor of their tile

% blocks, dropped by the player from a stock of three that refills slowly
command(drop(D), D, c(G, player), c(plain, none), c(G, player), c(plain, block)) :-
    tile(G), direction(D), gain(blocks, -1).

% walking (by key; every move counts), and wandering (by a reaction, below)
command(go(D), D, c(G, player), c(H, none), c(G, none), c(H, player)) :-
    tile(G), tile(H), direction(D), gain(moves, 1), move(player).
command(go(D), D, c(G, player), c(H, box), c(G, wait(D)), c(H, imp(D))) :-
    tile(G), tile(H), direction(D), gain(moves, 1).
command(wander, D, c(G, walker), c(H, none), c(G, none), c(H, walker)) :-
    tile(G), tile(H), direction(D).
r(A, B, C, D, 0.5) :- A = c(_, walker), command(wander, _, A, B, C, D).   % wanderers take it at random

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
key(K, all([latest([up, down, left, right]), repeat(180, 90)]), keypress(player, go(D), D)) :- key_dir(K, D).
drop_key(d, 0). drop_key(s, 1). drop_key(a, 2). drop_key(w, 3).
key(K, pressed, keypress(player, drop(D), D)) :- drop_key(K, D).


meter(boxes, count(c(plain, box))).
meter(moves, stock(0, 0, 99999)).
show(boxes, number(2), 'BOXES LEFT', top_left).
show(moves, number(4), 'MOVES', top_right).
meter(lives, stock(3, 0, 3)).
meter(blocks, stock(3, 0, 3)).
show(lives, pips(3, '#5fd3e8'), 'LIVES', bottom_left).
show(blocks, pips(3, '#c9b99a'), 'BLOCKS', bottom_right).

% the board, from rows of characters (models/lib/rows.pl)
include('../lib/game.pl').   % keypress/3
include('../lib/rows.pl').   % draw_rows/1
world_size(16, 16).
begin :- rows(Rows), draw_rows(Rows).
begin :- start(X, Y), place(player, X, Y).
start(X, Y) :- rows(Rows), find_in_rows(Rows, '@', X, Y).

% a block back in stock every ten seconds; the endings; and a caught player
% back at the start (twenty checks a second)
happen(inf, blocks, 0.1) :- gain(blocks, 1).
happen(inf, lost, 20) :- measure(lives, V), V =< 0, finish('Caught by a wanderer, with no lives left').
happen(inf, won, 20) :- measure(boxes, 0), finish('Every box is on a goal').
happen(inf, respawn, 20) :-
    locate(player, X, Y), read(X, Y, c(G, caught)), write(X, Y, c(G, none)),
    start(SX, SY), write(SX, SY, c(plain, player)), place(player, SX, SY).

rows(['################',
       '#      #       #',
       '#  $   #   .   #',
       '#   @  $  w    #',
       '#  ##      ##  #',
       '#   .   $    . #',
       '#      ###     #',
       '#  w        $  #',
       '#   .   #      #',
       '#      ##      #',
       '#              #',
       '#   ##     #   #',
       '#         w    #',
       '#              #',
       '#              #',
       '################']).
legend('#', wall).
legend(' ', c(plain, none)).
legend('.', c(goal, none)).
legend('$', c(plain, box)).
legend('@', c(plain, player)).
legend('w', c(plain, walker)).
