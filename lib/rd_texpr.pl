:- module(rd_texpr, [ texpr_check/2,      % +Expr, +Where   (rejects unsupported operators)
                      texpr_bounds/3,     % +Expr, -Lo, -Hi  over t in [0, inf)
                      texpr_eval/3,       % +Expr, +T, -Value
                      texpr_wasm/3        % +Expr, +TLocal, -Instrs
                    ]).

/** <module> Time-dependent rate expressions.

A reaction whose body calls time(T) may use T in its rate, and only there. At
tabulation T is left unbound, so the rate of each outcome is an arithmetic term
over T, written here with T replaced by the atom '$t':

    E ::= number | '$t' | pi | E+E | E-E | E*E | E/E | -E | E**N (integer N >= 0)
        | min(E,E) | max(E,E) | abs(E) | sqrt(E) | sin(E) | cos(E) | exp(E)

texpr_bounds/3 is interval arithmetic over t in [0, inf): a rate is accepted
only if its lower bound is >= 0 and its upper bound is finite. The upper bound
is the outcome's static rate for selection; at an attempt the outcome fires
with probability r(t)/upper (thinning), which makes its probability exactly
r(t)/lambda.
*/

:- use_module(rd_load).
:- use_module(library(lists)).

texpr_check(E, Where) :- ( ok(E) -> true ; rd_error(unsupported_time_expression, Where-E) ).

ok(X) :- number(X), !.
ok('$t') :- !.
ok(pi) :- !.
ok(-A) :- !, ok(A).
ok(A**N) :- !, integer(N), N >= 0, ok(A).
ok(A^N) :- !, integer(N), N >= 0, ok(A).
ok(E) :- E =.. [F, A, B], memberchk(F, [+, -, *, /, min, max]), !, ok(A), ok(B).
ok(E) :- E =.. [F, A], memberchk(F, [abs, sqrt, sin, cos, exp]), ok(A).

%% Interval arithmetic (conservative). inf is represented by the atom inf.
texpr_bounds(E, Lo, Hi) :- iv(E, Lo, Hi).

iv(X, X, X) :- number(X), !.
iv('$t', 0.0, inf) :- !.
iv(pi, P, P) :- !, P is pi.
iv(-A, L, H) :- !, iv(A, L0, H0), neg(H0, L), neg(L0, H).
iv(A+B, L, H) :- !, iv(A, L1, H1), iv(B, L2, H2), add(L1, L2, L), add(H1, H2, H).
iv(A-B, L, H) :- !, iv(A+(-B), L, H).
iv(A*B, L, H) :- !, iv(A, L1, H1), iv(B, L2, H2),
    findall(P, ( member(X, [L1,H1]), member(Y, [L2,H2]), mul(X, Y, P) ), Ps),
    min_l(Ps, L), max_l(Ps, H).
iv(A/B, L, H) :- !, iv(B, L2, H2),
    (   gt0(L2) -> inv(H2, IL), inv(L2, IH), iv(A*'$iv'(IL, IH), L, H)
    ;   lt0(H2) -> inv(L2, IH0), inv(H2, IL0), iv(A*'$iv'(IL0, IH0), L, H)
    ;   L = ninf, H = inf ).
iv('$iv'(L, H), L, H) :- !.
iv(A**N, L, H) :- !, pow_iv(A, N, L, H).
iv(A^N, L, H) :- !, pow_iv(A, N, L, H).
iv(min(A,B), L, H) :- !, iv(A, L1, H1), iv(B, L2, H2), min_l([L1,L2], L), min_l([H1,H2], H).
iv(max(A,B), L, H) :- !, iv(A, L1, H1), iv(B, L2, H2), max_l([L1,L2], L), max_l([H1,H2], H).
iv(abs(A), L, H) :- !, iv(A, L0, H0),
    (   ge0(L0) -> L = L0, H = H0
    ;   le0(H0) -> neg(H0, L), neg(L0, H)
    ;   L = 0.0, neg(L0, NL), max_l([NL, H0], H) ).
iv(sqrt(A), L, H) :- !, iv(A, L0, H0), ( ge0(L0) -> true ; rd_error(sqrt_of_possibly_negative, A) ),
    sq(L0, L), sq(H0, H).
iv(sin(_), -1.0, 1.0) :- !.
iv(cos(_), -1.0, 1.0) :- !.
iv(exp(A), L, H) :- !, iv(A, L0, H0), ex(L0, L), ex(H0, H).

pow_iv(A, 0, 1.0, 1.0) :- !.
pow_iv(A, N, L, H) :- N1 is N - 1, iv(A*A**N1, L, H).

neg(inf, ninf) :- !.  neg(ninf, inf) :- !.  neg(X, Y) :- Y is -X.
add(inf, _, inf) :- !. add(_, inf, inf) :- !. add(ninf, _, ninf) :- !. add(_, ninf, ninf) :- !.
add(X, Y, Z) :- Z is X + Y.
mul(X, Y, 0.0) :- ( X == 0.0 ; Y == 0.0 ; X == 0 ; Y == 0 ), !.
mul(X, Y, Z) :- ( inf_like(X) ; inf_like(Y) ), !, sgn(X, SX), sgn(Y, SY), S is SX*SY, ( S > 0 -> Z = inf ; Z = ninf ).
mul(X, Y, Z) :- Z is X * Y.
inf_like(inf). inf_like(ninf).
sgn(inf, 1) :- !. sgn(ninf, -1) :- !. sgn(X, S) :- ( X > 0 -> S = 1 ; X < 0 -> S = -1 ; S = 0 ).
inv(inf, 0.0) :- !. inv(ninf, 0.0) :- !. inv(X, Y) :- Y is 1/X.
sq(inf, inf) :- !. sq(X, Y) :- Y is sqrt(X).
ex(inf, inf) :- !. ex(ninf, 0.0) :- !. ex(X, Y) :- ( X > 709 -> Y = inf ; Y is exp(X) ).
gt0(X) :- X \== ninf, ( X == inf -> true ; X > 0 ).
lt0(X) :- X \== inf, ( X == ninf -> true ; X < 0 ).
ge0(X) :- X \== ninf, ( X == inf -> true ; X >= 0 ).
le0(X) :- X \== inf, ( X == ninf -> true ; X =< 0 ).
min_l(L, M) :- ( memberchk(ninf, L) -> M = ninf ; exclude(==(inf), L, L1), ( L1 == [] -> M = inf ; min_list(L1, M) ) ).
max_l(L, M) :- ( memberchk(inf, L) -> M = inf ; exclude(==(ninf), L, L1), ( L1 == [] -> M = ninf ; max_list(L1, M) ) ).

%% Evaluation at time T (reference semantics and the Prolog IR interpreter).
texpr_eval(E, T, V) :- subst(E, T, E1), V0 is E1, V is float(V0).

subst('$t', T, T) :- !.
subst(X, _, X) :- atomic(X), !.
subst(E, T, E1) :- E =.. [F|As], maplist([A,B]>>subst(A, T, B), As, Bs), E1 =.. [F|Bs].

%% WebAssembly code for E with t in local TL; sin, cos and exp are calls to
%% kernel functions (rd_codegen: 20 exp, 21 sin, 22 cos).
texpr_wasm(X, _, [f64_const(V)]) :- number(X), !, V is float(X).
texpr_wasm('$t', TL, [local_get(TL)]) :- !.
texpr_wasm(pi, _, [f64_const(P)]) :- !, P is pi.
texpr_wasm(-A, TL, Is) :- !, texpr_wasm(A, TL, IA), append(IA, [f64_neg], Is).
texpr_wasm(A**N, TL, Is) :- !, pow_code(A, N, TL, Is).
texpr_wasm(A^N, TL, Is) :- !, pow_code(A, N, TL, Is).
texpr_wasm(E, TL, Is) :- E =.. [F, A, B], bin(F, Op), !,
    texpr_wasm(A, TL, IA), texpr_wasm(B, TL, IB), append([IA, IB, [Op]], Is).
texpr_wasm(E, TL, Is) :- E =.. [F, A], un(F, Code), !,
    texpr_wasm(A, TL, IA), append(IA, Code, Is).

bin(+, f64_add). bin(-, f64_sub). bin(*, f64_mul). bin(/, f64_div). bin(min, f64_min). bin(max, f64_max).
un(abs, [f64_abs]). un(sqrt, [f64_sqrt]). un(exp, [call(20)]). un(sin, [call(21)]). un(cos, [call(22)]).

pow_code(_, 0, _, [f64_const(1.0)]) :- !.
pow_code(A, N, TL, Is) :-
    texpr_wasm(A, TL, IA), N1 is N - 1,
    findall(I, ( between(1, N1, _), member(I, IA) ), Rep0),
    findall(f64_mul, between(1, N1, _), Muls),
    append([IA, Rep0, Muls], Is).
