:- module(rd_unfold, [ unfold_reactions/5,  % +Model, +Opts, +CT, -RClauses, -Log
                       model_ir/5,          % +Model, +CT, +Opts, -IR, -Log
                       model_context/4,     % +Model, +CT, +Opts, -Hash (what an analysis reads besides its clause)
                       reach_hash/3         % +Model, +Body, -Hash (the helper clauses a body reaches)
                     ]).

/** <module> Cost-driven unfolding of helper predicates into reaction clauses.

A reaction clause that calls a helper on whole sub-terms (e.g. diffuse(S1,S2,..)
on a three-channel signal term) forces every field of those sub-terms into the
table key. Unfolding the helper's clauses into the reaction exposes their head
unifications as patterns, so untouched fields become copy-through.

Unfolding a goal with k matching clauses replaces the reaction clause by k
branch clauses. Within one source clause, outcomes have SET semantics; across
clauses they add. Unfolding into several branches is therefore exact only if no
two branches can yield the same (C,D) for the same (A,B). This is
checked for each pair of branches by compiling their conjunction (inputs and
outputs unified, both bodies) as a clause and requiring it to have no
outcomes. Unfoldings that cannot be proved disjoint within budget are not done.

A goal is unfolded when the estimated table size does not grow (deterministic
unfolding, one branch) or strictly shrinks (several branches). Only
non-recursive helpers are unfolded, to a bounded depth.
*/

:- use_module(rd_load).
:- use_module(rd_analyze).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).
:- use_module(library(assoc)).
:- use_module(library(ugraphs)).
:- use_module(rd_cache).
:- use_module(rd_derived, [derived_reset/0]).
:- use_module(rd_sym).

%!  model_ir(+Model, +CT, +Opts, -IR, -Log)
%   The IR of a model's reaction clauses (unfolded unless unfold(false) is
%   in Opts), or with r/6 of each direction's clauses, merged
%   (rd_analyze, merge_direction_irs/2).
model_ir(M, CT, Opts, IR, Log) :-
    % derived keys (lib/rd_derived.pl) unless --no-derived
    ( memberchk(derived(false), Opts) -> nb_setval(rd_derived, false) ; nb_setval(rd_derived, true) ), derived_reset, rd_analyze:encode_reset, rd_lower:leaf_memo_reset,
    % the code lowering's options (lib/rd_lower.pl), read where a clause is
    % analyzed
    % (and a model's own: compile_option(lower(auto)), say, where the
    % command line does not give that option, so that a model compiles
    % the same in the viewer)
    LFs = [lower, lower_lines, lower_above, max_lower_arms, max_lower_paths],
    findall(O, ( member(O, Opts), functor(O, F, 1), memberchk(F, LFs) ), LOpts0),
    model_module(M, MM),
    findall(O, ( current_predicate(MM:compile_option/1), catch(MM:compile_option(O), _, fail),
                 compound(O), functor(O, F, 1), memberchk(F, LFs), \+ ( member(O1, LOpts0), functor(O1, F, 1) ) ), MOpts),
    append(LOpts0, MOpts, LOpts),
    nb_setval(rd_lower_opts, LOpts),
    (   model_dir_rclauses(M, Rs)
    ->  length(Rs, K), K1 is K - 1, numlist(0, K1, Ds),
        empty_assoc(S0),
        % (rotation sharing, lib/rd_sym.pl: an r/6 clause's analysis for
        % a direction mapped from an earlier direction's where the model
        % is symmetric)
        setup_call_cleanup(sym_begin(M), direction_irs(Ds, M, CT, Opts, K, S0, IRs, Logs), sym_end),
        append(Logs, Log0), list_to_set(Log0, Log),
        merge_direction_irs(IRs, IR)
    ;   clauses_ir(M, CT, Opts, IR, Log) ).

% Each direction's IR, its cases equal to another direction's the same term
% (an r/5 clause's cases recur in every direction: as copies, the eight
% directions of the Moore world held eight of each until they were merged),
% and without the uniformization bound, which only the merged IR's is used
% for. (A loop, not a findall, which would copy them apart again.)
direction_irs([], _, _, _, _, _, [], []).
direction_irs([D|Ds], M, CT, Opts, K, S0, [IRd|IRs], [Logd|Logs]) :-
    rd_progress(reactions, D, K), nb_setval(rd_sym_dir, D),
    % (once: a choice point left here would keep each direction's work alive)
    once(( model_direction(M, D, Md0), prune_direction(Md0, Md),
           clauses_ir(Md, CT, [bound(false)|Opts], ir(CT1, W, Cs0, B, St), Logd) )),
    share_cases(Cs0, S0, S1, Cs), IRd = ir(CT1, W, Cs, B, St), rd_stage(direction(D)),
    direction_irs(Ds, M, CT, Opts, K, S1, IRs, Logs).

% (by clause and line, then ==: cases of one clause are few)
share_cases([], S, S, []).
share_cases([C0|Cs0], S0, S, [C|Cs]) :-
    C0 = case(_, I, L, _, _, _, _, _),
    (   get_assoc(I-L, S0, Bucket)
    ->  ( member(C1, Bucket), C1 == C0 -> C = C1, S1 = S0 ; C = C0, put_assoc(I-L, S0, [C0|Bucket], S1) )
    ;   C = C0, put_assoc(I-L, S0, [C0], S1) ),
    share_cases(Cs0, S1, S, Cs).
% A direction's clauses without those that cannot fire in it: a clause
% one of whose states, with the direction bound (a heading field that
% dir/1 names, say), matches no legal state, or whose body calls a helper
% that fails whatever the inputs (orth(1), once dir(D), orth(D) has bound
% D: a call none of whose variables occurs in the input states or an
% earlier goal), is
% left out before it is unfolded and analyzed. It has no outcomes there, so
% nothing changes but the time: a model on the Moore world whose rules keep
% to the four orthogonal directions pays little for the other four. Each
% test is a bounded search; one that runs out of budget keeps the clause.
prune_direction(model(Mod, RD0, C, Opts, H), model(Mod, RD, C, Opts, H)) :-
    Md = model(Mod, RD0, C, Opts, H),
    model_hclauses(Md, hclauses(HCs, _)),
    hc_index(HCs, Ix),
    include(can_fire(Mod-Ix, HCs), RD0, RD).
can_fire(MI, HCs, rc(_, Head, Body, _, _)) :-
    Head =.. [_, A, B, C, D|_],
    legal_pattern(MI, A), legal_pattern(MI, B), legal_pattern(MI, C), legal_pattern(MI, D),
    conj_list(Body, Gs),
    \+ ( append(Before, [G|_], Gs), nonvar(G), callable(G), functor(G, F, N),
         functor(T, F, N), memberchk(hc(T, _, _), HCs),
         term_variables(G, Vs), term_variables(t(A, B, Before), Seen),
         \+ ( member(V, Vs), member(W, Seen), V == W ),
         \+ bounded_true(MI, G) ).
legal_pattern(MI, X) :- ( var(X) -> true ; bounded_true(MI, '$rd_cell'(X)) ).

% G succeeds, or its search runs out of budget (or fails to run). The
% budget is a count of steps (bt_solve/4), the same in every Prolog build,
% where an inference limit is not: SWI-Prolog 9.0.4 counts between 1.3 and
% 3.5 times as many inferences as the browser's 10.1 for the same legality
% check, and a call stopped at the limit leaves the tables it was filling
% incomplete, so that the next check pays for them again. Under a limit of
% 200,000 inferences the two builds disagreed on whether Pipeline's
% runners can face a diagonal direction, and the native compile unfolded
% 20 clauses the browser's had left out. A search that fails visits every
% branch whatever the order of clauses and answers, so its count, and so
% whether it fits the budget, depends on the model and on the checks made
% before it, which both builds make in the same order; one that succeeds
% keeps the clause either way. (Each result is kept for the model by the
% goal's variant: Pipeline's clauses ask whether a runner can face a
% diagonal direction 44 times in each such direction.)
% (the results are clauses, bt_memo/2, for the model bt_memo_model/1:
% an assoc in a global variable was copied whole at each new entry)
:- dynamic bt_memo/2, bt_memo_model/1.
bounded_true(MI, G) :-
    MI = Mod-_, variant_sha1(G, K),
    (   bt_memo_model(Mod) -> true
    ;   retractall(bt_answers(_, _, _)), retractall(bt_memo(_, _)),
        retractall(bt_memo_model(_)), assertz(bt_memo_model(Mod)) ),
    (   bt_memo(K, R) -> true
    ;   ( catch(\+ \+ bt_solve(MI, G, c(0), 100_000), _, true) -> R = true ; R = false ),
        assertz(bt_memo(K, R)) ),
    R == true.

% The model's clauses by name and arity, cell/1's as '$rd_cell'/1
hc_index(HCs, Ix) :-
    findall(K-hc(H1, B),
            ( member(hc(H, B, _), HCs),
              ( H = cell(X) -> H1 = '$rd_cell'(X) ; H1 = H ),
              functor(H1, F, A), K = F/A ),
            Ps0),
    keysort(Ps0, Ps), group_pairs_by_key(Ps, Gs), list_to_assoc(Gs, Ix).

% A goal of a model body (lib/rd_load.pl, allowed_builtin/1: no cut, no
% call/N) solved depth first through the model's clauses without their
% tables, a step counted in C for each clause entered and each answer
% given, never undone on backtracking; past Max steps it throws. A call to
% a helper finds all of its answers once and keeps them by the call's
% variant (bt_answers/3), as a table would; but the search is counted and
% stops at the budget, where a tabled call on a partly bound term fills
% its table whatever that costs (a bag of five slots in tests/test_scale.mjs
% has 142 million states). '$rd_cell'/1 is searched for its first answer
% only: the states of a pattern can be as many.
:- dynamic bt_answers/3.
bt_solve(_, true, _, _) :- !.
bt_solve(MI, (A, B), C, Max) :- !, bt_solve(MI, A, C, Max), bt_solve(MI, B, C, Max).
bt_solve(MI, (I -> T ; E), C, Max) :- !, ( bt_solve(MI, I, C, Max) -> bt_solve(MI, T, C, Max) ; bt_solve(MI, E, C, Max) ).
bt_solve(MI, (A ; B), C, Max) :- !, ( bt_solve(MI, A, C, Max) ; bt_solve(MI, B, C, Max) ).
bt_solve(MI, (I -> T), C, Max) :- !, ( bt_solve(MI, I, C, Max) -> bt_solve(MI, T, C, Max) ).
bt_solve(MI, \+ G, C, Max) :- !, \+ bt_solve(MI, G, C, Max).
bt_solve(MI, once(G), C, Max) :- !, once(bt_solve(MI, G, C, Max)).
bt_solve(MI, forall(G, A), C, Max) :- !, forall(bt_solve(MI, G, C, Max), bt_solve(MI, A, C, Max)).
bt_solve(MI, findall(T, G, L), C, Max) :- !, findall(T, bt_solve(MI, G, C, Max), L).
bt_solve(MI, aggregate_all(S, G, R), C, Max) :- !, aggregate_all(S, bt_solve(MI, G, C, Max), R).
bt_solve(Mod-Ix, G, C, Max) :-
    functor(G, F, A),
    (   F/A == '$rd_cell'/1
    ->  get_assoc(F/A, Ix, Cls), bt_clause(Mod-Ix, Cls, G, C, Max)
    ;   get_assoc(F/A, Ix, Cls)
    ->  variant_sha1(G, K),
        (   bt_answers(Mod, K, As) -> true
        ;   findall(G, bt_clause(Mod-Ix, Cls, G, C, Max), As), assertz(bt_answers(Mod, K, As)) ),
        member(G, As), bt_step(C, Max)
    ;   Mod:G, bt_step(C, Max) ).
bt_clause(MI, Cls, G, C, Max) :- member(hc(H, B), Cls), copy_term(H-B, G-B1), bt_step(C, Max), bt_solve(MI, B1, C, Max).
bt_step(C, Max) :- arg(1, C, N0), N is N0 + 1, ( N > Max -> throw(rd_search_budget) ; nb_setarg(1, C, N) ).

% Each source clause is unfolded and analyzed on its own, its cases and
% unfolding steps looked up in the compile cache (lib/rd_cache.pl) by a
% hash of what they depend on: the clause (without its number and line,
% which the cached result names relatively), the helper clauses its body
% reaches, and the model's context (the cell type, cell/1, the world, the
% time bases, the options). An r/5 clause is the same in every direction,
% so with r/6 it is analyzed once rather than once per direction; and an
% edit to one rule re-analyzes that rule.
clauses_ir(M, CT, Opts, IR, Log) :-
    analysis_setup(M, Opts, CT1, W),
    model_rclauses(M, RCs),
    model_context(M, CT1, Opts, Ctx),
    raw_context(M, Opts, Ctx0),
    length(RCs, NRC),
    foldl(clause_entry(M, CT, Opts, Ctx-Ctx0, NRC), RCs, 1-[]-[], _-CsRev-LsRev),
    reverse(CsRev, Css), append(Css, Cases0),
    reverse(LsRev, Lss), append(Lss, Log),
    ( memberchk(bound(false), Opts) -> FOpts = [bound(false)] ; FOpts = [] ),
    analysis_finish(FOpts, CT1, W, Cases0, IR).

clause_entry(M, CT, Opts, Ctx-Ctx0, NRC, RC, K-Cs0-Ls0, K1-[Cs|Cs0]-[Ls|Ls0]) :-
    rd_progress(clauses, K, NRC), K1 is K + 1,
    RC = rc(I, H, B, Line, Names),
    reach_hash(M, B, RH),
    RawKey = raw(Ctx0, RH, H, B),
    statistics(cputime, T0),
    (   nb_current(rd_sym_dir, Dir), Dir \== none, sym_r6(I)
    ->  inferences_now(U0),
        cached(clause(Ctx, RH, H, B, Names), sym_or_direct(RawKey, M, CT, Opts, RC, Dir, V0), V0),
        inferences_now(U1), NInf is U1 - U0,
        sym_store(RC, Dir, V0, NInf)
    ;   cached(clause(Ctx, RH, H, B, Names), raw_clause_result(RawKey, M, CT, Opts, RC, V0), V0) ),
    clause_time(T0, Line),
    cache_touch(RawKey),
    restore_result(V0, I, Line, v(Cs, Ls)).

inferences_now(U) :- ( nb_current(rd_inferences, U0) -> U = U0 ; U = 0 ).

% An r/6 clause's result for direction Dir: mapped from an earlier
% direction's (lib/rd_sym.pl), else analyzed. (RDC_SYM=check: both, and
% they must agree.)
sym_or_direct(RawKey, M, CT, Opts, RC, Dir, V0) :-
    (   sym_map(RC, Dir, CT, M, V1)
    ->  (   getenv('RDC_SYM', check)
        ->  raw_clause_result(RawKey, M, CT, Opts, RC, V2),
            (   V1 =@= V2 -> true
            ;   RC = rc(I, _, _, Line, _),
                format(user_error, "%%rdc-sym MISMATCH clause ~w line ~w dir ~w~n", [I, Line, Dir]),
                ( getenv('RDC_SYM_DUMP', F) -> setup_call_cleanup(open(F, write, S), format(S, "~q.~n~q.~n", [V1, V2]), close(S)) ; true ),
                throw(rd(sym_mismatch, clause(I, Line, Dir))) ),
            V0 = V2
        ;   V0 = V1 )
    ;   raw_clause_result(RawKey, M, CT, Opts, RC, V0) ).

% (RDC_CLAUSES=S: each clause whose analysis took S CPU seconds or more,
% on stderr)
clause_time(T0, Line) :-
    (   getenv('RDC_CLAUSES', S0), atom_number(S0, S)
    ->  statistics(cputime, T), D is T - T0,
        ( D >= S -> format(user_error, "%%rdc-clause line ~w ~3f s~n", [Line, D]) ; true )
    ;   true ).

% A clause's analysis with the raw memo (rd_analyze, raw_memo/5): the
% outcomes its tabulations found for each tuple of key values, kept under a
% key without the cell type (RawKey), are read before and written after.
raw_clause_result(_, M, CT, Opts, RC, V0) :-
    \+ cache_enabled, !, clause_result(M, CT, Opts, RC, V0).
raw_clause_result(RawKey, M, CT, Opts, RC, V0) :-
    ( cache_peek(RawKey, Old0, _) -> list_to_assoc(Old0, OldA) ; empty_assoc(OldA) ),
    retractall(rd_analyze:raw_new(_, _)),
    setup_call_cleanup(nb_setval(rd_raw_old, memo(OldA)),
                       clause_result(M, CT, Opts, RC, V0),
                       nb_setval(rd_raw_old, off)),
    findall(TK-Ps, retract(rd_analyze:raw_new(TK, Ps)), New),
    cache_put(RawKey, New, 0).

% the clause's unfolding steps and cases, with its number and line made
% relative: I(Suffix) for an id (the clause's own, '', or a branch's,
% '.3'), and line(_) for its line
clause_result(M, CT, Opts, RC, v(Cs, Ls)) :-
    RC = rc(I, _, _, Line, _),
    (   memberchk(unfold(false), Opts) -> Bs = [RC], Ls0 = []
    ;   opt(Opts, unfold_depth, 4, Depth), unfold_clause(M, [], CT, Depth, RC, Bs, Ls0) ),
    findall(C, ( member(B, Bs), traced_clause(M, [], CT, B, C) ), Cs0),
    maplist(rel_case(I, Line), Cs0, Cs),
    % (in the order unfold_reactions/5 gives them: each clause's steps reversed)
    reverse(Ls0, Ls1), maplist(rel_step(I, Line), Ls1, Ls).

rel_case(I, L, case(N, Id, L1, T, K, R, Cp, Inf), case(N, Rel, LR, T, K, R, Cp, Inf)) :- rel_id(I, Id, Rel), rel_line(L, L1, LR).
rel_step(I, L, unfolded(Id, L1, G, NB, S0, S1), unfolded(Rel, LR, G, NB, S0, S1)) :- rel_id(I, Id, Rel), rel_line(L, L1, LR).
rel_id(I, Id, id(Suf)) :- atom_string(I, IS), atom_string(Id, IdS),
    ( string_concat(IS, Suf0, IdS) -> atom_string(Suf, Suf0) ; throw(error(rd_cache_relative_id(I, Id), _)) ).
rel_line(L, L1, line) :- L1 == L, !.
rel_line(_, L1, abs(L1)).

restore_result(v(Cs0, Ls0), I, L, v(Cs, Ls)) :-
    maplist(abs_case(I, L), Cs0, Cs), maplist(abs_step(I, L), Ls0, Ls).
abs_case(I, L, case(N, Rel, LR, T, K, R, Cp, Inf), case(N, Id, L1, T, K, R, Cp, Inf)) :- abs_id(I, Rel, Id), abs_line(L, LR, L1).
abs_step(I, L, unfolded(Rel, LR, G, NB, S0, S1), unfolded(Id, L1, G, NB, S0, S1)) :- abs_id(I, Rel, Id), abs_line(L, LR, L1).
abs_id(I, id(''), I) :- !.
abs_id(I, id(Suf), Id) :- atom_concat(I, Suf, Id).
abs_line(L, line, L).
abs_line(_, abs(L1), L1).

% what a body's outcomes for given inputs read besides the clause and the
% helpers it reaches (the raw memo's context): the world (offset/2,
% direction/1), the time bases, the bond declarations (carry/2 and
% release/1 read them) and the options; not the cell type or cell/1
raw_context(M, Opts, Ctx0) :-
    model_hclauses(M, hclauses(HCs, _)),
    findall(c(H, B), ( member(hc(H, B, _), HCs), functor(H, F, A), memberchk(F/A, [bond_dir/4, bond_type/2]) ), Bonds),
    ( model_world(M, World) -> true ; World = none ),
    model_time_bases(M, TBs),
    findall(O, ( member(O, Opts), ( O = unfold(_) ; O = derived(_) ; O = lower(_) ; O = lower_lines(_) ; O = lower_above(_) ) ), UOpts0),
    ( nb_current(rd_lower_opts, LO) -> append(UOpts0, LO, UOpts) ; UOpts = UOpts0 ),   % (with a model's compile_option/1)
    variant_sha1(raw_ctx(Bonds, World, TBs, UOpts), Ctx0).

% the model's context: everything an analysis reads besides its clause and
% the helpers it reaches
model_context(M, CT, Opts, Ctx) :-
    model_hclauses(M, hclauses(HCs, _)),
    findall(c(H, B), member(hc(cell(H), B, _), HCs), Cells),
    ( model_world(M, World) -> true ; World = none ),
    model_time_bases(M, TBs),
    ( memberchk(hc(bond_dir(_, _, _, _), _, _), HCs) -> Bonds = true ; Bonds = false ),
    findall(O, ( member(O, Opts), ( O = unfold(_) ; O = derived(_) ; O = lower(_) ; O = lower_lines(_) ; O = lower_above(_) ) ), UOpts0),
    ( nb_current(rd_lower_opts, LO) -> append(UOpts0, LO, UOpts) ; UOpts = UOpts0 ),
    variant_sha1(ctx(CT, Cells, World, TBs, Bonds, UOpts), Ctx).

% A hash of the helper clauses a body reaches (through the predicates it
% calls, and theirs), clause text without lines. The model's call graph
% and each predicate's clause hash are found once per model.
reach_hash(M, Body, RH) :-
    model_module(M, Mod),
    (   nb_current(rd_reach_graph, Mod-G-PH) -> true
    ;   model_hclauses(M, hclauses(HCs, _)),
        findall(F/A, ( member(hc(H, _, _), HCs), functor(H, F, A) ), Ps0), sort(Ps0, Ps),
        findall(P-Q, ( member(hc(H, B, _), HCs), functor(H, F, A), P = F/A,
                       body_call(B, pos, Q, _), memberchk(Q, Ps) ), Es0), sort(Es0, Es),
        vertices_edges_to_ugraph(Ps, Es, G),
        findall(P-Hh, ( member(P, Ps), P = F/A, functor(T, F, A),
                        findall(c(T, B), member(hc(T, B, _), HCs), Cl), variant_sha1(Cl, Hh) ), PH0),
        list_to_assoc(PH0, PH),
        nb_setval(rd_reach_graph, Mod-G-PH) ),
    findall(Q, ( body_call(Body, pos, Q, _), get_assoc(Q, PH, _) ), Qs0), sort(Qs0, Qs),
    reach_closure(Qs, G, [], Reach),
    findall(Hh, ( member(P, Reach), get_assoc(P, PH, Hh) ), Hs),
    variant_sha1(Hs, RH).

reach_closure([], _, Seen, Reach) :- sort(Seen, Reach).
reach_closure([P|Ps], G, Seen, Reach) :-
    (   memberchk(P, Seen) -> reach_closure(Ps, G, Seen, Reach)
    ;   ( memberchk(P-Ns, G) -> true ; Ns = [] ),
        append(Ns, Ps, Ps1), reach_closure(Ps1, G, [P|Seen], Reach) ).

opt(Opts, Name, Default, V) :- Opt =.. [Name, V], ( memberchk(Opt, Opts) -> true ; V = Default ).

unfold_reactions(Model, Opts, CT, Out, Log) :-
    model_rclauses(Model, RCs),
    opt(Opts, unfold_depth, 4, Depth),
    foldl(unfold_top(Model, Opts, CT, Depth), RCs, []-[], OutRev-LogRev),
    reverse(OutRev, Out0), append(Out0, Out),
    reverse(LogRev, Log).

unfold_top(Model, Opts, CT, Depth, RC, Acc0-L0, [Bs|Acc0]-L) :-
    unfold_clause(Model, Opts, CT, Depth, RC, Bs, Steps),
    append(Steps, L0, L).

unfold_clause(Model, Opts, CT, Depth, RC, Out, Log) :-
    (   Depth > 0, best_unfolding(Model, Opts, CT, RC, Goal, Branches, S0, S1)
    ->  RC = rc(I, _, _, Line, _),
        length(Branches, NB),
        Step = unfolded(I, Line, Goal, NB, S0, S1),
        D1 is Depth - 1,
        foldl(unfold_sub(Model, Opts, CT, D1), Branches, []-[], OutRev-LogRev),
        reverse(OutRev, Out0), append(Out0, Out),
        reverse(LogRev, Log0), Log = [Step|Log0]
    ;   Out = [RC], Log = [] ).

unfold_sub(Model, Opts, CT, D, RC, Acc0-L0, [Bs|Acc0]-L) :-
    unfold_clause(Model, Opts, CT, D, RC, Bs, Steps), append(Steps, L0, L).

best_unfolding(Model, Opts, CT, RC, Goal, Branches, S0, S1) :-
    clause_plan_size(Model, CT, RC, S0),
    opt(Opts, max_branches, 16, MaxB),
    % (a candidate is given up as soon as its branches' sizes so far pass
    % what it may total: sizes are never negative, and most candidates fail)
    findall(c(S, Len, G, Bs),
            ( candidate(Model, CT, RC, G, Bs),
              length(Bs, Len), Len =< MaxB,
              ( Len =< 1 -> Cap = le(S0) ; Cap = lt(S0) ),
              branch_sizes(Bs, Model, CT, Cap, 0, S) ),
            Cands0),
    sort(1, @=<, Cands0, Cands),
    member(c(S1, Len1, Goal, Branches), Cands),
    ( Len1 =< 1 -> true ; pairwise_disjoint(Model, Opts, CT, Branches) ),
    !.

% (plain predicates rather than lambdas here: a lambda is copied at each
% call, with the model and the cell type it names, and these run for every
% goal of every clause)
branch_sizes([], _, _, Cap, S, S) :- within_cap(Cap, S).
branch_sizes([B|Bs], Model, CT, Cap, S0, S) :-
    clause_plan_size(Model, CT, B, S1), S2 is S0 + S1, within_cap(Cap, S2),
    branch_sizes(Bs, Model, CT, Cap, S2, S).
within_cap(le(C), S) :- S =< C.
within_cap(lt(C), S) :- S < C.

clauses_of([], _, _, []).
clauses_of([HC|HCs], F, A, Out) :-
    HC = hc(X, _, _),
    ( functor(X, F, A) -> Out = [HC|Out1] ; Out = Out1 ),
    clauses_of(HCs, F, A, Out1).

%% candidate(+Model, +CT, +RC, -GoalDescr, -Branches): a helper's clauses
%% unfolded in place of a call to it
candidate(Model, _, rc(I, H, Body, Line, Names), F/A, Branches) :-
    model_hclauses(Model, hclauses(HCs, Rec)),
    conj_list(Body, Goals),
    nth0(K, Goals, G),
    callable(G), functor(G, F, A),
    \+ memberchk(F/A, Rec),
    clauses_of(HCs, F, A, HCs_F),
    HCs_F \== [],
    findall(rc(Id, H1, Body1, Line, Names1),
            ( nth1(J, HCs_F, hc(HH, HB, _)),
              copy_term(t(H, Goals, Names), t(H1, Goals1, Names1)),
              nth0(K, Goals1, G1),
              copy_term(HH-HB, HH1-HB1),
              G1 = HH1,
              conj_list(HB1, HGoals),
              replace_nth0_list(K, Goals1, HGoals, Goals2),
              list_to_conj(Goals2, Body1),
              format(atom(Id), '~w.~w', [I, J]) ),
            Branches).

%% candidate(+Model, +CT, +RC, -GoalDescr, -Branches): a negated helper,
%% \+ p(Y), Y a whole state of the clause's head (its source or neighbor),
%% p given by facts: one branch per top-level alternative of the cell type
%% that some state matching no fact can take. An alternative no fact matches
%% binds Y to it and drops the test; one a fact covers entirely is left out;
%% one a fact covers in part binds Y and keeps the test. So the neighbor is
%% keyed on the alternatives the test separates, not on every state.
candidate(Model, CT, rc(I, H, Body, Line, Names), not(F/1), Branches) :-
    model_hclauses(Model, hclauses(HCs, Rec)),
    conj_list(Body, Goals),
    nth0(K, Goals, G),
    nonvar(G), G = (ground(P) -> \+ _ ; throw(_)), callable(P), functor(P, F, 1),
    \+ memberchk(F/1, Rec),
    arg(1, P, Y), var(Y), H =.. [r, A, B|_], ( Y == A -> Pos = 1 ; Y == B -> Pos = 2 ),
    findall(T, ( member(hc(PH, PB, _), HCs), functor(PH, F, 1), PB == true, arg(1, PH, T) ), Facts),
    Facts \== [],
    \+ ( member(hc(PH2, PB2, _), HCs), functor(PH2, F, 1), PB2 \== true ),
    CT = ct(_, _, Alts),
    findall(rc(Id, H1, Body1, Line, Names1),
            ( nth1(J, Alts, alt(Sk0, _, _)), copy_term(Sk0, Sk),
              (   \+ ( member(T0, Facts), \+ T0 \= Sk ) -> Keep = false
              ;   member(T1, Facts), copy_term(T1, T2), subsumes_term(T2, Sk) -> fail
              ;   Keep = true ),
              copy_term(t(H, Goals, Names), t(H1, Goals1, Names1)),
              arg(Pos, H1, Sk),
              ( Keep == true -> Goals2 = Goals1 ; replace_nth0_list(K, Goals1, [], Goals2) ),
              list_to_conj(Goals2, Body1),
              format(atom(Id), '~w.n~w', [I, J]) ),
            Branches),
    Branches \== [].

replace_nth0_list(K, L, Xs, L2) :-
    length(Pre, K), append(Pre, [_|Post], L), append([Pre, Xs, Post], L2).

list_to_conj([], true).
list_to_conj([G], G) :- !.
list_to_conj([G|Gs], (G,R)) :- list_to_conj(Gs, R).

conj_list(B, L) :- var(B), !, L = [B].
conj_list(true, []) :- !.
conj_list((A,B), L) :- !, conj_list(A, L1), conj_list(B, L2), append(L1, L2, L).
conj_list(G, [G]).

pairwise_disjoint(Model, Opts, CT, Branches) :-
    forall(( nth1(I, Branches, B1), nth1(J, Branches, B2), I < J ),
           branches_disjoint(Model, Opts, CT, B1, B2)).

branches_disjoint(Model, Opts, CT, rc(I1,H1,Bd1,L,N1), rc(_,H2,Bd2,_,_)) :-
    copy_term(H1-Bd1-N1, r(A,B,C,D,_)-X1-N),
    copy_term(H2-Bd2, r(A2,B2,C2,D2,_)-X2),
    (   \+ (A = A2, B = B2, C = C2, D = D2) -> true
    ;   A = A2, B = B2, C = C2, D = D2,
        % Identity outcomes are not filtered out: overlapping null events are
        % harmless, but excluding them would put every field in the key. So
        % this test is conservative (it may refuse a valid unfolding).
        Comb = (X1, X2),
        catch(\+ clauses_overlap(Model, Opts, CT, rc(I1-overlap, r(A,B,C,D,1.0), Comb, L, N)),
              rd(_, _), fail) ).
