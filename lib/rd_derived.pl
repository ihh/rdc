:- module(rd_derived, [ derived_rewrite/11,  % +Model, +Recs, +Names, +Body, +PR, +PC, +PD, +TVs, -Body2, -PR2, -DRecs
                        derived_reset/0,    % forget the memo (a new compile)
                        derived_prepare/3,  % +DRecs, +RawKeyRecs, -Preps
                        derived_boxes/3,    % +DRecs, +RawKeyRecs, -[Box | none]
                        derived_enum/4,     % +Preps, +KDs, +Key0, -Key (binds each derived rec's variable)
                        derived_kds/2,      % +Preps, -KeyComps (kd(Terms, Box, _) per derived rec with outer terms)
                        derived_rec_vars/2, % +DRec, -[Var]
                        derived_rec_name/2  % +DRec, -Name
                      ]).

/** <module> Derived keys: a sum of per-field lookups as one key component.

A rule that combines many fields additively, say an attack bonus summed
from the attacker's class, level, weapon and buff against a defense bonus
summed from the defender's, has an outcome that depends on the fields only
through the sum. Its table need not be the product of the fields' ranges:
it can be keyed on the sum,

    K = c + sum_i T_i[field_i]

with T_i a small integer table per field, so that many raw states share a
row. The mixed-radix key is the special case T_i[v] = stride_i * v.

Recognition is syntactic. The reaction body is taken as a conjunction,
with the model's single-clause helpers inlined (tabled, non-recursive,
to a bounded depth). Then:

  * A linear definition is a goal X is E, with E built from variables and
    integer literals by +, - and unary minus, X a fresh variable defined
    once. Its leaves are the variables E reaches through other linear
    definitions.
  * A leaf is a whole field of an input state (its value must be an
    integer), or a variable bound by a group: a connected set of goals,
    connected through variables other than fields and defined variables,
    that reads at most one field, uses only pure goals (arithmetic,
    comparisons, unification, the model's tabled predicates and control
    constructs over these) and shares no variable with the outputs, the
    rate or the clause's other goals.
  * A defined variable may be used elsewhere only inside arithmetic (the
    right side of is/2, either side of a comparison, the rate), after its
    definition. A definition that breaks either rule is dropped and the
    analysis repeated, so a variable used in an output keeps its
    definition in the body.
  * Every maximal subterm of an arithmetic expression built from defined
    variables, integer fields and integers by +, - and unary minus (a
    comparison L op R whose sides are both such terms counts as L - R op
    0) is replaced by the integer expression c + s*K, where K is the
    variable of its derived key and s = +1 or -1: subterms whose leaf
    coefficients agree up to sign share one key.
  * A group that reads one field and binds no leaf (slot(Sh), a type
    test) is dropped when it succeeds for every value of the field;
    otherwise it stays in the body.

Soundness. Each group is evaluated at compile time for every value of its
field, and must give exactly one distinct tuple of integer leaf values
(else the clause is compiled as before). Field variables are bound before
the body runs, so a group sees the same bindings in the original body as
in this evaluation, and its goals share nothing else with the rest. The
original body is therefore the conjunction of the residual goals with
X = value for every defined X, each value an integer function of the
fields; its answers (a set, per clause) are those of the residual body
with every replaced subterm evaluated, an integer. Integer arithmetic is
exact, so the replaced subterm and c + s*K evaluate to the same integer,
and the residual body reads the fields that only groups read through K
alone. Outcomes and rates are thus functions of K and the remaining key
fields, and tabulating over the values K takes is exact.

A derived record is derived(K, Terms, Const, Name): Terms, one term(Rec,
CodeVals) per field (Rec its whole/4 record, CodeVals Code-Value for each
legal code), and K = Const + sum of the terms' values. A field that is
also a raw key of the case contributes from its raw value while the table
is filled (inner); the others are summed by the kernel (outer).
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).
:- use_module(library(assoc)).

max_inline_depth(6).
max_goals(400).
max_field_width(12).

%% ---------------------------------------------------------------------------
%% Recognition

% (The same clause is analyzed many times: its unfolding candidates' sizes,
% each direction's cases. The result is kept by a hash of the inputs, with
% the inputs' variables as they are after it (inlining binds variables of
% the body), so that a hit binds them so and links the outputs.)
:- dynamic derived_memo/2, eval_memo/2, codes_memo/2, true_memo/2.
derived_reset :- retractall(derived_memo(_, _)), retractall(eval_memo(_, _)), retractall(codes_memo(_, _)), retractall(true_memo(_, _)), nb_setval(rd_derived_mi, none),
    forall(recorded(rd_derived_memo_keys, K, KRef), ( forall(recorded(K, _, Ref), erase(Ref)), erase(KRef) )).

derived_rewrite(Model, Recs, Names, Body, PR, PC, PD, TVs, Body2, PR2, DRecs) :-
    model_module(Model, Mod),
    In = t(Recs, Names, Body, PR, PC, PD, TVs),
    variant_sha1(Mod-In, Key),
    % (kept in the recorded database, which stores a copy of the term,
    % rather than as a clause, which compiles it; and of the inputs only
    % what their variables are bound to, since the inputs hold the field
    % types, large for a union: inputs of the same hash are variants, and
    % list their variables in the same order. The record's key is the
    % hash, an atom, which the database indexes.)
    term_variables(In, Vs),
    (   recorded(Key, Stored)
    ->  Stored \== none, Vs-o(Body2, PR2, DRecs) = Stored
    ;   recordz(rd_derived_memo_keys, Key),
        (   derived_rewrite1(Model, Recs, Names, Body, PR, PC, PD, TVs, Body2a, PR2a, DRecs0)
        ->  recordz(Key, Vs-o(Body2a, PR2a, DRecs0)),
            Body2 = Body2a, PR2 = PR2a, DRecs = DRecs0
        ;   recordz(Key, none), fail ) ).

derived_rewrite1(Model, Recs, Names, Body, PR, PC, PD, TVs, Body2, PR2, DRecs) :-
    model_module(Model, Mod), nb_setval(rd_derived_module, Mod), b_setval(rd_derived_model, Model),
    single_clauses(Model, Mod, HCs),
    field_vars(Recs, Whole, AllF),
    joint_fields(Recs, Joints),
    Fl = fl(Whole, Joints),
    conj_goals(Body, Gs00),
    max_inline_depth(MD),
    inline_goals(Gs00, Mod, HCs, AllF, MD, Gs0),
    length(Gs0, NG), max_goals(MaxG), NG =< MaxG,
    numbered(Gs0, 1, Gs),
    Head = h(PC, PD, PR, TVs),
    initial_defs(Gs, AllF, Head, C0),
    C0 \== [],
    fix_defs(Gs, Fl, AllF, Head, C0, C),
    C \== [],
    def_vars(C, CVars),
    % the groups the definitions' leaves lie in, and the filters
    nonc_goals(Gs, C, NonC),
    components(NonC, AllF, CVars, Comps),
    leaf_vars(C, CVars, Whole, Leaves),
    include(comp_has_any(Leaves), Comps, LeafComps),
    include(filter_comp(Fl, AllF, CVars, Head), Comps, Filters0),
    exclude(comp_has_any(Leaves), Filters0, Filters1),
    maplist(eval_comp(Mod, Fl, Leaves), LeafComps, LeafEvals),
    partition(always_true(Mod, Fl), Filters1, Filters, _),
    append(LeafComps, Filters, Extracted),
    findall(I, ( member(comp(Ix, _), Extracted), member(I, Ix) ), XIs0), sort(XIs0, XIs),
    exclude(index_in(XIs), NonC, ResidualI), pairs_values(ResidualI, Residual),
    % rewrite the residual goals and the rate
    term_variables(Gs0-Head-Recs, RefVars),
    Ctx = ctx(C, CVars, Whole, RefVars),
    foldl(rw_goal(Ctx), Residual, Residual2, [], F1),
    rw_expr(Ctx, PR, PR2, F1-Forms),
    Forms \== [],
    list_to_conj(Residual2, Body2),
    maplist(form_rec(Whole, LeafEvals, Names, Mod), Forms, DRecs).

% (No findall/3 or lambda with free variables below where a term holds
% the clause's variables: both copy them, and the analysis compares
% variables by identity.)
index_in(Is, I-_) :- memberchk(I, Is).

% whole fields (V-Rec, V a variable) and every field variable
field_vars([], [], []).
field_vars([R|Rs], Whole, AllF) :-
    (   R = whole(V, _, _, _) -> term_variables(V, Vs), ( var(V) -> Whole = [V-R|W1] ; Whole = W1 )
    ;   R = joint(Hs, _, _, _, _), term_variables(Hs, Vs), Whole = W1 ),
    field_vars(Rs, W1, A1), append(Vs, A1, AllF).

% joint fields whose holes are distinct variables (Holes-Rec): a group may
% read any of a joint field's holes, the field being its tuple of values
joint_fields([], []).
joint_fields([R|Rs], Js) :-
    (   R = joint(Hs, _, _, _, _), maplist(var, Hs), term_variables(Hs, Vs), same_length(Vs, Hs)
    ->  Js = [Hs-R|Js1] ; Js = Js1 ),
    joint_fields(Rs, Js1).

conj_goals(G, [G]) :- var(G), !.
conj_goals((A, B), Gs) :- !, conj_goals(A, G1), conj_goals(B, G2), append(G1, G2, Gs).
conj_goals(true, []) :- !.
conj_goals(G, [G]).

list_to_conj([], true).
list_to_conj([G], G) :- !.
list_to_conj([G|Gs], (G, C)) :- list_to_conj(Gs, C).

numbered([], _, []).
numbered([G|Gs], I, [I-G|Ns]) :- I1 is I + 1, numbered(Gs, I1, Ns).

control(G) :- compound(G), functor(G, F, A), memberchk(F/A, [(',')/2, (;)/2, (->)/2, (*->)/2, (\+)/1]).

% A single-clause helper (tabled, so without side effects, and not
% recursive) is replaced by its body; the goals of a conjunction stay at
% the top level, so their structure is visible. A helper whose head would
% bind a field (or make two fields one) is left as a call, so the case's
% fields stay as matched.
inline_goals([], _, _, _, _, []).
inline_goals([G|Gs], Mod, HCs, Rec, D, Out) :-
    (   D > 0, inlinable(G, Mod, HCs, Rec, B)
    ->  conj_goals(B, Bs), D1 is D - 1, inline_goals(Bs, Mod, HCs, Rec, D1, Out1)
    ;   Out1 = [G] ),
    inline_goals(Gs, Mod, HCs, Rec, D, Out2),
    append(Out1, Out2, Out).

inlinable(G, _, HCs, AllF, Body) :-
    nonvar(G), callable(G), \+ control(G),
    functor(G, F, A), get_assoc(F/A, HCs, hc(H0, B0)),
    copy_term(H0-B0, H-Body),
    G = H,
    maplist(var, AllF), term_variables(AllF, Vs), same_length(Vs, AllF).

% The helpers that may be inlined, F/A-hc(Head, Body): a single clause,
% tabled, not recursive, not a built-in goal (once per model module)
single_clauses(Model, Mod, A) :-
    (   nb_current(rd_derived_singles, Mod-A0) -> A = A0
    ;   model_hclauses(Model, hclauses(HCs, Rec)),
        findall(F/N-x, ( member(hc(H, _, _), HCs), functor(H, F, N) ), FNs0), msort(FNs0, FNs),
        clumped_keys(FNs, Counts),
        findall(F/N-hc(H, B), ( member(F/N-1, Counts), \+ memberchk(F/N, Rec), \+ builtin_goal(F/N),
                                functor(T, F, N), predicate_property(Mod:T, tabled),
                                member(hc(H, B, _), HCs), functor(H, F, N) ), Ps),
        list_to_assoc(Ps, A),
        nb_setval(rd_derived_singles, Mod-A) ).
clumped_keys([], []).
clumped_keys([K-_|T], [K-N|Out]) :- take_key(T, K, 1, N, Rest), clumped_keys(Rest, Out).
take_key([K2-_|T], K, N0, N, Rest) :- K2 == K, !, N1 is N0 + 1, take_key(T, K, N1, N, Rest).
take_key(Rest, _, N, N, Rest).

% X is E with E linear: integers and variables under +, - and unary minus
linear_def(G, X, E) :- compound(G), G = (X is E), var(X), lin(E).
lin(E) :- var(E), !.
lin(E) :- integer(E), !.
lin(A + B) :- !, lin(A), lin(B).
lin(A - B) :- !, lin(A), lin(B).
lin(-A) :- !, lin(A).
lin(+A) :- lin(A).

occurs(X, T) :- sub_term(S, T), S == X, !.
memq(X, [Y|Ys]) :- ( X == Y -> true ; memq(X, Ys) ).

% candidate definitions d(Index, X, E): X defined once, by this goal, not
% a field, not in its own definition, not in an output
initial_defs(Gs, AllF, Head, C) :- initial_defs(Gs, Gs, AllF, Head, C).
initial_defs([], _, _, _, []).
initial_defs([I-G|T], Gs, AllF, h(PC, PD, PR, TVs), C) :-
    (   linear_def(G, X, E),
        \+ memq(X, AllF), \+ occurs(X, E), \+ occurs(X, PC-PD-TVs),
        \+ ( member(J-G2, Gs), J \== I, compound(G2), G2 = (Y is _), Y == X )
    ->  C = [d(I, X, E)|C1] ; C = C1 ),
    initial_defs(T, Gs, AllF, h(PC, PD, PR, TVs), C1).

def_vars([], []).
def_vars([d(_, X, _)|T], [X|Xs]) :- def_vars(T, Xs).

fix_defs(Gs, Fl, AllF, Head, C0, C) :-
    def_vars(C0, CVars),
    nonc_goals(Gs, C0, NonC),
    components(NonC, AllF, CVars, Comps),
    include(def_ok(Gs, C0, CVars, Fl, AllF, Head, Comps), C0, C1),
    length(C0, N0), length(C1, N1),
    ( N1 =:= N0 -> C = C0 ; fix_defs(Gs, Fl, AllF, Head, C1, C) ).

nonc_goals(Gs, C, NonC) :- exclude(is_def(C), Gs, NonC).
is_def(C, I-_) :- memberchk(d(I, _, _), C).

def_ok(Gs, C, CVars, Fl, AllF, h(PC, PD, _, TVs), Comps, d(I, X, E)) :-
    \+ occurs(X, PC-PD-TVs),
    forall(( member(J-G, Gs), J \== I, occurs(X, G) ),
           ( J > I, ( memberchk(d(J, _, _), C) -> true ; arith_only(X, G) ) )),
    term_variables(E, Vs),
    forall(member(V, Vs), leaf_ok(V, I, C, CVars, Fl, AllF, PC-PD-TVs, Comps)).

leaf_ok(V, I, C, CVars, Fl, AllF, Out, Comps) :-
    Fl = fl(Whole, _),
    (   memq(V, CVars) -> member(d(J, X, _), C), X == V, !, J < I
    ;   member(W-_, Whole), W == V -> true
    ;   memq(V, AllF) -> fail
    ;   member(comp(Ix, Gs), Comps), member(G, Gs), occurs(V, G), !,
        Ix \== [], syn_group(comp(Ix, Gs), Fl, AllF, CVars, Out) ).

% every occurrence of X in G is inside an arithmetic expression
arith_only(X, G) :- var(G), !, G \== X.
arith_only(X, (A, B)) :- !, arith_only(X, A), arith_only(X, B).
arith_only(X, (A ; B)) :- !, arith_only(X, A), arith_only(X, B).
arith_only(X, (A -> B)) :- !, arith_only(X, A), arith_only(X, B).
arith_only(X, (A *-> B)) :- !, arith_only(X, A), arith_only(X, B).
arith_only(X, \+ A) :- !, arith_only(X, A).
arith_only(X, (L is _)) :- !, \+ occurs(X, L).
arith_only(_, G) :- arith_cmp(G, _, _, _), !.
arith_only(X, G) :- \+ occurs(X, G).

arith_cmp(G, Op, L, R) :- compound(G), G =.. [Op, L, R], memberchk(Op, [=:=, =\=, <, >, =<, >=]).

% Groups: goals connected through variables other than fields and
% defined variables. comp(Indices, Goals)
components(NonC, AllF, CVars, Comps) :-
    append(AllF, CVars, Excl),
    maplist(goal_comp(Excl), NonC, Cs0),
    merge_comps(Cs0, Cs),
    maplist(comp_sorted, Cs, Comps).
goal_comp(Excl, I-G, c([I-G], Vs)) :- term_variables(G, Vs0), exclude_vars(Vs0, Excl, Vs).
comp_sorted(c(IGs, _), comp(Is, Gs)) :- keysort(IGs, S), pairs_keys_values(S, Is, Gs).

exclude_vars([], _, []).
exclude_vars([V|Vs], Ex, Out) :- ( memq(V, Ex) -> Out = Out1 ; Out = [V|Out1] ), exclude_vars(Vs, Ex, Out1).

merge_comps([], []).
merge_comps([c(G, V)|Cs], Out) :-
    partition(shares(V), Cs, With, Without),
    (   With == [] -> Out = [c(G, V)|Out1], merge_comps(Without, Out1)
    ;   foldl(join_comp, With, c(G, V), M),
        merge_comps([M|Without], Out) ).
join_comp(c(G2, V2), c(Ga, Va), c(Gb, Vb)) :- append(Ga, G2, Gb), append(Va, V2, Vb).
shares(V, c(_, V2)) :- member(X, V), memq(X, V2), !.

comp_has_any(Vs, comp(_, Gs)) :- member(V, Vs), member(G, Gs), occurs(V, G), !.

% a group that may be extracted: pure goals, at most one field (a whole
% one, or holes of one joint field), no defined variable, nothing shared
% with the outputs or the rate
syn_group(comp(_, Gs), fl(Whole, Joints), AllF, CVars, Out) :-
    maplist(pure_goal, Gs),
    term_variables(Gs, Vs),
    \+ ( member(V, Vs), memq(V, CVars) ),
    \+ ( member(V, Vs), \+ memq(V, AllF), occurs(V, Out) ),
    include(in_vars(AllF), Vs, Fs),
    (   Fs == [] -> true
    ;   Fs = [F], member(W-_, Whole), W == F -> true
    ;   member(Hs-_, Joints), forall(member(F, Fs), memq(F, Hs)) -> true ).

filter_comp(Fl, AllF, CVars, h(PC, PD, PR, TVs), comp(Ix, Gs)) :-
    syn_group(comp(Ix, Gs), Fl, AllF, CVars, PC-PD-PR-TVs),
    term_variables(Gs, Vs), member(V, Vs), memq(V, AllF), !.

pure_goal(G) :- var(G), !, fail.
pure_goal((A, B)) :- !, pure_goal(A), pure_goal(B).
pure_goal((A ; B)) :- !, pure_goal(A), pure_goal(B).
pure_goal((A -> B)) :- !, pure_goal(A), pure_goal(B).
pure_goal((A *-> B)) :- !, pure_goal(A), pure_goal(B).
pure_goal(\+ A) :- !, pure_goal(A).
pure_goal(G) :- callable(G), functor(G, F, A),
    (   memberchk(F/A, [(is)/2, (=:=)/2, (=\=)/2, (<)/2, (>)/2, (=<)/2, (>=)/2, (==)/2, (\==)/2, (=)/2, (\=)/2,
                        true/0, member/2, memberchk/2, between/3, integer/1, atom/1, number/1]) -> true
    ;   nb_getval(rd_derived_module, Mod), functor(T, F, A), predicate_property(Mod:T, tabled),
        \+ builtin_goal(F/A) ).

% the leaves of the definitions: variables of their right sides that are
% neither defined nor whole fields
leaf_vars(C, CVars, Whole, Leaves) :-
    foldl(def_leaves(CVars, Whole), C, [], L0),
    dedup_vars(L0, Leaves).
def_leaves(CVars, Whole, d(_, _, E), A0, A) :-
    term_variables(E, Vs), include(is_leaf(CVars, Whole), Vs, Ls), append(A0, Ls, A).
is_leaf(CVars, Whole, V) :- \+ memq(V, CVars), \+ ( member(W-_, Whole), W == V ).
in_vars(L, V) :- memq(V, L).
dedup_vars([], []).
dedup_vars([V|Vs], Out) :- ( memq(V, Vs) -> Out = Out1 ; Out = [V|Out1] ), dedup_vars(Vs, Out1).

%% ---------------------------------------------------------------------------
%% Evaluating groups

% the group's field (or none) and its leaves' values for each value of the
% field: ev(comp, Field, Leaves, Table), Table [Code-Tuple] (or [none-Tuple])
eval_comp(Mod, Fl, Leaves, comp(Ix, Gs), ev(comp(Ix, Gs), F, Ls, Tab)) :-
    include(occurs_in_goals(Gs), Leaves, Ls),
    group_field(Gs, Fl, F),
    list_to_conj(Gs, Conj),
    (   F == none
    ->  group_tuples(Mod, Conj, Ls, Ts), Ts = [T], Tab = [none-T]
    ;   F = FV-FR, rec_type(FR, FT),
        % (the same group recurs as the clause is analyzed again, its
        % unfolding candidates and directions: its table is kept by a hash
        % of the group, its field's type and the module)
        variant_sha1(Mod-FV-Conj-Ls-FT, Key),
        (   eval_memo(Key, Tab0) -> true
        ;   rec_codes(FR, CVs),
            findall(Code-T, ( member(Code-Val, CVs), copy_term(FV-Conj-Ls, Val-Conj1-Ls1),
                              group_tuples(Mod, Conj1, Ls1, Ts), ( Ts = [T] -> true ; T = bad ) ), Tab0),
            assertz(eval_memo(Key, Tab0)) ),
        Tab = Tab0,
        \+ memberchk(_-bad, Tab) ),
    forall(member(_-T, Tab), maplist(integer, T)).

occurs_in_goals(Gs, V) :- member(G, Gs), occurs(V, G), !.

% the group's field: FV-Rec, FV the field's variable or a joint field's
% list of holes
group_field(Gs, fl(Whole, Joints), F) :-
    (   member(FV-R, Whole), member(G, Gs), occurs(FV, G) -> F = FV-R
    ;   member(Hs-R, Joints), member(H, Hs), member(G, Gs), occurs(H, G) -> F = Hs-R
    ;   F = none ).

% (kept by a hash of the type: a clause's size is weighed for every
% unfolding candidate, and each time its groups list their fields' values)
field_codes(FCT, CVs) :-
    ct_width(FCT, W), max_field_width(MW), W =< MW,
    variant_sha1(FCT, H),
    (   codes_memo(H, CVs0) -> CVs = CVs0
    ;   findall(Code-Val, type_member(FCT, Val, Code), CVs1), sort(CVs1, CVs),
        assertz(codes_memo(H, CVs)) ).
% a field's codes with their values (a joint field's: its tuples)
rec_codes(whole(_, _, _, FCT), CVs) :- field_codes(FCT, CVs).
rec_codes(joint(_, _, _, W, Ts), CVs) :-
    max_field_width(MW), W =< MW,
    findall(Code-T, nth0(Code, Ts, T), CVs).
rec_type(whole(_, _, _, FCT), FCT).
rec_type(joint(_, _, _, W, Ts), joint(W, Ts)).
% a field's identity: its variable, or a joint field's list of holes
rec_key(whole(V, _, _, _), V).
rec_key(joint(Hs, _, _, _, _), Hs).

% the distinct tuples of leaf values (a set: answers that differ only in
% other variables are one)
% (A group's goals are searched depth first through the model's clauses,
% within a budget of 2,000,000 steps, rd_unfold bt_solve/4: a count of
% clauses entered and answers given, the same in every Prolog build. An
% inference limit is not: the native and the browser's builds count
% inferences differently, rd_unfold bounded_true/2. A group out of budget
% is not evaluated, and its clause is compiled without derived keys.)
group_tuples(Mod, Conj, Ls, Ts) :-
    derived_mi(Mod, MI),
    catch(findall(Ls, rd_unfold:bt_solve(MI, Conj, c(0), 2_000_000), Ts0), _, fail),
    sort(Ts0, Ts).

% a filter: succeeds for every value of its field
% (kept by a hash of the group and its field's type, as eval_comp/5 keeps
% a group's table)
always_true(Mod, Fl, comp(_, Gs)) :-
    group_field(Gs, Fl, FV-FR),
    list_to_conj(Gs, Conj),
    rec_type(FR, FT), variant_sha1(Mod-FV-Conj-FT, Key),
    (   true_memo(Key, R) -> true
    ;   ( always_true1(Mod, FV, FR, Conj) -> R = true ; R = false ),
        assertz(true_memo(Key, R)) ),
    R == true.
always_true1(Mod, FV, FR, Conj) :-
    rec_codes(FR, CVs),
    derived_mi(Mod, MI),
    forall(member(_-Val, CVs),
           ( copy_term(FV-Conj, Val-Conj1),
             catch(once(rd_unfold:bt_solve(MI, Conj1, c(0), 2_000_000)), _, fail) )).

% the model's module and its clauses by name and arity, for bt_solve/4
% (made once per model: derived_reset/0 forgets it)
derived_mi(Mod, Mod-Ix) :-
    (   nb_current(rd_derived_mi, Mod-Ix0) -> Ix = Ix0
    ;   b_getval(rd_derived_model, Model), model_hclauses(Model, hclauses(HCs, _)),
        rd_unfold:hc_index(HCs, Ix), nb_setval(rd_derived_mi, Mod-Ix) ).

%% ---------------------------------------------------------------------------
%% Rewriting the residual goals

rw_goal(_, G, G, F, F) :- var(G), !.
rw_goal(Ctx, (A, B), (A2, B2), F0, F) :- !, rw_goal(Ctx, A, A2, F0, F1), rw_goal(Ctx, B, B2, F1, F).
rw_goal(Ctx, (A ; B), (A2 ; B2), F0, F) :- !, rw_goal(Ctx, A, A2, F0, F1), rw_goal(Ctx, B, B2, F1, F).
rw_goal(Ctx, (A -> B), (A2 -> B2), F0, F) :- !, rw_goal(Ctx, A, A2, F0, F1), rw_goal(Ctx, B, B2, F1, F).
rw_goal(Ctx, (A *-> B), (A2 *-> B2), F0, F) :- !, rw_goal(Ctx, A, A2, F0, F1), rw_goal(Ctx, B, B2, F1, F).
rw_goal(Ctx, \+ A, \+ A2, F0, F) :- !, rw_goal(Ctx, A, A2, F0, F).
rw_goal(Ctx, (L is E), (L is E2), F0, F) :- !, rw_expr(Ctx, E, E2, F0-F).
rw_goal(Ctx, G, G2, F0, F) :-
    arith_cmp(G, Op, L, R), !,
    (   pure(Ctx, L), pure(Ctx, R), ( has_def(Ctx, L) ; has_def(Ctx, R) )
    ->  form(Ctx, L - R, Rep, F0, F), G2 =.. [Op, Rep, 0]
    ;   rw_expr(Ctx, L, L2, F0-F1), rw_expr(Ctx, R, R2, F1-F), G2 =.. [Op, L2, R2] ).
rw_goal(_, G, G, F, F).

rw_expr(Ctx, E, E2, F0-F) :-
    (   pure(Ctx, E), has_def(Ctx, E) -> form(Ctx, E, E2, F0, F)
    ;   compound(E) -> E =.. [Fn|As], foldl(rw_arg(Ctx), As, As2, F0, F), E2 =.. [Fn|As2]
    ;   E2 = E, F = F0 ).
rw_arg(Ctx, A, A2, F0, F) :- rw_expr(Ctx, A, A2, F0-F).

pure(ctx(_, CVars, Whole, _), E) :- pure1(E, CVars, Whole).
pure1(E, CVars, Whole) :- var(E), !, ( memq(E, CVars) -> true ; member(W-_, Whole), W == E -> true ).
pure1(E, _, _) :- integer(E), !.
pure1(A + B, C, W) :- !, pure1(A, C, W), pure1(B, C, W).
pure1(A - B, C, W) :- !, pure1(A, C, W), pure1(B, C, W).
pure1(-A, C, W) :- !, pure1(A, C, W).
pure1(+A, C, W) :- pure1(A, C, W).

has_def(ctx(_, CVars, _, _), E) :- term_variables(E, Vs), member(V, Vs), memq(V, CVars), !.

% A pure subterm as c + s*K: its expansion over leaves, the leaves ordered
% by first occurrence in the clause, the sign making the first coefficient
% positive; subterms with the same coefficients share K.
form(Ctx, E, Rep, F0, F) :-
    Ctx = ctx(C, _, _, RefVars),
    expand(E, 1, C, []-0, LCs0-C0),
    merge_leaves(LCs0, LCs1),
    exclude([_-0]>>true, LCs1, LCs2),
    maplist(leaf_index(RefVars), LCs2, ILs0), keysort(ILs0, ILs),
    (   ILs == [] -> Rep = C0, F = F0
    ;   ILs = [_-(_-Co1)|_],
        ( Co1 > 0 -> S = 1, ILn = ILs ; S = -1, maplist(neg_coef, ILs, ILn) ),
        findall(I-Co, member(I-(_-Co), ILn), Key),
        (   member(f(Key, K, _), F0) -> F = F0
        ;   pairs_values(ILn, LCn), append(F0, [f(Key, K, LCn)], F) ),
        rep(S, C0, K, Rep) ).

neg_coef(I-(L-Co), I-(L-Cn)) :- Cn is -Co.

rep(1, 0, K, K) :- !.
rep(-1, 0, K, -K) :- !.
rep(1, C0, K, K + C0) :- !.
rep(-1, C0, K, C0 - K).

expand(E, Co, C, L0-K0, L-K) :-
    (   var(E)
    ->  (   member(d(_, X, D), C), X == E -> expand(D, Co, C, L0-K0, L-K)
        ;   L = [E-Co|L0], K = K0 )
    ;   integer(E) -> L = L0, K is K0 + Co * E
    ;   E = A + B -> expand(A, Co, C, L0-K0, L1-K1), expand(B, Co, C, L1-K1, L-K)
    ;   E = A - B -> expand(A, Co, C, L0-K0, L1-K1), Cn is -Co, expand(B, Cn, C, L1-K1, L-K)
    ;   E = -A -> Cn is -Co, expand(A, Cn, C, L0-K0, L-K)
    ;   E = +A -> expand(A, Co, C, L0-K0, L-K) ).

merge_leaves([], []).
merge_leaves([V-C|T], [V-S|Out]) :-
    partition(same_leaf(V), T, Same, Rest),
    foldl(add_coef, Same, C, S),
    merge_leaves(Rest, Out).
same_leaf(V, W-_) :- W == V.
add_coef(_-X, A0, A1) :- A1 is A0 + X.

leaf_index(RefVars, L-Co, I-(L-Co)) :- nth0(I, RefVars, V), V == L, !.

%% ---------------------------------------------------------------------------
%% Derived records

form_rec(Whole, Evals, Names, _Mod, f(_, K, LCs), derived(K, Terms, Const, Name)) :-
    foldl(leaf_contrib(Whole, Evals), LCs, c(0, []), c(Const, FCs)),
    maplist([Rec-CodeVals, term(Rec, CodeVals)]>>true, FCs, Terms),
    findall(N, ( member(term(R, _), Terms), rec_name(Names, R, N) ), Ns),
    atomic_list_concat(Ns, ',', NsA),
    format(atom(Name), 'sum(~w)', [NsA]).

% a field's name in the clause (a joint field's holes' names, joined by /)
rec_name(Names, whole(V, Src, Off, _), N) :- !,
    ( member(N0=V0, Names), V0 == V -> N = N0 ; format(atom(N), '~w@~w', [Src, Off]) ).
rec_name(Names, joint(Hs, Src, Off, _, _), N) :-
    (   maplist([H, N1]>>( member(N1=V1, Names), V1 == H ), Hs, Ns) -> atomic_list_concat(Ns, '/', N)
    ;   format(atom(N), '~w@~w', [Src, Off]) ).

% a leaf's contribution: Coef times a whole field's value, or times the
% value its group gives for each value of the group's field (a constant
% when the group reads no field)
leaf_contrib(Whole, Evals, L-Co, c(K0, Fs0), c(K, Fs)) :-
    (   member(W-Rec, Whole), W == L
    ->  Rec = whole(_, _, _, FCT), field_codes(FCT, CVs),
        scaled_values(CVs, Co, CXs),
        add_field(Rec, CXs, Fs0, Fs), K = K0
    ;   member(ev(_, F, Ls, Tab), Evals), nth0(J, Ls, L1), L1 == L, !,
        (   F == none -> Tab = [none-T], nth0(J, T, Val), K is K0 + Co * Val, Fs = Fs0
        ;   F = _-Rec, scaled_leaf(Tab, J, Co, CXs),
            add_field(Rec, CXs, Fs0, Fs), K = K0 ) ).
% (plain loops: a lambda is copied at every call, and a joint field has
% thousands of codes)
scaled_values([], _, []).
scaled_values([Code-Val|T], Co, [Code-X|T2]) :- integer(Val), X is Co * Val, scaled_values(T, Co, T2).
scaled_leaf([], _, _, []).
scaled_leaf([Code-T|Ts], J, Co, [Code-X|T2]) :- nth0(J, T, Val), X is Co * Val, scaled_leaf(Ts, J, Co, T2).
sum_codes([], [], []).
sum_codes([C-X|T1], [C-Y|T2], [C-Z|T3]) :- Z is X + Y, sum_codes(T1, T2, T3).

add_field(Rec, CXs, Fs0, Fs) :-
    rec_key(Rec, V),
    (   select(R0-CXs0, Fs0, Rest), rec_key(R0, V0), V0 == V
    ->  sum_codes(CXs0, CXs, CXs1), append(Rest, [R0-CXs1], Fs)
    ;   append(Fs0, [Rec-CXs], Fs) ).

derived_rec_vars(derived(K, _, _, _), [K]).
derived_rec_name(derived(_, _, _, N), N).

%% ---------------------------------------------------------------------------
%% Tabulation: inner and outer terms, the reachable sums, the kernel's tables

% Preps: dp(K, Const, Inner, Outer), Inner [i(V, Assoc Value->X)] for the
% fields that are raw keys, Outer none or o(Sums, Lo, kd(Tables, Box, _)):
% the kernel sums Tables[field] over the outer fields (an illegal code
% reads the field's smallest value, and the first table is offset by -Lo,
% so the sum lies in 0 .. Box-1 for every code); Sums the reachable sums of
% the outer values.
derived_prepare(DRecs, RawRecs, Preps) :- maplist(prep(RawRecs), DRecs, Preps).

prep(RawRecs, derived(K, Terms, Const, _), dp(K, Const, Inner, Outer)) :-
    partition(inner_term(RawRecs), Terms, In, Out),
    maplist(inner_assoc, In, Inner),
    (   Out == [] -> Outer = none
    ;   maplist(term_values, Out, VSets),
        foldl(sumset, VSets, [0], Sums),
        Sums = [Lo|_], last(Sums, Hi), Box is Hi - Lo + 1,
        foldl(outer_table(Lo), Out, Tables, first, _),
        Outer = o(Sums, Lo, kd(Tables, Box, _)) ).

% the boxes alone (a table's size, as candidates are weighed): the width
% of each derived record's interval of outer sums, none for one without
derived_boxes(DRecs, RawRecs, Boxes) :- maplist(box(RawRecs), DRecs, Boxes).
box(RawRecs, derived(_, Terms, _, _), Box) :-
    exclude(inner_term(RawRecs), Terms, Out),
    (   Out == [] -> Box = none
    ;   maplist(term_values, Out, VSets), foldl(sumset, VSets, [0], Sums),
        Sums = [Lo|_], last(Sums, Hi), Box is Hi - Lo + 1 ).

inner_term(RawRecs, term(R, _)) :- rec_key(R, V), member(R2, RawRecs), R2 \= derived(_, _, _, _), rec_key(R2, V2), V2 == V, !.
inner_assoc(term(R, CXs), i(V, A)) :-
    rec_key(R, V), rec_codes(R, CVs), list_to_assoc(CVs, CA),
    findall(Val-X, ( member(Code-X, CXs), get_assoc(Code, CA, Val) ), Ps), list_to_assoc(Ps, A).
term_values(term(_, CXs), Vs) :- findall(X, member(_-X, CXs), Vs0), sort(Vs0, Vs).
sumset(Vs, S0, S) :- findall(X, ( member(A, S0), member(B, Vs), X is A + B ), S1), sort(S1, S).

outer_table(Lo, term(R, CXs), t(Src, Off, W, Vals), First, rest) :-
    rec_place(R, Src, Off, W), N is 1 << W, N1 is N - 1,
    findall(X, member(_-X, CXs), Xs), min_list(Xs, Min),
    ( First == first -> Sh = Lo ; Sh = 0 ),
    list_to_assoc(CXs, A),
    findall(Y, ( between(0, N1, C), ( get_assoc(C, A, X) -> true ; X = Min ), Y is X - Sh ), Vals).

rec_place(whole(_, Src, Off, FCT), Src, Off, W) :- ct_width(FCT, W).
rec_place(joint(_, Src, Off, W, _), Src, Off, W).

derived_kds(Preps, KDs) :- findall(KD, member(dp(_, _, _, o(_, _, KD)), Preps), KDs).

% (after the raw keys are enumerated and bound) each derived variable K:
% the inner fields' values from their bound values, the outer sum S over
% its reachable values, digit S - Lo at the kd's stride
derived_enum([], [], Key, Key).
derived_enum([dp(K, Const, Inner, Outer)|Ps], KDs, Key0, Key) :-
    foldl(inner_value, Inner, 0, In),
    (   Outer == none -> K is Const + In, Key1 = Key0, KDs1 = KDs
    ;   Outer = o(Sums, Lo, _), KDs = [kd(_, _, St)|KDs1],
        member(S, Sums), K is Const + In + S, Key1 is Key0 + (S - Lo) * St ),
    derived_enum(Ps, KDs1, Key1, Key).
inner_value(i(V, A), S0, S) :- get_assoc(V, A, X), S is S0 + X.
