:- module(rd_check, [ check_ir_exhaustive/3,   % +Model, +IR, -Report
                      check_ir_sampled/4,      % +Model, +IR, +NPairs, -Report
                      exact_bound/2            % +Model, -MaxTotalHazard
                    ]).

/** <module> Differential tests: factored IR versus the reference generator.

Channels are compared as sorted lists of (C-D)-Rate with identities removed and
rates summed across clauses; rates must agree to a relative 1e-12.
*/

:- use_module(rd_load).
:- use_module(rd_ref).
:- use_module(rd_type).
:- use_module(rd_analyze).
:- use_module(library(lists)).
:- use_module(library(random)).
:- use_module(library(aggregate)).

check_ir_exhaustive(Model, IR, report(Pairs, Mismatches)) :-
    IR = ir(CT, _, _, _, _),
    ref_cells(Model, Cells),
    findall(A-B, (member(A, Cells), member(B, Cells)), Ps),
    length(Ps, Pairs),
    include(mismatch(Model, IR, CT), Ps, Mismatches).

check_ir_sampled(Model, IR, N, report(N, Mismatches)) :-
    IR = ir(CT, _, _, _, _),
    findall(A-B, (between(1, N, _), random_cell(CT, A), random_cell(CT, B)), Ps),
    include(mismatch(Model, IR, CT), Ps, Mismatches).

%% Uniform random legal cell, drawn by alternative weight then field by field.
random_cell(ct(W,TagW,Alts), T) :-
    ct_count(ct(W,TagW,Alts), N), N1 is N-1, random_between(0, N1, R),
    pick_alt(Alts, R, Alt),
    copy_term(Alt, alt(S, Fs, _)),
    maplist(random_field, Fs), T = S.

pick_alt([A|As], R, Alt) :-
    ct_count(ct(0,0,[A]), N),
    ( R < N -> Alt = A ; R1 is R-N, pick_alt(As, R1, Alt) ).

random_field(fld([H], _, sub(CT))) :- !, random_cell(CT, H).
random_field(fld(Hs, _, joint(_, Ts))) :- random_member(Hs, Ts).

mismatch(Model, IR, CT, A-B) :-
    ref_channels(Model, A, B, Ref),
    encode(CT, A, Ac), encode(CT, B, Bc),
    ir_outcomes(IR, Ac, Bc, Got),
    \+ same_channels(Ref, Got).

same_channels([], []).
same_channels([K-R1|T1], [K2-R2|T2]) :-
    K == K2, abs(R1-R2) =< 1e-12 * max(1.0, abs(R1)),
    same_channels(T1, T2).

exact_bound(Model, Max) :-
    ref_cells(Model, Cells),
    aggregate_all(max(S), ( member(A, Cells), member(B, Cells),
                            ref_channels(Model, A, B, Chs),
                            aggregate_all(sum(R), member(_-R, Chs), S) ), Max).
