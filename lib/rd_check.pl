:- module(rd_check, [ check_ir_exhaustive/3,   % +Model, +IR, -Report
                      check_ir_sampled/4,      % +Model, +IR, +NPairs, -Report
                      exact_bound/2,           % +Model, -MaxTotalHazard
                      dir_variant/3            % +Model, -ModelForDir, -BitsInB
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
% (a union of constants, such as a field's integers, by index: counting its
% thousands of alternatives once per draw made a wide state's draw take
% seconds)
random_cell(ct(_,_,Alts), T) :-
    forall(member(alt(_, Fs, _), Alts), Fs == []), !,
    random_member(alt(T, [], _), Alts).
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

% a pair mismatches if, in some direction, the IR's channels differ from the
% reference's (models with r/6: the direction's clauses, and its bits in b)
mismatch(Model, IR, CT, A-B) :-
    dir_variant(Model, Md, Bits),
    ref_channels(Md, A, B, Ref),
    encode(CT, A, Ac), encode(CT, B, Bc0), Bc is Bc0 \/ Bits,
    ir_outcomes(IR, Ac, Bc, Got),
    \+ same_channels(Ref, Got), !.

% each direction's model and the bits that carry it in b (one, no bits, without r/6)
dir_variant(Model, Md, Bits) :-
    (   model_dir_rclauses(Model, Rs)
    ->  length(Rs, K), K1 is K - 1, between(0, K1, D), model_direction(Model, D, Md),
        dir_shift(Sh), Bits is D << Sh
    ;   Md = Model, Bits = 0 ).

same_channels([], []).
same_channels([K-R1|T1], [K2-R2|T2]) :-
    K == K2, abs(R1-R2) =< 1e-12 * max(1.0, abs(R1)),
    same_channels(T1, T2).

exact_bound(Model, Max) :-
    ref_cells(Model, Cells),
    aggregate_all(max(S), ( member(A, Cells), member(B, Cells), dir_variant(Model, Md, _),
                            ref_channels(Md, A, B, Chs),
                            aggregate_all(sum(R), member(_-R, Chs), S) ), Max).
