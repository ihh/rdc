:- module(rd_route, [ route_reference/8 ]).   % +W, +H, +Offsets, +Cell, +X0, +Y0, +X1, +Y1 ... (see below)

/** <module> route/6, the reference definition.

route(X0, Y0, X1, Y1, Free, Dirs) in a script gives the directions (indices
into the world's neighbour list) of a shortest path from (X0, Y0) to
(X1, Y1) over cells whose state matches Free (a pattern, or a list of
patterns); the two ends need not match.
It fails when no path exists, and gives [] when the ends are the same cell.

Among the shortest paths it picks one canonically, so that a native
implementation can agree with it exactly:

  1. A breadth-first search from the goal gives each reachable cell its
     distance to the goal (moves along the world's directions, on its
     torus).
  2. From the start, each step goes to a neighbour one closer to the goal,
     choosing the one nearest the straight line from the start to the goal
     (the least |cross product| of the line's vector (X1 - X0, Y1 - Y0) and
     the neighbour's offset from the start, in board coordinates), ties
     broken by direction index.

The paths hug the straight line where the cells are free, as a line drawn
on a grid does, and bend round what is not. This file is the definition;
the game layer runs a JavaScript implementation of it (runtime/rd_game.mjs,
route) and, with checking on, runs both and insists they agree.

route_reference(+W, +H, +Offsets, :FreeAt, +S0, +S1, -Dirs, -Found):
Offsets [d(DX, DY), ...], none for a direction it may not step in (route/7); FreeAt a closure FreeAt(X, Y) true where the cell
is free; S0, S1 the ends as X-Y; Found true or false.
*/

:- use_module(library(lists)).
:- use_module(library(assoc)).
:- use_module(library(apply)).

:- meta_predicate route_reference(+, +, +, 2, +, +, -, -).

route_reference(W, H, Offs, FreeAt, X0-Y0, X1-Y1, Dirs, Found) :-
    wrap(W, H, X0, Y0, S0), wrap(W, H, X1, Y1, S1),
    (   S0 == S1 -> Dirs = [], Found = true
    ;   S1 = GX-GY, list_to_assoc([GX-GY-0], D0),
        bfs([GX-GY], 0, W, H, Offs, FreeAt, S0, D0, Dist),
        (   get_assoc(S0, Dist, _)
        ->  walk(S0, S1, X0-Y0, X1-Y1, W, H, Offs, Dist, Dirs), Found = true
        ;   Dirs = [], Found = false ) ).

wrap(W, H, X, Y, XW-YW) :- XW is X mod W, YW is Y mod H.

% breadth-first, layer by layer, from the goal; a cell enters when free or
% when it is the start (the start need not be free)
bfs([], _, _, _, _, _, _, D, D) :- !.
bfs(Layer, K, W, H, Offs, FreeAt, S0, D0, D) :-
    K1 is K + 1,
    foldl(expand(K1, W, H, Offs, FreeAt, S0), Layer, D0-[], D1-Next0),
    reverse(Next0, Next),
    bfs(Next, K1, W, H, Offs, FreeAt, S0, D1, D).
expand(K1, W, H, Offs, FreeAt, S0, X-Y, D0-N0, D-N) :-
    foldl([O, A0-L0, A-L]>>(
              (   O = d(DX, DY), XN is X + DX, YN is Y + DY, wrap(W, H, XN, YN, C),
                  \+ get_assoc(C, A0, _), ( C == S0 -> true ; C = CX-CY, call(FreeAt, CX, CY) )
              ->  put_assoc(C, A0, K1, A), L = [C|L0]
              ;   A = A0, L = L0 ) ),
          Offs, D0-N0, D-N).

% from the start, a neighbour one closer each step, nearest the line
walk(S, S, _, _, _, _, _, _, []) :- !.
walk(C, S1, X0-Y0, X1-Y1, W, H, Offs, Dist, [D|Ds]) :-
    get_assoc(C, Dist, K), K1 is K - 1, C = X-Y,
    LX is X1 - X0, LY is Y1 - Y0,
    findall(E-I-N, ( nth0(I, Offs, d(DX, DY)), XN is X + DX, YN is Y + DY, wrap(W, H, XN, YN, N),
                     get_assoc(N, Dist, K1),
                     % the offset from the start in board coordinates (the
                     % path is followed unwrapped, so step from X, Y)
                     PX is XN - X0, PY is YN - Y0, E is abs(LX * PY - LY * PX) ), Cands),
    msort(Cands, [_-D-N|_]),
    walk(N, S1, X0-Y0, X1-Y1, W, H, Offs, Dist, Ds).
