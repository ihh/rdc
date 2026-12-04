:- module(rd_texpr, [ texpr_check/2,      % +Expr, +Where   (rejects unsupported operators)
                      texpr_bounds/3,     % +Expr, -Lo, -Hi  over t in [0, inf)
                      texpr_eval/3,       % +Expr, +T, -Value
                      texpr_wasm/3,       % +Expr, +TLocal, -Instrs
                      texpr_harmonic/5,   % +Expr, -Omega, -A, -B, -C
                      texpr_desugar/2,    % +Expr, -Expr (sinusoidal/3 expanded)
                      texpr_freqs/2,      % +Expr, -Omegas (A + sum of sinusoids)
                      texpr_trig/4,       % +Expr, +Omega0, +K, -[A, B1, C1, .., BK, CK]
                      texpr_pl/3,         % +Expr, -Period, -Knots
                      texpr_basis/2,      % +Expr, -Terms (Coef-Phi, Phi = one or a basis term)
                      has_basis/1,        % +Rate: contains a declared basis symbol '$basis'(Name)
                      basis_linear/1,     % +Rate: basis symbols occur only linearly
                      expand_basis/3,     % +Rate, +Defs, -Expr
                      knot_union/3,       % +Period, +KnotLists, -Xs
                      has_indicator/1,    % +Expr: reads key/2 or idle/1
                      key_value_count/1,  % -NV: the values of the key state L (1 when keys are independent)
                      key_value_inds/2,   % +V, -Pairs: each indicator's value at key value V
                      texpr_at_key/3,     % +Expr, +V, -Expr (indicators set as at key value V)
                      texpr_key_ub/3      % +Expr, +V, -Upper (over t, at key value V)
                    ]).

/** <module> Time-dependent rate expressions.

A reaction whose body calls time(T) may use T in its rate, and only there. At
tabulation T is left unbound, so the rate of each outcome is an arithmetic term
over T, written here with T replaced by the atom '$t':

    E ::= number | '$t' | pi | E+E | E-E | E*E | E/E | -E | E**N (integer N >= 0)
        | min(E,E) | max(E,E) | abs(E) | sqrt(E) | sin(E) | cos(E) | exp(E)
        | acos(cos(E))   (E folded into [0, pi]: piecewise linear in E)
        | periodic('$t', P, [X0-V0, X1-V1, ...])
                         (period P > 0; knots at fractions of the period,
                          0 =< X0 < X1 < ... < 1, with numeric values;
                          linear between knots, and from the last knot to
                          the first one period later)
        | sinusoidal('$t', P, Phase)
                         ((1 + cos(2 pi (t / P - Phase))) / 2: in [0, 1],
                          period P > 0, peak at the fraction Phase of the
                          period; expanded to cos by texpr_desugar/2)

texpr_bounds/3 is interval arithmetic over t in [0, inf): a rate is accepted
only if its lower bound is >= 0 and its upper bound is finite. The upper bound
is the outcome's static rate for selection; at an attempt the outcome fires
with probability r(t)/upper (thinning), which makes its probability exactly
r(t)/lambda.
*/

:- use_module(rd_load).
:- use_module(library(lists)).
:- use_module(library(aggregate)).

texpr_check(E, Where) :- ( ok(E) -> true ; rd_error(unsupported_time_expression, Where-E) ).

ok(X) :- number(X), !.
ok('$t') :- !.
ok('$in'(N)) :- !, atom(N).                      % a game input in [0, 1] (input/2)
ok('$key'(K)) :- !, atom(K).                     % a key indicator, 0 or 1 (key/2)
ok('$idle') :- !.                                % the idle indicator, 0 or 1 (idle/1)
ok(pi) :- !.
ok(-A) :- !, ok(A).
ok(acos(cos(A))) :- !, ok(A).
ok(periodic(X, P, Ks)) :- !, X == '$t', periodic_knots(P, Ks, _).
ok(sinusoidal(X, P, Ph)) :- !, X == '$t', number(P), P > 0, number(Ph).
ok(A**N) :- !, integer(N), N >= 0, ok(A).
ok(A^N) :- !, integer(N), N >= 0, ok(A).
ok(E) :- E =.. [F, A, B], memberchk(F, [+, -, *, /, min, max]), !, ok(A), ok(B).
ok(E) :- E =.. [F, A], memberchk(F, [abs, sqrt, sin, cos, exp]), ok(A).

%% Interval arithmetic (conservative). inf is represented by the atom inf.
texpr_bounds(E, Lo, Hi) :-
    (   texpr_harmonic(E, _, A, B, C)
    ->  R is sqrt(B*B + C*C), Lo0 is A - R, Hi is float(A + R),
        % exact bounds; rounding below zero by 1e-12 of the peak counts as zero
        ( Lo0 < 0, Lo0 >= -1e-12 * Hi -> Lo = 0.0 ; Lo = Lo0 )
    ;   texpr_pl(E, _, Ks)
    ->  aggregate_all(min(V), member(_-V, Ks), Lo0), aggregate_all(max(V), member(_-V, Ks), Hi0),
        Hi is float(Hi0), ( Lo0 < 0, Lo0 >= -1e-12 * Hi -> Lo = 0.0 ; Lo is float(Lo0) )
    ;   iv(E, Lo, Hi) ).

%% Piecewise-linear periodic rates: E is built from constants, acos(cos(W t +
%% phase)) (period 2 pi / W, corners where W t + phase is a multiple of pi),
%% sums, differences, negation, scaling by time-free factors, min, max and
%% abs, with one period P. Knots is the sorted list X-V of corners in [0, P)
%% with their values; E is linear between consecutive knots (cyclically).
%% Corners where E is straight are dropped. Fails for anything else.
texpr_pl(E, P, Ks) :- \+ has_in(E), pl(E, per(P, Ks0)), pl_simplify(Ks0, P, Ks).

% periodic(t, P, Knots): P a positive number, knots X-V with numeric X, V,
% X a fraction of the period, 0 =< X < 1, strictly increasing; returned as
% times (X P) and floats
periodic_knots(P, Ks, P1-Ks1) :-
    number(P), P > 0, is_list(Ks), Ks = [_|_], P1 is float(P),
    maplist({P1}/[X-V, X1-V1]>>( number(X), number(V), X >= 0, X < 1, X1 is X * P1, V1 is float(V) ), Ks, Ks1),
    increasing(Ks1).
increasing([_]) :- !.
increasing([X0-_, X1-V1|T]) :- X0 < X1, increasing([X1-V1|T]).

% value at time T
periodic_value(T, P, Ks, V) :-
    X is T - P * floor(T / P),
    last(Ks, XL-VL), Ks = [XF-VF|_],
    (   X < XF -> pl_lerp(XL - P, VL, XF, VF, X, V)
    ;   append(_, [Xa-Va|Rest], Ks), Xa =< X, ( Rest = [Xb-Vb|_] -> X < Xb ; Xb is XF + P, Vb = VF )
    ->  pl_lerp(Xa, Va, Xb, Vb, X, V) ).
pl_lerp(Xa0, Va, Xb, Vb, X, V) :- Xa is Xa0, ( Xb =:= Xa -> V = Va ; V is Va + (Vb - Va) * (X - Xa) / (Xb - Xa) ).

pl(E, const(V)) :- \+ has_t(E), !, texpr_eval(E, 0, V).
pl(periodic(X, P0, Ks0), per(P, Ks)) :- !, X == '$t', periodic_knots(P0, Ks0, P-Ks).
pl(acos(cos(X)), per(P, Ks)) :- !, angle(X, W0, Ph0),
    ( W0 > 0 -> W = W0, Ph = Ph0 ; W is -W0, Ph is -Ph0 ),
    P is 2*pi/W, Y0 is -Ph/W, Y1 is (pi - Ph)/W, fmod_p(Y0, P, T0), fmod_p(Y1, P, T1),
    Pi is pi, msort([T0-0.0, T1-Pi], Ks).
pl(A+B, F) :- !, pl(A, FA), pl(B, FB), pl_zip([X,Y,Z]>>(Z is X+Y), FA, FB, F).
pl(A-B, F) :- !, pl(A, FA), pl(B, FB), pl_zip([X,Y,Z]>>(Z is X-Y), FA, FB, F).
pl(-A, F) :- !, pl(A*(-1), F).
pl(A*B, F) :- \+ has_t(B), !, texpr_eval(B, 0, K), pl(A, FA), pl_map([X,Y]>>(Y is X*K), FA, F).
pl(A*B, F) :- \+ has_t(A), !, pl(B*A, F).
pl(A/B, F) :- \+ has_t(B), !, texpr_eval(B, 0, K), K =\= 0, pl(A, FA), pl_map([X,Y]>>(Y is X/K), FA, F).
pl(max(A,B), F) :- !, pl(A, FA), pl(B, FB), pl_cross(FA, FB, FA1, FB1), pl_zip([X,Y,Z]>>(Z is max(X,Y)), FA1, FB1, F).
pl(min(A,B), F) :- !, pl(A, FA), pl(B, FB), pl_cross(FA, FB, FA1, FB1), pl_zip([X,Y,Z]>>(Z is min(X,Y)), FA1, FB1, F).
pl(abs(A), F) :- pl(max(A, -A), F).

fmod_p(X, P, Y) :- Y0 is X - P * floor(X / P) + 0.0, ( Y0 >= P -> Y = 0.0 ; Y = Y0 ).

pl_map(G, const(V), const(W)) :- call(G, V, W).
pl_map(G, per(P, Ks), per(P, Ks1)) :- maplist({G}/[X-V, X-W]>>call(G, V, W), Ks, Ks1).

% Both operands on the union of their knots (tolerance 1e-9 P)
pl_zip(G, const(A), const(B), const(C)) :- !, call(G, A, B, C).
pl_zip(G, const(A), per(P, Ks), F) :- !, pl_zip(G, per(P, [0.0-A]), per(P, Ks), F).
pl_zip(G, per(P, Ks), const(B), F) :- !, pl_zip(G, per(P, Ks), per(P, [0.0-B]), F).
pl_zip(G, per(P, K1), per(Q, K2), per(P, Ks)) :-
    abs(P - Q) =< 1e-12 * P,
    union_x(P, K1, K2, Xs),
    findall(X-V, ( member(X, Xs), pl_at(P, K1, X, V1), pl_at(P, K2, X, V2), call(G, V1, V2, V) ), Ks).

knot_union(P, Kss, Xs) :-
    foldl([Ks, Xs0, Xs1]>>( findall(X-0, member(X, Xs0), K0), union_x(P, K0, Ks, Xs1) ), Kss, [], Xs).

union_x(P, K1, K2, Xs) :-
    findall(X, ( member(X-_, K1) ; member(X-_, K2) ), Xs0), msort(Xs0, Xs1),
    Tol is 1e-9 * P, dedup_x(Xs1, Tol, Xs2),
    % a knot within Tol below P is the knot at 0
    ( Xs2 = [_|_], last(Xs2, L), P - L =< Tol, Xs2 = [F|_], F =< Tol -> append(Xs, [_], Xs2) ; Xs = Xs2 ).
dedup_x([], _, []).
dedup_x([X], _, [X]) :- !.
dedup_x([X, Y|T], Tol, R) :- ( Y - X =< Tol -> dedup_x([X|T], Tol, R) ; R = [X|R1], dedup_x([Y|T], Tol, R1) ).

% value at X by linear interpolation between cyclically consecutive knots
pl_at(_, [_-V], _, V) :- !.
pl_at(P, Ks, X, V) :-
    (   append(_, [X0-V0, X1-V1|_], Ks), X0 =< X, X =< X1
    ->  ( X1 =:= X0 -> V = V0 ; V is V0 + (V1 - V0) * (X - X0) / (X1 - X0) )
    ;   last(Ks, XL-VL), Ks = [XF-VF|_],
        ( X >= XL -> D = X - XL ; D = X + P - XL ), Len is XF + P - XL,
        V is VL + (VF - VL) * D / Len ).

% Add the points where FA - FB changes sign between knots, so max and min
% stay linear between knots. The result is FA on the new knots, and FB.
pl_cross(const(A), const(B), const(A), const(B)) :- !.
pl_cross(FA, FB, per(P, KA), FB) :-
    pl_zip([X,Y,Z]>>(Z is X-Y), FA, FB, per(P, D)),
    D = [XF-DF|_], XW is XF + P,
    append(D, [XW-DF], DC),
    findall(X, ( member(X-_, D)
               ; append(_, [X0-D0, X1-D1|_], DC), D0*D1 < 0,
                 X2 is X0 + (X1 - X0) * D0 / (D0 - D1), ( X2 >= P -> X is X2 - P ; X = X2 ) ), Xs0),
    msort(Xs0, Xs1), Tol is 1e-9 * P, dedup_x(Xs1, Tol, Xs),
    pl_full(FA, P, per(_, K0)),
    findall(X-V, ( member(X, Xs), pl_at(P, K0, X, V) ), KA).
pl_full(const(V), P, per(P, [0.0-V])) :- !.
pl_full(F, _, F).

pl_simplify(Ks0, P, Ks) :-
    aggregate_all(max(A), ( member(_-V, Ks0), A is abs(V) ), Mx),
    Tol is 1e-12 * max(Mx, 1e-300),
    pl_drop(Ks0, P, Tol, Ks1),
    ( Ks1 == Ks0 -> Ks = Ks1 ; pl_simplify(Ks1, P, Ks) ).
pl_drop(Ks, _, _, Ks) :- Ks = [_], !.
pl_drop(Ks, P, Tol, Ks1) :-
    length(Ks, N), nth0(I, Ks, X-V),
    I0 is (I + N - 1) mod N, I1 is (I + 1) mod N,
    nth0(I0, Ks, X0-V0), nth0(I1, Ks, X1-V1),
    ( X0 < X -> A = X0 ; A is X0 - P ), ( X1 > X -> B = X1 ; B is X1 + P ),
    abs(V0 + (V1 - V0) * (X - A) / (B - A) - V) =< Tol, !,
    nth0(I, Ks, _, Ks1).
pl_drop(Ks, _, _, Ks).

%% sinusoidal(t, P, Phase) = 0.5 + 0.5 cos(2 pi (t / P - Phase)), so that
%% every analysis sees a plain cosine (harmonic mode recognizes it).
texpr_desugar(X, X) :- var(X), !.
texpr_desugar(sinusoidal(X, P, Ph), 0.5 + 0.5 * cos(W * X - Ph1)) :- !,
    ( X == '$t', number(P), P > 0, number(Ph) -> true ; rd_error(unsupported_time_expression, sinusoidal(X, P, Ph)) ),
    W is 2 * pi / P, Ph1 is 2 * pi * Ph.
texpr_desugar(X, X) :- atomic(X), !.
texpr_desugar(periodic(X, P, Ks), periodic(X, P, Ks)) :- !.
texpr_desugar(T, T1) :- T =.. [F|As], maplist(texpr_desugar, As, Bs), T1 =.. [F|Bs].

%% Declared basis functions (time_basis/3): a rate holds '$basis'(Name)
%% symbols, which must occur linearly: in sums, differences and negation,
%% and multiplied or divided only by factors free of basis symbols and of
%% the time. expand_basis/3 substitutes their definitions.
has_basis(E) :- sub_term(X, E), nonvar(X), X = '$basis'(_), !.

basis_linear(E) :- \+ has_basis(E), !.
basis_linear('$basis'(_)) :- !.
basis_linear(A+B) :- !, basis_linear(A), basis_linear(B).
basis_linear(A-B) :- !, basis_linear(A), basis_linear(B).
basis_linear(-A) :- !, basis_linear(A).
basis_linear(A*B) :- !,
    (   \+ has_basis(A), \+ has_t(A) -> basis_linear(B)
    ;   \+ has_basis(B), \+ has_t(B), basis_linear(A) ).
basis_linear(A/B) :- \+ has_basis(B), \+ has_t(B), basis_linear(A).

expand_basis(X, _, X) :- var(X), !.
expand_basis('$basis'(N), Defs, E) :- !,
    ( memberchk(N-E, Defs) -> true ; rd_error(unknown_time_basis, N) ).
expand_basis(X, _, X) :- atomic(X), !.
expand_basis(T, Defs, T1) :- T =.. [F|As], maplist({Defs}/[A, B]>>expand_basis(A, Defs, B), As, Bs), T1 =.. [F|Bs].

%% Linear decomposition over basis functions: E = sum of Coef * Phi, where
%% Phi is the atom one or a maximal subterm containing '$t' that is not a
%% sum, difference, negation, or a product or quotient with a time-free
%% factor (e.g. max(0, 1 - 2 * acos(cos(...)) / pi), exp(- $t), sin(W $t)).
%% Basis terms are compared syntactically after constant folding, so equal
%% functions written differently count as different terms: that costs speed,
%% never correctness. Equal terms are merged and zero coefficients dropped.
%% The decomposition is checked numerically at a few times.
texpr_basis(E, Terms) :-
    \+ has_in(E),
    bas(E, Ts0), merge_terms(Ts0, Terms),
    forall(member(T, [0.0, 0.37, 1.9, 7.3, 41.0]),
           ( texpr_eval(E, T, V),
             foldl({T}/[C-P, A0, A1]>>( P == one -> A1 is A0 + C ; texpr_eval(P, T, F), A1 is A0 + C*F ), Terms, 0.0, V1),
             abs(V - V1) =< 1e-9 * max(1.0, abs(V)) )).

bas(E, [C-one]) :- \+ has_t(E), !, texpr_eval(E, 0, C).
bas(A+B, Ts) :- !, bas(A, T1), bas(B, T2), append(T1, T2, Ts).
bas(A-B, Ts) :- !, bas(A, T1), bas(B, T2), bscale(T2, -1, T3), append(T1, T3, Ts).
bas(-A, Ts) :- !, bas(A, T1), bscale(T1, -1, Ts).
bas(A*B, Ts) :- \+ has_t(B), !, bas(A, T1), texpr_eval(B, 0, K), bscale(T1, K, Ts).
bas(A*B, Ts) :- \+ has_t(A), !, bas(B, T1), texpr_eval(A, 0, K), bscale(T1, K, Ts).
bas(A/B, Ts) :- \+ has_t(B), !, texpr_eval(B, 0, K), K =\= 0, bas(A, T1), K1 is 1/K, bscale(T1, K1, Ts).
bas(E, [1.0-E1]) :- fold_consts(E, E1).

bscale(Ts, K, Ts1) :- maplist({K}/[C-P, C1-P]>>(C1 is C*K), Ts, Ts1).

% time-free subterms become floats (so 2*pi and 6.283185307179586 agree)
fold_consts(periodic(X, P, Ks), periodic(X, P, Ks)) :- !.
fold_consts(E, V) :- \+ has_t(E), !, texpr_eval(E, 0, V).
fold_consts(E, E1) :- compound(E), !, E =.. [F|As], maplist(fold_consts, As, Bs), E1 =.. [F|Bs].
fold_consts(E, E).

merge_terms(Ts0, Ts) :-
    findall(P, member(_-P, Ts0), Ps0), list_to_set(Ps0, Ps),
    findall(C-P, ( member(P, Ps),
                   foldl({P}/[C0-P0, A0, A1]>>( P0 == P -> A1 is A0 + C0 ; A1 = A0 ), Ts0, 0.0, C),
                   C =\= 0 ), Ts).

%% Harmonic rates: E = A + B sin(W t) + C cos(W t) with one angular frequency
%% W > 0. Recognized through sums, differences, negation, multiplication and
%% division by time-free factors, and sin/cos of W t + phase (the phase is
%% folded into B and C). Fails for anything else (the rate is then thinned).
texpr_harmonic(E, W, A, B, C) :-
    \+ has_in(E),
    lin(E, Ts),
    findall(W0, ( member(k(K0, W0, _), Ts), K0 \== one ), Ws0), sort(Ws0, Ws),
    (   Ws = [] -> fail
    ;   Ws = [W1|Rest], forall(member(W2, Rest), abs(W2 - W1) =< 1e-12 * W1), W = W1 ),
    sum_kind(Ts, one, A), sum_kind(Ts, s, B), sum_kind(Ts, c, C).

%% Several frequencies: E = A + sum_m (B_m sin(m W0 t) + C_m cos(m W0 t)).
texpr_freqs(E, Ws) :- \+ has_in(E), lin(E, Ts), findall(W, member(k(s,W,_), Ts) ; member(k(c,W,_), Ts), Ws0), sort(Ws0, Ws).

texpr_trig(E, W0, K, [A|BCs]) :-
    \+ has_in(E),
    lin(E, Ts), sum_kind(Ts, one, A0), A is float(A0),
    forall(( member(k(Kd,W,_), Ts), Kd \== one ),
           ( M is round(W / W0), M >= 1, M =< K, abs(W - M*W0) =< 1e-9 * W )),
    findall([B, C], ( between(1, K, M),
                      harm_sum(Ts, s, W0, M, B), harm_sum(Ts, c, W0, M, C) ), BCss),
    append(BCss, BCs).
harm_sum(Ts, Kd, W0, M, S) :-
    foldl({Kd, W0, M}/[k(K1,W,X), S0, S1]>>( K1 == Kd, round(W / W0) =:= M -> S1 is S0 + X ; S1 = S0 ), Ts, 0.0, S).

sum_kind(Ts, K, S) :- foldl([k(K1,_,X),S0,S1]>>( K1 == K -> S1 is S0 + X ; S1 = S0 ), Ts, 0.0, S).

% lin(E, Terms): Terms are k(one, 0, X), k(s, W, X) or k(c, W, X).
lin(E, [k(one, 0, V)]) :- \+ has_t(E), !, texpr_eval(E, 0, V).
lin(A+B, Ts) :- !, lin(A, T1), lin(B, T2), append(T1, T2, Ts).
lin(A-B, Ts) :- !, lin(A, T1), lin(B, T2), scale(T2, -1, T3), append(T1, T3, Ts).
lin(-A, Ts) :- !, lin(A, T1), scale(T1, -1, Ts).
lin(A*B, Ts) :- \+ has_t(B), !, lin(A, T1), texpr_eval(B, 0, K), scale(T1, K, Ts).
lin(A*B, Ts) :- \+ has_t(A), !, lin(B, T1), texpr_eval(A, 0, K), scale(T1, K, Ts).
lin(A/B, Ts) :- \+ has_t(B), !, lin(A, T1), texpr_eval(B, 0, K), K =\= 0, K1 is 1/K, scale(T1, K1, Ts).
lin(sin(X), Ts) :- !, angle(X, W, P), Cp is cos(P), Sp is sin(P),
    ( W > 0 -> Ts = [k(s, W, Cp), k(c, W, Sp)] ; W1 is -W, Ts = [k(s, W1, -Cp), k(c, W1, Sp)] ).
lin(cos(X), Ts) :- angle(X, W, P), Cp is cos(P), Sp is sin(P),
    ( W > 0 -> Ts = [k(c, W, Cp), k(s, W, -Sp)] ; W1 is -W, Ts = [k(c, W1, Cp), k(s, W1, Sp)] ).

% X is W t + P: checked at three times
angle(X, W, P) :- has_t(X),
    texpr_eval(X, 0, P), texpr_eval(X, 1, X1), W is X1 - P, W =\= 0,
    texpr_eval(X, 2.5, X2), abs(X2 - (P + 2.5*W)) =< 1e-12 * max(1, abs(X2)),
    texpr_eval(X, 7.0, X3), abs(X3 - (P + 7.0*W)) =< 1e-12 * max(1, abs(X3)).

scale(Ts, K, Ts1) :- maplist({K}/[k(Kd,W,X), k(Kd,W,Y)]>>(Y is X*K), Ts, Ts1).
has_t(E) :- sub_term(X, E), X == '$t', !.
has_t(E) :- has_in(E).

% Key and idle indicators ('$key'(K), '$idle', set by the game layer
% between ticks) are piecewise constant in time, so a rate that reads one is
% exact under thinning; the exact time modes decline it.
has_in(E) :- sub_term(X, E), ( X == '$idle' ; compound(X), X = '$key'(_) ), !.

iv(X, X, X) :- number(X), !.
iv('$t', 0.0, inf) :- !.
iv('$in'(_), 0.0, 1.0) :- !.
iv('$key'(_), 0.0, 1.0) :- !.
iv('$idle', 0.0, 1.0) :- !.
iv(pi, P, P) :- !, P is pi.
iv(-A, L, H) :- !, iv(A, L0, H0), neg(H0, L), neg(L0, H).
iv(A+B, L, H) :- !, iv(A, L1, H1), iv(B, L2, H2), add(L1, L2, L), add(H1, H2, H).
iv(A-B, L, H) :- !, iv(A+(-B), L, H).
iv(A*B, L, H) :- !, iv(A, L1, H1), iv(B, L2, H2),
    mul(L1, L2, P1), mul(L1, H2, P2), mul(H1, L2, P3), mul(H1, H2, P4),
    min_l([P1, P2, P3, P4], L), max_l([P1, P2, P3, P4], H).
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
iv(acos(cos(_)), 0.0, P) :- !, P is pi.
iv(periodic(_, _, Ks), L, H) :- !, findall(V, member(_-V, Ks), Vs), min_list(Vs, L0), max_list(Vs, H0), L is float(L0), H is float(H0).
iv(sin(_), -1.0, 1.0) :- !.
iv(cos(_), -1.0, 1.0) :- !.
iv(exp(A), L, H) :- !, iv(A, L0, H0), ex(L0, L), ex(H0, H).

pow_iv(_, 0, 1.0, 1.0) :- !.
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

%% Key values. Under the latest-held-key semantics (the default; spec
%% section H) the key state of a cell is one value L: no cursor (0), a
%% cursor with no key (1), or key k of rd_key_names latest (k + 2). Each
%% indicator is a function of L: idle is [L = 0], key(K) is [L = K]. A rate
%% that reads indicators is then one rate per value of L, and its bound is
%% taken per value (texpr_key_ub/3). With keys(independent) every key is an
%% indicator of its own and there is one key value (NV = 1).
has_indicator(E) :- sub_term(X, E), ( X == '$idle' ; compound(X), X = '$key'(_) ), !.

key_value_count(NV) :-
    (   nb_current(rd_keys_mode, latest), nb_current(rd_indicators, true), nb_current(rd_key_names, Ks)
    ->  length(Ks, NK), NV is NK + 2
    ;   NV = 1 ).

key_value_inds(V, ['$idle'-I|KPs]) :-
    nb_getval(rd_key_names, Ks),
    ( V =:= 0 -> I = 1 ; I = 0 ),
    findall('$key'(K)-G, ( nth0(J, Ks, K), ( V =:= J + 2 -> G = 1 ; G = 0 ) ), KPs).

texpr_at_key(E, V, E1) :- key_value_inds(V, Ps), at_key(E, Ps, E1).
at_key('$idle', Ps, G) :- !, memberchk('$idle'-G, Ps).
at_key('$key'(K), Ps, G) :- !, ( memberchk('$key'(K)-G, Ps) -> true ; G = 0 ).
at_key(X, _, X) :- \+ compound(X), !.
at_key(E, Ps, E1) :- E =.. [F|As], at_keys(As, Ps, Bs), E1 =.. [F|Bs].
at_keys([], _, []).
at_keys([A|As], Ps, [B|Bs]) :- at_key(A, Ps, B), at_keys(As, Ps, Bs).

% (memoized: the per-value bounds of a compile's rate expressions are asked
% for by every bound below; texpr_key_reset/0 at the start of a compile)
:- dynamic key_ub_memo/3.
texpr_key_ub(E, V, U) :-
    variant_sha1(E, H),
    (   key_ub_memo(H, V, U0) -> U = U0
    ;   texpr_at_key(E, V, E1), texpr_bounds(E1, _, Hi),
        ( Hi == inf -> U0 = inf ; U0 is float(max(0, Hi)) ),
        assertz(key_ub_memo(H, V, U0)), U = U0 ).
:- public texpr_key_reset/0.
texpr_key_reset :- retractall(key_ub_memo(_, _, _)).

%% Evaluation at time T (reference semantics and the Prolog IR interpreter).
texpr_eval(E0, T, V) :- texpr_desugar(E0, E), subst(E, T, E1), inputs_now(E1, E2), V0 is E2, V is float(V0).

inputs_now('$idle', 1.0) :- !.                   % (the reference's site holds no cursor:
inputs_now('$key'(_), 0.0) :- !.                 %  idle, and no key)
inputs_now(X, X) :- \+ compound(X), !.
inputs_now(E, E1) :- E =.. [F|As], maplist(inputs_now, As, Bs), E1 =.. [F|Bs].

subst('$t', T, T) :- !.
subst(periodic(A, P, Ks), T, V) :- !, subst(A, T, A1), X is A1, periodic_knots(P, Ks, P1-Ks1), periodic_value(X, P1, Ks1, V).
subst(X, _, X) :- atomic(X), !.
subst(E, T, E1) :- E =.. [F|As], maplist([A,B]>>subst(A, T, B), As, Bs), E1 =.. [F|Bs].

%% WebAssembly code for E with t in local TL; sin, cos and exp are calls to
%% kernel functions (rd_codegen: 20 exp, 21 sin, 22 cos).
texpr_wasm(X, _, [f64_const(V)]) :- number(X), !, V is float(X).
texpr_wasm('$t', TL, [local_get(TL)]) :- !.
% key and idle indicators: the source site's mask (global 37) in the
% indicator array, whose address is at the slot rd_codegen allocates: bit 0 a
% cursor is there, bit k + 1 key k held, bit k + 16 key k tapped and latched
% (latest-held-key semantics: bits 1 to 15 hold the latest key L alone, so
% key K is its bit k + 1; bits 16 to 30 hold the key that becomes latest
% once the latches are released, bit 31 says latches are pending)
texpr_wasm('$key'(K), _, Is) :- nb_current(rd_keys_mode, latest), !,
    nb_getval(rd_key_names, Ks), nth0(I, Ks, K), H is I + 1, kappa_mask(M),
    append([M, [i32_const(H), i32_shr_u, i32_const(1), i32_and, f64_convert_i32_u]], Is).
texpr_wasm('$key'(K), _, Is) :- !,
    nb_getval(rd_key_names, Ks), nth0(I, Ks, K), H is I + 1, L is I + 16, kappa_mask(M),
    append([M, [i32_const(H), i32_shr_u], M, [i32_const(L), i32_shr_u, i32_or, i32_const(1), i32_and, f64_convert_i32_u]], Is).
texpr_wasm('$idle', _, Is) :- !,
    kappa_mask(M), append([[f64_const(1.0)], M, [i32_const(1), i32_and, f64_convert_i32_u, f64_sub]], Is).
texpr_wasm(pi, _, [f64_const(P)]) :- !, P is pi.
texpr_wasm(-A, TL, Is) :- !, texpr_wasm(A, TL, IA), append(IA, [f64_neg], Is).
% acos(cos(y)) = |y - 2 pi nearest(y / 2 pi)|
texpr_wasm(acos(cos(A)), TL, Is) :- !, texpr_wasm(A, TL, IA), P is 2*pi, IP is 1/(2*pi),
    append([IA, IA, [f64_const(IP), f64_mul, f64_nearest, f64_const(P), f64_mul, f64_sub, f64_abs]], Is).
% periodic: x = t mod P, then the segment containing x, by selects (no branches)
texpr_wasm(periodic(A, P0, Ks0), TL, Is) :- !,
    periodic_knots(P0, Ks0, P-Ks), texpr_wasm(A, TL, IA), IP is 1 / P,
    append([IA, IA, [f64_const(IP), f64_mul, f64_floor, f64_const(P), f64_mul, f64_sub]], XC),
    last(Ks, XL-VL), Ks = [XF-VF|_],
    seg_code(XC, XL - P, VL, XF, VF, Wrap),
    append(Ks, [XW-VF], KsW), XW is XF + P,
    length(Ks, NK), NK1 is NK - 1, numlist(0, NK1, Idx),
    foldl({XC}/[I, C0, C1]>>( nth0(I, KsW, Xa-Va), I1 is I + 1, nth0(I1, KsW, Xb-Vb),
                              seg_code(XC, Xa, Va, Xb, Vb, Seg),
                              append([Seg, C0, XC, [f64_const(Xa), f64_ge, select]], C1) ),
          Idx, Wrap, Is).
texpr_wasm(A**N, TL, Is) :- !, pow_code(A, N, TL, Is).
texpr_wasm(A^N, TL, Is) :- !, pow_code(A, N, TL, Is).
texpr_wasm(E, TL, Is) :- E =.. [F, A, B], bin(F, Op), !,
    texpr_wasm(A, TL, IA), texpr_wasm(B, TL, IB), append([IA, IB, [Op]], Is).
texpr_wasm(E, TL, Is) :- E =.. [F, A], un(F, Code), !,
    texpr_wasm(A, TL, IA), append(IA, Code, Is).

seg_code(XC, Xa0, Va, Xb, Vb, Is) :-
    Xa is float(Xa0), ( Xb =:= Xa -> S = 0.0 ; S is (Vb - Va) / (Xb - Xa) ), V0 is float(Va),
    append([[f64_const(V0)], XC, [f64_const(Xa), f64_sub, f64_const(S), f64_mul, f64_add]], Is).

bin(+, f64_add). bin(-, f64_sub). bin(*, f64_mul). bin(/, f64_div). bin(min, f64_min). bin(max, f64_max).
un(abs, [f64_abs]). un(sqrt, [f64_sqrt]). un(exp, [call(20)]). un(sin, [call(21)]). un(cos, [call(22)]).

pow_code(_, 0, _, [f64_const(1.0)]) :- !.
pow_code(A, N, TL, Is) :-
    texpr_wasm(A, TL, IA), N1 is N - 1,
    findall(I, ( between(1, N1, _), member(I, IA) ), Rep0),
    findall(f64_mul, between(1, N1, _), Muls),
    append([IA, Rep0, Muls], Is).

% the indicator mask of the source site (global 37), as an i32
kappa_mask([i32_const(S), i32_load(0), global_get(37), i32_const(2), i32_shl, i32_add, i32_load(0)]) :-
    nb_getval(rd_kappa_slot, S).
