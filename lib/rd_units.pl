:- module(rd_units, [ plan_units/4      % +IR, +Opts, -Plan, -Stats
                    ]).

/** <module> Dispatch groups and case merging (the inverse of unfolding).

The generated attempt() first dispatches on the top-level tags of A and B with
one br_table, then runs the UNITS of that dispatch group in order. A unit is

    u(t(MA,VA,MB,VB), Comps, Size, Rows, Progs, Origins)
      Comps   key components k(Src, Off, Width, Radix, Stride)
      Rows    sorted Key-[o(Rate, CBits, DBits, ProgIndex)]
      Progs   copy programs: lists of cp(Src, SrcOff, Width, Dst, DstOff)
      Origins residual case ids it implements

A residual case is a unit with one copy program. Within a group, units are
merged greedily: the merged unit's key is the union of the bit ranges the two
units read (their key components and their test masks), so one table lookup
replaces two sets of tests, keys and row skips. Each outcome remembers which
copy program to apply, so cases with different copy-through fields can share a
table. Merging trades table memory for instructions; it stops at a per-unit
size limit.

The merged rows are computed from the units themselves (no Prolog evaluation),
so merging is exact by construction; the WASM differential tests check it.

Because a fully merged group has one row per (A,B) of that group, the bound
M_group = sum over units of their largest row total is also tighter than the
analyser's case-level bound; the plan uses the smaller of the two.
*/

:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(assoc)).
:- use_module(library(aggregate)).
:- use_module(library(pairs)).

opt(Opts, Name, Default, V) :- Opt =.. [Name, V], ( memberchk(Opt, Opts) -> true ; V = Default ).

%!  plan_units(+IR, +Opts, -Plan, -Stats)
%   Plan = plan(Dispatch, Groups, Bound)
%     Dispatch = none | a(TagW, Labels) | ab(TagW, Labels)
%       Labels: br_table targets (group index, or the default index = #groups)
%     Groups = [Units]
plan_units(ir(ct(_, TagW, Alts), _, Cases, IRBound, _), Opts, plan(Dispatch, Groups, Bound), Stats) :-
    maplist(case_unit, Cases, Units0),
    length(Alts, NA),
    opt(Opts, max_merge, 4096, MaxMerge),
    opt(Opts, merge, true, DoMerge),
    dispatch_mode(TagW, NA, Mode),
    group_keys(Mode, TagW, NA, Keys),            % [ta-tb] (any = -1)
    maplist(group_units(TagW, Units0), Keys, GroupUnits0),
    % identical groups share code
    maplist([Us, Os-Us]>>maplist([U,O]>>arg(6,U,O), Us, Os), GroupUnits0, Keyed),
    findall(Os, member(Os-_, Keyed), AllOs), list_to_set(AllOs, UniqOs),
    findall(Us, (member(Os, UniqOs), memberchk(Os-Us, Keyed)), UniqGroups0),
    ( DoMerge == true -> maplist(merge_group(MaxMerge), UniqGroups0, Groups) ; Groups = UniqGroups0 ),
    length(Groups, NG),
    labels(Mode, TagW, NA, Keyed, UniqOs, NG, Labels),
    dispatch_term(Mode, TagW, Labels, Dispatch),
    aggregate_all(max(S), (member(G, Groups), group_bound(G, S)), GB0),
    ( var(GB0) -> GB = 0.0 ; GB = GB0 ),
    Bound is float(min(IRBound, GB)),
    length(Cases, NC),
    aggregate_all(sum(L), (member(G, Groups), length(G, L)), NU),
    aggregate_all(max(L), (member(G, Groups), length(G, L)), MaxU0),
    ( var(MaxU0) -> MaxU = 0 ; MaxU = MaxU0 ),
    Stats = _{ dispatch: Mode, groups: NG, cases: NC, units: NU, max_units_per_group: MaxU,
               analyser_bound: IRBound, group_bound: GB }.

case_unit(case(Id,_,_,tests(MA,VA,MB,VB),KCs,Rows,Copies,_),
          u(t(MA,VA,MB,VB), Comps, Size, Rows1, [Copies], [Id])) :-
    maplist([kc(S,O,W,R,St), k(S,O,W,R,St)]>>true, KCs, Comps),
    foldl([k(_,_,_,R,_),P0,P1]>>(P1 is P0*R), Comps, 1, Size),
    maplist([K-Os, K-Os1]>>maplist([o(R,C,D), o(R,C,D,0)]>>true, Os, Os1), Rows, Rows1).

dispatch_mode(0, _, none) :- !.
dispatch_mode(TagW, _, ab) :- 1 << (2*TagW) =< 256, !.
dispatch_mode(TagW, _, a) :- 1 << TagW =< 1024, !.
dispatch_mode(_, _, none).

group_keys(none, _, _, [any-any]).
group_keys(a, _, NA, Keys) :- N1 is NA-1, findall(I-any, between(0, N1, I), Keys).
group_keys(ab, _, NA, Keys) :- N1 is NA-1, findall(I-J, (between(0, N1, I), between(0, N1, J)), Keys).

% Units compatible with a dispatch key, with the dispatched tag bits removed
% from their tests (the br_table already established them).
group_units(TagW, Units, TA-TB, Out) :-
    TM is (1 << TagW) - 1,
    include({TM,TA,TB}/[u(t(MA,VA,MB,VB),_,_,_,_,_)]>>(
                (TA == any ; MA /\ TM =:= 0 ; VA /\ TM =:= TA),
                (TB == any ; MB /\ TM =:= 0 ; VB /\ TM =:= TB)), Units, Us),
    maplist(strip(TM, TA, TB), Us, Out).

strip(TM, TA, TB, u(t(MA,VA,MB,VB),C,S,R,P,O), u(t(MA1,VA1,MB1,VB1),C,S,R,P,O)) :-
    NotTM is \TM,
    ( TA == any -> MA1 = MA, VA1 = VA ; MA1 is MA /\ NotTM, VA1 is VA /\ NotTM ),
    ( TB == any -> MB1 = MB, VB1 = VB ; MB1 is MB /\ NotTM, VB1 is VB /\ NotTM ).

labels(none, _, _, _, _, _, [0]).
labels(Mode, TagW, NA, Keyed, UniqOs, NG, Labels) :-
    Mode \== none,
    Span is 1 << TagW,
    ( Mode == a -> Total = Span ; Total is Span*Span ),
    T1 is Total - 1,
    findall(L, ( between(0, T1, Idx),
                 ( Mode == a -> TA = Idx, TB = any ; TA is Idx >> TagW, TB is Idx /\ (Span-1) ),
                 (   TA < NA, (TB == any ; TB < NA),
                     group_key_index(Mode, NA, TA, TB, KI), nth0(KI, Keyed, Os-_),
                     nth0(L0, UniqOs, Os)
                 ->  L = L0
                 ;   L = NG ) ), Labels).

group_key_index(a, _, TA, _, TA).
group_key_index(ab, NA, TA, TB, KI) :- KI is TA*NA + TB.

dispatch_term(none, _, _, none).
dispatch_term(a, TagW, Labels, a(TagW, Labels)).
dispatch_term(ab, TagW, Labels, ab(TagW, Labels)).

group_bound(Units, S) :-
    foldl([U,A0,A1]>>(unit_max_row(U, M), A1 is A0+M), Units, 0.0, S).

unit_max_row(u(_,_,_,Rows,_,_), M) :-
    aggregate_all(max(T), (member(_-Os, Rows), foldl([o(R,_,_,_),X0,X1]>>(X1 is X0+R), Os, 0.0, T)), M0),
    ( var(M0) -> M = 0.0 ; M = M0 ).

%% ---------------------------------------------------------------------------
%% Greedy merging within a group

merge_group(MaxMerge, Units, Out) :-
    (   findall(c(Growth, I, J, Size),
                ( nth0(I, Units, U1), nth0(J, Units, U2), I < J,
                  merged_comps(U1, U2, _, Size), Size =< MaxMerge,
                  arg(3, U1, S1), arg(3, U2, S2), Growth is Size - S1 - S2 ),
                Cands),
        Cands \== []
    ->  msort(Cands, [c(_, I, J, _)|_]),
        nth0(I, Units, U1), nth0(J, Units, U2),
        merge_units(U1, U2, U),
        % the merged unit takes the earlier position; order is irrelevant to
        % the generator (uniformization sums rates in any order)
        nth0(J, Units, _, Rest0), nth0(I, Rest0, _, Rest1), nth0(I, Units1, U, Rest1),
        merge_group(MaxMerge, Units1, Out)
    ;   Out = Units ).

% Bit ranges a unit reads: key components, and runs of 1-bits in its masks.
unit_ranges(u(t(MA,_,MB,_), Comps, _, _, _, _), Rs) :-
    findall(r(S,O,W,kc(R)), member(k(S,O,W,R,_), Comps), R1),
    mask_runs(MA, RA), mask_runs(MB, RB),
    findall(r(a,O,W,test), member(O-W, RA), R2),
    findall(r(b,O,W,test), member(O-W, RB), R3),
    append([R1, R2, R3], Rs).

mask_runs(M, Runs) :- mask_runs(M, 0, Runs).
mask_runs(0, _, []) :- !.
mask_runs(M, Pos, Runs) :-
    (   M /\ 1 =:= 0 -> M1 is M >> 1, P1 is Pos+1, mask_runs(M1, P1, Runs)
    ;   run_len(M, 0, L), M1 is M >> L, P1 is Pos+L, Runs = [Pos-L|R], mask_runs(M1, P1, R) ).
run_len(M, L0, L) :- ( M /\ 1 =:= 1 -> M1 is M >> 1, L1 is L0+1, run_len(M1, L1, L) ; L = L0 ).

merged_comps(U1, U2, Comps, Size) :-
    unit_ranges(U1, R1), unit_ranges(U2, R2), append(R1, R2, Rs),
    findall(Src, member(r(Src,_,_,_), Rs), Ss0), sort(Ss0, Ss),
    findall(C, (member(Src, Ss), src_components(Src, Rs, Cs), member(C, Cs)), Comps0),
    strides(Comps0, 1, Comps),
    foldl([k(_,_,_,R,_),P0,P1]>>(P1 is P0*R), Comps, 1, Size).

src_components(Src, Rs, Comps) :-
    findall(O-r(O,W,K), member(r(Src,O,W,K), Rs), P0), keysort(P0, P1), pairs_values(P1, Sorted),
    coalesce(Sorted, Groups),
    maplist(component(Src), Groups, Comps).

% Merge overlapping ranges.
coalesce([], []).
coalesce([r(O,W,K)|T], [[r(O,W,K)|G]|Gs]) :-
    End is O+W, take_overlapping(T, End, G, Rest), coalesce(Rest, Gs).
take_overlapping([r(O,W,K)|T], End, [r(O,W,K)|G], Rest) :- O < End, !,
    End1 is max(End, O+W), take_overlapping(T, End1, G, Rest).
take_overlapping(Rest, _, [], Rest).

component(Src, Group, k(Src, O, W, R, _)) :-
    aggregate_all(min(X), member(r(X,_,_), Group), O),
    aggregate_all(max(E), (member(r(X,Y,_), Group), E is X+Y), End),
    W is End - O,
    (   Group = [r(O,W,kc(_))|_], forall(member(r(O2,W2,K2), Group), (O2 == O, W2 == W, K2 = kc(_)))
    ->  aggregate_all(max(R0), member(r(_,_,kc(R0)), Group), R)
    ;   R is 1 << W ).

strides([], _, []).
strides([k(S,O,W,R,St)|T], St, [k(S,O,W,R,St)|T2]) :- St2 is St*R, strides(T, St2, T2).

merge_units(U1, U2, u(t(0,0,0,0), Comps, Size, Rows, Progs, Origins)) :-
    merged_comps(U1, U2, Comps, Size),
    U1 = u(_,_,_,R1,P1,O1), U2 = u(_,_,_,R2,P2,O2),
    list_to_assoc(R1, A1), list_to_assoc(R2, A2),
    append(P1, P2, Progs0), length(P1, Shift),
    dedupe_progs(Progs0, Progs, Map),
    S1 is Size - 1,
    findall(K-Os,
            ( between(0, S1, K),
              key_words(Comps, K, 0, 0, A, B),
              unit_outcomes(U1, A1, A, B, 0, Os1),
              unit_outcomes(U2, A2, A, B, Shift, Os2),
              append(Os1, Os2, Os0), Os0 \== [],
              maplist({Map}/[o(R,C,D,P), o(R,C,D,P1x)]>>nth0(P, Map, P1x), Os0, Os) ),
            Rows),
    append(O1, O2, Origins).

key_words([], _, A, B, A, B).
key_words([k(S,O,_,R,St)|Cs], K, A0, B0, A, B) :-
    V is (K // St) mod R,
    ( S == a -> A1 is A0 \/ (V << O), B1 = B0 ; B1 is B0 \/ (V << O), A1 = A0 ),
    key_words(Cs, K, A1, B1, A, B).

unit_outcomes(u(t(MA,VA,MB,VB), Comps, _, _, _, _), Assoc, A, B, Shift, Os) :-
    (   A /\ MA =:= VA, B /\ MB =:= VB,
        unit_key(Comps, A, B, 0, Key),
        get_assoc(Key, Assoc, Os0)
    ->  maplist({Shift}/[o(R,C,D,P), o(R,C,D,P1)]>>(P1 is P+Shift), Os0, Os)
    ;   Os = [] ).

unit_key([], _, _, K, K).
unit_key([k(S,O,W,R,St)|Cs], A, B, K0, K) :-
    ( S == a -> X = A ; X = B ),
    V is (X >> O) /\ ((1 << W) - 1),
    V < R,
    K1 is K0 + V*St,
    unit_key(Cs, A, B, K1, K).

dedupe_progs(Progs0, Progs, Map) :-
    list_to_set(Progs0, Progs),
    maplist({Progs}/[P, I]>>nth0(I, Progs, P), Progs0, Map).
