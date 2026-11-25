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

Site = site(Pats, K, Incs, Rows, Omax, Ms): Pats, the tallied patterns;
Incs, Code-Inc for each state that matches one, Inc = sum over the patterns
j it matches of (K+1)^(m-1-j), so that a row's index is
Code (K+1)^m + the sum of its neighbours' Incs; Rows, row(Code, Ns, [C-Rate])
for the rows with outcomes, Ns the counts in pattern order; Omax, the most
outcomes in a row; Ms, the largest row total.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).

site_tables(Model, CT, Site) :-
    model_site_clauses(Model, SCs),
    (   SCs == [] -> Site = none
    ;   model_module(Model, M), model_degree(Model, K),
        CT = ct(W, _, _),
        ( W =< 16 -> true ; rd_error(site_reactions_need_at_most_16_state_bits, W) ),
        run_bounded(Model, findall(S, M:cell(S), Ss0), enumerate(cell/1)), sort(Ss0, Ss),
        site_fixpoint(Model, M, CT, SCs, Ss, K, [], Pats, Rows),
        length(Pats, NP),
        findall(C-Inc, ( member(S, Ss), encode(CT, S, C),
                         foldl([P, J0-I0, J1-I1]>>( J1 is J0 + 1,
                                   ( \+ S \= P -> I1 is I0 + (K + 1) ** (NP - 1 - J0) ; I1 = I0 ) ),
                               Pats, 0-0, _-Inc0),
                         Inc is integer(Inc0), Inc > 0 ), Incs),
        max_or(L, ( member(row(_, _, Os), Rows), length(Os, L) ), 0, Omax),
        max_or(T, ( member(row(_, _, Os), Rows), foldl([_-X, A0, A1]>>(A1 is A0 + X), Os, 0, T) ), 0, Ms),
        Site = site(Pats, K, Incs, Rows, Omax, Ms) ).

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
    findall(C-R-New1,
            ( member(sc(H, B, L), SCs), copy_term(H-B, r(A, C, R)-B1), A = S,
              run_bounded(Model,
                  findall(C-R-New0, ( b_setval('$rd_tally', tally(Pats, Ns, [])), with_effects(M:B1, Es),
                                      ( Es == [] -> true ; rd_error(site_reaction_with_effects, line(L, Es)) ),
                                      b_getval('$rd_tally', tally(_, _, New0)) ), As),
                  site(L)),
              member(C-R-New1, As),
              ( ground(C), catch(encode(CT, C, _), _, fail) -> true ; rd_error(site_output_not_a_state, line(L, C)) ),
              ( number(R), R >= 0, R =:= R -> true ; rd_error(site_rate_not_a_number, line(L, R)) ) ),
            Raw0),
    findall(P, ( member(_-_-Nw, Raw0), member(P, Nw) ), New),
    findall(C-R, member(C-R-_, Raw0), Raw1), sort(Raw1, Raw),    % one event per distinct answer
    findall(C, ( member(C-R, Raw), C \== S, R > 0 ), Cs0), sort(Cs0, Cs),
    findall(Cc-Sum, ( member(C, Cs), findall(R, member(C-R, Raw), Rs), sum_list(Rs, Sum),
                      encode(CT, C, Cc) ), Outs).

variants([], []).
variants([P|Ps], [P|Vs]) :- exclude(=@=(P), Ps, Rest), variants(Rest, Vs).
