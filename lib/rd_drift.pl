:- module(rd_drift, [ compile_drift/4,     % +Model, +CT, +Keys, -Json (null: no mover moves in free space)
                      drift_key/4          % +Model, +CT, +Keys, -Key (what the table reads, hashed)
                    ]).

/** <module> Static drift: where a mover goes in open space.

A view's camera follows a character, and a character that moves along a
straight line its steps only approximate (a Bresenham program, a heading
held on a beat) is followed more smoothly along the line itself than from
cell to cell (viewer/viewer.mjs, "the camera"). This module predicts that
line from the model, for every state of every mover, before the first step.

Movers. A pair reaction moves its initiator when the target's new state
has the initiator's functor and the initiator's own new state does not
(pj(...) + X => Y + pj(...)), or when the reaction swaps (the cursor and
clock go with the cells). The initiator patterns of the move clauses (each
r/6 clause in every direction) are merged by least general generalization
when they unify or have the same shape (functor, and the functor of each
compound argument); each merged pattern is a group (pj(_, go, _, _, _);
hd(_, go, ...) and hd(_, veer(_), ...) are two). A state that matches no
group (a stalled projectile) is outside the table.

Free space. Every neighbor holds one state F: the atomic legal state
(floor, empty) that lets the most groups move. A state's transitions are
the moves and in-place changes its pair reactions give against F in each
direction, and its site reactions (tally/2 counting F), each with its
rate as an expression over the key indicators. An in-place change of
functor is left out (a snake's head with open floor where its body should
be would become a lone head), and so is any transition to a state outside
the table (a projectile falling to the floor, a death): the line is the
one the mover follows while it lasts.

Scenarios. Rates are evaluated with no key held and with each key alone
held (latest-held-key semantics: key(K, G) gives G = 1 for that key only);
idle/1 is 0, since the camera follows cursors; time is 0.

Base states. Each group's base state is a character's starting state
(character/2) that fits and moves, else the candidate that moves in the
most scenarios with the fewest transitions (its first legal completion and
those with one variable set to each value of its domain, then improved a
variable at a time). A group with no moving candidate moves only by its
neighbors (a rider in a pipe, a snake's tail) and is left out.

Motion fields. Of a group's variables, the motion fields are the least
set M such that varying a variable outside M (the others fixed, the state
legal) never changes the state's signature: per scenario, the jump
probabilities (to 0.001) to each (direction or none, the next state's group
and motion fields), leaving out in-place changes that keep the motion
fields. A state with no such transition in a scenario matches any
signature there, so a variable that only stops a mover (a rope held) or
scales its speed is not one. The set is found by a fixpoint over a few
contexts (the base, and the base with each motion field varied), on
domains read from the cell type (at most 32 values each, spread evenly);
whole states are never enumerated. A group whose motion fields have more
than 1,024 combinations keeps those with the fewest values that fit, the
others taken from the base (Pipeline's runner keeps its hit points,
facing and impulse, not its hands).

Chains. Over motion keys (a group and its motion fields' values) each
scenario gives a Markov chain: from a key, the moves (a direction and the
next key) and in-place changes, at the rates of a representative state (the
first state seen with that key, filled from the base). A key whose chain is
deterministic from it (one transition at each step) follows a path into a
cycle or to an end: its line is the drift v (the sum of the cycle's steps
over its P moves) and the offset c from the cell to the line when the
mover has just arrived, the mean of p_m - v m over the cycle's moves (p_m
the position before move m), carried back along the path by
c_prev = c_next + step - v (unchanged by an in-place change). A path that
ends does the same over the moves it has left. Elsewhere the chain is
stochastic and a key's entry is the expected displacement over a horizon
of 0.4 time units, from du/dt = mu + Q u, u(0) = 0, by 64 steps of RK4
(only + - * /, so the result is the same in every Prolog build), with a
declared clock's mean added to each state's holding time. A key whose
chain reads no key indicator has the same entries in every scenario.

Json: _{ horizon, scenarios, entries, rows, table, kinds }. table is a
keyed table (lib/rd_keyed.pl) over the groups' motion fields whose values
are row indices (null: no entry); rows[i][s] is an index into entries for
scenario s (scenarios[0] = "none", then the keys that change some row), or
null; an entry is _{v: [vq, vr], c: [cq, cr], steps: [D...]} (a line: drift
per move, offset on arrival, the next period's move directions) or
_{e: [eq, er]} (the expected displacement over the horizon), lattice
offsets in the world's coordinates. kinds lists each group: its pattern,
its motion fields, the fields cut to fit, and whether it moves in free
space (free) or only by its neighbors (neighbors).
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_keyed).
:- use_module(rd_clock, [ref_clock/3]).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).
:- use_module(library(assoc)).

:- dynamic d_trans/3, d_rep/2, d_res/3, d_motion/2, d_cut/2, d_keyless/2, d_group/2, d_jumps/2, d_clock/2, d_out/3.

drift_horizon(0.4).
% (RDC_DRIFT_TRACE set: progress on stderr)
trace_drift(F, As) :- ( getenv('RDC_DRIFT_TRACE', _) -> statistics(cputime, T), format(user_error, "drift ~2f: ", [T]), format(user_error, F, As), nl(user_error) ; true ).
dom_cap(32).
max_keys(1024).

compile_drift(Model, CT, Keys, Json) :-
    catch(drift(Model, CT, Keys, Json), E,
          ( format(user_error, "warning: no drift table (~q)~n", [E]), Json = null )),
    cleanup.

cleanup :- retractall(d_trans(_, _, _)), retractall(d_rep(_, _)), retractall(d_res(_, _, _)), retractall(d_motion(_, _)), retractall(d_cut(_, _)), retractall(d_keyless(_, _)),
    retractall(d_group(_, _)), retractall(d_jumps(_, _)), retractall(d_clock(_, _)), retractall(d_out(_, _, _)).

drift(Model, CT, Keys, Json) :-
    cleanup,
    model_module(Model, M),
    model_world(Model, world(_, Deg, Offs, _)),
    Deg1 is Deg - 1,
    findall(D-RCs, ( between(0, Deg1, D), model_direction(Model, D, MD), model_rclauses(MD, RCs) ), DirRCs),
    % (an r/6 clause once per direction, its patterns merged across them)
    findall(RC, ( member(_-RCs, DirRCs), member(RC, RCs) ), All),
    move_patterns(All, Pats),
    length(All, NA), length(Pats, NP), trace_drift("~w clauses, ~w groups", [NA, NP]),
    (   Pats == [] -> Json = null
    ;   model_site_clauses(Model, SCs0),
        index_clauses(DirRCs, DirIdx), index_sites(SCs0, SCs),
        Ctx0 = ctx(Model, M, CT, Deg, Offs, DirIdx, SCs, _Floor, Keys, _Groups),
        maplist(group_info(Ctx0), Pats, Groups0),
        forall(member(g(GP, _, GDs, _, _, _), Groups0), ( maplist(length, GDs, GLs), trace_drift("group ~q: domains ~w", [GP, GLs]) )),
        choose_floor(Ctx0, Groups0, Floor, Groups1),
        forall(member(g(GP, _, _, _, _, GB), Groups1), trace_drift("base ~q: ~q", [GP, GB])),
        Ctx = ctx(Model, M, CT, Deg, Offs, DirIdx, SCs, Floor, Keys, Groups1),
        (   \+ ( member(G, Groups1), G = g(_, _, _, _, _, B), B \== none ) -> Json = null
        ;   motion_fixpoint(Ctx),
            forall(d_motion(MI, MKs), trace_drift("motion ~w: ~w", [MI, MKs])),
            drift_json(Ctx, Json), trace_drift("table done", []) ) ).

%% ---------------------------------------------------------------------------
%% Movers and groups

% the initiator patterns of the move clauses, merged while two unify
move_patterns(RCs, Pats) :-
    findall(A-AN, ( member(rc(_, H, Body, _, Names), RCs), copy_term(H-Body-Names, r(A, _, C, D, _)-B1-N1),
                    nonvar(A), nonvar(D), moves(A, C, D, B1), copy_term(A-N1, AN) ), Ps0),
    foldl(add_pattern, Ps0, [], Pats0), reverse(Pats0, Pats).
moves(A, C, D, Body) :-
    (   functor(A, F, N), functor(D, F, N), \+ ( nonvar(C), functor(C, F, N) ) -> true
    ;   has_swap(Body) ).
has_swap(B) :- sub_term(X, B), ( X == swap ; X == '$rd_swap' ), !.

% (two patterns merge when they unify, or have the same shape: the same
% functor, and the same functor in each argument that is compound)
add_pattern(P-Ns, Ps0, Ps) :-
    (   select(Q-Qn, Ps0, Rest), ( \+ \+ Q = P ; shape(Q, Sh), shape(P, Sh) )
    ->  lgg(Q, P, G), add_pattern(G-Qn, Rest, Ps)
    ;   Ps = [P-Ns|Ps0] ).

shape(P, F/N-As) :- functor(P, F, N), P =.. [_|Xs], maplist([X, A]>>( compound(X) -> functor(X, A0, A1), A = A0/A1 ; A = (-) ), Xs, As).

lgg(A, B, G) :- lgg(A, B, G, [], _).
lgg(A, B, G, M0, M) :-
    (   atomic(A), A == B -> G = A, M = M0
    ;   compound(A), compound(B), A =.. [F|As], B =.. [F|Bs], same_length(As, Bs)
    ->  foldl([X, Y, Z, S0, S1]>>lgg(X, Y, Z, S0, S1), As, Bs, Gs, M0, M), G =.. [F|Gs]
    ;   member(p(A1, B1, V), M0), A1 == A, B1 == B -> G = V, M = M0
    ;   M = [p(A, B, G)|M0] ).

% g(Pattern, Vars, Doms, Names, Index, Base): a group's variables, their
% domains and names (from the first clause with a name at that place), and
% a moving base state (none until chosen)
group_info(ctx(_, _, CT, _, _, _, _, _, _, _), P-(A1-Names), g(P, Vs, Doms, VNs, _, none)) :-
    term_variables(P, Vs),
    maplist(var_domain(CT, P), Vs, Doms),
    maplist(var_name(P, A1, Names), Vs, VNs).
% (the name of the variable at the same place in the first clause's pattern)
var_name(P, A1, Names, V, N) :-
    (   path_of(V, P, Path), at_path(A1, Path, X), var(X), member(N0 = V0, Names), V0 == X -> N = N0 ; N = '_' ).
path_of(V, T, []) :- V == T, !.
path_of(V, T, [I|Is]) :- compound(T), arg(I, T, A), path_of(V, A, Is), !.
at_path(T, [], T).
at_path(T, [I|Is], X) :- compound(T), arg(I, T, A), at_path(A, Is, X).

% the values a variable of a pattern takes in the cell type (fields filled
% only where they hold the variable), at most dom_cap, spread evenly; the
% enumeration stops after 5,000 answers (a slot of a bag whose slots form
% one joint field repeats each value for every filling of the others)
var_domain(ct(_, _, Alts), P, V, Dom) :-
    var_values(Alts, P, V, 5000, Xs, _),
    sort(Xs, S), dom_cap(Cap), spread(S, Cap, Dom).
% (how many values: at least 1,000,000 when the enumeration is cut short)
var_domain_size(ct(_, _, Alts), P, V, N) :-
    var_values(Alts, P, V, 20000, Xs, Cut),
    ( Cut == true -> N = 1000000 ; sort(Xs, S), length(S, N) ).
var_values(Alts, P, V, Cap, Xs, Cut) :-
    findall(X, limit(Cap, ( member(Alt, Alts), alt_holes_copy(Alt, Sk, Fs), copy_term(P-V, P1-V1), P1 = Sk,
                            fill_fields(Fs, V1), X = V1 )), Xs0),
    length(Xs0, L), ( L >= Cap -> Cut = true ; Cut = false ),
    include(ground, Xs0, Xs).
fill_fields([], _).
% (V: the variable's value so far, its holes those still open)
fill_fields([fld(FHs, _, FT)|Fs], V) :-
    term_variables(V, Hs),
    (   \+ ( term_variables(FHs, FVs), member(H, FVs), member(H1, Hs), H1 == H ) -> true
    ;   FHs = [T], nonvar(T), FT = sub(ct(_, _, Alts2))
    ->  % (a field the pattern gives a shape: down into the sub-type's
        % alternative of that shape, not every value of the field)
        member(Alt2, Alts2), alt_holes_copy(Alt2, Sk2, Fs2), T = Sk2, fill_fields(Fs2, V)
    ;   field_value_member(FT, FHs, _) ),
    fill_fields(Fs, V).
spread(S, Cap, Out) :-
    length(S, L),
    (   L =< Cap -> Out = S
    ;   L1 is L - 1, C1 is Cap - 1,
        findall(X, ( between(0, C1, I), J is round(I * L1 / C1), nth0(J, S, X) ), Out0), list_to_set(Out0, Out) ).

% Free space: the atomic legal state that gives the most groups a moving
% base; each group's base, or none (it moves only by its neighbors)
choose_floor(Ctx, Groups0, Floor, Groups) :-
    Ctx = ctx(_, M, ct(_, _, Alts), _, _, _, _, _, _, _),
    findall(F, ( member(alt(F, [], _), Alts), atom(F), legal_state(M, F) ), Fs0),
    ( Fs0 == [] -> rd_error(no_free_state, 'no atomic state to stand for open space') ; true ),
    findall(N-I-F-Gs, ( nth0(I, Fs0, F), I < 8, numbered_groups(Groups0, 0, GN),
                        maplist(base_for(Ctx, F, GN), GN, Gs),
                        aggregate_all(count, ( member(g(_, _, _, _, _, B), Gs), B \== none ), N) ), Cands),
    findall(K-I-F-Gs, ( member(N-I-F-Gs, Cands), K is -N ), Ks), msort(Ks, [_-_-Floor-Groups|_]).
numbered_groups([], _, []).
numbered_groups([g(P, Vs, Ds, Ns, _, B)|T], I, [g(P, Vs, Ds, Ns, I, B)|T2]) :- I1 is I + 1, numbered_groups(T, I1, T2).

base_for(ctx(Mo, M, CT, Deg, Offs, DRs, SCs, _, Keys, _), F, Gs, G, g(P, Vs, Ds, Ns, I, Base)) :-
    G = g(P, Vs, Ds, Ns, I, _),
    Ctx = ctx(Mo, M, CT, Deg, Offs, DRs, SCs, F, Keys, Gs),
    % (the simplest: of the candidates that move, one that moves in the
    % most scenarios with the fewest transitions, so a runner standing
    % calm rather than shoved, burning or holding a rope)
    % (a character's starting state, where one fits and moves)
    (   G = g(P, _, _, _, _, _), Mo = model(Mod, _, _, _, _),
        catch(findall(C, ( current_predicate(Mod:character/2), Mod:character(_, C), ground(C), subsumes_term(P, C), legal_state(Mod, C) ), Chs), _, Chs = []),
        member(C, Chs), has_move(Ctx, C)
    ->  Base = C
    ;   base_simplest(Ctx, G, Base) ).
base_simplest(Ctx, G, Base) :-
    findall(N-J-S, ( limit(512, candidate(Ctx, G, S)), has_move(Ctx, S), simplicity(Ctx, S, N), J = 0 ), Cs),
    (   Cs == [] -> Base = none
    ;   foldl([N-J-S, N0-S0, N1-S1]>>( N < N0 -> N1 = N, S1 = S ; N1 = N0, S1 = S0 ), Cs, inf-none, N2-B0),
        simplest(Ctx, G, 8, N2-B0, Base) ).
% (then one variable at a time while that makes it simpler)
simplest(Ctx, G, Left, N0-S0, S) :-
    G = g(_, _, Ds, _, _, _),
    (   Left > 0, nth0(K, Ds, Dom), member(X, Dom), with_var(Ctx, G, S0, K, X, S1),
        has_move(Ctx, S1), simplicity(Ctx, S1, N1), N1 < N0
    ->  L1 is Left - 1, simplest(Ctx, G, L1, N1-S1, S)
    ;   S = S0 ).
% (moving in the most scenarios first, then the fewest transitions)
simplicity(Ctx, S, N) :-
    trans(Ctx, S, Ts), scenarios(Ctx, Scs),
    aggregate_all(count, ( member(Sc, Scs), \+ \+ ( member(t(D, _, R), Ts), D \== none, rate_in(R, Sc, V), V > 0 ) ), NS),
    aggregate_all(count, ( member(Sc, Scs), member(t(_, _, R), Ts), rate_in(R, Sc, V), V > 0 ), NT),
    N is (100 - NS) * 100000 + NT.
% a group's candidate states: its first legal completion, then those with
% one variable set to each value of its domain
candidate(Ctx, g(P, Vs, Ds, _, _, _), S) :-
    (   complete(Ctx, P, Vs, Ds, [], S)
    ;   nth0(K, Vs, _), nth0(K, Ds, Dom), member(X, Dom), complete(Ctx, P, Vs, Ds, [K-X], S) ).

% a legal ground instance of pattern P with the variables at the given
% places bound, the others filled from preferred values then their domains
complete(ctx(_, M, _, _, _, _, _, _, _, _), P, Vs, Ds, Fixed, S) :-
    copy_term(P-Vs, S-Ws),
    maplist({Ws}/[K-X]>>nth0(K, Ws, X), Fixed),
    legal_state(M, S),
    once(fill(M, S, Ws, Ds)).
fill(M, S, [], []) :- ground(S), legal_state(M, S).
fill(M, S, [W|Ws], [D|Ds]) :-
    ( nonvar(W) -> true ; member(W, D), legal_state(M, S) ),
    fill(M, S, Ws, Ds).

% a state with one variable of its group set to X (legal), or fails
with_var(ctx(_, M, _, _, _, _, _, _, _, _), g(P, Vs, _, _, _, _), S, K, X, S2) :-
    copy_term(P-Vs, P1-Vs1), P1 = S,
    copy_term(P-Vs, S2-Vs2),
    set_var(Vs1, Vs2, 0, K, X),
    ground(S2), S2 \== S, legal_state(M, S2).
set_var([], [], _, _, _).
set_var([A|As], [B|Bs], J0, K, X) :- ( J0 =:= K -> B = X ; B = A ), J1 is J0 + 1, set_var(As, Bs, J1, K, X).

%% ---------------------------------------------------------------------------
%% Transitions against free space

% t(Dir, Next, Rate): a move in direction Dir into the neighbor (Next the
% mover's new state there), or an in-place change (Dir = none); Rate an
% expression over the key indicators; distinct answers of a clause are one
% event each, as in lib/rd_ref.pl
trans(Ctx, S, Ts) :-
    arg(8, Ctx, F),
    (   d_trans(F, S, Ts0) -> Ts = Ts0
    ;   trans_(Ctx, S, Ts0), assertz(d_trans(F, S, Ts0)), Ts = Ts0 ).
trans_(ctx(Model, M, _, Deg, _, DRs, SCs0, F, _, _), S, Ts) :-
    functor(S, Fn, Ar),
    lookup(Fn/Ar, SCs0, SCs),
    findall(T, ( member(D-Idx, DRs), lookup(Fn/Ar, Idx, RCs),
                 member(rc(I, H, Body, _, _), RCs), \+ \+ arg(1, H, S),
                 clause_answers(Model, M, H, Body, I, S, F, Os),
                 member(o(C, E, R, Sw), Os), pair_outcome(S, F, D, C, E, R, Sw, T) ), Ps),
    findall(t(none, C, R), ( member(sc(r(A0, C0, R0), B0, _), SCs), \+ \+ A0 = S,
                             site_answers(Model, M, Deg, F, A0-C0-R0-B0, S, Os), member(o(C, R), Os), C \== S, functor(C, Fn, Ar) ), Ss),
    append(Ps, Ss, Ts).

% the clauses by the functor of their initiator (those with a variable
% there under every functor, and under '$any')
index_clauses(DirRCs, DirIdx) :-
    maplist([D-RCs, D-Idx]>>( findall(K-RC, ( member(RC, RCs), RC = rc(_, H, _, _, _), arg(1, H, A), nonvar(A), functor(A, F, N), K = F/N ), Ps0),
                              findall(RC, ( member(RC, RCs), RC = rc(_, H, _, _, _), arg(1, H, A), var(A) ), Any),
                              keyed_lists(Ps0, Any, Idx) ), DirRCs, DirIdx).
index_sites(SCs, Idx) :-
    findall(K-SC, ( member(SC, SCs), SC = sc(r(A, _, _), _, _), nonvar(A), functor(A, F, N), K = F/N ), Ps0),
    findall(SC, ( member(SC, SCs), SC = sc(r(A, _, _), _, _), var(A) ), Any),
    keyed_lists(Ps0, Any, Idx).
keyed_lists(Ps0, Any, Idx) :-
    findall(K, member(K-_, Ps0), Ks0), sort(Ks0, Ks),
    findall(K-L, ( member(K, Ks), findall(X, ( member(K1-X, Ps0), K1 == K ), L0), append(L0, Any, L) ), Ps),
    list_to_assoc(['$any'-Any|Ps], Idx).
lookup(K, Idx, L) :- ( get_assoc(K, Idx, L0) -> L = L0 ; get_assoc('$any', Idx, L) ).

clause_answers(Model, M, H, Body, I, S, F, Os) :-
    copy_term(H-Body, r(A, B, C, D, R)-B0),
    (   A = S, B = F
    ->  bind_time(B0, B1),
        catch(findall(o(C, D, R, Sw)-G, ( call_with_inference_limit(with_effects(M:B1, G), 5_000_000, _),
                                          ( memberchk(swap, G) -> Sw = true ; Sw = false ) ), Raw), _, Raw = []),
        _ = Model, _ = I,
        findall(O, ( member(O-_, Raw), O = o(C1, D1, R1, _), ground(C1-D1-R1) ), Os0), sort(Os0, Os)
    ;   Os = [] ).
pair_outcome(S, F, D, C, E, R, Sw, T) :-
    \+ ( C == S, E == F ),
    functor(S, Fn, N),
    (   ( functor(E, Fn, N), \+ functor(C, Fn, N) ; Sw == true ) -> T = t(D, E, R)
    ;   C \== S, functor(C, Fn, N) -> T = t(none, C, R) ).

% site reactions: tally/2 counts F on every neighbor (a first pass finds
% the patterns the body tallies)
site_answers(Model, M, Deg, F, A0-C0-R0-B0, S, Os) :-
    copy_term(A0-C0-R0-B0, S-C-R-B1), bind_time(B1, B2), _ = Model,
    nb_setval('$rd_tally_seen', []),
    catch(forall(( b_setval('$rd_tally', tally([], [], [])), call_with_inference_limit(with_effects(M:B2, _), 5_000_000, _) ), true), _, true),
    nb_getval('$rd_tally_seen', Seen0), list_to_set(Seen0, Pats),
    maplist([P, N]>>( \+ \+ P = F -> N = Deg ; N = 0 ), Pats, Ns),
    copy_term(A0-C0-R0-B0, S-C2-R2-B3), bind_time(B3, B4),
    catch(findall(o(C2, R2), ( b_setval('$rd_tally', tally(Pats, Ns, [])),
                               call_with_inference_limit(with_effects(M:B4, _), 5_000_000, _), ground(C2-R2) ), Os0), _, Os0 = []),
    _ = C, _ = R, sort(Os0, Os).

bind_time(V, V) :- var(V), !.
bind_time((A, B), (A1, B1)) :- !, bind_time(A, A1), bind_time(B, B1).
bind_time(time(T), T = 0.0) :- !.
bind_time(G, G).

% a rate under a scenario: none, or a key held alone
rate_in(R, Sc, V) :-
    subst_ind(R, Sc, R1),
    ( catch(V0 is R1, _, fail), number(V0), V0 > 0 -> V is float(V0) ; V = 0.0 ).
subst_ind(X, _, X) :- number(X), !.
subst_ind('$idle', _, 0) :- !.
subst_ind('$t', _, 0.0) :- !.
subst_ind('$key'(K), Sc, V) :- !, ( Sc == K -> V = 1 ; V = 0 ).
subst_ind('$basis'(_), _, 0) :- !.
subst_ind(X, _, X) :- atomic(X), !.
subst_ind(T, Sc, T1) :- T =.. [F|As], subst_inds(As, Sc, Bs), T1 =.. [F|Bs].
subst_inds([], _, []).
subst_inds([A|As], Sc, [B|Bs]) :- subst_ind(A, Sc, B), subst_inds(As, Sc, Bs).

scenarios(ctx(_, _, _, _, _, _, _, _, Keys, _), [none|Keys]).

has_move(Ctx, S) :-
    trans(Ctx, S, Ts), scenarios(Ctx, Scs),
    member(t(D, _, R), Ts), D \== none, member(Sc, Scs), rate_in(R, Sc, V), V > 0, !.

%% ---------------------------------------------------------------------------
%% Motion fields

% the motion key of a state: k(Group, Values of its motion fields), or out
% (a ground state's group and its variables' values are kept, d_group/2:
% the motion fields change as they are found, the group does not)
key_of(Ctx, S, Key) :-
    (   ground(S)
    ->  (   d_group(S, G0) -> G = G0
        ;   state_group(Ctx, S, G), assertz(d_group(S, G)) )
    ;   state_group(Ctx, S, G) ),
    (   G = I-VT
    ->  ( d_motion(I, Ks) -> true ; Ks = [] ),
        motion_values(Ks, VT, Xs), Key = k(I, Xs)
    ;   Key = out ).
state_group(Ctx, S, G) :-
    Ctx = ctx(_, _, _, _, _, _, _, _, _, Gs),
    (   member(g(P, Vs, _, _, I, B), Gs), B \== none, copy_term(P-Vs, P1-Vs1), P1 = S
    ->  VT =.. [v|Vs1], G = I-VT
    ;   G = out ).
motion_values([], _, []).
motion_values([K|Ks], VT, [X|Xs]) :- K1 is K + 1, arg(K1, VT, X), motion_values(Ks, VT, Xs).

% a state's signature: per scenario, inert (no transition that moves or
% changes the key) or the sorted jump probabilities
% (each scenario's transitions at a positive rate, as D-N-V, are kept for
% a ground state, d_jumps/2: the signatures are found again as the motion
% fields grow, and only the keys change)
signature(Ctx, S, Sig) :-
    key_of(Ctx, S, K0), state_jumps(Ctx, S, SJs),
    findall(X, ( member(Js, SJs), sc_jumps(Ctx, K0, Js, X) ), Sig).
state_jumps(Ctx, S, SJs) :-
    (   ground(S), d_jumps(S, SJs0) -> SJs = SJs0
    ;   trans(Ctx, S, Ts), scenarios(Ctx, Scs),
        findall(Js, ( member(Sc, Scs), findall(j(D, N, V), ( member(t(D, N, R), Ts), rate_in(R, Sc, V), V > 0 ), Js) ), SJs),
        ( ground(S) -> assertz(d_jumps(S, SJs)) ; true ) ).
sc_jumps(Ctx, K0, Js, X) :-
    findall((D-K)-V, ( member(j(D, N, V), Js), key_of(Ctx, N, K), K \== out, \+ ( D == none, K == K0 ) ), Ps0),
    (   Ps0 == [] -> X = inert
    ;   keysort(Ps0, Ps1), group_pairs_by_key(Ps1, Gr), group_sums(Gr, Sums), sum_from(Sums, 0.0, Tot),
        jump_probs(Gr, Sums, Tot, X) ).
% (plain loops: a lambda is copied at each call, and these run for every
% signature)
group_sums([], []).
group_sums([_-Vs|Gr], [Sv|Svs]) :- sum_list(Vs, Sv), group_sums(Gr, Svs).
sum_from([], T, T).
sum_from([Sv|Svs], T0, T) :- T1 is T0 + Sv, sum_from(Svs, T1, T).
jump_probs([], [], _, []).
jump_probs([DK-_|Gr], [Sv|Svs], Tot, [DK-P|X]) :- P is round(Sv / Tot * 1000), jump_probs(Gr, Svs, Tot, X).
sigs_differ([X|A], [Y|B]) :- ( X \== inert, Y \== inert, X \== Y -> true ; sigs_differ(A, B) ).

motion_fixpoint(Ctx) :-
    Ctx = ctx(_, _, _, _, _, _, _, _, _, Gs),
    forall(member(g(_, _, _, _, I, _), Gs), assertz(d_motion(I, []))),
    motion_round(Ctx).
motion_round(Ctx) :-
    Ctx = ctx(_, _, _, _, _, _, _, _, _, Gs),
    (   member(G, Gs), G = g(_, Vs, _, _, I, B), B \== none, d_motion(I, Ks),
        nth0(K, Vs, _), \+ memberchk(K, Ks), motion_var(Ctx, G, Ks, K)
    ->  retract(d_motion(I, _)), msort([K|Ks], Ks1), assertz(d_motion(I, Ks1)), trace_drift("group ~w: motion ~w", [I, Ks1]), motion_round(Ctx)
    ;   true ).
% does varying variable K change a signature, in some context?
motion_var(Ctx, G, Ks, K) :-
    G = g(_, _, Ds, _, _, B),
    findall(C, ( C = B ; member(K1, Ks), nth0(K1, Ds, D1), member(X1, D1), with_var(Ctx, G, B, K1, X1, C) ), Cs),
    nth0(K, Ds, Dom),
    member(C, Cs),
    findall(S-Sig, ( ( S = C ; member(X, Dom), with_var(Ctx, G, C, K, X, S) ), signature(Ctx, S, Sig) ), Sigs),
    select(SA-A, Sigs, Rest), member(SB-Bs, Rest), sigs_differ(A, Bs), !,
    trace_drift("  ~q: ~q~n  ~q: ~q", [SA, A, SB, Bs]).

%% ---------------------------------------------------------------------------
%% Chains

% out(Sc, Key): the transitions of a key in scenario Sc, aggregated:
% [j(Dir, NextKey, Rate)], Rate > 0, leaving out in-place changes that keep
% the key
key_rep(Ctx, Key, S) :-
    (   d_rep(Key, S0) -> S = S0
    ;   Key = out -> fail
    ;   rd_error(drift_unknown_key, Key) ), _ = Ctx.
note_rep(Key, S) :- ( Key == out -> true ; d_rep(Key, _) -> true ; assertz(d_rep(Key, S)) ).
% (kept, d_out/3: out/4 is read only once the motion fields are final, by
% the paths, the reachable sets and the chains, each many times)
out(Ctx, Sc, Key, Js) :-
    (   Key == out -> Js = []
    ;   d_out(Sc, Key, Js0) -> Js = Js0
    ;   out_(Ctx, Sc, Key, Js0), assertz(d_out(Sc, Key, Js0)), Js = Js0 ).
out_(Ctx, Sc, Key, Js) :-
    (   key_rep(Ctx, Key, S), trans(Ctx, S, Ts),
        findall((D-K)-V, ( member(t(D, N, R), Ts), rate_in(R, Sc, V), V > 0, key_of(Ctx, N, K), K \== out, note_rep(K, N),
                           \+ ( D == none, K == Key ) ), Ps0),
        keysort(Ps0, Ps1), group_pairs_by_key(Ps1, Gr),
        findall(j(D, K, V), ( member((D-K)-Vs, Gr), sum_list(Vs, V) ), Js) ).

% the entry of a key in a scenario: a line, an expected displacement, or null
result(Ctx, Sc, Key, E) :-
    (   d_res(Sc, Key, E0) -> E = E0
    ;   result_(Ctx, Sc, Key, E0), ( d_res(Sc, Key, _) -> true ; assertz(d_res(Sc, Key, E0)) ), E = E0 ).
result_(Ctx, Sc, Key, E) :-
    Sc \== none, keyless(Ctx, Key), !,
    result(Ctx, none, Key, E).
result_(Ctx, Sc, Key, E) :-
    path(Ctx, Sc, Key, [], 0, Path, End),
    (   End = branch -> lookahead(Ctx, Sc, Key, E)
    ;   line(Ctx, Path, End, E) ).

% no key changes a rate anywhere the chain from Key goes (with no key
% held, a superset of the keys reached with one held): its entries are
% the same in every scenario
keyless(Ctx, Key) :-
    (   d_keyless(Key, B) -> B == true
    ;   ( reach(Ctx, none, [Key], [], Ks), \+ ( member(K, Ks), K \== out, key_rep(Ctx, K, S), trans(Ctx, S, Ts),
                                              member(t(_, _, R), Ts), sub_term(X, R), compound(X), X = '$key'(_) ) -> B = true ; B = false ),
        assertz(d_keyless(Key, B)), B == true ).

% the deterministic path from a key: [Key-Dir-Next], ending in
% cycle(Key) (Next repeats a key on the path), stop, or branch
path(Ctx, Sc, Key, Seen, N, Path, End) :-
    out(Ctx, Sc, Key, Js),
    (   Js == [] -> Path = [], End = stop
    ;   Js = [j(D, K2, _)], N < 4096
    ->  Path = [Key-D-K2|Rest],
        (   ( K2 == Key ; memberchk(K2, Seen) ) -> Rest = [], End = cycle(K2)
        ;   N1 is N + 1, path(Ctx, Sc, K2, [Key|Seen], N1, Rest, End) )
    ;   Path = [], End = branch ).

line(Ctx, Path, End, E) :-
    Ctx = ctx(_, _, _, _, Offs, _, _, _, _, _),
    (   End = cycle(K0)
    ->  once(append(Pre, [K0-D0-N0|Cyc0], Path)), Cyc = [K0-D0-N0|Cyc0]
    ;   Pre = [], Cyc = Path ),
    include([_-D-_]>>(D \== none), Cyc, Moves), length(Moves, P),
    (   P =:= 0 -> E = null
    ;   foldl([_-D-_, X0-Y0, X1-Y1]>>( nth0(D, Offs, d(DX, DY)), X1 is X0 + DX, Y1 is Y0 + DY ), Moves, 0-0, SX-SY),
        VX is SX / P, VY is SY / P,
        % c at the cycle's first key (or the path's start): the mean of
        % p_m - v m over its moves
        foldl([_-D-_, s(PX, PY, M, AX, AY), s(PX1, PY1, M1, AX1, AY1)]>>(
                  nth0(D, Offs, d(DX, DY)), AX1 is AX + PX - VX * M, AY1 is AY + PY - VY * M,
                  PX1 is PX + DX, PY1 is PY + DY, M1 is M + 1 ), Moves, s(0, 0, 0, 0.0, 0.0), s(_, _, _, CAX, CAY)),
        CX0 is CAX / P, CY0 is CAY / P,
        % carried back along the path before the cycle
        reverse(Pre, RPre),
        foldl([_-D-_, X0-Y0, X1-Y1]>>( D == none -> X1 = X0, Y1 = Y0
                                       ; nth0(D, Offs, d(DX, DY)), X1 is X0 + DX - VX, Y1 is Y0 + DY - VY ), RPre, CX0-CY0, CX-CY),
        % the next P moves from the start
        include([_-D-_]>>(D \== none), Pre, PreMoves), append(PreMoves, Moves, All0),
        ( End = cycle(_) -> append(All0, Moves, All1) ; All1 = All0 ),
        findall(D, ( nth0(I, All1, _-D-_), I < P, I < 64 ), Steps),
        maplist(r6, [VX, VY, CX, CY], [VX1, VY1, CX1, CY1]),
        E = line([VX1, VY1], [CX1, CY1], Steps) ).

r6(X, Y) :- Y0 is round(X * 1000000) / 1000000, ( Y0 =:= 0 -> Y = 0.0 ; Y is float(Y0) ).

% expected displacement over the horizon, over the keys reachable from Key
lookahead(Ctx, Sc, Key, E) :-
    reach(Ctx, Sc, [Key], [], Ks),
    length(Ks, NK),
    (   NK > 2048 -> E = null
    ;   Ctx = ctx(Model, _, _, _, Offs, _, _, _, _, _),
        list_to_assoc_idx(Ks, Idx),
        findall(I-Row, ( nth0(I, Ks, K), chain_row(Model, Ctx, Sc, Offs, Idx, K, Row) ), Rows0),
        pairs_values(Rows0, Rows),
        drift_horizon(Tau), NSteps = 64, H is Tau / NSteps,
        length(Ks, N), length(U0, N), maplist(=(0.0-0.0), U0),
        rk4(NSteps, H, Rows, U0, U),
        % (each key of them whose own path branches: another may be a line)
        % (Ks and U walked together: nth0/3 on each would be quadratic)
        forall(( nth_pair(Ks, U, K, UX-UY), K \== out, ( K == Key -> true ; path(Ctx, Sc, K, [], 0, _, branch) ) ),
               ( r6(UX, EX), r6(UY, EY),
                 ( d_res(Sc, K, _) -> true ; assertz(d_res(Sc, K, ahead([EX, EY]))) ) )),
        d_res(Sc, Key, E) ).
nth_pair([K|_], [X|_], K, X).
nth_pair([_|Ks], [_|Xs], K, X) :- nth_pair(Ks, Xs, K, X).
reach(_, _, [], Seen, Ks) :- !, reverse(Seen, Ks).
reach(Ctx, Sc, [K|Q], Seen, Ks) :-
    (   memberchk(K, Seen) -> reach(Ctx, Sc, Q, Seen, Ks)
    ;   length(Seen, L), L > 2048 -> reverse([K|Seen], Ks)
    ;   out(Ctx, Sc, K, Js), findall(K2, member(j(_, K2, _), Js), New),
        append(Q, New, Q1), reach(Ctx, Sc, Q1, [K|Seen], Ks) ).
list_to_assoc_idx(Ks, A) :- findall(K-I, nth0(I, Ks, K), Ps), list_to_assoc(Ps, A).

% a key's row of the ODE: mu (its mean velocity) and its jumps to other
% keys, at rates scaled by its holding time (a declared clock's mean m
% added: each rate times 1 / (q m + 1), q its total rate)
chain_row(Model, Ctx, Sc, Offs, Idx, K, row(MX-MY, Jumps)) :-
    out(Ctx, Sc, K, Js),
    js_total(Js, 0.0, Q),
    (   K \== out, key_rep(Ctx, K, S), state_clock_mean(Model, S, Mn), number(Mn), Q > 0
    ->  Scale is 1 / (Q * Mn + 1)
    ;   Scale = 1.0 ),
    js_mean(Js, Offs, Scale, 0.0-0.0, MX-MY),
    findall(J-W, ( member(j(_, K2, V), Js), K2 \== K, get_assoc(K2, Idx, J), W is V * Scale ), Jumps).

% (a state's declared clock mean, or none: kept, d_clock/2)
state_clock_mean(Model, S, Mn) :-
    (   d_clock(S, Mn0) -> true
    ;   ( catch(ref_clock(Model, S, clock(_, Mn1)), _, fail) -> Mn0 = Mn1 ; Mn0 = none ),
        assertz(d_clock(S, Mn0)) ),
    Mn0 \== none, Mn = Mn0.

js_total([], Q, Q).
js_total([j(_, _, V)|Js], A0, Q) :- A1 is A0 + V, js_total(Js, A1, Q).
js_mean([], _, _, M, M).
js_mean([j(D, _, V)|Js], Offs, Scale, X0-Y0, M) :-
    (   D == none -> X1 = X0, Y1 = Y0
    ;   nth0(D, Offs, d(DX, DY)), X1 is X0 + V * Scale * DX, Y1 is Y0 + V * Scale * DY ),
    js_mean(Js, Offs, Scale, X1-Y1, M).

% du/dt = mu + Q u, by RK4
rk4(0, _, _, U, U) :- !.
rk4(N, H, Rows, U0, U) :-
    deriv(Rows, U0, K1),
    axpy(U0, H / 2, K1, U1), deriv(Rows, U1, K2),
    axpy(U0, H / 2, K2, U2), deriv(Rows, U2, K3),
    axpy(U0, H, K3, U3), deriv(Rows, U3, K4),
    H6 is H / 6,
    rk4_sum(U0, K1, K2, K3, K4, H6, UN),
    N1 is N - 1, rk4(N1, H, Rows, UN, U).
rk4_sum([], [], [], [], [], _, []).
rk4_sum([X-Y|U], [A1-B1|K1], [A2-B2|K2], [A3-B3|K3], [A4-B4|K4], H6, [X1-Y1|V]) :-
    X1 is X + H6 * (A1 + 2 * A2 + 2 * A3 + A4), Y1 is Y + H6 * (B1 + 2 * B2 + 2 * B3 + B4),
    rk4_sum(U, K1, K2, K3, K4, H6, V).
axpy(U, A0, K, V) :- A is A0, axpy_(U, K, A, V).
axpy_([], [], _, []).
axpy_([X-Y|U], [P-Q|K], A, [X1-Y1|V]) :- X1 is X + A * P, Y1 is Y + A * Q, axpy_(U, K, A, V).
deriv(Rows, U, Du) :-
    UT =.. [u|U],
    deriv_rows(Rows, 1, UT, Du).
deriv_rows([], _, _, []).
deriv_rows([row(MX-MY, Jumps)|Rows], I, UT, [DX-DY|Du]) :-
    arg(I, UT, UX-UY),
    deriv_jumps(Jumps, UT, UX, UY, MX, MY, DX, DY),
    I1 is I + 1, deriv_rows(Rows, I1, UT, Du).
deriv_jumps([], _, _, _, X, Y, X, Y).
deriv_jumps([J-W|Js], UT, UX, UY, X0, Y0, X, Y) :-
    J1 is J + 1, arg(J1, UT, VX-VY),
    X1 is X0 + W * (VX - UX), Y1 is Y0 + W * (VY - UY),
    deriv_jumps(Js, UT, UX, UY, X1, Y1, X, Y).

%% ---------------------------------------------------------------------------
%% The table

drift_json(Ctx, Json) :-
    Ctx = ctx(Model, _, CT, _, _, _, _, _, Keys, Gs),
    scenarios(Ctx, Scs),
    % (a group with more than max_keys motion keys keeps the motion fields
    % with the fewest values that fit, the others taken from its base
    % state: the runner's impulse, not its hands and hit points)
    forall(( member(g(P, Vs, _, _, I, B), Gs), B \== none ), fit_keys(CT, P, Vs, I)),
    findall(kc(P, Ms), ( member(g(P, Vs, _, _, I, B), Gs), B \== none, d_motion(I, Ks),
                         pick(Ks, Vs, Ms) ), Cls),
    trace_drift("table: ~w kinds", [Cls]),
    keyed_table(Model, CT, Cls, class_entries(Ctx, Scs), T0),
    length(T0.values, NVals), trace_drift("table: ~w classes", [NVals]),
    % the keys that change some entry
    findall(KI, ( nth1(KI, Keys, _), member(Es, T0.values), Es \== null, nth0(KI, Es, E1), nth0(0, Es, E0), E1 \== E0 ), KIs0), sort(KIs0, KIs),
    findall(K, ( member(KI, KIs), nth1(KI, Keys, K) ), UsedKeys),
    Keep = [0|KIs],
    findall(Row, ( member(Es, T0.values), Es \== null, findall(E, ( member(J, Keep), nth0(J, Es, E) ), Row) ), Rows0),
    findall(E, ( member(R, Rows0), member(E, R), E \== null ), Ents0), list_to_set(Ents0, Ents),
    findall(R, ( member(R0, Rows0), maplist({Ents}/[E, X]>>( E == null -> X = null ; once(nth0(X, Ents, E)) ), R0, R) ), RowsI0),
    list_to_set(RowsI0, RowsI),
    maplist({Rows0, RowsI, Ents, Keep}/[Es, X]>>( Es == null -> X = null
              ; findall(E, ( member(J, Keep), nth0(J, Es, E) ), R0), maplist({Ents}/[E, Y]>>( E == null -> Y = null ; once(nth0(Y, Ents, E)) ), R0, R),
                once(nth0(X, RowsI, R)) ), T0.values, Vals),
    _ = Rows0,
    findall(S, ( member(K, UsedKeys), atom_string(K, S) ), KSs),
    findall(_{ pattern: PS, motion: MS, moves: Mv, cut: CS },
            ( member(g(P, Vs, _, Ns, I, B), Gs), pattern_string(P, Vs, Ns, PS),
              ( B == none -> Mv = neighbors, MS = [] ; Mv = free, d_motion(I, Ks), names(Ks, Ns, MS) ),
              ( d_cut(I, Cut) -> names(Cut, Ns, CS) ; CS = [] ) ), Kinds),
    (   \+ ( member(V, Vals), V \== null ) -> Json = null
    ;   drift_horizon(Tau),
        maplist(entry_json, Ents, EntsJ),
        Json = _{ horizon: Tau, scenarios: ["none"|KSs], entries: EntsJ, rows: RowsI, table: T0.put(values, Vals), kinds: Kinds } ).

names(Ks, Ns, MS) :- findall(N, ( member(K, Ks), nth0(K, Ns, N0), name_str(N0, K, N) ), MS).

fit_keys(CT, P, Vs, I) :-
    d_motion(I, Ks),
    findall(NV-K, ( member(K, Ks), nth0(K, Vs, V), var_domain_size(CT, P, V, NV) ), NKs0), msort(NKs0, NKs),
    max_keys(MK),
    foldl([NV-K, A0-P0, A1-P1]>>( P2 is P0 * NV, ( P2 =< MK -> A1 = [K|A0], P1 = P2 ; A1 = A0, P1 = P0 ) ), NKs, []-1, Keep0-_),
    msort(Keep0, Keep),
    (   Keep == Ks -> true
    ;   subtract(Ks, Keep, Cut), assertz(d_cut(I, Cut)), retract(d_motion(I, _)), assertz(d_motion(I, Keep)) ).

pick([], _, []).
pick([K|Ks], Vs, [V|Ms]) :- nth0(K, Vs, V), pick(Ks, Vs, Ms).

% a class's entries, one per scenario, or null
class_entries(Ctx, Scs, S, V) :-
    Ctx = ctx(_, _, _, _, _, _, _, _, _, Gs),
    (   member(g(P, Vs, Ds, _, I, B), Gs), B \== none, d_motion(I, Ks),
        copy_term(S, S1), copy_term(P-Vs, P1-Vs1), P1 = S1,
        forall(member(K, Ks), ( nth0(K, Vs1, X), ground(X) ))
    ->  % (its other fields from the base state where legal)
        copy_term(P-Vs, P2-BVs0), P2 = B,
        findall(K-X, ( member(K, Ks), nth0(K, Vs1, X) ), Fixed),
        prefs(Ds, BVs0, Prefs),
        once(complete(Ctx, P, Vs, Prefs, Fixed, Rep)),
        key_of(Ctx, Rep, Key), note_rep(Key, Rep),
        findall(E, ( member(Sc, Scs), result(Ctx, Sc, Key, E) ), Es),
        ( maplist(==(null), Es) -> V = null ; V = Es )
    ;   V = null ).

prefs([], [], []).
prefs([D|Ds], [BV|BVs], [[BV|D]|Ps]) :- prefs(Ds, BVs, Ps).

entry_json(line(V, C, Steps), _{ v: V, c: C, steps: Steps }).
entry_json(ahead(E), _{ e: E }).

pattern_string(P, Vs, Ns, S) :-
    copy_term(P-Vs, P1-Vs1),
    foldl([V, N, J0, J1]>>( name_str(N, J0, X), atom_string(A, X), V = '$VAR'(A), J1 is J0 + 1 ), Vs1, Ns, 0, _),
    format(string(S), "~W", [P1, [numbervars(true), quoted(true)]]).
name_str('_', K, S) :- !, format(string(S), "_~w", [K]).
name_str(N, _, S) :- atom_string(N, S).

%!  drift_key(+Model, +CT, +Keys, -Key) is det.
%   What the drift table reads, as a hash (the compile cache's key for it,
%   rdc.pl): the move patterns (from every reaction's head), and of the
%   reactions only those whose initiator can be a mover's state (each with
%   the helper clauses its body reaches, rd_unfold reach_hash/3): trans_/3
%   reads a clause only when its initiator matches a state of a group;
%   likewise the site reactions; and cell/1, character/2 and the clock
%   declarations with what they reach, the cell type, the keys and the
%   world. An edit to a reaction no mover initiates keeps the table.
drift_key(Model, CT, Keys, Key) :-
    model_world(Model, world(_, Deg, Offs, _)),
    Deg1 is Deg - 1,
    findall(D-RCs, ( between(0, Deg1, D), model_direction(Model, D, MD), model_rclauses(MD, RCs) ), DirRCs),
    findall(RC, ( member(_-RCs, DirRCs), member(RC, RCs) ), All),
    move_patterns(All, Pats0),
    findall(P, member(P-_, Pats0), Pats),
    findall(D-c(H, B), ( member(D-RCs, DirRCs), member(rc(_, H, B, _, _), RCs),
                         arg(1, H, A), once(( var(A) ; member(P, Pats), \+ \+ A = P )) ), Rs),
    model_site_clauses(Model, SCs),
    findall(c(SH, SB), ( member(sc(SH, SB, _), SCs), arg(1, SH, A),
                         once(( var(A) ; member(P, Pats), \+ \+ A = P )) ), Ss),
    model_hclauses(Model, hclauses(HCs, _)),
    findall(c(H, B), ( member(hc(H, B, _), HCs), functor(H, F, A2), memberchk(F/A2, [cell/1, character/2, clock/2, clock/3]) ), Cs),
    % (the helper clauses all those bodies reach, at once)
    findall(B, ( member(_-c(_, B), Rs) ; member(c(_, B), Ss) ; member(c(_, B), Cs) ), Bs),
    list_conj(Bs, Conj), rd_unfold:reach_hash(Model, Conj, RH),
    copy_term(Pats, PatsC), numbervars(PatsC, 0, _),
    variant_sha1(drift_key(PatsC, Rs, Ss, Cs, RH, CT, Keys, Deg, Offs), Key).
list_conj([], true).
list_conj([B|Bs], (B, C)) :- list_conj(Bs, C).
