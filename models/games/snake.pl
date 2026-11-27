% Snake: steer a snake round a walled field with the arrow keys, eat the
% apples that grow there, and do not run into the walls or yourself.
%
% The snake is a chain of cells, each knowing only its own part. The head
% is head(H), heading H. Every body cell is body(D, Meal): D points to the
% next segment toward the head, and Meal is plain, or fed while it holds a
% swallowed apple. The last cell is tail(D, N): D points to the next segment
% as a body cell's does, and N counts the meals the tail still has to
% digest. Following the pointers from the tail leads along the body to the
% head, so the whole snake is a chain of local pointers, and every move
% below is an ordinary reaction between two neighbouring cells.
%
% The head moves forward. When it steps from its cell into the empty cell
% ahead, its old cell becomes body(H, plain), pointing at the cell it moved
% into, and the cursor goes along (swap), so the terminal plays the head.
% An arrow at right angles to the heading turns the head and steps it that
% way in one reaction; the arrow straight ahead and the one behind do
% nothing. The forward step's rate carries the factor (1 - G) for each of
% the two side arrows, so while either is active the head can only turn.
%
% The tail contracts by its own reaction, on the bond its pointer names:
% its cell empties and the body cell it points to becomes the new tail,
% keeping that cell's pointer. A tail with a meal to digest stays put for
% one beat instead and digests it. The tail never contracts into the head,
% so the shortest snake is two cells.
%
% Head and tail run on clocks of the same mean, one beat of 1/pace seconds,
% with gamma shape 1000 (a coefficient of variation of about 3%). A ring
% shows the first transition since the last (rd_clock), and the rates are
% ten times the pace, so each beat of the head's clock is a step and each
% beat of the tail's a contraction or a digested meal, but for about one
% beat in twenty thousand, missed alike by both; head and tail keep nearly
% the same pace without either seeing the other. Starting from four cells, the
% length stays between 2 and 6 over a minute of play (tests/test_snake.mjs).
% Over two minutes, shape 30 let it range from 2 to 18 cells, and an
% exponential tail clock up to 52. The two clocks start together, when the
% egg hatches.
%
% The snake begins as an egg. The first arrow hatches it: the egg's cell
% becomes the tail, with two meals to digest, and the head appears beside it
% in the arrow's direction. The snake then grows to four cells and keeps
% about that length until it eats. The egg is the character's starting
% state, and the viewer draws the arrows as a compass: each moves the egg
% (and the head, when it turns) one way. (The head's forward step reads the
% side arrows too, but only as 1 - G, slowing while they are held, which
% the compiler does not count as the arrows acting there.)
%
% Apples grow on empty cells now and then and rot after twenty seconds or
% so. The head eats one by stepping into it: the cell it leaves becomes
% body(H, fed), a bolus. A body cell whose next segment holds the bolus takes
% it over (the two swap their meals), so the bolus travels down the body
% toward the tail. It cannot pass into the tail; instead the tail contracts
% into the fed cell and becomes a tail with a meal to digest, skips its next
% contraction, and the snake is one cell longer. Each apple scores one.
%
% A step into anything other than an empty cell or an apple (a wall, the
% body, the tail) kills the snake: its head becomes a skull and its cursor
% leaves the board, and a terminal timer ends the run. The tail goes on
% contracting until it reaches the skull.

cell(empty). cell(wall). cell(apple). cell(egg). cell(dead).
cell(head(H)) :- direction(H).
cell(body(D, Meal)) :- direction(D), meal(Meal).
cell(tail(D, N)) :- direction(D), between(0, 2, N).
meal(plain). meal(fed).

pace(8).                                    % steps a second
% the rate of a step or a contraction: the clocks ring once a beat and show
% the first transition since the last ring (rd_clock), so a beat lands with
% probability 1 - exp(-rate / pace), here 1 - exp(-10): head and tail miss
% about one beat in twenty thousand, alike
beat_rate(R) :- pace(P), R is 10 * P.

key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
side(H, D) :- is_next_dir(H, D).            % the two directions at right angles to H
side(H, D) :- is_next_dir(D, H).

% --- the head ------------------------------------------------------------

% a step from the head in direction D into X: what the head's cell and X
% become
step(empty, D, body(D, plain), head(D)) :- swap.
step(apple, D, body(D, fed), head(D)) :- swap, gain(apples, 1).
step(X, _, dead, X) :- blocks(X), remove(source).
blocks(X) :- cell(X), X \== empty, X \== apple.

% forward along the heading, unless a side arrow is active
r(head(H), X, C, Y, R, H) :-
    step(X, H, C, Y), beat_rate(P),
    side(H, L), side(H, Rt), L < Rt,
    key_dir(KL, L), key(KL, GL), key_dir(KR, Rt), key(KR, GR),
    R = P * (1 - GL) * (1 - GR).
% a side arrow: turn and step that way
r(head(H), X, C, Y, R, D) :-
    side(H, D), key_dir(K, D), step(X, D, C, Y), beat_rate(P), key(K, G), R = P * G.

% --- the tail ------------------------------------------------------------

% contract into the body cell the tail points to, taking over its pointer
% and any meal it holds
r(tail(D, 0), body(E, Meal), empty, tail(E, N), P, D) :- beat_rate(P), meals(Meal, N).
% or digest a meal, standing still for one beat
r(tail(D, N), X, tail(D, N1), X, P, D) :- N > 0, N1 is N - 1, segment(X), beat_rate(P).
meals(plain, 0).
meals(fed, 1).
segment(X) :- cell(X), ( X = body(_, _) ; X = head(_) ).

% --- the bolus, the egg and the apples ------------------------------------

% a body cell takes the bolus from the segment it points to
r(body(E, plain), body(F, fed), body(E, fed), body(F, plain), 6.0, E).

% the first arrow hatches the egg into a tail and a head
r(egg, empty, tail(D, 2), head(D), R, D) :- key_dir(K, D), swap, key(K, G), R = 20 * G.

% an empty cell grows an apple at 0.00015 a second on each of its four
% bonds, and an apple rots at 0.0125 on each (in twenty seconds on average)
r(empty, X, apple, X, 0.00015) :- cell(X).
r(apple, X, empty, X, 0.0125) :- cell(X).

% head and tail beat in time: a ring every 1/pace seconds
clock(head(_), 1000, M) :- pace(P), M is 1 / P.
clock(tail(_, _), 1000, M) :- pace(P), M is 1 / P.

% --- drawing -------------------------------------------------------------

color(wall, '#3b3a36'). color(dead, '#4a1a1a').
color(body(_, plain), '#2f7d3a'). color(body(_, fed), '#3f9a48').
color(tail(_, _), '#2f7d3a'). color(head(_), '#2f7d3a').
color(_, '#11160f').

% the snake's head points down in its art: turn/1 turns it to face up
icon(wall, 'delapouite/brick-wall', [color('#6b665c')]).
icon(apple, 'lorc/shiny-apple', [color('#e5484d')]).
icon(egg, 'delapouite/snake-egg', [color('#e8e0c8')]).
icon(head(D), 'delapouite/snake-tongue', [color('#b8f07a'), face(D), turn(180)]).
icon(body(_, fed), 'delapouite/plain-circle', [color('#e5484d'), scale(0.55)]).
icon(tail(_, _), 'delapouite/plain-circle', [color('#8fd16a'), scale(0.35)]).
icon(dead, 'lorc/dread-skull', [color('#ff8080')]).

% --- game layer ----------------------------------------------------------

world_size(20, 20).
begin :- forall(( between(0, 19, X), between(0, 19, Y), edge(X, Y) ), write(X, Y, wall)).
edge(X, Y) :- ( X =:= 0 ; Y =:= 0 ; X =:= 19 ; Y =:= 19 ).

character(snake, egg).
spawn(snake, 9, 10).

meter(apples, stock(0, 0, 999)).
show(apples, number(3), 'APPLES', top_left).

happen(inf, terminal(lost), 20) :- self(T), removed(T), finish('The snake ran into something').
