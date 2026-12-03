% Tap to go (included by games that want it): a painting tool, goto, that
% a terminal uses by tapping a cell, and a terminal timer that walks its
% character there by holding the arrow keys (press/2, release/2), following
% route/7 over the cells the game's walkable/1 names, stepping only in the
% directions its keys move it, replanned at every check so that it goes
% round whatever moves into the way. The game defines walkable(Patterns),
% the states its character may cross (a list), and key_dir(Key, Dir), the
% arrow key for each direction (on a world with diagonals, a character
% with only orthogonal arrows is routed orthogonally).
% The target is kept in the terminal's memory (store/2, recall/2).
paint(goto, X, Y) :- self(T), \+ removed(T), store(target, X-Y).
happen(inf, terminal(goto), 20) :-
    self(T), recall(target, X-Y), locate(T, X0, Y0),
    findall(D0, key_dir(_, D0), Steps),
    (   walkable(W), route(X0, Y0, X, Y, W, Steps, [D|_]), key_dir(K, D)
    ->  forall(( key_dir(K1, _), K1 \== K ), release(T, K1)), press(T, K)
    ;   forall(key_dir(K1, _), release(T, K1)), store(target, none) ).
