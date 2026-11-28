% sandbox: core
% title: World and player
% about: Empty space, walls and your player, who walks with the arrow keys.
% label: wall = wall
% label: empty = eraser
%
% The core of the sandbox (viewer/sandbox.html): the states every module
% shares (empty, wall and the player) on the Moore world, the player's
% steps, and the game layer that gives the viewer a cursor and a compass.
% Every other module in this folder is included after this one and names
% its own states and helper predicates with its own prefix, so any set of
% modules composes. Helpers here start with core_.
%
% The player steps orthogonally into empty space toward a held (or tapped)
% arrow key, at 10 a second, carrying its cursor (swap). With no one
% playing it stands still. Modules add what the player can do to their
% own states (boxes: push one; hunters: be caught by one).
%
% begin/0 clauses build a new world: this module's border of wall and the
% player near the middle, then each module's clause scatters a few of its
% own things on empty cells. A saved world restores its cells instead, and
% the player spawns where the saved player stands.
world(moore).
cell(empty). cell(wall). cell(player).
init(empty, 1).

% directions of the Moore world, clockwise from east: 0 east, 2 south,
% 4 west, 6 north (odd ones are the diagonals)
core_key_dir(right, 0). core_key_dir(down, 2). core_key_dir(left, 4). core_key_dir(up, 6).
player + empty => empty + player @ R :- dir(D), core_key_dir(K, D), swap, key(K, G), R = 10 * G.

color(empty, '#0b1018'). color(wall, '#5a534b'). color(player, '#5fd3e8').
icon(player, 'delapouite/person', [color('#0d2a30')]).

% core_thing(S): S is something, not empty space. Every module lists the
% skeletons of its own states here, so a rule can match "anything but
% empty" by skeleton alone (photons bounce off it, a box stops at it)
% without reading the fields of every state in the world.
core_thing(wall). core_thing(player).

% painting: walls and empty space. The eraser clears anything (with no
% overwrites/2 clause for empty, it may replace every state): a bond left
% dangling is repaired by its partner's next move (carry resets a port
% whose partner does not point back), and erasing the player ends it, as a
% death would
palette(wall). palette(empty).
tool(_, brush).
tool_radius(_, 0, 4, 1).
overwrites(wall, empty).

% --- game layer ---------------------------------------------------------

character(player, player).
% where the saved (or newly built) world has its player, else any empty
% cell near the middle
spawn(player, X, Y) :- read(X, Y, player).
spawn(player, X, Y) :- recall(core_size, N), C is N // 2, once(core_near(C, C, X, Y)).

% the board's side, from begin/0 (read/3 over row 0 counts its cells)
core_size(N) :- aggregate_all(count, read(_, 0, _), N).
% an empty cell within a few cells of (X0, Y0)
core_near(X0, Y0, X, Y) :- between(0, 6, R), between(-6, 6, DX), between(-6, 6, DY),
    abs(DX) =< R, abs(DY) =< R, X is X0 + DX, Y is Y0 + DY, read(X, Y, empty).
% a random W x H block of empty cells inside the border, its top-left
% corner (X, Y); fails after 60 tries
core_spot(W, H, X, Y) :-
    recall(core_size, N), XH is N - W - 1, YH is N - H - 1, XH >= 1, YH >= 1,
    once(( between(1, 60, _), random_between(1, XH, X), random_between(1, YH, Y),
           core_clear(X, Y, W, H) )).
core_clear(X, Y, W, H) :-
    X1 is X + W - 1, Y1 is Y + H - 1,
    forall(( between(X, X1, I), between(Y, Y1, J) ), read(I, J, empty)).

% the border, and the player near the middle
begin :-
    core_size(N), store(core_size, N), M is N - 1,
    forall(between(0, M, I), ( write(I, 0, wall), write(I, M, wall), write(0, I, wall), write(M, I, wall) )),
    C is N // 2, write(C, C, player).
