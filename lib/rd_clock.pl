:- module(rd_clock, [ compile_clocks/3,     % +Model, +CT, -Spec
                      compile_clocks/4,     % +Model, +CT, +Opts, -Spec (force: default clocks)
                      g_grid_e/2,
                      ref_clock/3,          % +Model, +Cell, -clock(Shape, Mean|default)
                      gamma_g_table/3       % +Shape, +N, -Table
                    ]).

/** <module> Per-cell clocks: clock(X, Shape) and clock(X, Shape, Mean).

Without clock/2,3 a model is a continuous-time Markov chain simulated by
uniformization (rd_codegen). With them, every cell carries its own clock. A
cell in state X waits a Gamma(Shape, Mean/Shape) time, then makes one attempt:
it picks a direction (dir/3), and an outcome of rate r on that bond fires with
probability  r * deg * Mean;  otherwise nothing happens. The cell's clock is
resampled after each of its attempts and whenever it is written by a
reaction (as A or as B).

The long-run frequency of each reaction is therefore  r * deg * p_dir  per
unit time, as in the Markov model, and Shape = 1 gives exactly the Markov
model for any valid Mean. Larger shapes make a cell's attempts more regular
(coefficient of variation 1/sqrt(Shape)); neighbours written by the same
reaction restart together, which gives local synchrony.

Mean defaults to 1/(deg * M_alt), where M_alt bounds the total hazard of any
cell in X's top-level alternative (so attempts are as frequent as the rates
allow). An explicit Mean must satisfy  Mean <= 1/(deg * M_alt)  so that the
firing probabilities are at most 1; the compiler records, per topology,
whether every class satisfies this, and the runtime refuses the others.

Like dir/3, the first answer in clause order wins and the absence of an
answer means clock(X, 1, default). The compiled form is

    clocks(Alts, Classes, Tables)
      Alts    = [alt(Comps, ClassIds)] per top-level alternative
      Classes = [cl(Shape, Mean | default, AltIndex)]
      Tables  = [Shape-GTable] for each shape other than 1

where GTable samples a unit-mean gamma as g(q), q ~ Exp(1) (see below).
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_analyze).
:- use_module(rd_dir).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(assoc)).
:- use_module(library(aggregate)).

clock_clauses(Model, CCs) :-
    model_hclauses(Model, hclauses(HCs, _)),
    findall(hc(H,B,L), ( member(hc(H,B,L), HCs), ( functor(H, clock, 2) ; functor(H, clock, 3) ) ), CCs).

compile_clocks(Model, CT, Spec) :- compile_clocks(Model, CT, [], Spec).

% force(true): a model without clock/2,3 that still needs the clocked kernel
% (it uses time/1) gets the default clock(_, 1) for every state.
compile_clocks(Model, CT, Opts, Spec) :-
    clock_clauses(Model, CCs),
    (   CCs == [], memberchk(force(true), Opts)
    ->  CT = ct(_, _, Alts), length(Alts, NA), NA1 is NA - 1,
        findall(alt([], [AI]), between(0, NA1, AI), AltsOut),
        findall(cl(1.0, default, AI), between(0, NA1, AI), Classes),
        Spec = clocks(AltsOut, Classes, [])
    ;   CCs == [] -> Spec = none
    ;   findall(CC, ( nth1(I, CCs, HC), clock_case(Model, CT, I, HC, CC) ), Cases),
        CT = ct(_, TagW, Alts), length(Alts, NA), NA1 is NA - 1,
        findall(at(AI, Comps, Vals), ( between(0, NA1, AI), alt_values(TagW, AI, Cases, Comps, Vals) ), ATs),
        findall(cl(Sh, Mn, AI), ( member(at(AI, _, Vals), ATs), member(Sh-Mn, Vals) ), Cls0),
        list_to_set(Cls0, Classes),
        maplist({Classes}/[at(AI, Comps, Vals), alt(Comps, Ids)]>>
                    maplist({Classes,AI}/[Sh-Mn, Id]>>nth0(Id, Classes, cl(Sh, Mn, AI)), Vals, Ids),
                ATs, AltsOut),
        findall(Sh, (member(cl(Sh,_,_), Classes), Sh =\= 1.0), Shs0), sort(Shs0, Shs),
        maplist([Sh, Sh-T]>>gamma_g_table(Sh, 0, T), Shs, Tables),
        Spec = clocks(AltsOut, Classes, Tables) ).

% One clause case: key fields read by the body, shape and mean; rows give
% Shape-Mean pairs (Mean = default when the clause has arity 2).
clock_case(Model, CT, I, hc(H, Body, Line), cc(I, MA, VA, KCs, Assoc)) :-
    copy_term(H-Body, H1-B1),
    ( H1 = clock(P, Sh) -> Mn = default ; H1 = clock(P, Sh, Mn) ),
    match(P, CT, 0, a, Tests, Recs),
    foldl([t(_,Mi,Vi), M0-V0, M1-V1]>>(M1 is M0 \/ Mi, V1 is V0 \/ Vi), Tests, 0-0, MA-VA),
    classify(Recs, B1, Sh-Mn, none, none, KeyRecs, _),
    maplist(key_comp, KeyRecs, KCs0), rd_analyze:strides(KCs0, 1, KCs),
    foldl([kc(_,_,_,R,_),S0,S1]>>(S1 is S0*R), KCs, 1, Size),
    ( Size =< 1 << 16 -> true ; rd_error(clock_table_over_budget, clause(I, Line, Size)) ),
    model_module(Model, M),
    run_bounded(Model,
        findall(Key-V, ( enum_keys(KeyRecs, KCs, 0, Key), once(M:B1), clock_value(Sh, Mn, I, Line, V) ), Rows0),
        clock(I)),
    sort(Rows0, Rows), Rows \== [],
    list_to_assoc(Rows, Assoc).

clock_value(Sh, Mn, I, Line, S-M) :-
    num(Sh, I, Line, S0), S is float(S0),
    ( S > 0, S =< 10000 -> true ; rd_error(clock_shape_out_of_range, clause(I, Line, S)) ),
    (   Mn == default -> M = default
    ;   num(Mn, I, Line, M0), M is float(M0),
        ( M > 0, M < inf -> true ; rd_error(clock_mean_not_positive, clause(I, Line, M)) ) ).

num(X, _, _, X) :- number(X), !.
num(X, _, _, V) :- ground(X), catch(V is X, _, fail), !.
num(X, I, Line, _) :- rd_error(clock_parameter_not_numeric, clause(I, Line, X)).

alt_values(TagW, AI, Cases, Comps, Vals) :-
    TM is (1 << TagW) - 1,
    include({TM,AI}/[cc(_,MA,VA,_,_)]>>(MA /\ TM =:= 0 ; VA /\ TM =:= AI), Cases, Cs),
    NotTM is \TM,
    findall(r(O,W,kc(R)), ( member(cc(_,_,_,KCs,_), Cs), member(kc(_,O,W,R,_), KCs) ), R1),
    findall(r(O,W,test), ( member(cc(_,MA,_,_,_), Cs), M1 is MA /\ NotTM, mask_runs(M1, Runs),
                           member(O-W, Runs) ), R2),
    append(R1, R2, Rs),
    coalesce_ranges(Rs, Comps),
    foldl([k(_,_,_,R,_),P0,P1]>>(P1 is P0*R), Comps, 1, Size),
    ( Size =< 1 << 16 -> true ; rd_error(clock_table_over_budget, alternative(AI, Size)) ),
    S1 is Size - 1,
    findall(V, ( between(0, S1, Key), key_word(Comps, Key, 0, A0), A is A0 \/ AI,
                 (   member(cc(_, MA, VA, KCs, Assoc), Cs), A /\ MA =:= VA,
                     case_key(KCs, A, 0, K), get_assoc(K, Assoc, V0)
                 ->  V = V0
                 ;   V = 1.0-default ) ), Vals).

%% Reference: the clock of one ground cell, evaluating clauses in order.
ref_clock(Model, Cell, clock(S, M)) :-
    model_module(Model, Mod),
    clock_clauses(Model, CCs),
    (   member(hc(H, B, _), CCs), copy_term(H-B, H1-B1),
        ( H1 = clock(C, Sh) -> Mn = default ; H1 = clock(C, Sh, Mn) ),
        C = Cell, once(Mod:B1)
    ->  S is float(Sh), ( Mn == default -> M = default ; M is float(Mn) )
    ;   S = 1.0, M = default ).

%% ---------------------------------------------------------------------------
%% Gamma sampling tables.
%
% A unit-mean gamma variate with shape k is X = g(q), q ~ Exp(1), where
% g(q) solves  Q(k, k*g) = exp(-q)  (Q the regularized upper incomplete gamma).
% g grows like q^(1/k) near 0 (steeply for large k) and is nearly linear for
% large q, so it is tabulated on a grid uniform in the bits of q: the points
% q = 2^e (1 + j/128) for e = -40..5 and j = 0..127, plus 2^6 (5,889 entries).
% That spacing is logarithmic across binades and uniform within one, and the
% kernel finds a variate's position from q's exponent and top mantissa bits,
% then interpolates linearly, with no logarithm. Below 2^-40 (probability
% 1e-12) the first entry is used; q never exceeds 38 since U >= 2^-54.

g_grid_e(-40, 5).

gamma_g_table(K, _N, Table) :-
    g_grid_e(E0, E1),
    findall(Q, ( between(E0, E1, E), between(0, 127, J), Q is 2.0**E * (1 + J/128) ), Qs0),
    E2 is E1 + 1, QEnd is 2.0**E2, append(Qs0, [QEnd], Qs),
    foldl({K}/[Q, X0-Acc, X1-[X1|Acc]]>>solve_g(K, Q, X0, X1), Qs, 0.0-[], _-Rev),
    reverse(Rev, Table).

% Newton on h(x) = ln Q(k, kx) + q, safeguarded by bisection; g increases with
% q, so the previous grid point brackets from below.
solve_g(K, Q, Prev, X) :-
    upper_bracket(K, Q, Prev, Hi),
    X0 is (Prev + Hi) / 2,
    newton(K, Q, Prev, Hi, X0, 0, X).

upper_bracket(K, Q, Lo, Hi) :-
    H0 is max(2*Lo, 1.0e-6), bracket_up(K, Q, H0, Hi).
bracket_up(K, Q, H, Hi) :-
    ( h(K, Q, H, V), V < 0 -> Hi = H ; H1 is H*2, bracket_up(K, Q, H1, Hi) ).

newton(K, Q, Lo, Hi, X0, It, X) :-
    h(K, Q, X0, V),
    (   ( abs(V) < 1.0e-13 ; It > 200 ; Hi - Lo < 1.0e-15 * max(1.0, Hi) ) -> X = X0
    ;   ( V > 0 -> Lo1 = X0, Hi1 = Hi ; Lo1 = Lo, Hi1 = X0 ),
        dh(K, Q, X0, D),
        Xn is X0 - V / D,
        ( Xn > Lo1, Xn < Hi1 -> X1 = Xn ; X1 is (Lo1 + Hi1) / 2 ),
        It1 is It + 1,
        newton(K, Q, Lo1, Hi1, X1, It1, X) ).

h(K, Q, X, V) :- Y is K*X, ln_q(K, Y, LQ), V is LQ + Q.
dh(K, _Q, X, D) :-
    Y is K*X, ln_q(K, Y, LQ),
    LF is (K-1)*log(max(Y,1.0e-300)) - Y - lgamma(K),
    D is -K * exp(LF - LQ).

% ln of the regularized upper incomplete gamma Q(a, y).
ln_q(_, Y, 0.0) :- Y =< 0, !.
ln_q(A, Y, L) :-
    (   Y < A + 1
    ->  gser(A, Y, P), Q is 1 - P, ( Q > 0 -> L is log(Q) ; L = -745.0 )
    ;   gcf_ln(A, Y, L) ).

gser(A, Y, P) :-
    gser_sum(A, Y, 1, 1/A, 1/A, S),
    P is S * exp(-Y + A*log(Y) - lgamma(A)).
gser_sum(A, Y, N, Term0, Sum0, S) :-
    Term is Term0 * Y / (A + N),
    Sum is Sum0 + Term,
    (   ( abs(Term) < abs(Sum) * 1.0e-17 ; N > 100000 ) -> S = Sum
    ;   N1 is N + 1, gser_sum(A, Y, N1, Term, Sum, S) ).

% Modified Lentz continued fraction for Q(a,y); returns ln Q.
gcf_ln(A, Y, L) :-
    Tiny = 1.0e-300,
    B0 is Y + 1 - A, C0 is 1/Tiny, D0 is 1/B0, H0 = D0,
    lentz(A, 1, B0, C0, D0, H0, Tiny, H),
    L is -Y + A*log(Y) - lgamma(A) + log(H).
lentz(A, I, B, C, D, H, Tiny, Hout) :-
    An is -I * (I - A), B1 is B + 2,
    D1a is An*D + B1, ( abs(D1a) < Tiny -> D1b = Tiny ; D1b = D1a ), D1 is 1/D1b,
    C1a is B1 + An/C, ( abs(C1a) < Tiny -> C1 = Tiny ; C1 = C1a ),
    Del is D1*C1, H1 is H*Del,
    (   ( abs(Del - 1) < 1.0e-16 ; I > 100000 ) -> Hout = H1
    ;   I1 is I + 1, lentz(A, I1, B1, C1, D1, H1, Tiny, Hout) ).
