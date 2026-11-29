:- module(rd_unfold, [ unfold_reactions/5,  % +Model, +Opts, +CT, -RClauses, -Log
                       model_ir/5           % +Model, +CT, +Opts, -IR, -Log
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

%!  model_ir(+Model, +CT, +Opts, -IR, -Log)
%   The IR of a model's reaction clauses (unfolded unless unfold(false) is
%   in Opts), or with r/6 of each direction's clauses, merged
%   (rd_analyze, merge_direction_irs/2).
model_ir(M, CT, Opts, IR, Log) :-
    (   model_dir_rclauses(M, Rs)
    ->  length(Rs, K), K1 is K - 1,
        findall(IRd-Logd, ( between(0, K1, D), rd_progress(reactions, D, K), model_direction(M, D, Md0),
                            prune_direction(Md0, Md), clauses_ir(Md, CT, Opts, IRd, Logd) ), Ps),
        pairs_keys_values(Ps, IRs, Logs), append(Logs, Log0), list_to_set(Log0, Log),
        merge_direction_irs(IRs, IR)
    ;   clauses_ir(M, CT, Opts, IR, Log) ).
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
    include(can_fire(Mod, HCs), RD0, RD).
can_fire(Mod, HCs, rc(_, Head, Body, _, _)) :-
    Head =.. [_, A, B, C, D|_],
    legal_pattern(Mod, A), legal_pattern(Mod, B), legal_pattern(Mod, C), legal_pattern(Mod, D),
    conj_list(Body, Gs),
    \+ ( append(Before, [G|_], Gs), nonvar(G), callable(G), functor(G, F, N),
         functor(T, F, N), memberchk(hc(T, _, _), HCs),
         term_variables(G, Vs), term_variables(t(A, B, Before), Seen),
         \+ ( member(V, Vs), member(W, Seen), V == W ),
         \+ bounded_true(Mod, G) ).
legal_pattern(Mod, X) :- ( var(X) -> true ; bounded_true(Mod, cell(X)) ).
% G succeeds, or its search runs out of budget (or fails to run)
bounded_true(Mod, G) :- catch(call_with_inference_limit(\+ \+ Mod:G, 200000, _), _, true).

clauses_ir(M, CT, Opts, IR, Log) :-
    ( memberchk(unfold(false), Opts) -> model_rclauses(M, RCs), Log = []
    ; unfold_reactions(M, [], CT, RCs, Log) ),
    analyze_clauses(M, [], RCs, IR).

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
    findall(c(S, Len, G, Bs),
            ( candidate(Model, CT, RC, G, Bs),
              length(Bs, Len), Len =< MaxB,
              branch_sizes(Bs, Model, CT, Ss),
              sum_list(Ss, S),
              ( Len =< 1 -> S =< S0 ; S < S0 ) ),
            Cands0),
    sort(1, @=<, Cands0, Cands),
    member(c(S1, Len1, Goal, Branches), Cands),
    ( Len1 =< 1 -> true ; pairwise_disjoint(Model, Opts, CT, Branches) ),
    !.

% (plain predicates rather than lambdas here: a lambda is copied at each
% call, with the model and the cell type it names, and these run for every
% goal of every clause)
branch_sizes([], _, _, []).
branch_sizes([B|Bs], Model, CT, [S|Ss]) :- clause_plan_size(Model, CT, B, S), branch_sizes(Bs, Model, CT, Ss).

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
