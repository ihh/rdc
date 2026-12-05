:- module(rd_sym, [ sym_begin/1,       % +Model (with r/6): set up for its directions
                    sym_end/0,
                    sym_map/5,         % +RC, +Dir, +CT, +Model, -Result (semidet: the clause's result mapped from an earlier direction)
                    sym_store/4,       % +RC, +Dir, +Result, +Inferences
                    sym_r6/1           % +ClauseNumber: an r/6 clause of the model set up
                  ]).

/** <module> Rotation sharing: a clause's analysis in one direction from another's.

An r/6 clause is analyzed once for each direction d, with its direction
variable bound to d. Where the model is symmetric under a relabeling g
that permutes the directions, the analysis for g(d) is the analysis for
d relabeled, and this module derives it so (spec/rdc-spec.tex, "Rotation
sharing").

The relabeling. Every argument place of a goal or compound term is a
position (F/A, I). The typing joins the positions a variable occupies in
a clause, and the two sides of =, \=, ==, \== and dif/2, into classes;
the arguments of other built-ins and the elements of lists join nothing.
A class is marked (it holds directions) if it contains direction/1's,
offset/2's or bond_dir/4's direction, an argument of a world relation
that holds only directions, or a place where an r/6 clause's instances
for two directions differ. g is a permutation p of the directions (a
symmetry of the world's lattice: rotations and reflections) and, for
some classes, a permutation of the atoms they hold (the renaming that
turns key_dir(right, 0) into key_dir(down, 2) when p turns a quarter):
g maps an integer d in 0..k-1 at a marked position to p(d), an atom at
a position of a renamed class by its renaming, compound terms argument
by argument, and leaves every other constant, and the insides of lists
and of built-in goals' arguments, as they are. g is a bijection on terms
that commutes with unification between positions of one class.

Soundness. A variable is fixed under g when g leaves every value it can
hold: its class is neither marked nor renamed and holds no compound
term, or it occurs only in built-ins whose other variables are fixed. A
clause is plain under g when (i) a variable in arithmetic is not marked
(numbers are moved only at marked positions), (ii) a variable in any
other built-in (member/2, length/2, ...) is fixed, and (iii) the goals
whose result depends on the order of answers (once/1, findall/3,
forall/2, aggregate_all/3, *->, and an if-then-else whose condition
calls a helper) hold only fixed variables and constants g leaves. If a
predicate's clauses are plain and g maps them onto its clauses (each
image a variant of a clause, by a permutation pi of the clauses), and
the same holds for every predicate it calls, the answers of g(G) are the
images of the answers of G for every goal G, with their side effects. A
clause that breaks (i) or (ii) but not (iii) is checked by its answers
instead: those of its body for an open head, by a counted depth-first
search, mapped by g, must be those of clause pi(k). Unfolding a call to
a helper replaces it by the bodies of the clauses its head matches; for
g(G) these are the clauses pi of those G matches, so the branches of
the clause for g(d) are the images of the branches for d, renumbered by
pi, and their tabulations correspond: each tuple g(x) of key values has
the images of the outcomes of x. Carry/2 and release/1 read the world's
offsets, which g does not map, so a clause with either is analyzed in
every direction.

The check for clause j, d and e = p(d): j's instance for e is a variant
of the image of its instance for d; j's body is plain; every predicate
reachable from it is invariant under g; and the key fields of each case
are closed under g (a tuple's image is a tuple), with, in a model with
bonds, the alternatives whose legality cell/1 decides beyond the type
mapped by cell/1's clauses. The analysis for d is then mapped: each
case's tests, keys and outcomes relabeled field by field on the codes,
the rows sorted again, rates and head description relabeled, the branch
ids renumbered by pi, the cases and unfolding steps put in the order the
unfolder gives them. A case lowered to code, keyed on a derived key,
with a carried port, or an effect that g changes, is not mapped: the
clause is analyzed directly. RDC_SYM=off turns sharing off, RDC_SYM=check
analyzes every shared clause directly as well and stops on a difference,
RDC_SYM=report names each r/6 clause's decision on stderr.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(assoc)).
:- use_module(library(pairs)).
:- use_module(library(ugraphs)).

:- dynamic sym_res/5,          % I, D, RC, Result (serialized), Inferences
           sym_reach/2,        % I, the predicates clause I's body reaches
           sym_pinv/3,         % SigmaIndex, F/A or alt(I), pi(PiTerm) | no(Reason)
           sym_cls/3,          % SigmaIndex, ClauseId, ok | ext | bad(Why)
           sym_ann/2,          % SigmaIndex, annotated cell type
           sym_canon/3,        % Id, Id, CanonicalTerm
           sym_info/2,         % Id, info(Hard, ArithVars, OtherGoals, ListVars, Ords)
           sym_r6_clause/1.

%% ---------------------------------------------------------------------------
%% Setup

mode(M) :- ( getenv('RDC_SYM', M0) -> M = M0 ; M = on ).

sym_begin(Model) :-
    sym_end,
    (   mode(off) -> true
    ;   model_dir_rclauses(Model, Rs),
        Model = model(Mod, R5, _, _, _),
        length(R5, N5),
        forall(( member(RD, Rs), member(rc(I, _, _, _, _), RD), I > N5 ), ( sym_r6_clause(I) -> true ; assertz(sym_r6_clause(I)) )),
        model_world(Model, world(_, K, Offs, _)),
        group(K, Offs, G),
        ( G == [] -> true ; nb_setval(rd_sym, ctx(Mod, K, G, Model, lazy)) ) ).

sym_end :-
    retractall(sym_res(_, _, _, _, _)), retractall(sym_reach(_, _)), retractall(sym_pinv(_, _, _)), retractall(sym_cls(_, _, _)),
    retractall(sym_ann(_, _)), retractall(sym_canon(_, _, _)), retractall(sym_info(_, _)), retractall(sym_r6_clause(_)),
    nb_setval(rd_sym, off), nb_setval(rd_sym_dir, none), nb_setval(rd_sym_cga, none).

sym_r6(I) :- sym_r6_clause(I).

% (serialized: a result is a large term, and asserting it would copy it)
sym_store(rc(I, _, _, _, _), D, V, Inf) :-
    (   nb_current(rd_sym, ctx(_, _, _, _, _)), sym_r6_clause(I)
    ->  fast_term_serialized(V, S), assertz(sym_res(I, D, -, S, Inf))
    ;   true ).

% The world's symmetries: the permutations p of the directions with an
% integer matrix R such that offset(p(d)) = R offset(d) for every d
% (rotations and reflections of the lattice that keep its neighbours),
% the identity left out; rotations before reflections, each in order of
% p(0), p(1). An entry s(Index, g(P, Tau), Inverse): Tau the renaming of
% atoms ([] here; ctx/5 adds the renamings it finds).
group(K, Offs, G) :-
    K1 is K - 1,
    (   nth0(A, Offs, d(AX, AY)), nth0(B, Offs, d(BX, BY)), A < B, Det is AX * BY - AY * BX, Det =\= 0
    ->  findall(Dt-s(P, Inv),
                ( between(0, K1, SA), between(0, K1, SB),
                  nth0(SA, Offs, d(CX, CY)), nth0(SB, Offs, d(EX, EY)),
                  % R = [C E] [A B]^-1
                  R11n is CX * BY - EX * AY, R12n is EX * AX - CX * BX,
                  R21n is CY * BY - EY * AY, R22n is EY * AX - CY * BX,
                  R11n mod Det =:= 0, R12n mod Det =:= 0, R21n mod Det =:= 0, R22n mod Det =:= 0,
                  R11 is R11n // Det, R12 is R12n // Det, R21 is R21n // Det, R22 is R22n // Det,
                  findall(S, ( member(d(X, Y), Offs), X1 is R11 * X + R12 * Y, Y1 is R21 * X + R22 * Y,
                               nth0(S, Offs, d(X1, Y1)) ), Ss),
                  length(Ss, K), sort(Ss, SS), length(SS, K),
                  numlist(0, K1, Id), Ss \== Id,
                  Dt0 is R11 * R22 - R12 * R21, ( Dt0 > 0 -> Dt = 0 ; Dt = 1 ),
                  P0 =.. [p|Ss], P = g(P0, []), inverse(Ss, K, Inv) ),
                G0),
        keysort(G0, G1), pairs_values(G1, G2),
        findall(s(Ix, P, Inv), nth0(Ix, G2, s(P, Inv)), G)
    ;   G = [] ).

inverse(Ss, K, Inv) :-
    K1 is K - 1,
    findall(D, ( between(0, K1, E), nth0(D, Ss, E) ), Is), Inv =.. [p|Is].

% g on an integer at a marked place: a direction is permuted, any other
% integer kept
sd(g(P, _), X, Y) :- ( integer(X), X >= 0, functor(P, _, K), X < K -> A is X + 1, arg(A, P, Y) ; Y = X ).
% g on an atom of class Cl
st(g(_, Tau), Cl, X, Y) :- ( Tau \== [], get_assoc(Cl-X, Tau, Y0) -> Y = Y0 ; Y = X ).

%% ---------------------------------------------------------------------------
%% The typing (computed once per model, when a clause is first asked about)

% ctx(-Mod, -K, -Group, -Model, -Typing): the typing made on first use,
% and the group with each permutation's renamings of atoms
ctx(Mod, K, G, Model, T) :-
    nb_getval(rd_sym, ctx(Mod, K, G0, Model, T0)),
    (   T0 == lazy
    ->  statistics(cputime, Ct0),
        typing(Model, K, T), T = t(TY, MV, VC, CP, PIx, _, D),
        statistics(cputime, Ct1),
        findall(g(P, Tau), ( member(s(_, g(P, []), _), G0),
                             ( Tau = [] ; derive_tau(g(P, []), TY, MV, VC, CP, D, PIx, Tau), Tau \== [] ) ), Gs),
        statistics(cputime, Ct2),
        ( getenv('RDC_SYM_DEBUG', _) -> Dt1 is Ct1 - Ct0, Dt2 is Ct2 - Ct1, format(user_error, "%%rdc-sym typing ~3f s, renamings ~3f s~n", [Dt1, Dt2]) ; true ),
        findall(s(Ix, Gx, Inv), ( nth0(Ix, Gs, Gx), Gx = g(Px, _), memberchk(s(_, g(Px, []), Inv), G0) ), G),
        (   getenv('RDC_SYM_DEBUG', _)
        ->  forall(member(s(Ix, g(Px, Tx), _), G), ( ( Tx == [] -> TL = [] ; assoc_to_list(Tx, TL) ), format(user_error, "%%rdc-sym g ~w: ~q ~q~n", [Ix, Px, TL]) ))
        ;   true ),
        nb_setval(rd_sym, ctx(Mod, K, G, Model, T))
    ;   T = T0, G = G0 ).

% typing(+Model, +K, -t(TY, MV, VC, CP, PIx, CG, Defined))
%   TY = ty(MarkedPos, PosClass): the marked positions (F/A-I) and each
%   position's class; MV: the marked clause variables (Id-N); VC: each
%   clause variable's class; CP: the classes that can hold a compound
%   term; PIx: each helper's clauses (ids, in clause order); CG: the call
%   graph.
typing(Model, K, t(ty(MP, PC), MV, VC, CP, PIx, CG, Defined)) :-
    model_hclauses(Model, hclauses(HCs, _)),
    findall(F/A, ( member(hc(H, _, _), HCs), functor(H, F, A) ), Ds0), sort(Ds0, Defined),
    findall((F/A)-Q, ( member(hc(H, B, _), HCs), functor(H, F, A), body_call(B, _, Q, _), memberchk(Q, Defined) ), CEs0),
    sort(CEs0, CEs),
    vertices_edges_to_ugraph(Defined, CEs, CG),
    % the reaction clauses: r/5 and each direction's r/6 instances
    Model = model(_, R5, _, _, _),
    findall(r5(I)-r(H, B, N), member(rc(I, H, B, _, N), R5), R5Ts),
    model_dir_rclauses(Model, Rs),
    findall(r6(I, D)-r(H, B, N), ( nth0(D, Rs, RD), member(rc(I, H, B, _, N), RD), sym_r6_clause(I) ), R6Ts),
    % the helper clauses, numbered h(1), h(2), ... in order: those of the
    % predicates the reactions and cell/1 reach (the game layer's scripts
    % and descriptions take no part in the analysis, and are not typed)
    findall(Q, ( ( member(_-r(_, B, _), R5Ts) ; member(_-r(_, B, _), R6Ts) ), body_call(B, _, Q, _), memberchk(Q, Defined) ), RQ0),
    ( memberchk(cell/1, Defined) -> RQ1 = [cell/1|RQ0] ; RQ1 = RQ0 ), sort(RQ1, RQ),
    reach_set(RQ, CG, Reached),
    findall(h(J)-(H :- B), ( nth1(J, HCs, hc(H, B, _)), functor(H, F, A), memberchk(F/A, Reached) ), HTs),
    append([HTs, R5Ts, R6Ts], All),
    forall(member(Id-T, All), ( canonical(T, C), assertz(sym_canon(Id, Id, C)) )),
    % the graph: edges between nodes p(F/A-I) and v(Id, N)
    findall(E, ( sym_canon(Id, _, C), clause_edge(Defined, Id, C, E) ), Es0),
    classes(Es0, ClassOf),
    % the seeds of the marking
    K1 is K - 1,
    model_world(Model, world(_, _, _, facts(_, Ex, _))),
    findall(p(F/A-I), ( member(F/A, Ex), \+ memberchk(F/A, [direction/1, num_dirs/1, offset/2]),
                        between(1, A, I),
                        functor(G, F, A), \+ \+ memberchk(hc(G, true, _), HCs),
                        forall(( member(hc(G1, true, _), HCs), functor(G1, F, A) ),
                               ( arg(I, G1, X), integer(X), X >= 0, X =< K1 )) ), XS),
    % (each instance against the clause's first)
    findall(Nd, ( sym_r6_clause(I), once(sym_canon(r6(I, D1), _, C1)), sym_canon(r6(I, D2), _, C2), D1 < D2,
                  diff_nodes(Defined, r6(I, D1), C1, C2, Ns), member(Nd, Ns) ), DS),
    append([[p(direction/1-1), p(offset/2-1), p(bond_dir/4-3)], XS, DS], Seeds),
    findall(Cl-true, ( member(S, Seeds), class_of(ClassOf, S, Cl) ), MC0), sort(MC0, MC1), list_to_assoc(MC1, MarkedCl),
    findall(P-Cl, ( gen_assoc(p(P), ClassOf, Cl) ), PCs), list_to_assoc(PCs, PC), nb_setval(rd_sym_pc, PC),
    findall(P-true, ( member(P-Cl, PCs), get_assoc(Cl, MarkedCl, _) ), MPs0),
    findall(P-true, ( member(p(P), Seeds), \+ get_assoc(p(P), ClassOf, _) ), MPs1),
    append(MPs0, MPs1, MPs2), sort(MPs2, MPs), list_to_assoc(MPs, MP),
    findall((Id-N)-Cl, gen_assoc(v(Id, N), ClassOf, Cl), VCs), list_to_assoc(VCs, VC), nb_setval(rd_sym_vc, VC),
    findall((Id-N)-true, ( member((Id-N)-Cl, VCs), get_assoc(Cl, MarkedCl, _) ), MVs), list_to_assoc(MVs, MV),
    % the classes that can hold a compound term
    findall(Cl-true, ( sym_canon(Id, _, C), compound_node(Defined, Id, C, Nd), class_of(ClassOf, Nd, Cl) ), CP0),
    findall(Cl-true, ( between(1, 4, I), class_of(ClassOf, p(r/5-I), Cl) ), CP1),
    append(CP0, CP1, CP2), sort(CP2, CP3), list_to_assoc(CP3, CP),
    % each clause's built-ins and ordered goals
    forall(sym_canon(Id, _, C), ( clause_info(Defined, C, Info), assertz(sym_info(Id, Info)) )),
    (   getenv('RDC_SYM_DEBUG', _)
    ->  assoc_to_keys(MP, MPK), format(user_error, "%%rdc-sym marked positions ~q~n", [MPK])
    ;   true ),
    % each predicate's clauses
    findall((F/A)-h(J), ( nth1(J, HCs, hc(H, _, _)), functor(H, F, A), memberchk(F/A, Reached) ), PJs0),
    keysort(PJs0, PJs), group_pairs_by_key(PJs, PGs), list_to_assoc(PGs, PIx).

class_of(ClassOf, Nd, Cl) :- ( get_assoc(Nd, ClassOf, Cl0) -> Cl = Cl0 ; Cl = Nd ).

% each node's class: the least node of its connected component (by union
% and find over the nodes numbered in order)
classes(Es, ClassOf) :-
    findall(N, ( member(e(X, Y), Es), ( N = X ; N = Y ) ), Ns0), sort(Ns0, Ns),
    length(Ns, NN), numlist(1, NN, Is), pairs_keys_values(NIs, Ns, Is), list_to_assoc(NIs, NA),
    functor(Par, par, NN), forall(between(1, NN, I), nb_setarg(I, Par, I)),
    forall(member(e(X, Y), Es), ( get_assoc(X, NA, IX), get_assoc(Y, NA, IY), uf_union(Par, IX, IY) )),
    NT =.. [ns|Ns],
    findall(N-R, ( nth1(I, Ns, N), uf_find(Par, I, RI), arg(RI, NT, R) ), CPs),
    list_to_assoc(CPs, ClassOf).
uf_find(Par, I, R) :- arg(I, Par, P), ( P =:= I -> R = I ; uf_find(Par, P, R), nb_setarg(I, Par, R) ).
% (the root is the lesser index, so a class's representative is its least node)
uf_union(Par, X, Y) :-
    uf_find(Par, X, RX), uf_find(Par, Y, RY),
    (   RX =:= RY -> true
    ;   RX < RY -> nb_setarg(RY, Par, RX)
    ;   nb_setarg(RX, Par, RY) ).

reach_set(Seeds, UG, Out) :- list_to_assoc(UG, UA), reach_set(Seeds, UA, Out, assoc).
reach_set(Seeds, UA, Out, assoc) :- empty_assoc(S0), reach_set1(Seeds, UA, S0, S), assoc_to_keys(S, Out).
reach_set1([], _, S, S).
reach_set1([N|Ns], UA, S0, S) :-
    (   get_assoc(N, S0, _) -> reach_set1(Ns, UA, S0, S)
    ;   put_assoc(N, S0, true, S1), ( get_assoc(N, UA, Nb) -> true ; Nb = [] ),
        append(Nb, Ns, Ns1), reach_set1(Ns1, UA, S1, S) ).

% a clause term with its variables as '$sv'(N), numbered in order
canonical(T, C) :-
    copy_term(T, C), term_variables(C, Vs), foldl([V, N0, N1]>>(V = '$sv'(N0), N1 is N0 + 1), Vs, 0, _).

poly(_ = _). poly(_ \= _). poly(_ == _). poly(_ \== _). poly(dif(_, _)).
typetest(integer(_)). typetest(number(_)). typetest(atomic(_)). typetest(atom(_)).
typetest(compound(_)). typetest(var(_)). typetest(nonvar(_)). typetest(ground(_)).
arith(_ is _). arith(_ =:= _). arith(_ =\= _). arith(_ < _). arith(_ > _). arith(_ =< _). arith(_ >= _).
arith(between(_, _, _)). arith(succ(_, _)). arith(plus(_, _, _)).
ordered(once(_)). ordered(findall(_, _, _)). ordered(forall(_, _)). ordered(aggregate_all(_, _, _)).
reads_offsets('$rd_carry'(_, _, _, _, _, _, _)). reads_offsets('$rd_release'(_, _, _)).
reads_offsets('$rd_site_carry'(_, _, _, _)). reads_offsets('$rd_carry_unbound'(_, _)).
control_goal((_, _)). control_goal((_ ; _)). control_goal((_ -> _)). control_goal((_ *-> _)). control_goal(\+ _).

clause_parts((H :- B), [H], B) :- !.
clause_parts(r(H, B, _), [H], B).      % (the variable names are not typed)

% the walk of a clause, as the typing sees it: each goal is a user goal
% (its arguments at positions), a polymorphic goal, a control construct, an
% ordered goal (its inner goals walked), or another built-in (opaque)
goal_kind(_, G, var) :- G = '$sv'(_), !.
goal_kind(_, (ground(_) -> \+ G ; throw(_)), neg(G)) :- !.       % (rd_load's negation wrapper)
goal_kind(_, G, control) :- control_goal(G), !.
goal_kind(_, G, ordered) :- ordered(G), !.
goal_kind(_, G, poly) :- poly(G), !.
goal_kind(_, G, typetest) :- typetest(G), !.
goal_kind(_, G, offsets) :- reads_offsets(G), !.
goal_kind(D, G, user) :- callable(G), functor(G, F, A), memberchk(F/A, D), !.
goal_kind(_, G, arith) :- arith(G), !.
goal_kind(_, _, builtin).

inner_goals(once(A), [A]). inner_goals(forall(A, B), [A, B]). inner_goals(findall(_, A, _), [A]).
inner_goals(aggregate_all(_, A, _), [A]).

% the edges of a clause's typing graph: e(Node, Node)
clause_edge(D, Id, C, E) :-
    clause_parts(C, Hs, B),
    (   member(H, Hs), term_edge(H, free, Id, E)
    ;   goal_edge(D, Id, B, E) ).

goal_edge(D, Id, G, E) :-
    goal_kind(D, G, K),
    (   K = neg(X) -> goal_edge(D, Id, X, E)
    ;   K == control -> G =.. [_|As], member(A, As), goal_edge(D, Id, A, E)
    ;   K == ordered -> inner_goals(G, As), member(A, As), goal_edge(D, Id, A, E)
    ;   K == poly -> arg(1, G, X), arg(2, G, Y), poly_edge(X, Y, Id, E)
    ;   K == user -> term_edge(G, free, Id, E) ).

% term_edge(+T, +Ctx, +Id, -E): Ctx the node T sits at, or free (a head,
% a goal, the side of a polymorphic goal)
term_edge('$sv'(N), Ctx, Id, e(v(Id, N), Ctx)) :- !, Ctx \== free.
term_edge(T, _, Id, E) :-
    compound(T), T \= '$sv'(_), \+ T = [_|_], functor(T, F, A),
    between(1, A, I), arg(I, T, X), term_edge(X, p(F/A-I), Id, E).

poly_edge('$sv'(X), '$sv'(Y), Id, e(v(Id, X), v(Id, Y))) :- !.
poly_edge(X, Y, Id, E) :-
    compound(X), compound(Y), X \= '$sv'(_), Y \= '$sv'(_), \+ X = [_|_], functor(X, F, A), functor(Y, F, A), !,
    between(1, A, I), arg(I, X, X1), arg(I, Y, Y1), poly_edge(X1, Y1, Id, E).
poly_edge(X, Y, Id, E) :- ( term_edge(X, free, Id, E) ; term_edge(Y, free, Id, E) ).

% the nodes at which a compound term (or a list) sits
compound_node(D, Id, C, N) :-
    clause_parts(C, Hs, B),
    (   member(H, Hs), leaf_node(H, free, Id, N, compound)
    ;   goal_leaf(D, Id, B, N, compound) ).

% leaf_node(+T, +Ctx, +Id, -Node, ?What): the nodes of T's leaves (What =
% leaf(L): an atom or a number) or of its compound subterms (compound),
% in a fixed order
leaf_node(T, Ctx, _, Ctx, leaf(T)) :- atomic(T), T \== [], !, Ctx \== free.
leaf_node(T, Ctx, _, Ctx, compound) :- compound(T), T \= '$sv'(_), Ctx \== free.
leaf_node(T, _, Id, N, W) :-
    compound(T), T \= '$sv'(_), \+ T = [_|_], functor(T, F, A),
    between(1, A, I), arg(I, T, X), leaf_node(X, p(F/A-I), Id, N, W).

goal_leaf(D, Id, G, N, W) :-
    goal_kind(D, G, K),
    (   K = neg(X) -> goal_leaf(D, Id, X, N, W)
    ;   K == control -> G =.. [_|As], member(A, As), goal_leaf(D, Id, A, N, W)
    ;   K == ordered -> inner_goals(G, As), member(A, As), goal_leaf(D, Id, A, N, W)
    ;   K == poly -> arg(1, G, X), arg(2, G, Y), poly_leaf(X, Y, Id, N, W)
    ;   K == user -> leaf_node(G, free, Id, N, W) ).
poly_leaf(X, Y, Id, N, W) :-
    (   X = '$sv'(V), Y \= '$sv'(_) -> ( atomic(Y), Y \== [] -> W = leaf(Y) ; compound(Y), W = compound ), N = v(Id, V)
    ;   Y = '$sv'(V), X \= '$sv'(_) -> ( atomic(X), X \== [] -> W = leaf(X) ; compound(X), W = compound ), N = v(Id, V)
    ;   compound(X), compound(Y), X \= '$sv'(_), Y \= '$sv'(_), \+ X = [_|_], functor(X, F, A), functor(Y, F, A)
    ->  between(1, A, I), arg(I, X, X1), arg(I, Y, Y1), poly_leaf(X1, Y1, Id, N, W)
    ;   ( leaf_node(X, free, Id, N, W) ; leaf_node(Y, free, Id, N, W) ) ).

% the nodes of the integers where two canonical clauses of the same shape
% differ (an r/6 clause's instances for two directions)
diff_nodes(D, Id, C1, C2, Ns) :-
    findall(N-X, ( clause_parts(C1, Hs1, B1), ( member(H, Hs1), leaf_node(H, free, Id, N, leaf(X)) ; goal_leaf(D, Id, B1, N, leaf(X)) ) ), L1),
    findall(N-X, ( clause_parts(C2, Hs2, B2), ( member(H, Hs2), leaf_node(H, free, Id, N, leaf(X)) ; goal_leaf(D, Id, B2, N, leaf(X)) ) ), L2),
    findall(N, ( nth1(I, L1, N-X), nth1(I, L2, _-Y), integer(X), integer(Y), X =\= Y ), Ns).

% A clause's built-ins and ordered goals: info(Hard, Ariths, Others,
% ListVars, Ords): Hard a reason it is never shared (a call of a variable,
% a goal that reads the world's offsets) or none; Ariths the arithmetic
% goals; Others the other built-in goals; ListVars the variables
% in lists at positions; Ords the goals whose result depends on the order
% of answers.
clause_info(D, C, info(Hard, As, Os, LVs, Ords, PCVs)) :-
    clause_parts(C, Hs, B),
    findall(X, goal_item(D, B, X), Items),
    ( memberchk(hard(Hd), Items) -> Hard = Hd ; Hard = none ),
    findall(G, member(arith(G), Items), As),
    findall(G, member(other(G), Items), Os),
    findall(G, member(ord(G), Items), Ords),
    findall(V, ( ( member(H, Hs) ; member(user(H), Items) ), sub_term(L, H), compound(L), L = [_|_], sub_term(S, L), S = '$sv'(V) ), LVs0),
    sort(LVs0, LVs),
    findall(V, ( member(poly(G), Items), G =.. [_, X, Y], ( X = '$sv'(V), compound(Y), Y \= '$sv'(_) ; Y = '$sv'(V), compound(X), X \= '$sv'(_) ) ), PCVs0),
    sort(PCVs0, PCVs).

goal_item(D, G, X) :-
    goal_kind(D, G, K),
    (   K == var -> X = hard(meta_call)
    ;   K == offsets -> X = hard(reads_offsets)
    ;   K = neg(Y) -> goal_item(D, Y, X)
    ;   K == control, G = (A -> _), user_call(D, A) -> ( X = ord(A) ; G =.. [_|As], member(Y, As), goal_item(D, Y, X) )
    ;   K == control, G = (A *-> _) -> ( X = ord(A) ; G =.. [_|As], member(Y, As), goal_item(D, Y, X) )
    ;   K == control -> G =.. [_|As], member(Y, As), goal_item(D, Y, X)
    ;   K == ordered -> ( X = ord(G) ; inner_goals(G, As), member(Y, As), goal_item(D, Y, X) )
    ;   K == arith -> X = arith(G)
    ;   K == builtin -> X = other(G)
    ;   K == poly -> X = poly(G)
    ;   K == user -> X = user(G) ).

user_call(D, G) :- body_call(G, _, Q, _), memberchk(Q, D), !.

%% ---------------------------------------------------------------------------
%% A clause's class under g: ok (plain), ext (checked by its answers) or
%% bad(Why)

clause_class(SI, Id, Cl) :-
    (   sym_cls(SI, Id, Cl0) -> Cl = Cl0
    ;   ctx(_, _, G, _, t(TY, MV, VC, CP, _, _, D)),
        memberchk(s(SI, P, _), G),
        sym_info(Id, info(Hard, As, Os, LVs, Ords, PCVs)),
        ctx(_, K, _, _, _),
        findall(V, ( member(A, As), \+ shift_goal(P, K, MV, Id, A), sub_term(S, A), S = '$sv'(V) ), AVs),
        (   Hard \== none -> Cl0 = bad(Hard)
        ;   fixed_vars(P, VC, CP, MV, Id, PCVs, Fixed),
            (   member(O, Ords), \+ ord_fixed(D, TY, MV, Id, P, Fixed, O) -> Cl0 = bad(ordered)
            ;   ( member(V, AVs), get_assoc(Id-V, MV, _)
                ; member(O, Os), sub_term(S, O), S = '$sv'(V), \+ memberchk(V, Fixed)
                ; member(V, LVs), \+ memberchk(V, Fixed) )
            ->  ( Ords == [] -> Cl0 = ext ; Cl0 = bad(ordered_with_builtins) )
            ;   Cl0 = ok ) ),
        assertz(sym_cls(SI, Id, Cl0)), Cl = Cl0 ).

% the clause's variables that g leaves fixed: those of classes g neither
% marks nor renames and that hold no compound term; and those of no class
% (they occur only in built-ins, and in polymorphic goals with constants)
% that no polymorphic goal binds to a compound term. (A variable of no
% class takes its value from the built-ins it occurs in; if each of those
% has its classed variables fixed, the value is made of fixed values and
% constants g does not map; if one has not, the clause is checked by its
% answers whatever this says.)
fixed_vars(g(_, Tau), VC, CP, MV, Id, PCVs, Fixed) :-
    sym_canon(Id, _, C), term_variables_sv(C, All),
    ( Tau == [] -> RCs = [] ; assoc_to_keys(Tau, TKs), findall(Cl, member(Cl-_, TKs), RCs0), sort(RCs0, RCs) ),
    findall(V, ( member(V, All),
                 (   get_assoc(Id-V, VC, Cl)
                 ->  \+ get_assoc(Id-V, MV, _), \+ get_assoc(Cl, CP, _), \+ memberchk(Cl, RCs)
                 ;   \+ memberchk(V, PCVs) ) ), Fixed).

term_variables_sv(C, Vs) :- findall(V, ( sub_term(S, C), S = '$sv'(V) ), Vs0), sort(Vs0, Vs).
sv_vars(T, Vs) :- term_variables_sv(T, Vs).

% A turn by a fixed amount, E is (D + X) mod K or (D - X) mod K, D and E
% marked, X free of marked variables, K the number of directions: where p
% is a rotation, p(d) = (d + c) mod K, it commutes with p (the image of E
% is (p(D) + X) mod K), so the goal does not count as arithmetic on a
% marked variable.
shift_goal(g(P, _), K, MV, Id, E0 is R) :-
    E0 = '$sv'(E), get_assoc(Id-E, MV, _),
    R = mod(S, K1), K1 == K,
    ( S = D0 + X ; S = X + D0 ; S = D0 - X ), D0 = '$sv'(Dv), get_assoc(Id-Dv, MV, _),
    \+ ( sub_term(T, X), T = '$sv'(V), get_assoc(Id-V, MV, _) ),
    arg(1, P, C), forall(between(0, K, I), ( I >= K -> true ; A is I + 1, arg(A, P, PI), PI =:= (I + C) mod K )), !.

% an ordered goal g leaves as it is: its variables fixed, its image itself
ord_fixed(D, TY, MV, Id, P, Fixed, O) :-
    sv_vars(O, Vs), forall(member(V, Vs), memberchk(V, Fixed)),
    sigma_goal(D, TY, MV, Id, P, O, O1), O1 == O.

%% ---------------------------------------------------------------------------
%% g on canonical clauses: integers at marked positions (and those a
%% polymorphic goal compares with a marked variable), atoms at positions of
%% renamed classes (and those compared with a variable of one)

sigma_clause(D, TY, MV, Id, P, C, C1) :-
    (   C = (H :- B) -> sigma_term(H, free, TY, P, H1), sigma_goal(D, TY, MV, Id, P, B, B1), C1 = (H1 :- B1)
    ;   C = r(H, B, N) -> sigma_term(H, free, TY, P, H1), sigma_goal(D, TY, MV, Id, P, B, B1), C1 = r(H1, B1, N1),
        % (a name bound to a constant, the direction's, names nothing the
        % analysis reads: rd_analyze reads the names of variables only)
        maplist([Nm=X, Nm=Y]>>( integer(X) -> sd(P, X, Y) ; Y = X ), N, N1) ).

sigma_goal(D, TY, MV, Id, P, G, G1) :-
    goal_kind(D, G, K),
    (   K = neg(X) -> G = (ground(X0) -> \+ _ ; throw(T0)), sigma_goal(D, TY, MV, Id, P, X, X1),
        ( X0 == X, T0 = rd(nonground_negation, X2), X2 == X -> G1 = (ground(X1) -> \+ X1 ; throw(rd(nonground_negation, X1))) ; G1 = G )
    ;   K == control -> G =.. [F|As], maplist(sigma_goal(D, TY, MV, Id, P), As, Bs), G1 =.. [F|Bs]
    ;   K == ordered
    ->  (   G = once(A) -> G1 = once(A1), sigma_goal(D, TY, MV, Id, P, A, A1)
        ;   G = forall(A, B) -> G1 = forall(A1, B1), sigma_goal(D, TY, MV, Id, P, A, A1), sigma_goal(D, TY, MV, Id, P, B, B1)
        ;   G = findall(T, A, L) -> G1 = findall(T, A1, L), sigma_goal(D, TY, MV, Id, P, A, A1)
        ;   G = aggregate_all(S, A, R) -> G1 = aggregate_all(S, A1, R), sigma_goal(D, TY, MV, Id, P, A, A1) )
    ;   K == poly -> G =.. [F, X, Y], sigma_poly(TY, MV, Id, P, X, Y, X1, Y1), G1 =.. [F, X1, Y1]
    ;   K == user -> sigma_term(G, free, TY, P, G1)
    ;   G1 = G ).

% (the sides of a polymorphic goal: a constant facing a variable takes the
% variable's class; compound sides map by their positions)
sigma_poly(TY, MV, Id, P, X, Y, X1, Y1) :-
    (   X = '$sv'(N), atomic(Y), Y \== [] -> X1 = X, sigma_const(MV, Id, N, P, Y, Y1)
    ;   Y = '$sv'(N), atomic(X), X \== [] -> Y1 = Y, sigma_const(MV, Id, N, P, X, X1)
    ;   compound(X), compound(Y), X \= '$sv'(_), Y \= '$sv'(_), \+ X = [_|_], functor(X, F, A), functor(Y, F, A)
    ->  X =.. [F|Xs], Y =.. [F|Ys], maplist(sigma_poly(TY, MV, Id, P), Xs, Ys, Xs1, Ys1), X1 =.. [F|Xs1], Y1 =.. [F|Ys1]
    ;   sigma_term(X, free, TY, P, X1), sigma_term(Y, free, TY, P, Y1) ).
sigma_const(MV, Id, N, P, X, X1) :-
    (   integer(X) -> ( get_assoc(Id-N, MV, _) -> sd(P, X, X1) ; X1 = X )
    ;   atom(X), P = g(_, Tau), Tau \== [], ctx_vc(VC), get_assoc(Id-N, VC, Cl) -> st(P, Cl, X, X1)
    ;   X1 = X ).
ctx_vc(VC) :- nb_getval(rd_sym_vc, VC).

% sigma_term(+T, +Pos, +TY, +P, -T1): T at position Pos (F/A-I, or free)
sigma_term(T, Pos, TY, P, T1) :-
    (   var(T) -> T1 = T
    ;   integer(T) -> TY = ty(MP, _), ( Pos \== free, get_assoc(Pos, MP, _) -> sd(P, T, T1) ; T1 = T )
    ;   atom(T) -> ( Pos \== free, P = g(_, Tau), Tau \== [], TY = ty(_, PC) -> pos_class(PC, Pos, Cl), st(P, Cl, T, T1) ; T1 = T )
    ;   T = '$sv'(_) -> T1 = T
    ;   T = [_|_] -> T1 = T                % (lists are opaque to the typing)
    ;   compound(T) -> functor(T, F, A), functor(T1, F, A), sigma_args(1, A, F/A, T, TY, P, T1)
    ;   T1 = T ).
sigma_args(I, A, FA, T, TY, P, T1) :-
    (   I > A -> true
    ;   arg(I, T, X), sigma_term(X, FA-I, TY, P, Y), arg(I, T1, Y), I1 is I + 1, sigma_args(I1, A, FA, T, TY, P, T1) ).

pos_class(PC, Pos, Cl) :- ( get_assoc(Pos, PC, Cl0) -> Cl = Cl0 ; Cl = p(Pos) ).

%% ---------------------------------------------------------------------------
%% A renaming of atoms to go with a permutation of the directions: where
%% the image of a helper clause under the permutation is no clause of the
%% helper, the clauses that differ from it only in atoms each propose a
%% renaming of those atoms in their classes (key_dir(right, 0) turned a
%% quarter becomes key_dir(right, 2), and key_dir(down, 2) proposes right
%% -> down in key_dir's first argument's class); a proposal that is the
%% only one consistent with those taken so far is taken, until none is.
%% Each class's renaming must be a permutation of the atoms it moves. It is
%% a candidate only: every predicate is still checked under it.

derive_tau(P, TY, MV, VC, _CP, D, PIx, Tau) :-
    assoc_to_values(PIx, Idss),
    findall(Cands, ( member(Ids, Idss), member(Id, Ids), sym_canon(Id, _, C),
                     sigma_clause(D, TY, MV, Id, P, C, C1),
                     \+ ( member(Id2, Ids), sym_canon(Id2, _, C2), C2 == C1 ),
                     findall(Ps, ( member(Id2, Ids), sym_canon(Id2, _, C2), atom_pairs(C1, C2, _, []),
                                   class_pairs(D, VC, Id2, C1, C2, Ps0), sort(Ps0, Ps) ), Cands),
                     Cands \== [] ), Cs),
    empty_assoc(T0), empty_assoc(I0),
    tau_fix(Cs, T0, I0, T1),
    assoc_to_list(T1, Pairs),
    (   \+ ( member((_-A)-B, Pairs), A \== B ) -> Tau = []
    ;   forall(member((Cl-_)-B, Pairs), get_assoc(Cl-B, T1, _))
    ->  findall((Cl-A)-B, ( member((Cl-A)-B, Pairs), A \== B ), TPs), list_to_assoc(TPs, Tau)
    ;   Tau = [] ).

% the classed pairs of atoms where two clauses of one shape differ (or
% agree): Class-(A-B); an atom where the typing gives no class (a
% built-in's argument, a list) must agree
class_pairs(D, VC, Id2, C1, C2, Ps) :-
    clause_parts(C1, Hs1, B1), clause_parts(C2, Hs2, B2),
    findall(N-X, ( member(H, Hs1), leaf_node(H, free, Id2, N, leaf(X)) ; goal_leaf(D, Id2, B1, N, leaf(X)) ), L1),
    findall(N-X, ( member(H, Hs2), leaf_node(H, free, Id2, N, leaf(X)) ; goal_leaf(D, Id2, B2, N, leaf(X)) ), L2),
    length(L1, Len), length(L2, Len),
    findall(Cl-(X-Y), ( nth1(I, L1, _-X), nth1(I, L2, N-Y), atom(X), node_class(VC, N, Cl) ), Ps),
    % (every atom where the two differ is at a node)
    atom_pairs(C1, C2, All, []),
    aggregate_all(count, ( member(X-Y, All), X \== Y ), ND),
    aggregate_all(count, ( member(_-(X-Y), Ps), X \== Y ), ND).
node_class(VC, v(Id, N), Cl) :- !, get_assoc(Id-N, VC, Cl).
node_class(_, p(Pos), Cl) :- ctx_pc(PC), pos_class(PC, Pos, Cl).
ctx_pc(PC) :- nb_getval(rd_sym_pc, PC).

tau_fix(Cs, T0, I0, T) :-
    tau_pass(Cs, T0, I0, T1, I1, Changed),
    ( Changed == true -> tau_fix(Cs, T1, I1, T) ; T = T1 ).
tau_pass([], T, I, T, I, false).
tau_pass([Cands|Cs], T0, I0, T, I, Ch) :-
    include(consistent(T0, I0), Cands, Ok),
    (   Ok = [Ps], \+ ( member(Cl-(A-_), Ps), \+ get_assoc(Cl-A, T0, _) ) -> T1 = T0, I1 = I0, Ch0 = false
    ;   Ok = [Ps] -> add_pairs(Ps, T0, I0, T1, I1), Ch0 = true
    ;   T1 = T0, I1 = I0, Ch0 = false ),
    tau_pass(Cs, T1, I1, T, I, Ch1),
    ( ( Ch0 == true ; Ch1 == true ) -> Ch = true ; Ch = false ).
consistent(T, I, Ps) :-
    forall(member(Cl-(A-B), Ps), ( ( get_assoc(Cl-A, T, B1) -> B1 == B ; true ), ( get_assoc(Cl-B, I, A1) -> A1 == A ; true ) )).
add_pairs([], T, I, T, I).
add_pairs([Cl-(A-B)|Ps], T0, I0, T, I) :- put_assoc(Cl-A, T0, B, T1), put_assoc(Cl-B, I0, A, I1), add_pairs(Ps, T1, I1, T, I).

% two terms equal but for atoms
atom_pairs(X, Y, Ps, Ps0) :-
    (   atom(X) -> atom(Y), Ps = [X-Y|Ps0]
    ;   X = '$sv'(N) -> Y == '$sv'(N), Ps = Ps0
    ;   compound(X) -> compound(Y), functor(X, F, A), functor(Y, F, A), X =.. [_|Xs], Y =.. [_|Ys], atom_pairs_l(Xs, Ys, Ps, Ps0)
    ;   X == Y, Ps = Ps0 ).
atom_pairs_l([], [], Ps, Ps).
atom_pairs_l([X|Xs], [Y|Ys], Ps, Ps0) :- atom_pairs(X, Y, Ps, Ps1), atom_pairs_l(Xs, Ys, Ps1, Ps0).

%% ---------------------------------------------------------------------------
%% Invariance of a predicate under g: pi(PiTerm), arg(J, PiTerm) the
%% place among the predicate's clauses of the image of its J-th clause,
%% or no(Reason)

pred_inv(SI, FA, R) :-
    (   sym_pinv(SI, FA, R0) -> R = R0
    ;   ctx(_, _, _, _, t(_, _, _, _, PIx, _, _)),
        ( get_assoc(FA, PIx, Ids) -> true ; Ids = [] ),
        catch(clauses_inv(SI, Ids, R0), E, R0 = no(error(E))),
        assertz(sym_pinv(SI, FA, R0)), R = R0 ).

clauses_inv(SI, Ids, R) :-
    ctx(Mod, _, G, Model, t(TY, MV, _, _, _, _, D)),
    memberchk(s(SI, P, _), G),
    findall(Id-Cl, ( member(Id, Ids), clause_class(SI, Id, Cl) ), IdCls),
    (   member(Id-bad(Why), IdCls) -> R = no(bad(Id, Why))
    ;   findall(J-J1, ( nth1(J, Ids, Id), sym_canon(Id, _, C), sigma_clause(D, TY, MV, Id, P, C, C1),
                        ( nth1(J1, Ids, Id2), sym_canon(Id2, _, C2), C2 == C1 -> true ; J1 = none ) ), JJs),
        pairs_values(JJs, J1s),
        (   member(J-none, JJs) -> nth1(J, Ids, IdN), R = no(image_missing(IdN))
        ;   msort(J1s, S1), sort(J1s, S2), S1 \== S2 -> R = no(duplicate_clauses)
        ;   PiT =.. [pi|J1s],
            findall(J, ( nth1(J, Ids, Id), memberchk(Id-ext, IdCls) ), Exts),
            (   member(J, Exts), arg(J, PiT, J1), \+ answers_map(Mod, Model, TY, P, Ids, J, J1)
            ->  nth1(J, Ids, IdX), R = no(answers(IdX))
            ;   R = pi(PiT) ) ) ).

% The answers of clause J (the head, for an open call, by a counted search
% through the model's clauses), mapped by g, are those of clause J1.
answers_map(Mod, Model, TY, P, Ids, J, J1) :-
    model_hclauses(Model, hclauses(HCs, _)),
    nth1(J, Ids, h(K)), nth1(J1, Ids, h(K1)),
    nth1(K, HCs, hc(H, B, _)), nth1(K1, HCs, hc(H1, B1, _)),
    hc_index_memo(Model, HCs, Ix),
    clause_answers(Mod-Ix, H, B, As),
    clause_answers(Mod-Ix, H1, B1, As1),
    maplist([A, S]>>sigma_term(A, free, TY, P, S), As, Ss),
    canon_set(Ss, C), canon_set(As1, C1), C == C1.

clause_answers(MI, H, B, As) :-
    copy_term(H-B, H2-B2),
    catch(findall(H2, rd_unfold:bt_solve(MI, B2, c(0), 200_000), As0), _, fail),
    length(As0, N), N =< 100_000, As = As0.

canon_set(Ts, S) :- maplist([T, C]>>( copy_term(T, C), numbervars(C, 0, _) ), Ts, Cs), sort(Cs, S).

hc_index_memo(Model, HCs, Ix) :-
    Model = model(Mod, _, _, _, _),
    (   nb_current(rd_sym_ix, Mod-Ix0) -> Ix = Ix0
    ;   rd_unfold:hc_index(HCs, Ix), nb_setval(rd_sym_ix, Mod-Ix) ).

%% ---------------------------------------------------------------------------
%% Can clause I's analysis for E be mapped from its analysis for D?

% the predicates a clause body reaches
reached(CG, D, B, Ps) :-
    findall(Q, ( body_call(B, _, Q, _), memberchk(Q, D) ), Q0),
    sort(Q0, Qs),
    ( nb_current(rd_sym_cga, CG-CGA) -> true ; list_to_assoc(CG, CGA), nb_setval(rd_sym_cga, CG-CGA) ),
    reach_set(Qs, CGA, Ps, assoc).

share_ok(I, D, E, SI, P, Why) :-
    ctx(_, _, _, _, t(TY, MV, _, _, _, CG, Df)),
    (   \+ sym_canon(r6(I, D), _, _) -> Why = no_instance
    ;   sym_canon(r6(I, D), _, CD), sym_canon(r6(I, E), _, CE),
        clause_class(SI, r6(I, D), Cl),
        (   Cl \== ok -> Why = body(Cl)
        ;   sigma_clause(Df, TY, MV, r6(I, D), P, CD, CD1), CD1 \== CE -> Why = clause_not_symmetric
        ;   (   sym_reach(I, Ps) -> true
            ;   CD = r(_, B, _), reached(CG, Df, B, Ps), assertz(sym_reach(I, Ps)) ),
            (   member(FA, Ps), pred_inv(SI, FA, no(R)) -> Why = pred(FA, R)
            ;   Why = ok ) ) ).

%!  sym_map(+RC, +E, +CT, +Model, -V) is semidet.
%   The result (v(Cases, Steps), relative ids) of clause RC's analysis for
%   direction E, mapped from an earlier direction's.
sym_map(RC, E, CT, Model, V) :-
    nb_current(rd_sym, ctx(_, _, _, _, _)),
    RC = rc(I, _, _, Line, _), sym_r6_clause(I),
    sym_res(I, _, _, _, _), ctx(_, _, G, _, _),
    (   sym_res(I, D, _, Sd, Inf), D < E,
        member(s(SI, P, _), G), sd(P, D, E),
        share_ok(I, D, E, SI, P, Why),
        ( Why == ok -> true ; report(Line, I, E, D, SI, Why), fail ),
        fast_term_serialized(Vd, Sd),
        catch(map_result(SI, P, CT, Model, Vd, V0), sym_unmappable(R), ( report(Line, I, E, D, SI, unmappable(R)), fail )),
        !,
        report(Line, I, E, D, SI, shared),
        ( Inf =:= 0 -> true ; add_inferences(Inf, sym) ),
        V = V0
    ;   report(Line, I, E, none, none, direct), fail ).

report(Line, I, E, D, SI, Why) :-
    (   mode(report) -> format(user_error, "%%rdc-sym line ~w clause ~w dir ~w from ~w by ~w: ~q~n", [Line, I, E, D, SI, Why])
    ;   true ).

%% ---------------------------------------------------------------------------
%% Mapping a result

map_result(SI, P, CT, Model, v(Cs, Ls), v(Cs2, Ls2)) :-
    model_hclauses(Model, hclauses(HCs, _)),
    ann_ct(SI, P, CT, ACT),
    ctx(_, _, _, _, t(MP, _, _, _, _, _, _)),
    % (a model with bonds tests the legality of inputs and outputs against
    % cell/1: rd_analyze, cell_check/1)
    ( nb_current(rd_cell_check, _-CM), CM \== none -> Strict = true ; Strict = false ),
    % the unfolding steps: the goal unfolded at each id
    findall(Rel-G, member(unfolded(Rel, _, G, _, _, _), Ls), RGs),
    maplist(map_case(SI, P, MP, CT, ACT, Strict, HCs, RGs), Cs, KCs),
    pairs_keys_values(KCs, Ks, Cs1),
    findall(K-I-C, ( nth1(I, Ks, K), nth1(I, Cs1, C) ), KICs0),
    keysort_stable(KICs0, KICs), findall(C, member(_-_-C, KICs), Cs2),
    findall(K-S, ( member(S0, Ls), map_step(SI, HCs, RGs, S0, S, K) ), KSs0),
    keysort(KSs0, KSs),
    ( KSs = [[]-_|_] -> step_log([], KSs, Log), reverse(Log, Ls2) ; KSs == [] -> Ls2 = [] ; throw(sym_unmappable(steps)) ).

keysort_stable(L, S) :- findall(K-(I-C), member(K-I-C, L), L1), keysort(L1, S1), findall(K-I-C, member(K-(I-C), S1), S).

% The unfolder's log of a clause (rd_unfold, unfold_clause/7): its own
% step, then for each branch in order the branch's log reversed; the
% clause's result keeps it reversed (clause_result/5).
step_log(K, KSs, [S|Rest]) :-
    memberchk(K-S, KSs),
    findall(K1, ( member(K1-_, KSs), append(K, [_], K1) ), Ch0), msort(Ch0, Ch),
    findall(R, ( member(C, Ch), step_log(C, KSs, L), reverse(L, R) ), Rs),
    append(Rs, Rest).

map_step(SI, HCs, RGs, unfolded(Rel, LR, G, NB, S0, S1), unfolded(Rel1, LR, G, NB, S0, S1), Key) :-
    map_id(SI, HCs, RGs, Rel, Rel1, Key).

% id(Suffix): '.3.1.n2', each component a clause number of the predicate
% unfolded at the id before it (renumbered by pi), or an alternative of
% the cell type (n), which sigma keeps
map_id(SI, HCs, RGs, id(Suf), id(Suf1), Key) :-
    atomic_list_concat(Parts0, '.', Suf),
    ( Parts0 = [''|Parts] -> true ; Parts0 == [''] -> Parts = [] ; throw(sym_unmappable(id(Suf))) ),
    map_parts(Parts, '', SI, HCs, RGs, Parts1, Key),
    ( Parts1 == [] -> Suf1 = '' ; atomic_list_concat([''|Parts1], '.', Suf1) ).

map_parts([], _, _, _, _, [], []).
map_parts([X|Xs], Pre, SI, HCs, RGs, [Y|Ys], [KX|Ks]) :-
    (   memberchk(id(Pre)-G, RGs) -> true ; throw(sym_unmappable(no_step(Pre))) ),
    (   atom_concat(n, NA, X), atom_number(NA, N), G = not(_) -> Y = X, KX = N
    ;   atom_number(X, J), G = F/A
    ->  ( pred_inv(SI, F/A, pi(Pi)) -> arg(J, Pi, J1) ; throw(sym_unmappable(pred(F/A))) ),
        atom_number(Y, J1), KX = J1
    ;   throw(sym_unmappable(part(X))) ),
    atomic_list_concat([Pre, '.', X], Pre1),
    map_parts(Xs, Pre1, SI, HCs, RGs, Ys, Ks).

map_case(SI, P, MP, CT, ACT, Strict, HCs, RGs, case(N, Rel, LR, tests(MA, VA, MB, VB), KCs, Rows, Copies, info(Desc, KN, DN)),
         Key-case(N, Rel1, LR, tests(MA, VA1, MB, VB1), KCs, Rows1, Copies, info(Desc1, KN, DN))) :-
    ( is_list(Rows) -> true ; throw(sym_unmappable(code)) ),
    ( forall(member(KC, KCs), KC = kc(_, _, _, _, _)) -> true ; throw(sym_unmappable(derived_key)) ),
    ( forall(member(Cp, Copies), Cp = cp(_, _, _, _, _)) -> true ; throw(sym_unmappable(computed_copy)) ),
    map_id(SI, HCs, RGs, Rel, Rel1, Key),
    CT = ct(W, _, _), Full is (1 << W) - 1,
    sp_bits(ACT, Strict, MA, VA, VA1), sp_bits(ACT, Strict, MB, VB, VB1),
    % the key components' masks on each side, and their fields closed
    foldl(kc_mask(a), KCs, 0, KA), foldl(kc_mask(b), KCs, 0, KB),
    keys_closed(ACT, 0, MA, VA, KA), keys_closed(ACT, 0, MB, VB, KB),
    KnownA is MA \/ KA, KnownB is MB \/ KB,
    % the outputs' bits not left to copies
    foldl(cp_mask(c), Copies, 0, CMc), foldl(cp_mask(d), Copies, 0, CMd),
    OutC is Full /\ \ CMc, OutD is Full /\ \ CMd,
    ( Strict == true -> legal_alts(SI, ACT, MA, VA), legal_alts(SI, ACT, MB, VB) ; true ),
    maplist(map_row(SI, P, MP, ACT, Strict, KCs, MA-VA, MB-VB, KnownA, KnownB, OutC, OutD), Rows, Rows0),
    keysort(Rows0, Rows1),
    ( pairs_keys(Rows1, RKs), sort(RKs, SK), length(SK, NK), length(Rows1, NK) -> true ; throw(sym_unmappable(rows)) ),
    map_desc(P, MP, Desc, Desc1).

kc_mask(S, kc(S1, O, W, _, _), M0, M) :- ( S1 == S -> M is M0 \/ (((1 << W) - 1) << O) ; M = M0 ).
cp_mask(D, cp(_, _, W, D1, O), M0, M) :- ( D1 == D -> M is M0 \/ (((1 << W) - 1) << O) ; M = M0 ).

map_row(SI, P, MP, ACT, Strict, KCs, MA-VA, MB-VB, KnownA, KnownB, OutC, OutD, Key-Os, Key1-Os1) :-
    key_bits(KCs, Key, VA, VB, A0, B0),
    sp_bits(ACT, Strict, KnownA, A0, A1), sp_bits(ACT, Strict, KnownB, B0, B1),
    (   Strict == true
    ->  ( top_alt(ACT, MA, VA, _) -> true ; legal_alts(SI, ACT, KnownA, A0) ),
        ( top_alt(ACT, MB, VB, _) -> true ; legal_alts(SI, ACT, KnownB, B0) )
    ;   true ),
    rekey(KCs, A1, B1, 0, Key1),
    maplist(map_outcome(SI, P, MP, ACT, Strict, OutC, OutD), Os, Os0),
    sort(Os0, Os2), length(Os, NO), ( length(Os2, NO) -> true ; throw(sym_unmappable(outcomes)) ),
    maplist([o(C, D, R, G), o(R, C, D, G)]>>true, Os2, Os1).

key_bits([], _, A, B, A, B).
key_bits([kc(S, O, _, R, St)|Ks], Key, A0, B0, A, B) :-
    X is (Key // St) mod R,
    ( S == a -> A1 is A0 \/ (X << O), B1 = B0 ; B1 is B0 \/ (X << O), A1 = A0 ),
    key_bits(Ks, Key, A1, B1, A, B).
rekey([], _, _, K, K).
rekey([kc(S, O, W, R, St)|Ks], A, B, K0, K) :-
    ( S == a -> C = A ; C = B ), X is (C >> O) /\ ((1 << W) - 1),
    ( X < R -> true ; throw(sym_unmappable(digit)) ),
    K1 is K0 + X * St, rekey(Ks, A, B, K1, K).

% (an outcome in the order the analysis sorts it: o(C, D, Rate, Effects))
map_outcome(SI, P, MP, ACT, Strict, OutC, OutD, o(R, C, D, G), o(C1, D1, R1, G)) :-
    sigma_term(R, free, MP, P, R1),
    sigma_term(G, free, MP, P, G1), ( G1 == G -> true ; throw(sym_unmappable(effects)) ),
    sp_bits(ACT, Strict, OutC, C, C1), sp_bits(ACT, Strict, OutD, D, D1),
    ( Strict == true -> legal_alts(SI, ACT, OutC, C), legal_alts(SI, ACT, OutD, D) ; true ).

% In a model with bonds, an alternative whose legality cell/1 decides
% beyond the type (its ports correlated: rd_type, the inexact
% alternatives) must have cell/1 clauses that sigma maps onto each other,
% and reach only predicates sigma keeps.
legal_alts(SI, ACT, Known, Bits) :-
    (   top_alt(ACT, Known, Bits, I), nb_current(rd_legal_type, _-_-Inexact), memberchk(I, Inexact)
    ->  (   sym_pinv(SI, alt(I), R0) -> R = R0
        ;   catch(alt_inv(SI, I, R), E, R = no(error(E))), assertz(sym_pinv(SI, alt(I), R)) ),
        ( R = pi(_) -> true ; throw(sym_unmappable(legality(I, R))) )
    ;   true ).

alt_inv(SI, I, R) :-
    ctx(_, _, _, _, t(_, _, _, _, PIx, CG, D)),
    nb_current(rd_legal_type, _-ct(_, _, Alts)-_), nth0(I, Alts, alt(S, _, _)),
    ( get_assoc(cell/1, PIx, CIds) -> true ; CIds = [] ),
    findall(Id, ( member(Id, CIds), sym_canon(Id, _, (cell(X) :- _)), \+ X \= S ), Ids),
    clauses_inv(SI, Ids, R0),
    (   R0 = pi(_)
    ->  findall(Q, ( member(Id, Ids), sym_canon(Id, _, (_ :- B)), body_call(B, _, Q, _), memberchk(Q, D) ), Q0),
        sort(Q0, Qs), reach_set(Qs, CG, Ps),
        ( member(FA, Ps), pred_inv(SI, FA, no(RR)) -> R = no(FA-RR) ; R = R0 )
    ;   R = R0 ).

% The head description: read back, mapped, written as the analysis
% writes it (rd_analyze, head_description/7), after checking that
% reading and writing gives it back unchanged.
map_desc(P, MP, Desc, Desc1) :-
    (   catch(term_to_atom_vars(Desc, T, VNs), _, fail),
        write_desc(T, VNs, D0), D0 == Desc
    ->  term_to_atom_vars(Desc, T1, VNs1), sigma_term(T1, free, MP, P, T2), write_desc(T2, VNs1, Desc1)
    ;   throw(sym_unmappable(desc(Desc))) ).
term_to_atom_vars(A, T, VNs) :- read_term_from_atom(A, T, [variable_names(VNs)]).
write_desc(T0, VNs, A) :-
    copy_term(T0-VNs, T-VNs1),
    maplist([N=V]>>( var(V) -> V = '$VAR'(N) ; true ), VNs1),
    term_variables(T, Anon), maplist(=('$VAR'('_')), Anon),
    format(atom(A), '~W', [T, [quoted(true), numbervars(true)]]).


%% ---------------------------------------------------------------------------
%% sigma on codes. The cell type annotated for sigma: sct(W, TagW, Alts,
%% Clean), each alternative a(Fields, Clean) or bad(Reason) (sigma takes it
%% to another: a direction in its skeleton), each field f(Off, W, Kind),
%% Kind = none (sigma keeps every code), perm(T, Rec) (arg(C + 1, T) is the
%% image of code C, and Rec the nested type's own fields, rec(SCT), for a
%% code only partly known, or none), rec(SCT) (a type too large to list,
%% whose own fields sigma maps) or bad(Reason) (some value's image is not
%% a value of the field). Clean: sigma maps the whole type onto itself.

ann_ct(SI, P, CT, ACT) :-
    (   sym_ann(SI, A0) -> ACT = A0
    ;   ctx(_, _, _, _, t(MP, _, _, _, _, _, _)),
        ann(CT, free, MP, P, ACT), assertz(sym_ann(SI, ACT)) ).

ann(ct(W, TagW, Alts), Pos, MP, P, sct(W, TagW, AAlts, Clean)) :-
    maplist(ann_alt(Pos, MP, P), Alts, AAlts),
    ( forall(member(A, AAlts), A = a(_, true)) -> Clean = true ; Clean = false ).

ann_alt(Pos, MP, P, alt(S0, Fs0, _), A) :-
    alt_holes_copy(alt(S0, Fs0, 0), S, Fs),
    sigma_term(S, Pos, MP, P, S1),
    (   S1 =@= S
    ->  maplist(ann_field(S, Pos, MP, P), Fs, Fields),
        ( forall(member(f(_, _, K), Fields), kind_clean(K)) -> C = true ; C = false ),
        A = a(Fields, C)
    ;   A = bad(skeleton) ).

kind_clean(none).
kind_clean(perm(_, _)).
kind_clean(rec(sct(_, _, _, true))).

ann_field(S, Pos, MP, P, fld(Hs, Off, FT), f(Off, FW, Kind)) :-
    maplist(hole_pos(S, Pos), Hs, HPs),
    (   memberchk(none, HPs) -> ( FT = sub(CT2) -> ct_width(CT2, FW) ; FT = joint(FW, _) ), Kind = bad(hole)
    ;   FT = sub(CT2), HPs = [HP]
    ->  ct_width(CT2, FW), ct_count(CT2, NC), ct_maxcode(CT2, Max),
        (   NC =< 65536, Max =< 65535
        ->  Max1 is Max + 1,
            findall(C1, ( between(0, Max, C),
                          (   catch(decode(CT2, C, V), _, fail)
                          ->  sigma_term(V, HP, MP, P, V1),
                              ( catch(encode(CT2, V1, C1), _, fail) -> true ; C1 = none )
                          ;   C1 = C ) ), L),
            (   memberchk(none, L) -> Kind = bad(value)
            ;   T1 =.. [perm|L],
                % (and the fields inside, for a code only partly known)
                ann(CT2, HP, MP, P, A2),
                ( identity_perm(T1, Max1) -> Kind = none ; Kind = perm(T1, rec(A2)) ) )
        ;   ann(CT2, HP, MP, P, A2), Kind = rec(A2) )
    ;   FT = joint(FW, Tuples)
    ->  length(Tuples, NT),
        (   NT > 65536 -> Kind = bad(joint_size)
        ;   findall(C1, ( member(Tu, Tuples),
                          maplist([V, HPx, V1]>>sigma_term(V, HPx, MP, P, V1), Tu, HPs, Tu1),
                          ( joint_index(Tuples, Tu1, C1) -> true ; C1 = none ) ), L),
            (   memberchk(none, L) -> Kind = bad(tuple)
            ;   T1 =.. [perm|L], ( identity_perm(T1, NT) -> Kind = none ; Kind = perm(T1, none) ) ) ) ).

identity_perm(T, N) :- forall(between(1, N, A), ( arg(A, T, C), C =:= A - 1 )).

% the position of a hole in a skeleton (Pos where the skeleton is the hole)
hole_pos(S, Pos, H, HP) :- ( hole_pos1(S, Pos, H, HP0) -> HP = HP0 ; HP = none ).
hole_pos1(S, Pos, H, HP) :-
    (   S == H -> HP = Pos
    ;   compound(S), functor(S, F, A), between(1, A, I), arg(I, S, X), hole_pos1(X, F/A-I, H, HP) ).

% sp_bits(+ACT, +Strict, +Known, +Bits, -Bits1): sigma on the fields of a
% code whose bits Known holds (the others are left; a field partly known,
% or an alternative whose tag is partly known, cannot be mapped). Strict:
% every alternative entered must be clean (models with bonds, whose
% legality tests read the alternative's states).
sp_bits(ACT, Strict, Known, Bits, Bits1) :- sp(ACT, Strict, 0, Known, Bits, Bits1).

sp(sct(W, TagW, Alts, _), Strict, Off, Known, B0, B) :-
    Region is ((1 << W) - 1) << Off,
    (   Known /\ Region =:= 0 -> B = B0
    ;   TagM is ((1 << TagW) - 1) << Off,
        (   Known /\ TagM =:= TagM -> I is (B0 >> Off) /\ ((1 << TagW) - 1)
        ;   throw(sym_unmappable(tag)) ),
        ( nth0(I, Alts, Alt) -> true ; throw(sym_unmappable(tag_value)) ),
        (   Alt = a(Fields, Clean) -> true ; Alt = bad(R), throw(sym_unmappable(alternative(R))) ),
        ( Strict == true, Clean \== true -> throw(sym_unmappable(alternative_not_closed(I))) ; true ),
        Base is Off + TagW,
        sp_fields(Fields, Strict, Base, Known, B0, B) ).

sp_fields([], _, _, _, B, B).
sp_fields([f(FOff, FW, Kind)|Fs], Strict, Base, Known, B0, B) :-
    Abs is Base + FOff, FM is ((1 << FW) - 1) << Abs, K is Known /\ FM,
    (   K =:= 0 -> B1 = B0
    ;   Kind == none -> B1 = B0
    ;   Kind = perm(T, Rec)
    ->  (   K =:= FM
        ->  C is (B0 >> Abs) /\ ((1 << FW) - 1), A is C + 1,
            ( functor(T, _, N), A =< N -> arg(A, T, C1) ; throw(sym_unmappable(code)) ),
            B1 is (B0 /\ \ FM) \/ (C1 << Abs)
        ;   Rec = rec(S2) -> sp(S2, Strict, Abs, Known, B0, B1)
        ;   throw(sym_unmappable(partial_field)) )
    ;   Kind = rec(S2) -> sp(S2, Strict, Abs, Known, B0, B1)
    ;   Kind = bad(R) -> throw(sym_unmappable(field(R))) ),
    sp_fields(Fs, Strict, Base, Known, B1, B).

% The key components' fields must be closed under sigma: a tuple of key
% values is enumerated over each field's whole type, and the image of a
% tuple must be one. (KeyMask: the components' bits; Known, Bits: the
% tests, which fix the alternatives on the way to them.)
keys_closed(ACT, Off, Known, Bits, KeyMask) :-
    ACT = sct(W, TagW, Alts, Clean),
    Region is ((1 << W) - 1) << Off,
    (   KeyMask /\ Region =:= 0 -> true
    ;   KeyMask /\ Region =:= Region -> ( Clean == true -> true ; throw(sym_unmappable(key_not_closed)) )
    ;   TagM is ((1 << TagW) - 1) << Off,
        ( Known /\ TagM =:= TagM -> I is (Bits >> Off) /\ ((1 << TagW) - 1) ; throw(sym_unmappable(key_tag)) ),
        ( nth0(I, Alts, a(Fields, _)) -> true ; throw(sym_unmappable(key_alternative)) ),
        Base is Off + TagW,
        forall(member(f(FOff, FW, Kind), Fields),
               (   Abs is Base + FOff, FM is ((1 << FW) - 1) << Abs, K is KeyMask /\ FM,
                   (   K =:= 0 -> true
                   ;   K =:= FM, kind_clean(Kind) -> true
                   ;   ( Kind = rec(S2) ; Kind = perm(_, rec(S2)) ) -> keys_closed(S2, Abs, Known, Bits, KeyMask)
                   ;   throw(sym_unmappable(key_field)) ) )) ).

% the top-level alternative a code's tag names, where the tag is known
top_alt(sct(_, TagW, _, _), Known, Bits, I) :-
    TagM is (1 << TagW) - 1, Known /\ TagM =:= TagM, I is Bits /\ TagM.
