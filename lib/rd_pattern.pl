:- module(rd_pattern, [ compile_trigger/4,     % +Model, +CT, +Body, -Prog (fails: run in Prolog)
                        compile_paint/6 ]).    % +Model, +CT, +X, +Y, +Body, -Prog (X, Y: registers 0, 1)

/** <module> The pattern compiler: common trigger bodies as straight-line programs.

A trigger (happen/3, key/3, paint/3) runs in Prolog while the game is played
(rd_play), about 0.1 ms a run. The bodies games write most often are
straight lines of deterministic steps: find a cursor, read the cell there,
test a meter or a count, compute, write, place, gain, show a message, or
apply a command at a cursor (keypress/3). compile_trigger/4 turns such a body
into a program the game runs in JavaScript (runtime/rd_fast.mjs) without
Prolog; any other body fails here and runs in Prolog as before.

A program is a list of steps over registers: numbers (coordinates, meter
values, counts, arithmetic) and state codes (a cell read). A variable bound
in a read pattern, c(G, caught) say, is a function of the code read, and a
later term using it is a table from that code. Calls to pure predicates
whose arguments are known at compile time and that have one answer are
evaluated now. Steps either succeed or fail; a failure means no effects, as
a failed body in Prolog. The tests run both ways on every trigger and
compare the effects (tests/test_game.mjs).

Steps (JSON):
  locate(cursor, x, y)  read(x, y, codes, reg)  measure(meter, reg)
  count(codes, reg)  set(reg, expr)  test(op, expr, expr)
  write(x, y, code)  place(cursor, x, y)  gain(meter, expr)
  say/pause/finish(text)  keypress(cursor, name, dir, table)
Expressions: {k:num, v}, {k:reg, r}, {k:op, op, a, b}, {k:tab, r, map}.
A code: {k:code, v} or {k:tab, r, map}.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).

%!  compile_trigger(+Model, +CT, +Body, -Prog) is semidet.
compile_trigger(Model, CT, Body0, Prog) :-
    copy_term(Body0, Body),
    model_module(Model, M),
    catch(( conj(Body, Gs), steps(Gs, c(Model, M, CT), env([], 0), Steps) ), _, fail),
    Prog = Steps.

%!  compile_paint(+Model, +CT, +X, +Y, +Body, -Prog) is semidet.
%   A paint(Tool, X, Y) clause: X and Y are registers 0 and 1, set by the game.
compile_paint(Model, CT, X0, Y0, Body0, Prog) :-
    copy_term(X0-Y0-Body0, X-Y-Body),
    var(X), var(Y), X \== Y,
    model_module(Model, M),
    catch(( conj(Body, Gs), steps(Gs, c(Model, M, CT), env([Y-reg(1), X-reg(0)], 2), Steps) ), _, fail),
    Prog = Steps.

conj((A, B), L) :- !, conj(A, L1), conj(B, L2), append(L1, L2, L).
conj(true, []) :- !.
conj(G, [G]).

% env(Bindings, NextReg): Bindings, Var-Value with Value num(N), const(T),
% reg(R) (a number at run time), code(R, Pattern) (a state code at run time,
% read with Pattern), from(R, Pattern) (a variable of Pattern, a function of
% code register R)
steps([], _, _, []).
steps([G|Gs], C, E0, Steps) :-
    step(G, C, E0, E1, S),
    steps(Gs, C, E1, Rest),
    append(S, Rest, Steps).

% (no lambdas over the environment: yall would copy its variables)
bind_all([], _, E, E).
bind_all([V|Vs], Val, E0, E) :- bind(V, Val, E0, E1), bind_all(Vs, Val, E1, E).
known_or_free([], _).
known_or_free([X|Xs], E) :- ( ground(X) -> true ; fresh(X, E) ), known_or_free(Xs, E).

fresh(V, env(B, _)) :- var(V), \+ ( member(W-_, B), W == V ).
bound(V, env(B, _), Val) :- var(V), member(W-Val, B), W == V, !.
newreg(env(B, N), N, env(B, N1)) :- N1 is N + 1.
bind(V, Val, env(B, N), env([V-Val|B], N)).

step(playing(Cu), _, E0, E1, [_{op: "playing"}]) :- !,       % (fails without a cursor)
    fresh(Cu, E0), bind(Cu, playing, E0, E1).
step(stage(S), _, E0, E1, [_{op: "stage", reg: R}]) :- !,
    fresh(S, E0), newreg(E0, R, Ea), bind(S, reg(R), Ea, E1).
step(locate(Cu, X, Y), _, E0, E3, [_{op: "locate", cursor: CS, x: RX, y: RY}]) :- !,
    cursor_name(Cu, E0, CS), fresh(X, E0), fresh(Y, E0), X \== Y,
    newreg(E0, RX, E1), newreg(E1, RY, E2),
    bind(X, reg(RX), E2, E2a), bind(Y, reg(RY), E2a, E3).
step(read(X, Y, P), C, E0, E2, [_{op: "read", x: XJ, y: YJ, codes: Cs, reg: R}]) :- !,
    num_expr(X, C, E0, XJ), num_expr(Y, C, E0, YJ),
    pattern_ok(P, E0), codes_of(P, C, Cs), Cs \== [],
    newreg(E0, R, E1),
    term_variables(P, Vs), bind_all(Vs, from(R, P), E1, E2).
step(measure(Me, V), C, E0, E1, Steps) :- !,
    atom(Me), atom_string(Me, MS),
    (   fresh(V, E0) -> newreg(E0, R, Ea), bind(V, reg(R), Ea, E1), Steps = [_{op: "measure", meter: MS, reg: R}]
    ;   newreg(E0, R, E1), num_expr(V, C, E0, VJ),
        Steps = [_{op: "measure", meter: MS, reg: R}, _{op: "test", test: "=:=", a: _{k: "reg", r: R}, b: VJ}] ).
step(count_type(P, N), C, E0, E1, Steps) :- !,
    pattern_ok(P, E0), codes_of(P, C, Cs),
    (   fresh(N, E0) -> newreg(E0, R, Ea), bind(N, reg(R), Ea, E1), Steps = [_{op: "count", codes: Cs, reg: R}]
    ;   newreg(E0, R, E1), num_expr(N, C, E0, NJ),
        Steps = [_{op: "count", codes: Cs, reg: R}, _{op: "test", test: "=:=", a: _{k: "reg", r: R}, b: NJ}] ).
step(X is Expr, C, E0, E1, Steps) :- !,
    num_expr(Expr, C, E0, EJ),
    (   fresh(X, E0) -> newreg(E0, R, Ea), bind(X, reg(R), Ea, E1), Steps = [_{op: "set", reg: R, expr: EJ}]
    ;   num_expr(X, C, E0, XJ), E1 = E0, Steps = [_{op: "test", test: "=:=", a: XJ, b: EJ}] ).
step(G, C, E0, E0, [_{op: "test", test: OS, a: AJ, b: BJ}]) :-
    G =.. [Op, A, B], memberchk(Op, [<, >, =<, >=, =:=, =\=]), !,
    atom_string(Op, OS), num_expr(A, C, E0, AJ), num_expr(B, C, E0, BJ).
step(write(X, Y, S), C, E0, E0, [_{op: "write", x: XJ, y: YJ, code: SJ}]) :- !,
    num_expr(X, C, E0, XJ), num_expr(Y, C, E0, YJ), code_expr(S, C, E0, SJ).
step(place(Cu, X, Y), C, E0, E0, [_{op: "place", cursor: CS, x: XJ, y: YJ}]) :- !,
    cursor_name(Cu, E0, CS), num_expr(X, C, E0, XJ), num_expr(Y, C, E0, YJ).
step(gain(Me, N), C, E0, E0, [_{op: "gain", meter: MS, n: NJ}]) :- !,
    atom(Me), atom_string(Me, MS), num_expr(N, C, E0, NJ).
step(G, _, E0, E0, [_{op: KS, text: TS}]) :-
    G =.. [K, T], memberchk(K, [say, pause, finish]), !,
    ground(T), atom_string(K, KS), format(string(TS), '~w', [T]).
step(keypress(Cu, Name, D), C, E0, E0, [_{op: "keypress", cursor: CS, dir: D, table: Tab}]) :- !,
    cursor_name(Cu, E0, CS), ground(Name), integer(D),
    library_keypress(C), command_table(C, Name, D, Tab).
step(true, _, E, E, []) :- !.
% a pure predicate whose arguments are known (or free) now, with one answer
step(G, c(Model, M, _), E0, E1, []) :-
    callable(G), \+ control(G), functor(G, F, A), current_predicate(M:F/A),
    \+ reaches_game(Model, F/A),
    G =.. [_|Args], known_or_free(Args, E0),
    term_variables(G, Vs),
    run_bounded(Model, findall(Vs, M:G, Ans), pattern),
    Ans = [Vs1], ground(Vs1),
    foldl([V, V1, Ea, Eb]>>bind(V, const(V1), Ea, Eb), Vs, Vs1, E0, E1),
    Vs = Vs1.

control((_, _)). control((_ ; _)). control((_ -> _)). control(\+ _). control(forall(_, _)).
control(findall(_, _, _)). control(aggregate_all(_, _, _)). control(once(_)).

% (a predicate that reads or changes the game, directly or not)
reaches_game(Model, F/A) :-
    model_hclauses(Model, hclauses(HCs, _)),
    reach([F/A], HCs, [], Seen),
    member(G, Seen), memberchk(G, [read/3, write/3, place/3, locate/3, measure/2, count_type/2,
                                   say/1, pause/1, finish/1, gain/2, move/1]), !.
reach([], _, S, S).
reach([P|Ps], HCs, S0, S) :-
    (   memberchk(P, S0) -> reach(Ps, HCs, S0, S)
    ;   findall(Q, ( member(hc(H, B, _), HCs), functor(H, F, A), P = F/A, sub_goal(B, G), functor(G, F2, A2), Q = F2/A2 ), Qs),
        append(Ps, Qs, Ps1), reach(Ps1, HCs, [P|S0], S) ).
sub_goal(V, _) :- var(V), !, fail.
sub_goal(G, X) :- control(G), !, G =.. [_|As], member(A, As), sub_goal(A, X).
sub_goal(G, G).

% a cursor: an atom, or the key goal's channel's (playing/1): "$playing"
cursor_name(Cu, _, CS) :- atom(Cu), !, atom_string(Cu, CS).
cursor_name(Cu, E, "$playing") :- bound(Cu, E, playing).

% a read pattern: its variables are fresh, or none
pattern_ok(P, E) :- term_variables(P, Vs), forall(member(V, Vs), fresh(V, E)).

% the codes of the legal states matching P
codes_of(P, c(Model, M, CT), Cs) :-
    run_bounded(Model, findall(S, M:cell(S), Ss0), enumerate(cell/1)), sort(Ss0, Ss),
    findall(CS, ( member(S, Ss), \+ S \= P, encode(CT, S, Co), number_string(Co, CS) ), Cs0),
    sort(Cs0, Cs).

% a number at run time
num_expr(X, _, _, _{k: "num", v: X}) :- number(X), !.
num_expr(X, C, E, J) :- var(X), !,
    bound(X, E, Val),
    (   Val = reg(R) -> J = _{k: "reg", r: R}
    ;   Val = const(V), number(V) -> J = _{k: "num", v: V}
    ;   Val = from(R, P) -> derived_table(X, R, P, C, number, J) ).
num_expr(T, C, E, J) :-
    T =.. [Op, A, B], memberchk(Op, [+, -, *, /, //, mod, min, max]), !,
    atom_string(Op, OS), num_expr(A, C, E, AJ), num_expr(B, C, E, BJ),
    J = _{k: "op", op: OS, a: AJ, b: BJ}.
num_expr(-A, C, E, _{k: "op", op: "-", a: _{k: "num", v: 0}, b: AJ}) :- !, num_expr(A, C, E, AJ).

% a state code at run time: a constant, or a table from one read's code
code_expr(S, c(_, _, CT), E, _{k: "code", v: CS}) :-
    \+ ( term_variables(S, Vs), member(V, Vs), \+ ( bound(V, E, const(_)) ) ),
    subst_consts(S, E, S1), ground(S1), !,
    catch(encode(CT, S1, Co), _, fail), number_string(Co, CS).
code_expr(S, C, E, J) :-
    term_variables(S, Vs), Vs \== [],
    findall(R0, ( member(V, Vs), bound(V, E, from(R0, _)) ), Rs0), sort(Rs0, [R]),   % every variable from one read
    once(( member(V1, Vs), bound(V1, E, from(R, P)) )),   % (the pattern itself, sharing its variables)
    forall(member(V, Vs), ( bound(V, E, from(R, _)) ; bound(V, E, const(_)) )),
    subst_consts(S, E, S1),
    derived_table(S1, R, P, C, code, J).

subst_consts(T, E, T1) :- copy_term(T, T1, _), T1 = T, term_variables(T, Vs),
    forall(( member(V, Vs), bound(V, E, const(K)) ), V = K).

% a term T using variables of read pattern P: for each code the read admits,
% T's value (a number, or a state code)
derived_table(T, R, P, c(Model, M, CT), Kind, _{k: "tab", r: R, map: Map}) :-
    run_bounded(Model, findall(S, M:cell(S), Ss0), enumerate(cell/1)), sort(Ss0, Ss),
    findall(CS-V, ( member(S, Ss), copy_term(P-T, P1-T1), S = P1, encode(CT, S, Co), number_string(Co, CS),
                    (   Kind == number -> catch(V is T1, _, fail)
                    ;   ground(T1), catch(encode(CT, T1, VC), _, fail), number_string(VC, V) ) ), Pairs),
    Pairs \== [],
    maplist([K-V, K1-V]>>atom_string(K1, K), Pairs, Pairs0), dict_pairs(Map, map, Pairs0).

% keypress/3 is the library's (models/lib/game.pl), unchanged
library_keypress(c(Model, _, _)) :-
    model_hclauses(Model, hclauses(HCs, _)),
    findall(H-B, ( member(hc(H, B, _), HCs), functor(H, keypress, 3) ), [H0-B0]),
    copy_term(H0-B0, keypress(Cu, Name, D)-B1),
    B1 = (locate(Cu, X, Y), offset(D, d(DX, DY)), X2 is X + DX, Y2 is Y + DY,
          read(X, Y, A), read(X2, Y2, B), '$cells'(X, Y, X2, Y2),
          once(command(Name, D, A, B, C, E)),
          ( C == A, E == B -> true ; write(X, Y, C), write(X2, Y2, E) )),
    var(A), var(B), var(C), var(E).

% The model's command(Name, D, A, B, C, E): the first answer for each (A, B),
% with its gains and moves, as [[a, b, c, e, gains, moves], ...]
command_table(c(Model, M, CT), Name, D, Tab) :-
    run_bounded(Model, findall(S, M:cell(S), Ss0), enumerate(cell/1)), sort(Ss0, Ss),
    findall([AS, BS, CS, ES, Gs, Mvs],
            ( member(A, Ss), member(B, Ss),
              once(( catch(run_bounded(Model, ( with_effects(M:command(Name, D, A, B, C, E), Es), ground(C-E) ), act), _, fail) )),
              \+ ( member(X, Es), X \= gain(_, _), X \= move(_) ),
              maplist([S, SS]>>( encode(CT, S, Co), number_string(Co, SS) ), [A, B, C, E], [AS, BS, CS, ES]),
              findall([MS, N], ( member(gain(Me, N), Es), atom_string(Me, MS) ), Gs),
              findall(US, ( member(move(U), Es), atom_string(U, US) ), Mvs) ),
            Tab),
    length(Tab, L), L =< 200000.
