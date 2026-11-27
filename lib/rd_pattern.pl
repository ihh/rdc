:- module(rd_pattern, [ compile_trigger/4,     % +Model, +CT, +Body, -Prog (fails: run in Prolog)
                        compile_paint/6 ]).    % +Model, +CT, +X, +Y, +Body, -Prog (X, Y: registers 0, 1)

/** <module> The pattern compiler: common trigger bodies as straight-line programs.

A script (happen/3, a world's or a terminal's; paint/3) runs in Prolog while
the game is played (rd_play), about 0.1 ms a run. The bodies games write
most often are straight lines of deterministic steps: find the terminal's
cursor, read the cell there, test a meter or a count, compute, write, place
or remove the cursor, gain, show a message. compile_trigger/4 turns such a body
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

A script's terminal is its own (self/1): the steps that name a terminal
take only that one.

Steps (JSON):
  self  locate(x, y)  removed  cursor_at(x, y)  read(x, y, codes, reg)
  measure(meter, reg)  count(codes, reg)  stage(reg)  set(reg, expr)
  test(op, expr, expr)  write(x, y, code)  spray(code, x1, y1, x2, y2, secs)
  place(x, y)  remove_cursor
  gain(meter, expr)  all_gain(meter, expr)  say/pause/finish(text)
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

step(self(T), _, E0, E1, [_{op: "self"}]) :- !,           % (fails in a world timer)
    fresh(T, E0), bind(T, self, E0, E1).
step(stage(S), _, E0, E1, [_{op: "stage", reg: R}]) :- !,
    fresh(S, E0), newreg(E0, R, Ea), bind(S, reg(R), Ea, E1).
step(locate(T, X, Y), _, E0, E3, [_{op: "locate", x: RX, y: RY}]) :- !,
    bound(T, E0, self), fresh(X, E0), fresh(Y, E0), X \== Y,
    newreg(E0, RX, E1), newreg(E1, RY, E2),
    bind(X, reg(RX), E2, E2a), bind(Y, reg(RY), E2a, E3).
step(removed(T), _, E0, E0, [_{op: "removed"}]) :- !, bound(T, E0, self).
step(cursor_at(X, Y, T), C, E0, E1, [_{op: "cursor_at", x: XJ, y: YJ, reg: R}]) :- !,
    num_expr(X, C, E0, XJ), num_expr(Y, C, E0, YJ), fresh(T, E0),
    newreg(E0, R, Ea), bind(T, reg(R), Ea, E1).
step(read(X, Y, P), C, E0, E2, [_{op: "read", x: XJ, y: YJ, codes: Cs, reg: R}]) :- !,
    num_expr(X, C, E0, XJ), num_expr(Y, C, E0, YJ),
    pattern_ok(P, E0), codes_of(P, C, Cs), Cs \== [],
    newreg(E0, R, E1),
    term_variables(P, Vs), bind_all(Vs, from(R, P), E1, E2).
step(measure(T, Me, V), C, E0, E1, Steps) :- !,
    bound(T, E0, self), atom(Me), atom_string(Me, MS),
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
step(spray(P, X1, Y1, X2, Y2, Sec), C, E0, E0, [_{op: "spray", code: PJ, x1: A, y1: B, x2: D, y2: F, secs: SJ}]) :- !,
    code_expr(P, C, E0, PJ), num_expr(X1, C, E0, A), num_expr(Y1, C, E0, B),
    num_expr(X2, C, E0, D), num_expr(Y2, C, E0, F), num_expr(Sec, C, E0, SJ).
step(place(T, X, Y), C, E0, E0, [_{op: "place", x: XJ, y: YJ}]) :- !,
    bound(T, E0, self), num_expr(X, C, E0, XJ), num_expr(Y, C, E0, YJ).
step(remove_cursor(T), _, E0, E0, [_{op: "remove_cursor"}]) :- !, bound(T, E0, self).
step(gain(T, Me, N), C, E0, E0, [_{op: "gain", meter: MS, n: NJ}]) :- !,
    bound(T, E0, self), atom(Me), atom_string(Me, MS), num_expr(N, C, E0, NJ).
step(all_gain(Me, N), C, E0, E0, [_{op: "all_gain", meter: MS, n: NJ}]) :- !,
    atom(Me), atom_string(Me, MS), num_expr(N, C, E0, NJ).
step(G, _, E0, E0, [_{op: KS, text: TS}]) :-
    G =.. [K, T], memberchk(K, [say, pause, finish]), !,
    ground(T), atom_string(K, KS), format(string(TS), '~w', [T]).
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
    member(G, Seen), builtin_goal(G), \+ memberchk(G, [tally/2, key/2, idle/1]), !.
reach([], _, S, S).
reach([P|Ps], HCs, S0, S) :-
    (   memberchk(P, S0) -> reach(Ps, HCs, S0, S)
    ;   findall(Q, ( member(hc(H, B, _), HCs), functor(H, F, A), P = F/A, sub_goal(B, G), functor(G, F2, A2), Q = F2/A2 ), Qs),
        append(Ps, Qs, Ps1), reach(Ps1, HCs, [P|S0], S) ).
sub_goal(V, _) :- var(V), !, fail.
sub_goal(G, X) :- control(G), !, G =.. [_|As], member(A, As), sub_goal(A, X).
sub_goal(G, G).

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
