:- module(rd_site, [ site_tables/3 ]).   % +Model, +CT, -Site (none if no site reactions)

/** <module> Site reactions: one cell changes, at a rate set by its neighbours.

r(A, C, Rate) :- Body changes a single cell from A to C. Its body may call
tally(Pattern, N): N is the number of the cell's neighbours whose state
matches Pattern. Each distinct answer is an event; answers reaching the same
C add. A count runs from 0 to k (the world's degree), so the clauses are
tabulated now, for each legal state and each count, as pair reactions are
for each pair of states.

This first version takes one tallied pattern per model, no effects in site
reactions, constant rates, and states of at most 16 bits; the uniformized
kernel runs them (rd_codegen: an attempt whose draw falls past the pair bound
is a site attempt).

Site = site(Pattern, K, Matching, Rows, Omax, Ms): Matching, the codes of the
states that match Pattern; Rows, row(Code, N, [C-Rate, ...]) for the rows with
outcomes; Omax, the most outcomes in a row; Ms, the largest row total.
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
        findall(row(Sc, N, Outs)-Ps,
                ( member(S, Ss), between(0, K, N), site_row(Model, M, CT, SCs, S, N, Outs, Ps),
                  Outs \== [], encode(CT, S, Sc) ),
                RowsPs),
        findall(P, ( member(_-Ps, RowsPs), member(P, Ps) ), P0),
        variants(P0, Pats),
        (   Pats = [] -> Pattern = none
        ;   Pats = [Pattern] -> true
        ;   rd_error(site_reactions_tally_one_pattern, Pats) ),
        findall(R, member(R-_, RowsPs), Rows),
        findall(C, ( Pattern \== none, member(S, Ss), \+ S \= Pattern, encode(CT, S, C) ), Matching),
        max_or(L, ( member(row(_, _, Os), Rows), length(Os, L) ), 0, Omax),
        max_or(T, ( member(row(_, _, Os), Rows), foldl([_-X, A0, A1]>>(A1 is A0 + X), Os, 0, T) ), 0, Ms),
        Site = site(Pattern, K, Matching, Rows, Omax, Ms) ).

max_or(X, G, Default, Max) :-
    ( aggregate_all(max(X), G, M0) -> Max = M0 ; Max = Default ).

% The outcomes of state S with N matching neighbours: [Code-Rate], distinct
% answers adding per C, identities and zero rates left out; Ps, the patterns
% tallied.
site_row(Model, M, CT, SCs, S, N, Outs, Ps) :-
    findall(C-R-P,
            ( member(sc(H, B, L), SCs), copy_term(H-B, r(A, C, R)-B1), A = S,
              run_bounded(Model,
                  findall(C-R-P0, ( b_setval('$rd_tally', tally(N, none)), with_effects(M:B1, Es),
                                    ( Es == [] -> true ; rd_error(site_reaction_with_effects, line(L, Es)) ),
                                    b_getval('$rd_tally', tally(_, P0)) ), As),
                  site(L)),
              member(C-R-P, As),
              ( ground(C), catch(encode(CT, C, _), _, fail) -> true ; rd_error(site_output_not_a_state, line(L, C)) ),
              ( number(R), R >= 0, R =:= R -> true ; rd_error(site_rate_not_a_number, line(L, R)) ) ),
            Raw0),
    sort(Raw0, Raw),                    % one event per distinct answer
    findall(P, ( member(_-_-P, Raw), P \== none ), Ps),
    findall(C, ( member(C-R-_, Raw), C \== S, R > 0 ), Cs0), sort(Cs0, Cs),
    findall(Cc-Sum, ( member(C, Cs), findall(R, member(C-R-_, Raw), Rs), sum_list(Rs, Sum),
                      encode(CT, C, Cc) ), Outs).

variants([], []).
variants([P|Ps], [P|Vs]) :- exclude(=@=(P), Ps, Rest), variants(Rest, Vs).
