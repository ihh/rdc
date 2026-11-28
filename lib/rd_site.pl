:- module(rd_site, [ site_tables/3 ]).   % +Model, +CT, -Site (none if no site reactions)

/** <module> Site reactions: one cell changes, at a rate set by its neighbours.

r(A, C, Rate) :- Body changes a single cell from A to C. Its body may call
tally(Pattern, N): N is the number of the cell's neighbours whose state
matches Pattern. Each distinct answer is an event; answers reaching the same
C add. A count runs from 0 to k (the world's degree), so the clauses are
tabulated now, for each legal state and each count, as pair reactions are
for each pair of states.

A model may tally up to three patterns; a row is then a state and a count
for each. The patterns are found by running the bodies: one tallied for the
first time counts 0 until the tabulation is run again with it. Site
reactions have no effects and constant rates, and states have at most 16
bits; the uniformized kernel runs them (rd_codegen: an attempt whose draw
falls past the pair bound is a site attempt).

With bonds (bond_dir/4) a site reaction's output must be legal under
cell/1. A site reaction cannot reach a partner: a port it drops, or a
monomer it removes, leaves the partner's port dangling, and the partner's
next carry resets it (lib/rd_load.pl carry_end).

A rate may be linear in a spike time basis, time_basis(Name, T, spike(P)):
R = A + C G with basis(Name, G). A is an asynchronous rate; C acts at each
spike, at times n P, on the board as it was just before it: a site whose
coefficients total S moves with probability 1 - exp(-S), to an outcome
chosen in proportion to its coefficient (C = inf: it moves surely). That is
synchronous: every site reads the old board, and each writes only itself.

A rate may also read the cell's key and idle indicators (key/2, idle/1:
rd_load). Then the rows are tabulated once for each corner, each indicator
the site clauses read at 0 or 1, and a row's counts end with its corner (bit
j: indicator j of Inds); the kernel finds a site's corner from its mask. An
outcome whose rate read a key carries bit 63 in its new state: the kernel
releases the site's latched taps when it fires (it has processed a key).

Site = site(Pats, K, Incs, Rows, Omax, Ms, Spike, Inds): Pats, the tallied patterns;
Incs, Code-Inc for each state that matches one, Inc = sum over the patterns
j it matches of (K+1)^(m-1-j), so that a row's index is
Code (K+1)^m + the sum of its neighbours' Incs; Rows, row(Code, Ns, [C-Rate])
for the rows with outcomes, Ns the counts in pattern order; Omax, the most
outcomes in a row; Ms, the largest row total (Rows: the asynchronous rates);
Spike, none or spike(Period, SRows, SOmax), the coefficients likewise; Inds,
the indicators the rates read ('$idle', then key names; [] if none).
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).

site_tables(Model, CT, Site) :-
    % (an infinite coefficient: arithmetic may yield inf while tabulating)
    current_prolog_flag(float_overflow, F0),
    setup_call_cleanup(set_prolog_flag(float_overflow, infinity),
                       site_tables1(Model, CT, Site),
                       set_prolog_flag(float_overflow, F0)).
site_tables1(Model, CT, Site) :-
    nb_setval(rd_site_progs, []),
    model_site_clauses(Model, SCs),
    (   SCs == [] -> Site = none
    ;   model_module(Model, M), model_degree(Model, K),
        CT = ct(W, _, _),
        ( W =< 16 -> true ; rd_error(site_reactions_need_at_most_16_state_bits, W) ),
        run_bounded(Model, findall(S, M:cell(S), Ss0), enumerate(cell/1)), sort(Ss0, Ss),
        nb_setval(rd_site_corner, []), nb_setval(rd_site_seen, []),
        site_fixpoint(Model, M, CT, SCs, Ss, K, [], Pats, RowsD),
        % the indicators the rates read: then the rows for each corner
        nb_getval(rd_site_seen, Seen0), sort(Seen0, Seen),
        ( selectchk('$idle', Seen, Keys) -> Inds = ['$idle'|Keys] ; Inds = Seen ),
        (   Inds == [] -> Rows0 = RowsD
        ;   length(Inds, NI), NC1 is (1 << NI) - 1,
            findall(row(C, Ns1, Os), ( between(0, NC1, Cn),
                                       findall(I-V, ( nth0(J, Inds, I), V is (Cn >> J) /\ 1 ), Vals),
                                       nb_setval(rd_site_corner, Vals),
                                       site_fixpoint(Model, M, CT, SCs, Ss, K, Pats, _, RowsC),
                                       member(row(C, Ns, Os), RowsC), append(Ns, [Cn], Ns1) ), Rows0),
            nb_setval(rd_site_corner, []) ),
        findall(row(C, Ns, As), ( member(row(C, Ns, Os), Rows0), findall(X-R, member(X-R-_, Os), As0),
                                  exclude([_-R]>>(R =:= 0), As0, As), As \== [] ), Rows),
        findall(row(C, Ns, Bs), ( member(row(C, Ns, Os), Rows0), findall(X-Q, member(X-_-Q, Os), Bs0),
                                  exclude([_-Q]>>(Q =:= 0), Bs0, Bs), Bs \== [] ), SRows),
        spike_basis(Model, M, SCs, SRows, Spike0),
        length(Pats, NP),
        findall(C-Inc, ( member(S, Ss), encode(CT, S, C),
                         foldl([P, J0-I0, J1-I1]>>( J1 is J0 + 1,
                                   ( \+ S \= P -> I1 is I0 + (K + 1) ** (NP - 1 - J0) ; I1 = I0 ) ),
                               Pats, 0-0, _-Inc0),
                         Inc is integer(Inc0), Inc > 0 ), Incs),
        max_or(L, ( member(row(_, _, Os), Rows), length(Os, L) ), 0, Omax),
        max_or(T, ( member(row(_, _, Os), Rows), foldl([_-X, A0, A1]>>(A1 is A0 + X), Os, 0, T) ), 0, Ms),
        (   Spike0 = period(Per)
        ->  max_or(L2, ( member(row(_, _, Os), SRows), length(Os, L2) ), 0, SOmax), Spike = spike(Per, SRows, SOmax)
        ;   Spike = none ),
        Site = site(Pats, K, Incs, Rows, Omax, Ms, Spike, Inds) ).

% The spike basis the site reactions use (at most one), and its period.
spike_basis(Model, M, SCs, SRows, Spike) :-
    findall(N, ( member(sc(_, B, _), SCs), sub_term(X, B), compound(X), X = basis(N, _), atom(N) ), Ns0),
    findall(N, ( member(sc(r(_, _, R), _, _), SCs), sub_term(X, R), compound(X), X = '$basis'(N) ), Ns1),
    append(Ns0, Ns1, Ns2), sort(Ns2, Ns),
    (   SRows == [] -> Spike = none
    ;   Ns = [N] -> model_time_bases(Model, Defs),
        (   memberchk(N-spike(P), Defs), number(P), P > 0 -> Spike = period(P)
        ;   rd_error(site_basis_not_a_spike, N-'a site reaction may use a basis time_basis(Name, T, spike(Period))') )
    ;   rd_error(site_reactions_one_spike_basis, Ns) ),
    _ = M.

% Tabulate with the patterns known so far; a body that tallies a new one
% counts it 0, and the tabulation is run again with it.
site_fixpoint(Model, M, CT, SCs, Ss, K, Pats0, Pats, Rows) :-
    length(Pats0, NP0),
    findall(row(Sc, Ns, Outs)-New,
            ( member(S, Ss), length(Ns, NP0), maplist({K}/[N]>>between(0, K, N), Ns),
              site_row(Model, M, CT, SCs, S, Pats0, Ns, Outs, New), encode(CT, S, Sc) ),
            RowsNew),
    findall(P, ( member(_-New, RowsNew), member(P, New) ), P1),
    append(Pats0, P1, P2), variants(P2, Pats1),
    length(Pats1, NP1),
    ( NP1 =< 3 -> true ; rd_error(site_reactions_tally_at_most_three_patterns, Pats1) ),
    (   NP1 > NP0 -> site_fixpoint(Model, M, CT, SCs, Ss, K, Pats1, Pats, Rows)
    ;   Pats = Pats0, findall(R, ( member(R-_, RowsNew), R = row(_, _, Os), Os \== [] ), Rows) ).

max_or(X, G, Default, Max) :-
    ( aggregate_all(max(X), G, M0) -> Max = M0 ; Max = Default ).

% The outcomes of state S with counts Ns for patterns Pats: [Code-Rate],
% distinct answers adding per C, identities and zero rates left out; New,
% patterns tallied that are not among Pats.
site_row(Model, M, CT, SCs, S, Pats, Ns, Outs, New) :-
    nb_setval('$rd_tally_seen', []),
    findall((C-Pg)-(RA-Kd)-RC-New1,
            ( member(sc(H, B, L), SCs), copy_term(H-B, r(A, C, R)-B1), A = S,
              run_bounded(Model,
                  findall(C-R-New0-Pg0, ( b_setval('$rd_tally', tally(Pats, Ns, [])), with_effects(M:B1, Es),
                                          site_program(L, Es, Pg0),
                                          b_getval('$rd_tally', tally(_, _, New0)) ), As),
                  site(L)),
              member(C-R0-New1-Pg, As),
              ( ground(C), catch(encode(CT, C, _), _, fail) -> true ; rd_error(site_output_not_a_state, line(L, C)) ),
              % (with bonds, cell/1 may rule out some port values: the
              % output must be legal, not only of the type)
              ( current_predicate(M:bond_dir/4), \+ \+ M:cell(C) -> true
              ; current_predicate(M:bond_dir/4) -> rd_error(site_output_illegal, line(L, C))
              ; true ),
              indicators_at(R0, R, Kd),
              ( lin(R, RA, RC), RA >= 0, RC >= 0 -> true ; rd_error(site_rate_not_a_number, line(L, R0)) ) ),
            Raw0),
    nb_getval('$rd_tally_seen', Seen),
    findall(P, ( ( member(_-_-_-Nw, Raw0), member(P, Nw) ) ; member(P, Seen) ), New),
    findall(C-RA-RC-Kd, ( member(C-RA0-RC0-_, Raw0), RA0 = RA-Kd, RC = RC0 ), Raw1), sort(Raw1, Raw),    % one event per distinct answer
    % (an outcome is a new state with the bond fix-ups its proof made, Pg, a
    % program index, 0 for none: one unchanged state with no fix-ups is no
    % outcome)
    findall(C-Pg, ( member((C-Pg)-RA-RC-_, Raw), ( C \== S ; Pg =\= 0 ), ( RA > 0 ; RC > 0 ) ), Cs0), sort(Cs0, Cs),
    findall(Cf-SA-SC, ( member(C-Pg, Cs), findall(RA, member((C-Pg)-RA-_-_, Raw), RAs), sum_list(RAs, SA),
                        findall(RC, member((C-Pg)-_-RC-_, Raw), RCs), sum_list(RCs, SC),
                        encode(CT, C, Cc0), Cc is Cc0 \/ (Pg << 32),
                        % (bit 63: an answer reaching C read a key, and firing processes it)
                        ( member((C-Pg)-RA1-RC1-key, Raw), ( RA1 > 0 ; RC1 > 0 ) -> Cf is Cc \/ (1 << 63) ; Cf = Cc ) ), Outs).

% A site outcome's effects: none (program 0), or bond fix-ups (release/1,
% carry(home:P, home:Q)), given the index of their program in rd_site_progs
% (1..); any other effect is an error
site_program(_, [], 0) :- !.
site_program(L, Es, Pg) :-
    ( forall(member(E, Es), E = bondfix(_, _, _, _, _, _)) -> true ; rd_error(site_reaction_with_effects, line(L, Es)) ),
    msort(Es, P),
    nb_getval(rd_site_progs, Ps0),
    ( nth1(Pg, Ps0, Q), Q == P -> true ; append(Ps0, [P], Ps1), nb_setval(rd_site_progs, Ps1), length(Ps1, Pg) ).

% A rate with its indicators at the current corner (unknown ones 0), noting
% the indicators it reads, and whether it read a key
indicators_at(R0, R, Kd) :-
    findall(I, ( sub_term(X, R0), ( X == '$idle' -> I = '$idle' ; compound(X), X = '$key'(I) ) ), Is),
    (   Is == [] -> R = R0, Kd = none
    ;   nb_getval(rd_site_seen, S0), append(S0, Is, S1), nb_setval(rd_site_seen, S1),
        nb_getval(rd_site_corner, Vals), ind_subst(R0, Vals, R),
        ( member(I, Is), I \== '$idle' -> Kd = key ; Kd = none ) ).
ind_subst(X, Vals, V) :- X == '$idle', !, ( memberchk('$idle'-V, Vals) -> true ; V = 0 ).
ind_subst(X, Vals, V) :- compound(X), X = '$key'(K), !, ( memberchk(K-V, Vals) -> true ; V = 0 ).
ind_subst(X, _, X) :- \+ compound(X), !.
ind_subst(X, Vals, Y) :- X =.. [F|As], maplist({Vals}/[A, B]>>ind_subst(A, Vals, B), As, Bs), Y =.. [F|Bs].

% A rate as A + C G, G the spike basis ('$basis'(_)): A and C numbers (C may
% be inf).
lin(X, X, 0) :- number(X), !.
lin(inf, inf, 0) :- !.
lin('$basis'(_), 0, 1) :- !.
lin(X + Y, A, C) :- !, lin(X, A1, C1), lin(Y, A2, C2), A is A1 + A2, C is C1 + C2.
lin(X - Y, A, C) :- !, lin(X, A1, C1), lin(Y, A2, C2), A is A1 - A2, C is C1 - C2.
lin(X * Y, A, C) :- !, lin(X, A1, C1), lin(Y, A2, C2),
    (   C1 =:= 0 -> mul(A1, A2, A), mul(A1, C2, C)
    ;   C2 =:= 0 -> mul(A1, A2, A), mul(C1, A2, C)
    ;   fail ).
lin(X / Y, A, C) :- !, lin(X, A1, C1), lin(Y, A2, 0), A2 =\= 0, A is A1 / A2, C is C1 / A2.

variants([], []).
variants([P|Ps], [P|Vs]) :- exclude(=@=(P), Ps, Rest), variants(Rest, Vs).

mul(X, Y, Z) :- ( ( X =:= 0 ; Y =:= 0 ) -> Z = 0 ; Z is X * Y ).     % (0 inf is 0 here)
