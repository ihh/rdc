:- module(rd_clock, [ compile_clocks/3,     % +Model, +CT, -Spec
                      compile_clocks/4,     % +Model, +CT, +Opts, -Spec (force: default clocks)
                      g_grid_e/2,
                      ref_clock/3,          % +Model, +Cell, -clock(Shape, Mean|auto|default)
                      gamma_g_table/3       % +Shape, +N, -Table
                    ]).

/** <module> Per-cell clocks: clock(X, Shape) and clock(X, Shape, Mean).

Without clock/2,3 a model is a continuous-time Markov chain simulated by
uniformization (rd_codegen). A state that has a clock declared holds the
cell back after it enters the state: entering it starts a delay of
Gamma(Shape, Mean/Shape), and only when the delay is over is the cell
armed, after which it acts as the Markov chain does, at its rates, until
its state changes again. For an integer Shape k the delay is a chain of k
hidden stages, each left at rate k/Mean, before the cell's own transitions
compete, so the clocked model is exactly a Markov chain on states with a
stage attached (for other shapes a Coxian chain approximates it), and
removing the clocks removes the delay. A cell's time to its next
transition is the delay plus an exponential wait at its total rate R; for
the cell to keep time with its clock, R should be large against 1/Mean.

The kernel runs this directly (rd_codegen): entering a state (a reaction
changed the cell, as A, as B or as a bond partner, or the board was written)
samples the delay and marks the cell waiting; the event that ends the
delay arms it and schedules its first attempt; an armed cell attempts at
its bound with exponential gaps (thinning, exact for the Markov chain), and
an attempt that changes it starts the next delay. A swap moves the clocks
with the cells: the partner takes its pending time and armed state to the
initiator's site (a fresh delay if its state changed beyond the exchange),
and the mover, the cell that fired, starts a new delay. Larger shapes make the
delays more regular (coefficient of variation 1/sqrt(Shape)); neighbours
changed by the same reaction start their delays together, which gives
local synchrony.

Mean defaults to 1/(deg * M_alt) with clock/2 (auto), where M_alt bounds the
total hazard of any cell in X's top-level alternative. A state with no clock
declared keeps the default class (mean default), which is always armed: the
Markov chain itself (thinned attempts at its bound); kernel switching uses
those for constant-rate models.

Like dir/3, the first answer in clause order wins and the absence of an
answer means the default class (the Markov chain). The compiled form is

    clocks(Alts, Classes, Tables)
      Alts    = [alt(Comps, ClassIds)] per top-level alternative
      Classes = [cl(Shape, Mean | auto | default, AltIndex)]
      Tables  = [Shape-GTable] for each shape other than 1

where GTable samples a unit-mean gamma as g(q), q ~ Exp(1) (see below).
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_analyze).
:- use_module(rd_dir).
:- use_module(rd_texpr, [has_basis/1]).
:- use_module(rd_cache, [cached/3]).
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
                    maplist({Classes,AI}/[Sh-Mn, Id]>>once(nth0(Id, Classes, cl(Sh, Mn, AI))), Vals, Ids),   % (once: no choice point left per key)
                ATs, AltsOut),
        findall(Sh, (member(cl(Sh,_,_), Classes), Sh =\= 1.0), Shs0), sort(Shs0, Shs),
        % (a shape's table depends on the shape alone: kept in the compile cache)
        maplist([Sh, Sh-T]>>cached(gamma_g(Sh), gamma_g_table(Sh, 0, T), T), Shs, Tables),
        Spec = clocks(AltsOut, Classes, Tables) ).

% One clause case: key fields read by the body, shape and mean; rows give
% Shape-Mean pairs (Mean = auto when the clause has arity 2).
clock_case(Model, CT, I, hc(H, Body, Line), cc(I, MA, VA, KCs, Assoc)) :-
    copy_term(H-Body, H1-B1),
    ( H1 = clock(P, Sh) -> Mn = auto ; H1 = clock(P, Sh, Mn) ),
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

% A declared clock's delay may not follow the time of day: scaling a gamma
% delay by a basis function is exact only for clocks much faster than the
% basis cycle. (Rates may: a cell's hazards after its delay are thinned.)
clock_value(Sh, Mn, I, Line, _) :-
    ( has_basis(Sh) ; Mn \== auto, has_basis(Mn) ), !,
    rd_error(clock_depends_on_time_basis, clause(I, Line, shape(Sh), mean(Mn))-'a declared clock''s shape and mean may not read basis/2; put the time dependence in the rates of its reactions').
clock_value(Sh, Mn, I, Line, S-M) :-
    num(Sh, I, Line, S0), S is float(S0),
    ( S > 0, S =< 10000 -> true ; rd_error(clock_shape_out_of_range, clause(I, Line, S)) ),
    (   Mn == auto -> M = auto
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
        ( H1 = clock(C, Sh) -> Mn = auto ; H1 = clock(C, Sh, Mn) ),
        C = Cell, once(Mod:B1)
    ->  S is float(Sh), ( Mn == auto -> M = auto ; M is float(Mn) )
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

% The table is the same on every platform: the solver below uses only +, -,
% *, / and comparisons, which IEEE 754 defines exactly, and its own ln, exp and
% ln Gamma. Each entry solves F(y) = q for y = k g, where F(y) = -ln Q(k, y),
% on the scale u = ln y with a relative tolerance, so that entries at q = 2^-40
% are as accurate as entries at q = 1.
% A table depends only on the shape, and the compiler asks for each one more
% than once (the module's own clocks, then the kernel's), so each is kept
% once built (also across compiles in one session, as in the browser).
:- dynamic g_table_memo/2.
gamma_g_table(K0, _N, Table) :-
    K is float(K0),
    (   g_table_memo(K, Table) -> true
    ;   g_table_solve(K, Table), assertz(g_table_memo(K, Table)) ).
g_table_solve(K, Table) :-
    g_grid_e(E0, E1),
    findall(Q, ( between(E0, E1, E), between(0, 127, J), pow2(E, P2), Q is P2 * (1 + J / 128.0) ), Qs0),
    E2 is E1 + 1, pow2(E2, QEnd), append(Qs0, [QEnd], Qs),
    ln_gamma(K, LG),
    Qs = [Q1|_], ln_d(Q1, LQ1), ln_d(K, LK),
    U0 is (LQ1 + LG + LK) / K,                  % F(y) ~ y^k / Gamma(k+1) near 0
    length(Qs, NQ), nb_setval(rd_g_total, NQ), nb_setval(rd_g_done, 0),
    g_entries(Qs, K, LG, start(U0), Table).

% Each entry starts Newton from the line through the last two solutions in
% ln q (the solution u = ln y is smooth in ln q); the first from the
% small-q approximation, the second from the first solution.
g_entries([], _, _, _, []).
g_entries([Q|Qs], K, LG, Hist, [X|Xs]) :-
    ln_d(Q, LQ),
    (   Hist = start(G) -> Guess = G
    ;   Hist = [_-U1] -> Guess = U1
    ;   Hist = [LQ1-U1, LQ0-U0|_], Guess is U1 + (U1 - U0) * (LQ - LQ1) / (LQ1 - LQ0) ),
    solve_g(K, LG, Q, Guess, U, X),
    nb_getval(rd_g_done, D0), Done is D0 + 1, nb_setval(rd_g_done, Done), nb_getval(rd_g_total, NQ), rd_progress(clocks, Done, NQ),
    ( Hist = start(_) -> Hist1 = [LQ-U] ; Hist = [H1|_], Hist1 = [LQ-U, H1] ),
    g_entries(Qs, K, LG, Hist1, Xs).

% Newton on f(u) = ln F(e^u) - ln q, safeguarded by bisection (f increases).
solve_g(K, LG, Q, Guess, U, X) :-
    ln_d(Q, LQ),
    ln_d(2.0 * (K + 70.0), Hi),
    Start is max(-700.0, min(Hi, Guess)),
    newton(K, LG, LQ, -700.0, Hi, Start, 0, U),
    exp_d(U, Y), X is Y / K.

% Newton stops once its step falls below 1e-8 of u, taking that step: it
% converges quadratically, so the point after such a step is within about
% (1e-8)^2 of the root, below the rounding of f itself (about 1e-13 at
% shape 1000; a test on f alone never passes there, and left Newton
% wandering in the last bits until the bracket closed). The kernel
% interpolates linearly between entries, with errors far above either.
newton(K, LG, LQ, Lo, Hi, U0, It, U) :-
    f_slope(K, LG, LQ, U0, V, Slope),
    (   ( abs(V) < 2.0e-15 ; It >= 100 ; Hi - Lo < 1.0e-14 ) -> U = U0
    ;   ( V > 0 -> Lo1 = Lo, Hi1 = U0 ; Lo1 = U0, Hi1 = Hi ),
        Un is U0 - V / Slope,
        (   Un > Lo1, Un < Hi1, abs(Un - U0) =< 1.0e-8 * max(1.0, abs(U0)) -> U = Un
        ;   ( Un > Lo1, Un < Hi1 -> U1 = Un ; U1 is (Lo1 + Hi1) / 2 ),
            It1 is It + 1,
            newton(K, LG, LQ, Lo1, Hi1, U1, It1, U) ) ).

% f(u), and its slope d ln F / d ln y = y (pdf / Q) / F.
f_slope(K, LG, LQ, U, V, Slope) :-
    exp_d(U, Y),
    neg_ln_q(K, LG, U, Y, F),
    ln_d(F, LF),
    V is LF - LQ,
    exp_d(K*U - Y - LG + F, YH),
    Slope is max(YH / F, 1.0e-3).

% F(y) = -ln Q(a, y): the series for P when y < a + 1 (accurate for tiny P),
% the continued fraction for Q otherwise.
neg_ln_q(A, LG, U, Y, F) :-
    (   Y < A + 1
    ->  gser(A, Y, 1.0, 1.0, S),
        exp_d(A*U - Y - LG, E0),
        P is E0 * S / A,
        ( P < 0.5 -> ln1p_d(-P, L), F is -L ; Q is 1 - P, ln_d(Q, L), F is -L )
    ;   gcf(A, Y, H), ln_d(H, LH),
        F is Y - A*U + LG - LH ).

% sum over n >= 0 of y^n / ((a+1)...(a+n))
gser(A, Y, Term0, Sum0, S) :- gser_sum(A, Y, 1, Term0, Sum0, S).
gser_sum(A, Y, N, Term0, Sum0, S) :-
    Term is Term0 * Y / (A + N),
    Sum is Sum0 + Term,
    (   ( Term =< Sum * 1.0e-17 ; N > 100000 ) -> S = Sum
    ;   N1 is N + 1, gser_sum(A, Y, N1, Term, Sum, S) ).

% Modified Lentz continued fraction: Q(a, y) = e^-y y^a H / Gamma(a).
gcf(A, Y, H) :-
    Tiny = 1.0e-300,
    B0 is Y + 1 - A, C0 is 1/Tiny, D0 is 1/B0,
    lentz(A, 1, B0, C0, D0, D0, Tiny, H).
lentz(A, I, B, C, D, H, Tiny, Hout) :-
    An is -I * (I - A), B1 is B + 2,
    D1a is An*D + B1, ( abs(D1a) < Tiny -> D1b = Tiny ; D1b = D1a ), D1 is 1/D1b,
    C1a is B1 + An/C, ( abs(C1a) < Tiny -> C1 = Tiny ; C1 = C1a ),
    Del is D1*C1, H1 is H*Del,
    (   ( abs(Del - 1) < 1.0e-16 ; I > 100000 ) -> Hout = H1
    ;   I1 is I + 1, lentz(A, I1, B1, C1, D1, H1, Tiny, Hout) ).

%% Elementary functions from IEEE arithmetic alone.

% 2^E as a float, |E| =< 1000
pow2(E, P) :- ( E >= 0 -> P is float(1 << E) ; P is 1.0 / float(1 << (-E)) ).

ln2_hi(6.93147180369123816490e-01).
ln2_lo(1.90821492927058770002e-10).

% ln x = e ln 2 + 2 atanh((m-1)/(m+1)), m in [sqrt(1/2), sqrt 2)
ln_d(X0, L) :-
    X is X0,
    ln_scale(X, 0, M, E),
    S is (M - 1) / (M + 1),
    atanh_series(S, A),
    ln2_hi(Hi), ln2_lo(Lo),
    L is E*Hi + (2*A + E*Lo).

ln_scale(X, E0, M, E) :-
    (   X >= 4294967296.0 -> X1 is X / 4294967296.0, E1 is E0 + 32, ln_scale(X1, E1, M, E)
    ;   X < 2.3283064365386963e-10 -> X1 is X * 4294967296.0, E1 is E0 - 32, ln_scale(X1, E1, M, E)
    ;   X >= 1.4142135623730951 -> X1 is X / 2, E1 is E0 + 1, ln_scale(X1, E1, M, E)
    ;   X < 0.7071067811865476 -> X1 is X * 2, E1 is E0 - 1, ln_scale(X1, E1, M, E)
    ;   M = X, E = E0 ).

% atanh s = s + s^3/3 + ... for |s| =< 0.172 (12 terms reach 2^-60)
atanh_series(S, A) :-
    Z is S*S,
    R is 1/3.0 + Z*(1/5.0 + Z*(1/7.0 + Z*(1/9.0 + Z*(1/11.0 + Z*(1/13.0 + Z*(1/15.0
         + Z*(1/17.0 + Z*(1/19.0 + Z*(1/21.0 + Z*(1/23.0 + Z/25.0)))))))))),
    A is S + S*Z*R.

% ln(1 + z) for |z| =< 1/2: 2 atanh(z / (2 + z)), by the series while it is
% short and through ln otherwise
ln1p_d(Z, L) :-
    S is Z / (2 + Z),
    (   abs(S) =< 0.172 -> atanh_series(S, A), L is 2*A
    ;   ln_d(1 + Z, L) ).

% exp x = 2^n exp r, |r| =< ln2 / 2, by Taylor series to degree 14
exp_d(X0, Y) :-
    X is X0,
    (   X < -700.0 -> Y = 0.0
    ;   X > 700.0 -> Y = 1.0e304
    ;   N is round(X / 0.6931471805599453),
        ln2_hi(Hi), ln2_lo(Lo),
        R is (X - N*Hi) - N*Lo,
        E is 1 + R*(1 + R/2*(1 + R/3*(1 + R/4*(1 + R/5*(1 + R/6*(1 + R/7*(1 + R/8*(1 + R/9
             *(1 + R/10*(1 + R/11*(1 + R/12*(1 + R/13*(1 + R/14))))))))))))),
        pow2(N, P2),
        Y is E * P2 ).

% ln Gamma(x), x > 0: shift above 16, then the Stirling series
ln_gamma(X, L) :- ln_gamma_(X, 0.0, L).
ln_gamma_(X, Acc, L) :-
    (   X < 16.0
    ->  ln_d(X, Lx), Acc1 is Acc + Lx, X1 is X + 1, ln_gamma_(X1, Acc1, L)
    ;   ln_d(X, Lx),
        Z is 1 / (X*X),
        T is (1.0/12 + Z*(-1.0/360 + Z*(1.0/1260 + Z*(-1.0/1680 + Z*(1.0/1188 + Z*(-691.0/360360)))))) / X,
        L is (X - 0.5)*Lx - X + 0.9189385332046727 + T - Acc ).
