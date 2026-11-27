% Memories, a script driving its terminal's keys, respawn and restart
% (tests/test_game.mjs). The world's memory holds the level; begin/0 puts the
% flag farther away at each level. The runner's terminal holds right until
% the flag is next to it (press/2, release/2), then counts the arrival; once
% every terminal has arrived, a world timer stores the next level and
% restarts the world. A runner that dies is respawned by its own terminal.
cell(empty). cell(me). cell(flag).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
r(me, empty, empty, me, R, Dir) :- key_dir(K, Dir), swap, key(K, G), R = 10 * G.
character(runner, me). spawn(runner, 2, 2).
meter(arrived, stock(0, 0, 1)).
meter(level, memory(level)).                 % (the world's memory, shown as a meter)
world_size(16, 16).
level(L) :- ( recall(level, L0) -> L = L0 ; L = 1 ).
% two draws in one run of begin/0 differ (a helper drawing random numbers is
% not tabled), written to the world's memory for the test
draw(X) :- random_between(1, 1000000000, X).
begin :- draw(A), draw(B), store(draws, A-B).
begin :- level(L), X is 2 + 2 * L, write(X, 2, flag).
happen(inf, terminal(drive), 20) :-
    self(T), \+ removed(T), locate(T, X, Y), X1 is X + 1,
    (   read(X1, Y, flag)
    ->  release(T, right), measure(T, arrived, 0), gain(T, arrived, 1),
        ( recall(trips, N) -> N1 is N + 1 ; N1 = 1 ), store(trips, N1)     % (its memory survives a restart)
    ;   press(T, right) ).
happen(inf, terminal(revive), 5) :- self(T), removed(T), respawn(T, 2, 5, me).
happen(inf, world(levels), 10) :-
    terminal(_), forall(terminal(T), measure(T, arrived, 1)),
    level(L), L1 is L + 1, store(level, L1), restart.
