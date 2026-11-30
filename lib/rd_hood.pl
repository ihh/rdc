:- module(rd_hood, [ hood_tables/4 ]).   % +Model, +CT, +K, -Spec (none if no update_hood/6)

/** <module> Neighborhood rules: update_hood/6, tabulated by brute force.

update_hood(A, Bs, C, Ds, Rate, Effects) is the general form of a reaction
(spec/rdc-spec.tex, "Neighbourhood rules"): a cell in state A whose
neighbors (in direction order) hold Bs becomes C while they become Ds, at
Rate. It is the conceptual unification of pair and site reactions, and is
not optimized: every combination of the cell's and its k neighbors' legal
states is enumerated, |S|^(k+1) rows, under a budget, and the uniformized
kernel runs it by thinning (rd_codegen hood_fire): a share Mh/k of each
bond's attempts reads the k neighbors, finds the row, and writes the cell
and its neighbors when an outcome is chosen. Pair reactions and tally-based
site reactions, with or without bonds, are what the compiler optimizes;
rdc.pl warns when a model has update_hood/6 rules, and keeps it to the
uniformized kernel. Effects must be [] for now.

With bonds (bond_dir/4), a rule sees the neighborhood repaired: a port of
the center that points at a neighbor whose port does not point back holds
null, and so does a neighbor's port that points at the center when the
center's (repaired) port does not point back. The rule binds to those
states, as if the dangling ports had been null all along; the writes leave
the board as the rule says (an outcome that only repairs is no outcome).
Ports of a neighbor that point elsewhere are left as they are: their
partners lie outside the neighborhood.

Spec = hood(Index, Rows, Omax, Mh, NS): Index, for each state code below
2^W, its dense index (0..NS-1), or 65535 for a code that is not a legal
state; Rows, row(I, [C-Ds-Rate]) for each row I = idx(A) NS^k + sum_d
idx(B_d) NS^d with outcomes (C and Ds as codes); Omax, the most outcomes in
a row; Mh, the largest row total; NS, the number of legal states.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).

hood_budget(1048576).        % rows (at most 2^20)

hood_tables(Model, CT, K, Spec) :-
    model_module(Model, M),
    (   \+ current_predicate(M:update_hood/6) -> Spec = none
    ;   CT = ct(W, _, _),
        ( W =< 16 -> true ; rd_error(hood_needs_at_most_16_state_bits, W) ),
        run_bounded(Model, findall(S, M:cell(S), Ss0), enumerate(cell/1)), sort(Ss0, Ss),
        length(Ss, NS), NRows is NS ** (K + 1), hood_budget(Max),
        ( NRows =< Max -> true ; rd_error(hood_table_over_budget, rows(NRows, Max)-'update_hood/6 is tabulated over every neighborhood: |S|^(k+1) rows') ),
        findall(S-I, nth0(I, Ss, S), SIs),
        NCodes is 1 << W,
        findall(X, ( between(0, NCodes, C0), C0 < NCodes,
                     ( member(S-I, SIs), encode(CT, S, C0) -> X = I ; X = 65535 ) ), Index),
        ( current_predicate(M:bond_dir/4) -> Bonds = true ; Bonds = false ),
        findall(row(Row, Outs),
                ( nth0(IA, Ss, A), length(Bs, K), length(IBs, K),
                  maplist({Ss}/[B, IB]>>nth0(IB, Ss, B), Bs, IBs),
                  hood_outcomes(Model, M, CT, Ss, Bonds, A, Bs, Outs), Outs \== [],
                  row_sum(IBs, NS, 0, 0, RB),
                  Row is IA * NS ** K + RB ), Rows),
        findall(L, ( member(row(_, Os), Rows), length(Os, L) ), Ls), max_list([0|Ls], Omax),
        findall(T, ( member(row(_, Os), Rows), findall(R, member(_-_-R, Os), Rs), sum_list(Rs, T) ), Ts), max_list([0|Ts], Mh),
        Spec = hood(Index, Rows, Omax, Mh, NS) ).

% the outcomes of one neighborhood: distinct (C, Ds) with their rates added;
% unchanged outcomes and zero rates left out (with bonds, the rule sees the
% repaired neighborhood)
hood_outcomes(Model, M, CT, Ss, Bonds, A0, Bs0, Outs) :-
    ( Bonds == true -> repaired(M, A0, Bs0, A, Bs) ; A = A0, Bs = Bs0 ),
    run_bounded(Model, findall(C-Ds-R-E, M:update_hood(A, Bs, C, Ds, R, E), Raw0), update_hood),
    forall(member(_-_-_-E, Raw0), ( E == [] -> true ; rd_error(hood_effects_unsupported, E-'update_hood/6 effects must be [] for now') )),
    forall(member(C-Ds-_-_, Raw0),
           (   ( ground(C-Ds), memberchk(C, Ss), length(Ds, L), length(Bs, L), forall(member(D, Ds), memberchk(D, Ss)) ) -> true
           ;   rd_error(hood_output_not_legal, out(A, Bs, C, Ds)) )),
    forall(member(_-_-R-_, Raw0), ( number(R), R >= 0 -> true ; rd_error(rate_not_finite_nonnegative, update_hood(A, Bs, R)) )),
    findall(C-Ds-R, ( member(C-Ds-R-_, Raw0), R > 0, \+ ( C == A, Ds == Bs ) ), Raw),
    findall(Key-R, ( member(C-Ds-R, Raw), Key = C-Ds ), KRs), msort(KRs, Sorted),
    group_sum(Sorted, Grouped),
    findall(Cc-Dcs-R, ( member((C-Ds)-R, Grouped), encode(CT, C, Cc), maplist({CT}/[D, Dc]>>encode(CT, D, Dc), Ds, Dcs) ), Outs).

% The neighborhood as a rule sees it: the center's ports that point at a
% neighbor not pointing back hold null, then the neighbors' ports that point
% at the center when the center does not point back (states that cell/1
% rules out are left as they were: no rule could bind them)
repaired(M, A0, Bs0, A, Bs) :-
    findall(P-E, M:bond_dir(P, A0, _, E), PEs0), sort(PEs0, PEs),
    foldl(repair_center(M, Bs0), PEs, A0, A1),
    ( legal_state(M, A1) -> A = A1 ; A = A0 ),
    length(Bs0, K), K1 is K - 1, numlist(0, K1, Ds),
    maplist(repair_neighbor(M, A), Ds, Bs0, Bs).
repair_center(M, Bs, P-E, A0, A) :-
    (   M:bond_dir(P, A0, D, E), integer(D), nth0(D, Bs, B),
        \+ points_back(M, B, D, E), with_port(M, P, E, A0, null, A1)
    ->  A = A1
    ;   A = A0 ).
repair_neighbor(M, A, D, B0, B) :-
    opposite(M, D, Back),
    findall(P-E, ( M:bond_dir(P, B0, Back1, E), Back1 == Back ), PEs),
    foldl([P-E, X0, X]>>( other_end(E, E1), \+ ( M:bond_dir(_, A, D1, E1), D1 == D ),
                            with_port(M, P, E, X0, null, X1), legal_state(M, X1)
                          -> X = X1
                          ;  X = X0 ), PEs, B0, B).
% the neighbor B in direction D has a port of the other end pointing back
points_back(M, B, D, E) :- opposite(M, D, Back), other_end(E, E1), M:bond_dir(_, B, Back1, E1), Back1 == Back, !.
other_end(in, out).
other_end(out, in).
opposite(M, D, Back) :- M:offset(D, d(X, Y)), BX is -X, BY is -Y, M:offset(Back, d(BX, BY)), !.
% the state with port P/E set to V, the other fields as they were (a port
% that is an argument of the state; fails for one nested deeper): found by
% trying each argument position whose replacement moves only that port
with_port(M, P, E, S0, V, S) :- port_path(M, P, E, S0, S, V).
port_path(M, P, E, S0, S, V) :-
    S0 =.. [F|As0], nth0(I, As0, _, Rest),
    nth0(I, As1, V, Rest), S1 =.. [F|As1],
    M:bond_dir(P, S1, V1, E), V1 == V,
    forall(( M:bond_dir(Q, S0, X, E2), Q-E2 \== P-E ), ( M:bond_dir(Q, S1, X1, E2), X1 == X )), !,
    S = S1.

% sum_d IB_d NS^d
row_sum([], _, _, R, R).
row_sum([IB|T], NS, D, R0, R) :- R1 is R0 + IB * NS ** D, D1 is D + 1, row_sum(T, NS, D1, R1, R).

group_sum([], []).
group_sum([K-R|T], Out) :- group_sum(T, K, R, Out).
group_sum([], K, R, [K-R]).
group_sum([K1-R1|T], K, R, Out) :-
    (   K1 == K -> R2 is R + R1, group_sum(T, K, R2, Out)
    ;   Out = [K-R|Out1], group_sum(T, K1, R1, Out1) ).
