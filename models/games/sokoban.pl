% Sokoban: push every box onto a goal. Each level is a small room generated
% by begin/0 in reverse: boxes start on their goals and the keeper pulls them
% away at random, so every level can be solved by pushing them back. The
% world remembers the level; solving it stores the next one (more boxes,
% more pulls) and restarts the world. R gives up on the level and restarts it
% unchanged.
%
% Pushing works as in models/games/pusher.pl. A pair reaction sees two
% cells, so a push gives the box an impulse imp(D) and leaves the keeper
% waiting, wait(D); the box moves if the cell beyond it is free, and the
% keeper follows into the cell it left, carrying the cursor (swap).

cell(void).                                 % outside the room (the blank state)
cell(wall).
cell(c(G, O)) :- tile(G), obj(O).
tile(plain). tile(goal).
obj(none). obj(box). obj(p). obj(giveup).
obj(imp(D)) :- direction(D).                % a box carrying an impulse toward D
obj(wait(D)) :- direction(D).               % the keeper, waiting to follow toward D

% the impulse moves the box, or fizzles if the cell beyond is occupied
c(G, imp(D)) + c(H, none) => c(G, none) + c(H, box) @ 50.0 :- dir(D), tile(G), tile(H).
c(G, imp(D)) + X => c(G, box) + X @ 50.0 :- dir(D), tile(G), blocks(X).
% the keeper follows into the vacated cell, or stays if the box did not move
c(G, wait(D)) + c(H, none) => c(G, none) + c(H, p) @ 50.0 :- dir(D), tile(G), tile(H), swap.
c(G, wait(D)) + X => c(G, p) + X @ 50.0 :- dir(D), tile(G), settled(X).

blocks(void). blocks(wall).
blocks(c(T, O)) :- tile(T), obj(O), O \== none.
settled(void). settled(wall).
settled(c(T, box)) :- tile(T).

% the keeper steps toward a held (or tapped) arrow at 9 a second and pushes
% a box by giving it an impulse; with no one playing it stands still. R
% gives up (a world timer then restarts the level).
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
go(c(G, p), c(H, none), c(G, none), c(H, p), _) :- tile(G), tile(H), gain(moves, 1), swap.
go(c(G, p), c(H, box), c(G, wait(D)), c(H, imp(D)), D) :- tile(G), tile(H), gain(moves, 1), gain(pushes, 1).
A + B => C + E @ R :- dir(D), key_dir(K, D), go(A, B, C, E, D), key(K, G), R = 9 * G.
c(G, p) + X => c(G, giveup) + X @ R :- tile(G), cell(X), key(r, K), R = 5 * K.

color(void, '#0b0e13').
color(wall, '#59606b').
color(c(plain, none), '#151b24').
color(c(goal, none), '#2c4a3a').
color(c(goal, box), '#f2c14e').
color(c(goal, imp(_)), '#f2c14e').
color(c(plain, box), '#a0703a').
color(c(plain, imp(_)), '#a0703a').
color(c(_, p), '#5fd3e8').
color(c(_, wait(_)), '#5fd3e8').
color(c(_, giveup), '#3d7f8c').

icon(wall, 'delapouite/brick-wall', [color('#8a919c')]).
icon(c(goal, none), 'lorc/targeting', [color('#4f8a6a')]).
icon(c(_, box), 'delapouite/wooden-crate', [color('#3b2a14')]).
icon(c(_, imp(_)), 'delapouite/wooden-crate', [color('#3b2a14')]).
icon(c(_, p), 'delapouite/person', [color('#0d2a30')]).
icon(c(_, wait(_)), 'delapouite/person', [color('#0d2a30')]).
icon(c(_, giveup), 'delapouite/person', [color('#0d2a30'), turn(90)]).

% --- game layer ---------------------------------------------------------

meter(boxes, count(c(plain, box))).
meter(moves, stock(0, 0, 99999)).
meter(pushes, stock(0, 0, 99999)).
meter(level, memory(level)).
show(boxes, number(2), 'BOXES LEFT', top_left).
show(moves, number(4), 'MOVES', top_right).
show(level, number(2), 'LEVEL', bottom_left).
show(pushes, number(4), 'PUSHES', bottom_right).

% The keeper always starts at the middle of the board. Spawn cells are fixed
% when the model compiles, so begin/0 places each generated room so that the
% keeper's starting cell in the room lands on this cell.
character(keeper, c(plain, p)).
spawn(keeper, 8, 8).
world_size(16, 16).

% The level is in the world's memory (begin/0 stores 1 at the start, so the
% level meter shows it), with the seed of its room, so restarting after
% giving up rebuilds the same room. Both timers run in Prolog: the pattern
% compiler (lib/rd_pattern.pl) has no straight-line form for recall/2,
% store/2 or restart, and begin/0 generates the room in Prolog, so the game
% needs Prolog to restart or to change level.
level(L) :- ( recall(level, L0) -> L = L0 ; L = 1 ).
happen(inf, world(solved), 10) :-
    count_type(c(plain, box), 0), count_type(c(_, imp(_)), 0),
    count_type(c(goal, box), N), N > 0,
    level(L), L1 is L + 1, random_between(1, 1000000000, S),
    store(level, L1), store(board, S), restart.
happen(inf, world(gave_up), 10) :- count_type(c(_, giveup), N), N > 0, restart.

begin :-
    level(L), store(level, L),
    ( recall(board, S0) -> true ; random_between(1, 1000000000, S0), store(board, S0) ),
    puzzle(L, S0, Floor, Goals, Boxes, P, _),
    OX is 8 - P mod 9, OY is 8 - P // 9,
    forall(room_cell(Floor, Goals, Boxes, X, Y, St), ( GX is X + OX, GY is Y + OY, write(GX, GY, St) )).

% --- level generation -----------------------------------------------------
%
% A room lives in a 9 by 9 frame, its interior at 1..7 in each coordinate.
% The generator names the cell at column X and row Y by the number
% 9 * Y + X, so the cell toward a direction is a fixed number away and its
% lists of cells hold numbers.
%
% The generator threads its own random state (a linear congruential
% generator seeded from the room's seed), so a room is a function of the
% level and the seed. random_between/3 would draw from the game's random
% stream, which is seeded once when the game starts and runs on across
% restarts, so giving up would not rebuild the same room.
%
% begin/0 runs inside a game tick, so the game pauses while a room is
% generated. Measured on the WebAssembly build over 500 seeds at each level
% from 1 to 12: the median is under 10 ms at levels 1 to 5 and about 20 ms
% from level 6 (four boxes); the slowest room took about 150 ms. Most of
% the time is in the flood fill (region/4) that each pull of the reverse
% play starts with, and in tries that are thrown away.

boxes_for(L, B) :- B is min(4, 1 + L // 2).          % 1, 2, 2, 3, 3, 4, ...
drag_for(L, P) :- P is min(48, 4 + 4 * L).           % cells dragged in the reverse play
floor_for(L, F) :- F is min(36, 16 + 3 * L).         % floor cells in the room

% rnd(S0, N, R, S): R in 0..N-1 at random; rnd_member/4: an element of a list
rnd(S0, N, R, S) :- S is (S0 * 1103515245 + 12345) mod 2147483648, R is (S >> 16) mod N.
rnd_member(S0, L, X, S) :- length(L, N), rnd(S0, N, I, S), nth0(I, L, X).

inside(C) :- X is C mod 9, Y is C // 9, X >= 1, X =< 7, Y >= 1, Y =< 7.
step(C, D, C1) :- offset(D, d(DX, DY)), C1 is C + DX + 9 * DY.     % the cell toward D
free(Fl, Bs, P) :- memberchk(P, Fl), \+ memberchk(P, Bs).

% puzzle(L, Seed, Floor, Goals, Boxes, Player, Dragged): up to 40 tries
% with the level's box count, then one box fewer, and so on; after 40 failed
% tries with one box, the fixed room spare_room/5. Dragged is the number of
% cells the boxes were dragged in the reverse play, so pushing them back
% along the same way takes Dragged pushes. Neither fallback has been seen to
% run: in 3200 rooms (levels 1 to 16, 200 seeds each) every room kept the
% level's box count, and the most tries any room needed was 13.
% tests/test_sokoban.mjs reaches both by calling attempts/9 with no tries
% left.
puzzle(L, S0, Fl, Gs, Bs, P, N) :- boxes_for(L, B), attempts(L, B, 40, S0, Fl, Gs, Bs, P, N).
attempts(L, B, K, S0, Fl, Gs, Bs, P, N) :-
    (   K =< 0, B > 1
    ->  B1 is B - 1, attempts(L, B1, 40, S0, Fl, Gs, Bs, P, N)
    ;   K =< 0
    ->  spare_room(Fl, Gs, Bs, P, N)
    ;   generate(L, B, S0, S1, R),
        (   R = ok(Fl0, Gs0, Bs0, P0, N0)
        ->  Fl = Fl0, Gs = Gs0, Bs = Bs0, P = P0, N = N0
        ;   K1 is K - 1, attempts(L, B, K1, S1, Fl, Gs, Bs, P, N) ) ).
% a corridor of five cells along row 4 (columns 1 to 5): the keeper at one
% end, the goal at the other and the box in the middle, two pushes from the
% goal
spare_room([37, 38, 39, 40, 41], [41], [39], 37, 2).

% One try: carve a room, put the boxes on goals (the solved position) and
% the keeper on another floor cell, then play backward: pull boxes away from
% the goals. The keeper then starts on a random cell it can reach that is
% not a goal. The try is kept only if the boxes were dragged far enough in
% all (drag_for/2 cells, counted over every pull) and every box ends at
% least two steps from every goal.
generate(L, B, S0, S, R) :-
    floor_for(L, F), drag_for(L, Want),
    rnd(S0, 7, RX, S1), rnd(S1, 7, RY, S2), C0 is 9 * (RY + 1) + RX + 1,
    carve(F, 3000, C0, [C0], Fl, S2, S3),
    pick(B, Fl, [], Gs, S3, S4),
    subtract(Fl, Gs, Free), rnd_member(S4, Free, P0, S5),
    pulls(Want, Fl, Gs, P0, Gs, none, P1, Bs, 0, Done, S5, S6),
    region(Fl, Bs, P1, Reach), subtract(Reach, Gs, Starts),
    (   Done >= Want, Starts \== [], apart(Bs, Gs)
    ->  rnd_member(S6, Starts, P, S), R = ok(Fl, Gs, Bs, P, Done)
    ;   S = S6, R = no ).

% carve(Target, Cap, Pos, Floor0, Floor): a random walk inside the frame
% carving floor (and now and then the cell beside it) until Target cells
carve(T, Cap, Pos, Fl0, Fl, S0, S) :-
    length(Fl0, N),
    (   ( N >= T ; Cap =< 0 )
    ->  Fl = Fl0, S = S0
    ;   rnd(S0, 4, D, S1), step(Pos, D, P1),
        ( inside(P1) -> Pos1 = P1 ; Pos1 = Pos ),
        add(Pos1, Fl0, Fl1),
        rnd(S1, 3, W, S2), D2 is (D + 1) mod 4, step(Pos1, D2, P2),
        ( W =:= 0, inside(P2) -> add(P2, Fl1, Fl2) ; Fl2 = Fl1 ),
        Cap1 is Cap - 1,
        carve(T, Cap1, Pos1, Fl2, Fl, S2, S) ).
add(P, L, L1) :- ( memberchk(P, L) -> L1 = L ; L1 = [P|L] ).

% pick(N, From, Acc, Picked): N distinct cells of From, at random
pick(N, Fl, Acc, Gs, S0, S) :-
    (   N =< 0
    ->  Gs = Acc, S = S0
    ;   subtract(Fl, Acc, Free), rnd_member(S0, Free, G, S1),
        N1 is N - 1, pick(N1, Fl, [G|Acc], Gs, S1, S) ).

% A box is near a goal if it is on it or one step from it; the boxes are
% apart from the goals if none is near one. Two interior cells are one step
% apart when their numbers differ by 1 (along a row) or 9 (along a column).
near(C, Gs) :- once(( member(G, Gs), A is abs(C - G), memberchk(A, [0, 1, 9]) )).
apart(Bs, Gs) :- forall(member(B, Bs), \+ near(B, Gs)).

% pulls(K, Floor, Goals, Keeper, Boxes, Last, Keeper', Boxes', Done0, Done):
% the reverse play. K and Done count cells dragged, not pulls: a pull drags
% its box one to three cells, and K goes down by that many. The play goes on
% until K cells have been dragged, then on (up to about 40 more cells) until
% every box is apart from the goals, or until no pull is possible.
% Each round the keeper walks to a cell beside a box (any cell it can reach)
% and pulls the box toward itself, one to three cells in a line. A pull
% undone is a push, so pushing can bring every box back to its goal.
pulls(K, Fl, Gs, P, Bs, Last, P2, Bs2, Done0, Done, S0, S) :-
    (   ( K =< 0, apart(Bs, Gs) ; K =< -40 )
    ->  P2 = P, Bs2 = Bs, Done = Done0, S = S0
    ;   region(Fl, Bs, P, Reach),
        findall(B-D, ( member(B, Bs), between(0, 3, D), step(B, D, Q1), memberchk(Q1, Reach),
                       step(Q1, D, Q2), free(Fl, Bs, Q2), exit(Fl, Bs, Q2, Q1) ), Cs0),
        choices(K, Gs, Last, Cs0, Cs),
        (   Cs == []
        ->  P2 = P, Bs2 = Bs, Done = Done0, S = S0
        ;   rnd_member(S0, Cs, B-D, S1), rnd(S1, 3, Extra, S2), Len is 1 + Extra,
            drag(Len, D, Fl, B, Bs, Bs1, P1, 0, N),
            Back is (D + 2) mod 4, step(P1, Back, B1),
            K1 is K - N, Done1 is Done0 + N,
            pulls(K1, Fl, Gs, P1, Bs1, B1-Back, P2, Bs2, Done1, Done, S2, S) ) ).

% choices(K, Goals, Last, Pulls, Choices): the pulls to choose from. The box
% pulled last is not pulled straight back (Last, its cell and the way back)
% unless nothing else can be pulled. Once K cells have been dragged, the
% play only goes on to move boxes away from the goals, so it pulls a box
% near a goal if it can.
choices(K, Gs, Last, Cs0, Cs) :-
    delete(Cs0, Last, Cs1),
    findall(B-D, ( member(B-D, Cs1), near(B, Gs) ), Near),
    (   K =< 0, Near \== [] -> Cs = Near
    ;   Cs1 \== [] -> Cs = Cs1
    ;   Cs = Cs0 ).

% drag(Len, D, Floor, Box, Boxes, Boxes', Keeper, N0, N): the keeper stands
% beside Box on side D and steps away toward D, pulling the box after it,
% up to Len times while the cell ahead of it is free floor with a way on
% (exit/4), so that the keeper does not shut itself in behind the box
drag(Len, D, Fl, B, Bs0, Bs, P, N0, N) :-
    step(B, D, B1), step(B1, D, Q),
    (   Len > 0, free(Fl, Bs0, Q), ( N0 =:= 0 -> true ; exit(Fl, Bs0, Q, B1) )
    ->  selectchk(B, Bs0, Rest), N1 is N0 + 1, Len1 is Len - 1,
        drag(Len1, D, Fl, B1, [B1|Rest], Bs, P, N1, N)
    ;   Bs = Bs0, P = B1, N = N0 ).
% exit(Floor, Boxes, Q, From): a free cell next to Q other than From
exit(Fl, Bs, Q, From) :- once(( between(0, 3, D), step(Q, D, N), N \== From, free(Fl, Bs, N) )).

% region(Floor, Boxes, P, Reach): the floor cells the keeper reaches from P
% without moving a box: a flood fill, one ring of new cells at a time
region(Fl, Bs, P, Reach) :- subtract(Fl, Bs, Free), flood([P], [P], Free, Reach).
flood([], Seen, _, Seen).
flood(Ring, Seen0, Free, Seen) :-
    Ring = [_|_],
    findall(N, ( member(C, Ring), step(C, _, N), memberchk(N, Free) ), Ns0),
    sort(Ns0, Ns), subtract(Ns, Seen0, New), append(New, Seen0, Seen1),
    flood(New, Seen1, Free, Seen).

% the room's cells in its frame: floor as plain or goal, with or without a
% box; walls around it (any cell touching floor); the rest stays void
room_cell(Fl, Gs, Bs, X, Y, St) :-
    between(0, 8, X), between(0, 8, Y), C is 9 * Y + X,
    (   memberchk(C, Fl)
    ->  ( memberchk(C, Gs) -> T = goal ; T = plain ),
        ( memberchk(C, Bs) -> O = box ; O = none ),
        St = c(T, O)
    ;   once(touches(Fl, X, Y)), St = wall ).
touches(Fl, X, Y) :-
    between(-1, 1, DX), between(-1, 1, DY), X1 is X + DX, Y1 is Y + DY,
    X1 >= 0, X1 =< 8, C is 9 * Y1 + X1, memberchk(C, Fl).
