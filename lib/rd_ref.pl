:- module(rd_ref, [ ref_cells/2,            % +Model, -SortedCells
                    ref_clause_outcomes/5,  % +Model, +RClause, +A, +B, -Outs
                    ref_channels/4,         % +Model, +A, +B, -Channels
                    ref_generator/2         % +Model, -Entries
                  ]).

/** <module> Reference stochastic semantics.

For an ordered neighbour pair of states (A,B), the generator entry is

    Q[(A,B) -> (C,D)] = sum over reaction clauses k of rate_k(A,B,C,D)

where, for one clause, the set of answers {(C,D,Rate)} of its body is taken
with SET semantics: several proofs of the same (C,D) are one channel, not
several. A clause whose body yields one (C,D) with two different rates is
rejected (rates must be a function of the outcome). Identity outcomes
(C,D) = (A,B) are null events and are omitted from the generator.

This module grounds everything and is meant only as the executable
specification for small models. The factored compiler never calls it.
*/

:- use_module(rd_load).
:- use_module(rd_texpr).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).

ref_cells(Model, Cells) :-
    model_module(Model, M),
    run_bounded(Model, findall(X, M:cell(X), Xs), enumerate(cell/1)),
    ( member(X, Xs), \+ ground(X) -> rd_error(nonground_cell, X) ; true ),
    sort(Xs, Cells).

%!  ref_clause_outcomes(+Model, +RClause, +A, +B, -Outs) is det.
%   Outs: sorted list of o(C,D,Rate) for one clause, including identities.
%   Proofs that reach (C, D) with different gains (gain/2) are different
%   events: each must have one rate, and their rates add.
ref_clause_outcomes(Model, rc(I,H,Body,Line,_), A, B, Outs) :-
    model_module(Model, M),
    copy_term(H-Body, r(A1,B1,C,D,R)-Body0),
    % time(T) is the current time (nb rd_time, default 0)
    ( nb_current(rd_time, Now) -> true ; Now = 0.0 ),
    bind_time(Body0, Now, Body1),
    ( A1 = A, B1 = B ->
        run_bounded(Model, findall(o(C,D,R)-G, with_gains(M:Body1, G), Raw), clause(I,Line))
    ; Raw = [] ),
    maplist([O-G, O1-G]>>check_outcome(Model, I, Line, A, B, O, O1), Raw, Checked),
    sort(Checked, Outs0),
    functional(Outs0, I, Line, A, B),
    findall(C1-D1, member(o(C1,D1,_)-_, Outs0), CDs0), sort(CDs0, CDs),
    findall(o(C1,D1,Sum), ( member(C1-D1, CDs),
                            findall(Rt, member(o(C1,D1,Rt)-_, Outs0), Rts), sum_rates(Rts, Sum) ), Outs1),
    exclude([o(_,_,Rt)]>>(number(Rt), Rt =:= 0), Outs1, Outs).

check_outcome(Model, I, Line, A, B, o(C,D,R), o(C,D,V)) :-
    nb_current(rd_time, '$t'), \+ number(R), !,
    % symbolic time: keep a time-dependent rate as an expression over '$t'
    model_module(Model, M),
    ( ground(C-D) -> true ; rd_error(unbound_output, clause(I,Line,A,B,C,D)) ),
    ( ground(R) -> true ; rd_error(rate_not_numeric, clause(I,Line,A,B,R)) ),
    ( has_basis(R) -> model_time_bases(Model, Defs), expand_basis(R, Defs, R1) ; R1 = R ),
    texpr_desugar(R1, V),
    texpr_check(V, clause(I,Line,A,B)),
    ( M:cell(C), M:cell(D) -> true ; rd_error(illegal_output_state, clause(I,Line,A,B,C,D)) ).
check_outcome(Model, I, Line, A, B, o(C,D,R), o(C,D,V)) :-
    model_module(Model, M),
    ( ground(C-D) -> true ; rd_error(unbound_output, clause(I,Line,A,B,C,D)) ),
    ( number(R) -> V0 = R
    ; ground(R), has_basis(R) ->
        model_time_bases(Model, Defs), expand_basis(R, Defs, R1),
        ( nb_current(rd_time, Now) -> true ; Now = 0.0 ), texpr_eval(R1, Now, V0)
    ; ground(R), catch(texpr_eval(R, 0.0, V0), _, fail) -> true
    ; rd_error(rate_not_numeric, clause(I,Line,A,B,R)) ),
    V is float(V0),
    ( V >= 0, V =:= V, V < inf -> true ; rd_error(rate_not_finite_nonnegative, clause(I,Line,A,B,V)) ),
    ( M:cell(C), M:cell(D) -> true ; rd_error(illegal_output_state, clause(I,Line,A,B,C,D)) ).

functional([], _, _, _, _).
functional([o(C,D,R1)-G,o(C2,D2,R2)-G2|_], I, Line, A, B) :-
    C == C2, D == D2, G == G2, !,
    rd_error(nonfunctional_rate, clause(I,Line,A,B,C,D,[R1,R2])).
functional([_|T], I, Line, A, B) :- functional(T, I, Line, A, B).

%!  ref_channels(+Model, +A, +B, -Channels) is det.
%   Channels: sorted list of (C-D)-Rate, summed across clauses, identities dropped.
%   With nb rd_time set to '$t' (symbolic time), a time-dependent rate is an
%   expression over '$t' (rd_texpr), and sums across clauses are + terms.
ref_channels(Model, A, B, Channels) :-
    model_rclauses(Model, RCs),
    findall((C-D)-R,
            ( member(RC, RCs), ref_clause_outcomes(Model, RC, A, B, Os),
              member(o(C,D,R), Os), \+ (C == A, D == B) ),
            Ps),
    keysort(Ps, Sorted), group_pairs_by_key(Sorted, Groups),
    maplist([K-Rs, K-S]>>sum_rates(Rs, S), Groups, Channels).

sum_rates(Rs, S) :- maplist(number, Rs), !, sum_list(Rs, S).
sum_rates([R|Rs], S) :- foldl([X, A0, A0 + X]>>true, Rs, R, S).

ref_generator(Model, Entries) :-
    ref_cells(Model, Cells),
    findall(g(A,B,Chs), (member(A,Cells), member(B,Cells),
                         ref_channels(Model, A, B, Chs), Chs \== []), Entries).

bind_time(V, _, V) :- var(V), !.
bind_time((A,B), N, (A1,B1)) :- !, bind_time(A, N, A1), bind_time(B, N, B1).
bind_time(time(T), N, T = N) :- !.
bind_time(input(I, V), _, V = X) :- !,                   % the current game input, 0 unless set
    ( nb_current(rd_input_values, Vs), memberchk(I-X0, Vs) -> X = X0 ; X = 0.0 ).
bind_time(G, _, G).
