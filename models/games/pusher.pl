% Pusher: push every box onto a goal while wanderers roam the floor. The
% player's cell steps toward a held arrow key (a rate that reads key/2); a
% push is an impulse given to the box, which then moves if the cell beyond
% it is free, and the player follows into the vacated cell, carrying its
% cursor (swap). Wanderers walk at random; one that bumps into the player
% knocks them down, and the third time catches them. WASD drops a block,
% from the three the player carries, to fence the wanderers out. Two can
% play.

cell(wall).
cell(c(G, O)) :- tile(G), obj(O).
tile(plain). tile(goal).
obj(none). obj(box). obj(walker). obj(block).
obj(p(B, L)) :- between(0, 3, B), between(1, 3, L).        % the player: blocks in hand, lives
obj(down(B, L)) :- between(0, 3, B), between(1, 2, L).     % knocked down, getting up
obj(imp(D)) :- direction(D).        % a box carrying an impulse toward D
obj(wait(D, B, L)) :- direction(D), between(0, 3, B), between(1, 3, L).   % the player, waiting to follow toward D

% the impulse moves the box, or fizzles if the cell beyond is occupied (50 a
% unit on the bond toward the impulse)
c(G, imp(D)) + c(H, none) => c(G, none) + c(H, box) @ 50.0 :- dir(D).
c(G, imp(D)) + X => c(G, box) + X @ 50.0 :- dir(D), blocks(X).

% the player follows into the vacated cell (its cursor with it), or stays if
% the box did not move
c(G, wait(D, B, L)) + c(H, none) => c(G, none) + c(H, p(B, L)) @ 50.0 :- dir(D), swap.
c(G, wait(D, B, L)) + X => c(G, p(B, L)) + X @ 50.0 :- dir(D), settled(X).

% a wanderer next to the player knocks them down (they get up in two seconds
% or so), and the third time catches them
c(G, walker) + c(H, p(B, L)) => c(G, walker) + c(H, down(B, L1)) @ 1.0 :- L > 1, L1 is L - 1.
c(G, walker) + c(H, p(_, 1)) => c(G, walker) + c(H, none) @ 1.0 :- remove(target).
c(G, down(B, L)) + X => c(G, p(B, L)) + X @ 0.125 :- cell(X).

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
color(c(_, p(_, _)), '#5fd3e8').
color(c(_, wait(_, _, _)), '#5fd3e8').
color(c(_, down(_, _)), '#3d7f8c').
color(c(_, walker), '#d46ad8').
color(c(_, block), '#151b24').

icon(wall, 'delapouite/brick-wall', [color('#8a919c')]).
icon(c(_, box), 'delapouite/wooden-crate', [color('#3b2a14')]).
icon(c(_, imp(_)), 'delapouite/wooden-crate', [color('#3b2a14')]).
icon(c(_, p(_, _)), 'delapouite/person', [color('#0d2a30')]).
icon(c(_, wait(_, _, _)), 'delapouite/person', [color('#0d2a30')]).
icon(c(_, down(_, _)), 'delapouite/person', [color('#0d2a30'), turn(90)]).
icon(c(_, walker), 'lorc/ghost', [color('#2a0d2b')]).
icon(c(_, block), 'lorc/stone-block', [color('#c9b99a')]).
icon(c(goal, none), 'lorc/targeting', [color('#4f8a6a')]).

% --- game layer ---------------------------------------------------------

% painting (the tool layer): add walls, boxes and wanderers on empty floor
palette(wall). palette(c(plain, box)). palette(c(plain, walker)). palette(c(plain, none)).
tool(_, brush).
tool_radius(_, 0, 2, 0).
overwrites(c(_, none), X) :- X \== wall.       % clear anything but walls
overwrites(wall, c(_, none)).
overwrites(c(G, _), c(G, none)).                % objects go on empty floor of their tile

% the player walks toward a held (or tapped) arrow at 8 a second (every move
% counts), pushes a box by giving it an impulse and waiting, and drops a
% block toward a WASD key; with no one playing it stands still. A block is
% back in hand every ten seconds or so (0.025 on each of four bonds).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
drop_key(d, 0). drop_key(s, 1). drop_key(a, 2). drop_key(w, 3).
go(c(G, p(B, L)), c(H, none), c(G, none), c(H, p(B, L)), D) :- tile(G), tile(H), direction(D), gain(moves, 1), swap.
go(c(G, p(B, L)), c(H, box), c(G, wait(D, B, L)), c(H, imp(D)), D) :- tile(G), tile(H), direction(D), gain(moves, 1).
drop(c(G, p(B, L)), c(plain, none), c(G, p(B1, L)), c(plain, block)) :- tile(G), B > 0, B1 is B - 1.
A + B => C + D @ R :- dir(Dir), key_dir(K, Dir), go(A, B, C, D, Dir), key(K, G), R = 8 * G.
A + B => C + D @ R :- dir(Dir), drop_key(K, Dir), drop(A, B, C, D), key(K, G), R = 10 * G.
c(G, p(B, L)) + X => c(G, p(B1, L)) + X @ 0.025 :- tile(G), cell(X), B < 3, B1 is B + 1, between(1, 3, L).

% wanderers walk at random
c(G, walker) + c(H, none) => c(G, none) + c(H, walker) @ 0.5 :- tile(G), tile(H).

meter(boxes, count(c(plain, box))).
meter(moves, stock(0, 0, 99999)).
show(boxes, number(2), 'BOXES LEFT', top_left).
show(moves, number(4), 'MOVES', top_right).

character(pusher, c(plain, p(3, 3))).
spawn(pusher, X, Y) :- rows(Rows), find_in_rows(Rows, '@', X, Y).
spawn(pusher, X, Y) :- rows(Rows), find_in_rows(Rows, '&', X, Y).
view(c(_, p(_, _)), 8). view(c(_, wait(_, _, _)), 8). view(c(_, down(_, _)), 8).

happen(inf, world(won), 20) :- count_type(c(plain, box), 0), finish('Every box is on a goal').
happen(inf, terminal(caught), 20) :- self(T), removed(T), finish('Caught by a wanderer, with no lives left').

% the board, from rows of characters (models/lib/rows.pl)
include('../lib/rows.pl').   % draw_rows/1
world_size(16, 16).
begin :- rows(Rows), draw_rows(Rows).

rows(['################',
       '#      #       #',
       '#  $   #   .   #',
       '#   @  $  w    #',
       '#  ##      ##  #',
       '#   .   $    . #',
       '#      ###     #',
       '#  w        $& #',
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
legend('@', c(plain, none)).            % where the players start
legend('&', c(plain, none)).
legend('w', c(plain, walker)).
