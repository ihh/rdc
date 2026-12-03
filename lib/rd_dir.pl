:- module(rd_dir, [ compile_dirs/3,      % +Model, +CT, -DirSpec
                    topology_dirs/2,     % ?Topology, -[d(DX,DY)]
                    ref_dir_weights/4,   % +Model, +Cell, +Topology, -Weights
                    coalesce_ranges/2, mask_runs/2, key_word/4, case_key/4
                  ]).

/** <module> Direction preferences: dir(X, D, W).

The cell that initiates a reaction (A) chooses which neighbour it acts on.
dir(X, D, W) gives the relative weight W of a cell in state X choosing the
neighbour in direction D, an index 0..deg-1 (clockwise from east, y down; see
the direction built-ins in rd_load). For each state and each
neighbour direction of the topology, W is the FIRST answer of dir(X, D, W),
and 1 if there is none, so `dir(_, _, 1)` is the implied default and the
Prolog idiom of a specific clause followed by a general one needs no cut.
Weights must be finite and nonnegative; all-zero means the state never acts
as A.

A reaction on the bond from i (state A) in direction k has hazard

    rate * deg * w(A,k) / sum_k' w(A,k')

so equal weights give `rate` per bond (the isotropic semantics), and weights
only redistribute a piece's hazard across directions. The uniformization
sampler is unchanged except that the direction is drawn from A's
distribution instead of uniformly.

Compilation. For each topology and each direction, every dir/3 clause is
matched against the cell type like a one-cell rule and tabulated over only the
fields its body and weight read. Per top-level alternative of A, the union of
the bit ranges read by the clauses that can match it is enumerated (bounded),
the first-answer weights are combined per direction, and states with equal
weight vectors share a distribution class. The result per topology is
    topo(Name, Alts, Classes)
      Alts    = [alt(Comps, ClassTable)] per top-level alternative
                Comps = [k(a, Off, Width, Radix, Stride)], ClassTable = [ClassId]
      Classes = [Weights]  (one weight per direction of the topology)
or isotropic, when every state has equal weights.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_analyze).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(assoc)).
:- use_module(library(aggregate)).
:- use_module(library(pairs)).

% Directions are indices 0..k-1 in the world's neighbour order; the kernel's
% neighbour table is generated from the same list.
topology_dirs(Model, Dirs) :- model_degree(Model, N), N1 is N - 1, numlist(0, N1, Dirs).

dir_clauses(Model, DCs) :-
    model_hclauses(Model, hclauses(HCs, _)),
    findall(hc(H,B,L), (member(hc(H,B,L), HCs), functor(H, dir, 3)), DCs).

%!  compile_dirs(+Model, +CT, -Spec) is det.
%   Spec = none (no dir/3) or dirs([topo(Name, isotropic | spec(Alts, Classes))]).
compile_dirs(Model, CT, Spec) :-
    dir_clauses(Model, DCs),
    (   DCs == [] -> Spec = none
    ;   model_topology(Model, T),
        topology_spec(Model, CT, DCs, T, S),
        Spec = dirs([topo(T, S)]) ).

topology_spec(Model, CT, DCs, T, Spec) :- topology_spec1(Model, CT, DCs, T, Spec).

topology_spec1(Model, CT, DCs, _T, Spec) :-
    topology_dirs(Model, Dirs),
    % clause cases per direction: dc(ClauseIndex, DirIndex, MA, VA, KCs, RowsAssoc)
    findall(DC, ( nth0(K, Dirs, Dir), nth1(I, DCs, HC), dir_case(Model, CT, I, HC, K, Dir, DC) ), Cases),
    CT = ct(_, TagW, Alts), length(Alts, NA), NA1 is NA - 1,
    length(Dirs, ND),
    findall(A, ( between(0, NA1, AI), alt_table(CT, TagW, AI, ND, Cases, A) ), AltTabs0),
    % global class numbering across alternatives
    findall(Ws, ( member(at(_, Vecs), AltTabs0), member(Ws, Vecs) ), AllVecs0),
    list_to_set(AllVecs0, Classes),
    maplist({Classes}/[at(Comps, Vecs), alt(Comps, Ids)]>>
                maplist({Classes}/[V, Id]>>once(nth0(Id, Classes, V)), Vecs, Ids),   % (once: no choice point left per key)
            AltTabs0, AltTabs),
    (   Classes = [W1], \+ ( member(X, W1), X =\= 1.0 ) -> Spec = isotropic
    ;   Classes = [W1], W1 = [X0|_], X0 > 0, \+ ( member(X, W1), X =\= X0 ) -> Spec = isotropic
    ;   Spec = spec(AltTabs, Classes) ).

dir_case(Model, CT, I, hc(H, Body, Line), K, Dir, dc(I, K, MA, VA, KCs, Assoc)) :-
    copy_term(H-Body, dir(P, D, W)-B1),
    D = Dir,                                   % fails if the clause excludes this direction
    match(P, CT, 0, a, Tests, Recs),
    foldl([t(_,Mi,Vi), M0-V0, M1-V1]>>(M1 is M0 \/ Mi, V1 is V0 \/ Vi), Tests, 0-0, MA-VA),
    classify(Recs, B1, W, none, none, KeyRecs, _),
    maplist(key_comp, KeyRecs, KCs0), strides(KCs0, 1, KCs),
    foldl([kc(_,_,_,R,_),S0,S1]>>(S1 is S0*R), KCs, 1, Size),
    ( Size =< 1 << 16 -> true ; rd_error(dir_table_over_budget, clause(I, Line, Size)) ),
    model_module(Model, M),
    run_bounded(Model,
        findall(Key-WV, ( enum_keys(KeyRecs, KCs, 0, Key), once(M:B1), weight(W, I, Line, WV) ), Rows0),
        dir(I)),
    sort(Rows0, Rows), Rows \== [],
    list_to_assoc(Rows, Assoc).

weight(W, I, Line, V) :-
    (   number(W) -> V0 = W
    ;   ground(W), catch(V0 is W, _, fail) -> true
    ;   rd_error(dir_weight_not_numeric, clause(I, Line, W)) ),
    V is float(V0),
    ( V >= 0, V < inf -> true ; rd_error(dir_weight_not_finite_nonnegative, clause(I, Line, V)) ).

% Table for one top-level alternative: enumerate the union of the bit ranges
% read by the cases that can match it, and give each assignment its weight
% vector (first matching clause per direction, default 1).
alt_table(_CT, TagW, AI, ND, Cases, at(Comps, Vecs)) :-
    TM is (1 << TagW) - 1,
    include({TM,AI}/[dc(_,_,MA,VA,_,_)]>>(MA /\ TM =:= 0 ; VA /\ TM =:= AI), Cases, Cs),
    NotTM is \TM,
    findall(r(O,W,kc(R)), ( member(dc(_,_,_,_,KCs,_), Cs), member(kc(_,O,W,R,_), KCs) ), R1),
    findall(r(O,W,test), ( member(dc(_,_,MA,_,_,_), Cs), M1 is MA /\ NotTM, mask_runs(M1, Runs),
                           member(O-W, Runs) ), R2),
    append(R1, R2, Rs),
    coalesce_ranges(Rs, Comps),
    foldl([k(_,_,_,R,_),P0,P1]>>(P1 is P0*R), Comps, 1, Size),
    ( Size =< 1 << 16 -> true ; rd_error(dir_table_over_budget, alternative(AI, Size)) ),
    S1 is Size - 1, ND1 is ND - 1,
    findall(Vec, ( between(0, S1, Key),
                   key_word(Comps, Key, 0, A0), A is A0 \/ AI,
                   findall(Wt, ( between(0, ND1, K), dir_weight(Cs, K, A, Wt) ), Vec) ), Vecs).

dir_weight(Cs, K, A, W) :-
    (   member(dc(_, K1, MA, VA, KCs, Assoc), Cs), K1 == K,
        A /\ MA =:= VA,
        case_key(KCs, A, 0, Key), get_assoc(Key, Assoc, W0)
    ->  W = W0
    ;   W = 1.0 ).

case_key([], _, K, K).
case_key([kc(_,O,W,R,St)|T], A, K0, K) :-
    V is (A >> O) /\ ((1 << W) - 1), V < R, K1 is K0 + V*St, case_key(T, A, K1, K).

key_word([], _, A, A).
key_word([k(a,O,_,R,St)|T], Key, A0, A) :-
    V is (Key // St) mod R, A1 is A0 \/ (V << O), key_word(T, Key, A1, A).

mask_runs(M, Runs) :- mask_runs(M, 0, Runs).
mask_runs(0, _, []) :- !.
mask_runs(M, Pos, Runs) :-
    (   M /\ 1 =:= 0 -> M1 is M >> 1, P1 is Pos+1, mask_runs(M1, P1, Runs)
    ;   run_len(M, 0, L), M1 is M >> L, P1 is Pos+L, Runs = [Pos-L|R], mask_runs(M1, P1, R) ).
run_len(M, L0, L) :- ( M /\ 1 =:= 1 -> M1 is M >> 1, L1 is L0+1, run_len(M1, L1, L) ; L = L0 ).

% Overlapping ranges merge; a range that is exactly one key component keeps
% that component's radix, otherwise the radix is 2^width.
coalesce_ranges(Rs, Comps) :-
    findall(O-r(O,W,K), member(r(O,W,K), Rs), P0), keysort(P0, P1), pairs_values(P1, Sorted),
    coalesce(Sorted, Groups),
    maplist(component, Groups, Comps0),
    kstrides(Comps0, 1, Comps).

coalesce([], []).
coalesce([r(O,W,K)|T], [[r(O,W,K)|G]|Gs]) :-
    End is O+W, take_overlapping(T, End, G, Rest), coalesce(Rest, Gs).
take_overlapping([r(O,W,K)|T], End, [r(O,W,K)|G], Rest) :- O < End, !,
    End1 is max(End, O+W), take_overlapping(T, End1, G, Rest).
take_overlapping(Rest, _, [], Rest).

% (one pass over the group: its span, and whether every range is the same
% key component, whose largest radix is then the component's)
component([r(O0,W0,K0)|Rs], k(a, O, W, R, _)) :-
    E0 is O0 + W0, ( K0 = kc(R00) -> Same0 = R00 ; Same0 = no ),
    span(Rs, O0, W0, O0, E0, Same0, O, End, Same),
    W is End - O,
    ( Same == no -> R is 1 << W ; R = Same ).
span([], _, _, O, E, S, O, E, S).
span([r(O1,W1,K1)|Rs], OF, WF, O0, E0, S0, O, E, S) :-
    Oa is min(O0, O1), Ea is max(E0, O1 + W1),
    (   S0 \== no, O1 == OF, W1 == WF, K1 = kc(R1) -> Sa is max(S0, R1) ; Sa = no ),
    span(Rs, OF, WF, Oa, Ea, Sa, O, E, S).

kstrides([], _, []).
kstrides([k(S,O,W,R,St)|T], St, [k(S,O,W,R,St)|T2]) :- St2 is St*R, kstrides(T, St2, T2).

%% Reference: per-direction weights of one ground cell, by direct evaluation
%% of the clauses in source order. (dir/3 itself is tabled, and tabled answers
%% do not come back in clause order, so it is not called directly.)
ref_dir_weights(Model, Cell, _World, Ws) :-
    model_module(Model, M),
    topology_dirs(Model, Dirs),
    dir_clauses(Model, DCs),
    maplist(ref_weight(M, DCs, Cell), Dirs, Ws).

ref_weight(M, DCs, Cell, D, W) :-
    (   member(hc(H, B, _), DCs), copy_term(H-B, dir(C1, D1, W1)-B1),
        C1 = Cell, D1 = D, once(M:B1)
    ->  W is float(W1)
    ;   W = 1.0 ).
