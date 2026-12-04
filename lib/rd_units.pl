:- module(rd_units, [ plan_units/4      % +IR, +Opts, -Plan, -Stats
                    ]).

/** <module> Dispatch groups and case merging (the inverse of unfolding).

The generated attempt() first dispatches on the top-level tags of A and B with
one br_table, then runs the UNITS of that dispatch group in order. A unit is

    u(t(MA,VA,MB,VB), Comps, Size, Rows, Progs, Origins)
      Comps   key components k(Src, Off, Width, RawRadix, Stride, Map)
              Map = id (the raw field value indexes the table) or
              map(Classes, NClasses): a per-field table from raw value to
              equivalence class (see "Equivalence classes" below);
              or dk(Tables, Box, Stride, Map), a derived key (the sum of
              per-field tables, lib/rd_derived.pl), whose sum in 0..Box-1
              Map takes to its class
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

:- use_module(rd_load, [rd_progress/1, rd_progress/3]).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(assoc)).
:- use_module(library(aggregate)).
:- use_module(library(pairs)).
:- use_module(rd_texpr).
:- use_module(rd_cache, [cached/3]).

opt(Opts, Name, Default, V) :- Opt =.. [Name, V], ( memberchk(Opt, Opts) -> true ; V = Default ).

%!  plan_units(+IR, +Opts, -Plan, -Stats)
%   Plan = plan(Dispatch, Groups, Bound)
%     Dispatch = none | a(TagW, Labels) | ab(TagW, Labels)
%       Labels: br_table targets (group index, or the default index = #groups)
%     Groups = [Units]
plan_units(ir(CT, _, Cases, IRBound, _), Opts, plan(Dispatch, Groups, Bound), Stats) :-
    CT = ct(_, TagW, Alts),
    nb_setval(rd_units_ct, CT),
    ( memberchk(classes(false), Opts) -> nb_setval(rd_units_classes, false) ; nb_setval(rd_units_classes, true) ),
    maplist(case_unit, Cases, Units1),
    length(Units1, NU1),
    % (compressing a unit and merging a group depend only on them, the cell
    % type and the options: both are looked up in the compile cache,
    % lib/rd_cache.pl)
    nb_getval(rd_units_classes, Cls),
    ct_layout(CT, Lay),
    findall(U, ( nth1(IU, Units1, U1), rd_progress(tables, IU, NU1),
                 cached(compress(Lay, Cls, U1), compress(U1, U), U) ), Units0),
    length(Alts, NA),
    opt(Opts, max_merge, 256, MaxMerge),
    opt(Opts, merge, true, DoMerge),
    % (--dispatch=a forces dispatch on A's tag alone, for tests)
    ( memberchk(dispatch(a), Opts), TagW > 0 -> Mode = a ; dispatch_mode(TagW, NA, Mode) ),
    group_keys(Mode, TagW, NA, Keys),            % [ta-tb] (any = -1)
    group_all(Mode, TagW, Units0, Keys, GroupUnits0),
    % identical groups share code
    maplist([Us, Os-Us]>>maplist([U,O]>>arg(6,U,O), Us, Os), GroupUnits0, Keyed),
    findall(Os, member(Os-_, Keyed), AllOs), list_to_set(AllOs, UniqOs),
    findall(Us, (member(Os, UniqOs), memberchk(Os-Us, Keyed)), UniqGroups0),
    length(UniqGroups0, NUG),
    (   DoMerge == true
    ->  retractall(pair_memo(_, _)), retractall(size_memo(_, _, _)),
        findall(G, ( nth1(IG, UniqGroups0, G0), rd_progress(units, IG, NUG), cached(merge(Lay, Cls, MaxMerge, G0), merge_group(MaxMerge, G0, G), G) ), Groups),
        retractall(pair_memo(_, _)), retractall(size_memo(_, _, _))
    ;   Groups = UniqGroups0 ),
    length(Groups, NG),
    labels(Mode, TagW, NA, Keyed, UniqOs, NG, Labels),
    dispatch_term(Mode, TagW, Labels, Dispatch),
    ( aggregate_all(max(S), (member(G, Groups), group_bound(G, S)), GB0) -> GB = GB0 ; GB = 0.0 ),
    Bound is float(min(IRBound, GB)),
    length(Cases, NC),
    aggregate_all(sum(L), (member(G, Groups), length(G, L)), NU),
    ( aggregate_all(max(L), (member(G, Groups), length(G, L)), MaxU0) -> MaxU = MaxU0 ; MaxU = 0 ),
    aggregate_all(sum(Z), (member(G, Groups), member(U, G), arg(3, U, Z)), Entries),
    Stats = _{ dispatch: Mode, groups: NG, cases: NC, units: NU, max_units_per_group: MaxU,
               table_entries: Entries, analyser_bound: IRBound, group_bound: GB }.

% What compressing and merging read of the cell type (the links of
% relative outcomes, link_offsets/6): the tag width and each alternative's
% field offsets and widths, not the values the fields hold, so that an edit
% to cell/1 that keeps the layout keeps their cache entries.
ct_layout(ct(W, TagW, Alts), lay(W, TagW, Ls)) :- maplist(alt_layout, Alts, Ls).
alt_layout(alt(_, Fs, PW), PW-FLs) :- maplist(fld_layout, Fs, FLs).
fld_layout(fld(_, Off, sub(ct(W, _, _))), s(Off, W)) :- !.
fld_layout(fld(_, Off, joint(W, _)), j(Off, W)).

% An outcome's side effects ride in its program as gain(Meter, N) and
% move(Cursor) entries, which copying ignores and the code that fires
% the outcome turns into counter and cursor-slot updates: one program per
% distinct list of effects in the case.
% (a clause lowered to code, lib/rd_lower.pl: a unit of its own, not
% merged; its programs are its paths' effects, which the code generator
% reads to set up meters and cursors)
case_unit(case(Id,_,_,tests(MA,VA,MB,VB),[],code(Spec, St),_,_), u(t(MA,VA,MB,VB), [], 1, code(Spec, St), Progs, [Id])) :- !,
    Spec = cspec(_, Arms, _, _),
    findall(Es, ( member(_-arm(Ps, _), Arms), member(p(_, _, _, _, _, Es, _, _), Ps) ), Ess),
    ( Ess == [] -> Progs = [[]] ; sort(Ess, Progs) ).
case_unit(case(Id,_,_,tests(MA,VA,MB,VB),KCs,Rows,Copies,_),
          u(t(MA,VA,MB,VB), Comps, Size, Rows1, Progs, [Id])) :-
    kcs_comps(KCs, Comps),
    comps_size(Comps, 1, Size),
    findall(G, ( member(_-Os, Rows), member(o(_,_,_,G), Os) ), Gs0),
    ( Gs0 == [] -> GainLists = [[]] ; sort(Gs0, GainLists) ),   % (a case may have no outcomes: a basis channel)
    findall(P, ( member(G, GainLists), append(Copies, G, P) ), Progs),
    rows_gain_index(Rows, GainLists, Rows1).

% (plain predicates: nth0/3 with the index unbound searches, and the
% choice point it left in every outcome kept every case's unit, and all
% the garbage made beside it, alive until all were made)
kcs_comps([], []).
kcs_comps([kc(S,O,W,R,St)|Ks], [k(S,O,W,R,St,id)|Cs]) :- !, kcs_comps(Ks, Cs).
kcs_comps([kd(Ts,R,St)|Ks], [dk(Ts,R,St,id)|Cs]) :- kcs_comps(Ks, Cs).
rows_gain_index([], _, []).
rows_gain_index([K-Os|Rs], GLs, [K-Os1|Rs1]) :- outs_gain_index(Os, GLs, Os1), rows_gain_index(Rs, GLs, Rs1).
outs_gain_index([], _, []).
outs_gain_index([o(R,C,D,G)|Os], GLs, [o(R,C,D,I)|Os1]) :- index_of(GLs, G, 0, I), outs_gain_index(Os, GLs, Os1).
% the index of the first element of a list equal to X
index_of([Y|Ys], X, I0, I) :- ( Y == X -> I = I0 ; I1 is I0 + 1, index_of(Ys, X, I1, I) ).

% Dispatch on both tags while the table of labels has at most 4,096 entries
% (up to 64 top-level alternatives, 6-bit tags). On A's tag alone a group
% holds every unit whose A matches, for every B, and merging and laying out
% such groups grows faster than their units: with the limit at 256 entries
% a trivial 17th alternative (a 5-bit tag) took Pipeline from 171 s and
% 964 MB to 317 s and 1.43 GB, and a three-slot bag as the 17th ran the
% native compiler out of its 1 GB stack.
dispatch_mode(0, _, none) :- !.
dispatch_mode(TagW, _, ab) :- 1 << (2*TagW) =< 4096, !.
dispatch_mode(TagW, _, a) :- 1 << TagW =< 1024, !.
dispatch_mode(_, _, none).

group_keys(none, _, _, [any-any]).
group_keys(a, _, NA, Keys) :- N1 is NA-1, findall(I-any, between(0, N1, I), Keys).
group_keys(ab, _, NA, Keys) :- N1 is NA-1, findall(I-J, (between(0, N1, I), between(0, N1, J)), Keys).

% The units of every dispatch key. With dispatch on A's tag, a unit whose A
% test covers the whole tag belongs to one key only, so units are bucketed
% by that tag first; the rest are tested against every key.
group_all(a, TagW, Units, Keys, Groups) :- !,
    TM is (1 << TagW) - 1,
    partition({TM}/[u(t(MA,_,_,_),_,_,_,_,_)]>>(MA /\ TM =:= TM), Units, Fixed, Other),
    findall(TA-U, ( member(U, Fixed), U = u(t(_,VA,_,_),_,_,_,_,_), TA is VA /\ TM ), Tagged),
    maplist({TagW, Tagged, Other}/[TA-any, G]>>(
                findall(U, member(TA-U, Tagged), Us1),
                group_units(TagW, Other, TA-any, G2),
                group_units(TagW, Us1, TA-any, G1),
                merge_by_origin(G1, G2, G) ),
            Keys, Groups).
group_all(_, TagW, Units, Keys, Groups) :- maplist(group_units(TagW, Units), Keys, Groups).

% the two lists in the original unit order (by origin, as the cases are numbered)
merge_by_origin(G1, G2, G) :-
    append(G1, G2, G0), map_list_to_pairs([U, O]>>arg(6, U, O), G0, P), keysort(P, PS), pairs_values(PS, G).

% Units compatible with a dispatch key, with the dispatched tag bits removed
% from their tests (the br_table already established them).
group_units(TagW, Units, TA-TB, Out) :-
    TM is (1 << TagW) - 1,
    include(key_compatible(TM, TA, TB), Units, Us),
    maplist(strip(TM, TA, TB), Us, Out).

key_compatible(TM, TA, TB, u(t(MA,VA,MB,VB),_,_,_,_,_)) :-
    (TA == any ; MA /\ TM =:= 0 ; VA /\ TM =:= TA), !,
    (TB == any ; MB /\ TM =:= 0 ; VB /\ TM =:= TB), !.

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

unit_max_row(u(_,_,_,code(CS, _),_,_), B) :- !, rd_analyze:code_bound(CS, B).
unit_max_row(u(_,_,_,Rows,_,_), M) :-
    ( aggregate_all(max(T), (member(_-Os, Rows), row_peak(Os, T)), M0) -> M = M0 ; M = 0.0 ).

% A row's largest total hazard. In harmonic mode (see rd_codegen) the kernel
% scores the row's summed vector (A, B, C) at the current time, so its peak is
% A + sqrt(B^2 + C^2). In piecewise-linear mode the row total is linear
% between knots, so its peak is its largest knot value. Otherwise the sum of
% the outcomes' bounds.
row_peak(Os, T) :-
    (   nb_current(rd_harmonic, harmonic(_))
    ->  rd_codegen:harmonic_row_peak(Os, T)
    ;   nb_current(rd_pl, pl(_, _))
    ->  rd_codegen:row_knot_vals(Os, Vs), max_list(Vs, T)
    ;   rd_analyze:mass_sum(Os, 0.0, T) ).

%% ---------------------------------------------------------------------------
%% Greedy merging within a group

% Candidates are ordered by raw (uncompressed) growth; a merge is accepted if
% the merged table, after equivalence-class compression, fits MaxMerge.
% Raw merged tables up to EnumLimit entries are enumerated to find out.
% A pair that fails the cap is remembered (by the units' origins), since it
% fails again in every later round of the same group.
% A pair's raw merged size depends only on the bit ranges its two units
% read, so it is kept for the whole plan (size_memo, keyed by a hash of
% each unit's ranges): the pairs that recur in other dispatch groups cost
% a lookup.
:- dynamic size_memo/3.
% (a unit keyed on a derived key is not merged: merging reads bit ranges,
% and a derived key reads several fields through tables)
merge_group(MaxMerge, Units0, Out) :-
    partition(derived_unit, Units0, Fixed, Units),
    merge_group(MaxMerge, Units, [], Out0),
    append(Out0, Fixed, Out).
derived_unit(u(_, Comps, _, _, _, _)) :- memberchk(dk(_, _, _, _), Comps).
derived_unit(u(_, _, _, code(_, _), _, _)).

merge_group(MaxMerge, Units, [], Out) :-
    EnumLimit is min(65536, max(4096, MaxMerge * 16)),
    maplist(unit_entry, Units, Es),
    findall(I-E, nth0(I, Es, E), IEs), list_to_assoc(IEs, UA),
    empty_assoc(F0),
    findall(c(Growth, I, J),
            ( nth0(I, Es, E1), nth0(J, Es, E2), I < J, pair_candidate(EnumLimit, F0, E1, E2, Growth) ),
            Cands0),
    msort(Cands0, Cands),
    merge_rounds(Cands, UA, F0, MaxMerge, EnumLimit, Out).

% The rounds of a group's merging. A candidate is c(Growth, I, J), I and J
% the ranks of its units, in the order of their places in the group: a
% merged unit takes the rank (and the place) of the first of its two, and
% the second leaves, so ranks keep the order of places and the candidates
% sort as by places. Each round takes the first candidate in order whose
% merge fits the cap; those before it failed and are dropped, and so are
% those of the two units merged; the merged unit's candidates with every
% other unit are added in order. This is the same sequence of merges as
% recomputing every candidate in each round, without the pass over every
% pair of units in every round.
merge_rounds(Cands, UA, F0, MaxMerge, EnumLimit, Out) :-
    (   first_merge_r(Cands, UA, MaxMerge, F0, Result),
        Result = merged(I, J, U, Rest, F1)
    ->  del_assoc(J, UA, _, UA1), unit_entry(U, EU), put_assoc(I, UA1, EU, UA2),
        exclude_pairs(Rest, I, J, Rest1),
        assoc_to_list(UA2, KEs),
        findall(c(Growth, A, B),
                ( member(K-EK, KEs), K =\= I,
                  ( K < I -> A = K, B = I, EA = EK, EB = EU ; A = I, B = K, EA = EU, EB = EK ),
                  pair_candidate(EnumLimit, F1, EA, EB, Growth) ),
                New0),
        msort(New0, New),
        merge_sorted(Rest1, New, Cands1),
        merge_rounds(Cands1, UA2, F1, MaxMerge, EnumLimit, Out)
    ;   assoc_to_values(UA, EsOut), findall(U1, member(e(U1, _, _), EsOut), Out) ).

% a candidate pair (the first unit placed before the second): not failed,
% and its raw merged table within EnumLimit; its growth
pair_candidate(EnumLimit, Failed, e(U1, R1, H1), e(U2, R2, H2), Growth) :-
    arg(6, U1, O1), arg(6, U2, O2), \+ get_assoc(O1-O2, Failed, _),
    (   size_memo(H1, H2, Raw) -> true
    ;   ranges_size(R1, R2, Raw), assertz(size_memo(H1, H2, Raw)) ),
    Raw =< EnumLimit,
    arg(3, U1, S1), arg(3, U2, S2), Growth is Raw - S1 - S2.

first_merge_r([], _, _, _, none).
first_merge_r([c(_, I, J)|Cs], UA, MaxMerge, Failed, Result) :-
    get_assoc(I, UA, e(U1, _, _)), get_assoc(J, UA, e(U2, _, _)),
    pair_merge(U1, U2, MaxMerge, R),
    (   R = fits(U) -> Result = merged(I, J, U, Cs, Failed)
    ;   arg(6, U1, O1), arg(6, U2, O2), put_assoc(O1-O2, Failed, true, Failed1),
        first_merge_r(Cs, UA, MaxMerge, Failed1, Result) ).

exclude_pairs([], _, _, []).
exclude_pairs([C|Cs], I, J, Out) :-
    C = c(_, A, B),
    ( ( A =:= I ; A =:= J ; B =:= I ; B =:= J ) -> Out = Out1 ; Out = [C|Out1] ),
    exclude_pairs(Cs, I, J, Out1).

% two lists in standard order merged (msort's order, duplicates kept)
merge_sorted([], Ys, Ys) :- !.
merge_sorted(Xs, [], Xs) :- !.
merge_sorted([X|Xs], [Y|Ys], Out) :-
    (   X @=< Y -> Out = [X|Out1], merge_sorted(Xs, [Y|Ys], Out1)
    ;   Out = [Y|Out1], merge_sorted([X|Xs], Ys, Out1) ).

unit_entry(U, e(U, R, H)) :- unit_ranges(U, R), variant_sha1(R, H).

% The merge of two units, compressed: fits(U) if it fits the cap, else
% too_big. It depends only on the two units, and the same pair recurs in
% many dispatch groups (a unit that tests only A's tag is in a group for
% every tag of B, its tests stripped alike), so results are kept for the
% whole plan, keyed by a hash of the pair.
:- dynamic pair_memo/2.
pair_merge(U1, U2, MaxMerge, R) :-
    variant_sha1(U1-U2, H),
    (   pair_memo(H, R0) -> R = R0
    ;   merge_units(U1, U2, U0), compress_within(U0, MaxMerge, R),
        assertz(pair_memo(H, R)) ).


% Bit ranges a unit reads: key components, and runs of 1-bits in its masks.
unit_ranges(u(t(MA,_,MB,_), Comps, _, _, _, _), Rs) :-
    findall(r(S,O,W,kc(R)), member(k(S,O,W,R,_,_), Comps), R1),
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
    unit_ranges(U1, R1), unit_ranges(U2, R2), ranges_comps(R1, R2, Comps, Size).
ranges_size(R1, R2, Size) :- ranges_comps(R1, R2, _, Size).
ranges_comps(R1, R2, Comps, Size) :-
    append(R1, R2, Rs),
    findall(Src, member(r(Src,_,_,_), Rs), Ss0), sort(Ss0, Ss),
    findall(C, (member(Src, Ss), src_components(Src, Rs, Cs), member(C, Cs)), Comps0),
    strides(Comps0, 1, Comps),
    comps_size(Comps, 1, Size).

% (plain predicates rather than lambdas in the merging loops: a lambda is
% copied at every call)
comps_size([], S, S).
comps_size([C|Cs], S0, S) :- comp_raw_radix(C, R), S1 is S0 * R, comps_size(Cs, S1, S).

comp_raw_radix(k(_,_,_,R,_,_), R).
comp_raw_radix(dk(_,R,_,_), R).
% the radix of a component as the table is indexed (its classes, if mapped)
comp_eff(k(_,_,_,R,_,M), E) :- eff_radix(R, M, E).
comp_eff(dk(_,R,_,M), E) :- eff_radix(R, M, E).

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

% (one pass over the group: its span, and whether every range is the same
% key component, whose largest radix is then the component's)
component(Src, [r(O0,W0,K0)|Rs], k(Src, O, W, R, _, id)) :-
    E0 is O0 + W0, ( K0 = kc(R00) -> Same0 = R00 ; Same0 = no ),
    span(Rs, O0, W0, O0, E0, Same0, O, End, Same),
    W is End - O,
    ( Same == no -> R is 1 << W ; R = Same ).
span([], _, _, O, E, S, O, E, S).
span([r(O1,W1,K1)|Rs], OF, WF, O0, E0, S0, O, E, S) :-
    Oa is min(O0, O1), Ea is max(E0, O1 + W1),
    (   S0 \== no, O1 == OF, W1 == WF, K1 = kc(R1) -> Sa is max(S0, R1) ; Sa = no ),
    span(Rs, OF, WF, Oa, Ea, Sa, O, E, S).

strides([], _, []).
strides([k(S,O,W,R,St,M)|T], St, [k(S,O,W,R,St,M)|T2]) :- !,
    eff_radix(R, M, E), St2 is St*E, strides(T, St2, T2).
strides([dk(Ts,R,St,M)|T], St, [dk(Ts,R,St,M)|T2]) :-
    eff_radix(R, M, E), St2 is St*E, strides(T, St2, T2).

eff_radix(R, id, R).
eff_radix(_, map(_, C), C).

merge_units(U1, U2, u(t(0,0,0,0), Comps, Size, Rows, Progs, Origins)) :-
    merged_comps(U1, U2, Comps, Size),
    U1 = u(_,_,_,_,P1,O1), U2 = u(_,_,_,_,P2,O2),
    fast_unit(U1, F1), fast_unit(U2, F2),
    append(P1, P2, Progs0), length(P1, Shift),
    dedupe_progs(Progs0, Progs, Map),
    F1 = fu(_, _, _, _, _, RowT1), F2 = fu(_, _, _, _, _, RowT2),
    maplist(digit_tables(F1, F2), Comps, Digits0), reverse(Digits0, Digits),
    findall(K-Os,
            ( merged_key(Digits, 0, 0, 0, K, X1, X2),
              unit_row(X1, RowT1, 0, Os1),
              unit_row(X2, RowT2, Shift, Os2),
              append(Os1, Os2, Os0), Os0 \== [],
              renumber_progs(Os0, Map, Os) ),
            Rows),
    append(O1, O2, Origins).

% a unit as merging reads it: its tests, its components with masks and
% class maps as terms, and its rows as a term with an argument per key ([]
% where there is no row), so that each lookup is arg/3
fast_unit(u(t(MA,VA,MB,VB), Comps, Size, Rows, _, _), fu(MA, VA, MB, VB, FCs, RowT)) :-
    maplist(fast_comp, Comps, FCs),
    keysort(Rows, Sorted), rows_list(0, Size, Sorted, L), RowT =.. [rows|L].
fast_comp(k(S,O,W,R,St,M), fk(S,O,Mask,R,St,CT)) :-
    Mask is (1 << W) - 1,
    ( M = map(Cls, _) -> CT =.. [cls|Cls] ; CT = id ).

% The merged keys in ascending order, most significant component first,
% each with each unit's own key (-1 where its tests fail or a field is out
% of its range): a component's digit d adds d * St to the merged key and a
% fixed amount to each unit's key, read from that component's tables
% (digit_tables), so no key is decoded from scratch.
merged_key([], K, X1, X2, K, X1, X2).
merged_key([dg(R, St, T1, T2)|Ds], K0, X10, X20, K, X1, X2) :-
    R1 is R - 1, between(0, R1, D),
    K1 is K0 + D * St, A1 is D + 1,
    arg(A1, T1, C1), arg(A1, T2, C2),
    ( X10 < 0 -> X11 = -1 ; C1 < 0 -> X11 = -1 ; X11 is X10 + C1 ),
    ( X20 < 0 -> X21 = -1 ; C2 < 0 -> X21 = -1 ; X21 is X20 + C2 ),
    merged_key(Ds, K1, X11, X21, K, X1, X2).

unit_row(X, RowT, Shift, Os) :-
    (   X < 0 -> Os = []
    ;   X1 is X + 1, arg(X1, RowT, Os0), shift_progs(Os0, Shift, Os) ).

% For a merged component (a bit range of A or B), each unit's part of its
% key for each value of the range: the unit's tests on those bits must
% pass, and each of its components inside the range contributes its class
% times its stride (-1: the tests fail or a value is out of range). Every
% bit a unit tests or keys on lies in some merged component.
digit_tables(F1, F2, k(S, O, W, R, St, id), dg(R, St, T1, T2)) :-
    digit_table(F1, S, O, W, R, T1),
    digit_table(F2, S, O, W, R, T2).
digit_table(fu(MA, VA, MB, VB, FCs, _), S, O, W, R, T) :-
    ( S == a -> M0 = MA, V0 = VA ; M0 = MB, V0 = VB ),
    Range is ((1 << W) - 1) << O, M is M0 /\ Range, V is V0 /\ Range,
    include({S, O, W}/[fk(S1, O1, _, _, _, _)]>>( S1 == S, O1 >= O, O1 < O + W ), FCs, In),
    R1 is R - 1,
    findall(C, ( between(0, R1, D), X is D << O,
                 (   X /\ M =:= V, fast_key(In, X, X, 0, C0) -> C = C0 ; C = -1 ) ), Cs),
    T =.. [t|Cs].

fast_key([], _, _, K, K).
fast_key([fk(S,O,Mask,R,St,CT)|Cs], A, B, K0, K) :-
    ( S == a -> X = A ; X = B ),
    V is (X >> O) /\ Mask,
    V < R,
    ( CT == id -> C = V ; V1 is V + 1, arg(V1, CT, C) ),
    K1 is K0 + C*St,
    fast_key(Cs, A, B, K1, K).

renumber_progs([], _, []).
renumber_progs([o(R,C,D,P)|Os], Map, [o(R,C,D,P1)|Os1]) :- nth0(P, Map, P1), renumber_progs(Os, Map, Os1).

shift_progs([], _, []).
shift_progs([o(R,C,D,P)|Os], Shift, [o(R,C,D,P1)|Os1]) :- P1 is P + Shift, shift_progs(Os, Shift, Os1).

dedupe_progs(Progs0, Progs, Map) :-
    list_to_set(Progs0, Progs),
    prog_indices(Progs0, Progs, Map).

prog_indices([], _, []).
prog_indices([P|Ps], Progs, [I|Is]) :- index_of(Progs, P, 0, I), prog_indices(Ps, Progs, Is).

%% ---------------------------------------------------------------------------
%% Equivalence classes and relative outcomes
%
% compress(+U, -U2) rewrites a unit whose components are all raw (Map = id):
%
% 1. Relative outcomes. An outcome that writes, say, D.energy = A.energy - 1
%    differs for every energy value, so no two values could share a row.
%    For a key component (Src,O,W) and an output field of the same width at
%    (Dst,DO), the outcome can be stored as  Bits - (value << DO)  and the
%    program given an extra copy cp(Src,O,W,Dst,DO); copies are combined by
%    integer addition, so the stored offset and the copied value recombine to
%    the exact output for every input. A link is used for a unit when it
%    reduces the number of distinct stored values at that output position.
% 2. Classes. For each component, raw values v and v' are equivalent if the
%    table rows agree for every assignment of the other components. Rows then
%    depend on values only through classes (apply the equivalences one
%    component at a time), so the table is re-indexed by class tuples, and a
%    small per-field map turns a raw value into its class at run time.
%    Components wider than 16 bits keep raw indexing.

compress(U, U) :- nb_getval(rd_units_classes, false), !.
compress(U, U) :- arg(4, U, code(_, _)), !.
compress(U0, U) :-
    link_outcomes(U0, U1),
    classes(U1, none, U).

% compress_within(+U, +Max, -R): fits(U2), U compressed with at most Max
% entries, or too_big. The classes are found one component at a time, and
% the product of the class counts so far bounds the size from below, so a
% table that cannot fit is given up as soon as that product passes Max.
compress_within(U0, Max, R) :-
    (   nb_getval(rd_units_classes, false) -> U = U0
    ;   link_outcomes(U0, U1), classes(U1, Max, U) -> true
    ;   U = none ),
    ( U \== none, arg(3, U, Size), Size =< Max -> R = fits(U) ; R = too_big ).

%% Relative outcomes ---------------------------------------------------------

% (Programs are looked up by index in a term, ProgT, rather than a list,
% and the observations grouped by sorting, so that the work grows with the
% number of outcomes, not its square.)
link_outcomes(u(T, Comps, Size, Rows, Progs, Os), u(T, Comps, Size, Rows2, Progs2, Os)) :-
    nb_getval(rd_units_ct, CT),
    ProgT =.. [progs|Progs],
    retractall(link_memo(_, _, _, _, _)),
    findall(L-(OutV-RelV),
            ( member(Key-Outcomes, Rows), member(o(_,C,D,P), Outcomes), P1 is P + 1, arg(P1, ProgT, Prog),
              link_candidate(CT, Comps, Key, P-Prog, C, D, L, OutV, RelV) ),
            Obs0),
    keysort(Obs0, Obs), group_pairs_by_key(Obs, ByLink),
    findall(gain(G, L), ( member(L-XYs, ByLink), pairs_keys_values(XYs, Xs, Ys),
                          sort(Xs, SX), length(SX, NX), sort(Ys, SY), length(SY, NY),
                          NY < NX, G is NY - NX ), Gains0),
    msort(Gains0, Gains),
    choose_links(Gains, [], Chosen),
    (   Chosen == [] -> Rows2 = Rows, Progs2 = Progs
    ;   length(Progs, NP),
        foldl(relink_row(CT, Comps, ProgT, NP, Chosen), Rows, []-([]-0), Rows1r-(NewProgsRev-_)),
        reverse(Rows1r, Rows1),
        reverse(NewProgsRev, NewProgs0),
        append(Progs, NewProgs0, AllProgs),
        dedupe_progs(AllProgs, Progs2, Map),
        MapT =.. [map|Map],
        maplist(renumber_row(MapT), Rows1, Rows2) ).

renumber_row(MapT, K-Os0, K-Os1) :- maplist(renumber_outcome(MapT), Os0, Os1).
renumber_outcome(MapT, o(R,C,D,P), o(R,C,D,P1)) :- I is P + 1, arg(I, MapT, P1).

% One output position takes at most one link; one component may feed several.
choose_links([], Acc, Acc).
choose_links([gain(_, l(I,Dst,DO))|T], Acc, Out) :-
    ( memberchk(l(_,Dst,DO), Acc) -> Acc1 = Acc ; Acc1 = [l(I,Dst,DO)|Acc] ),
    choose_links(T, Acc1, Out).

% A candidate link from component I to an output field of the same width
% whose bits are written by this outcome (not by one of its copies).
% (the output fields a program leaves to the stored bits, for each
% destination, alternative and width, are found once per unit: link_memo,
% keyed by the program's index)
:- dynamic link_memo/5.
link_candidate(CT, Comps, Key, P-Prog, C, D, l(I, Dst, DO), OutV, RelV) :-
    CT = ct(_, TagW, _),
    nth0(I, Comps, k(_, _, W, R, St, id)),
    V is (Key // St) mod R,
    member(Dst-Bits, [c-C, d-D]),
    TM is (1 << TagW) - 1, AI is Bits /\ TM,
    link_offsets(CT, P-Prog, Dst, AI, W, DOs),
    member(DO, DOs),
    Mask is (1 << W) - 1,
    OutV is (Bits >> DO) /\ Mask,
    RelV is OutV - V.

link_offsets(ct(_, TagW, Alts), P-Prog, Dst, AI, W, DOs) :-
    (   link_memo(P, Dst, AI, W, DOs0) -> DOs = DOs0
    ;   findall(DO, ( \+ ( written(Prog, Dst, O0, _), O0 < TagW ),            % tag itself copied
                      nth0(AI, Alts, alt(_, Fs, _)),
                      member(fld(_, FOff, FT), Fs), ft_w(FT, W),
                      DO is TagW + FOff,
                      \+ ( written(Prog, Dst, O2, W2), O2 < DO + W, DO < O2 + W2 ) ), DOs),
        assertz(link_memo(P, Dst, AI, W, DOs)) ).

ct_w(ct(W,_,_), W).
% a field's width (a joint field's code is a dense index: a link adds to it alike)
ft_w(sub(CT), W) :- ct_w(CT, W).
ft_w(joint(W, _), W).

% the bits of an output a program writes from an input: copies, and computed
% copies (carried ports)
written(Prog, Dst, O, W) :- member(cp(_,_,W,Dst,O), Prog).
written(Prog, Dst, O, W) :- member(mp(_,_,_,Dst,O,W,_), Prog).

% NP: the number of programs before relinking; New-K: the new programs
% (newest first) and how many
relink_row(CT, Comps, ProgT, NP, Chosen, Key-Os, Rows0-New0, [Key-Os2|Rows0]-New1) :-
    foldl(relink_outcome(CT, Comps, ProgT, NP, Chosen, Key), Os, []-New0, Os1-New1),
    reverse(Os1, Os2).

relink_outcome(CT, Comps, ProgT, NP, Chosen, Key, o(R,C,D,P), Acc0-(New0-K0), [o(R,C1,D1,P1)|Acc0]-New1) :-
    I0 is P + 1, arg(I0, ProgT, Prog),
    findall(L-OutV-RelV, ( member(L, Chosen),
                           link_candidate(CT, Comps, Key, P-Prog, C, D, L, OutV, RelV) ), Apply),
    (   Apply == []
    ->  C1 = C, D1 = D, P1 = P, New1 = New0-K0
    ;   foldl(apply_link(Comps, Key), Apply, s(C, D, []), s(C1, D1, Extra)),
        append(Prog, Extra, NewProg),
        P1 is NP + K0, K1 is K0 + 1,
        New1 = [NewProg|New0]-K1 ).

apply_link(Comps, Key, l(I,Dst,DO)-_-_, s(Ca,Da,Ex0), s(Cb,Db,Ex1)) :-
    nth0(I, Comps, k(Src,O,W,R0,St,id)), V is (Key // St) mod R0,
    ( Dst == c -> rel_sub(Ca, V, DO, Cb), Db = Da ; rel_sub(Da, V, DO, Db), Cb = Ca ),
    append(Ex0, [cp(Src,O,W,Dst,DO)], Ex1).

% Bits - (V << DO). In a state of several words the kernels add a copy to
% its word alone (mod 2^64), so the stored value's words must be each
% word's own: where subtracting borrows from the word above (not the top
% one), the borrow is given back there.
rel_sub(Bits, V, DO, Out) :-
    Out0 is Bits - (V << DO),
    nb_getval(rd_units_ct, ct(W, _, _)),
    Wd is DO // 64, Top is (W + 63) // 64 - 1,
    (   W > 64, Wd < Top, (Bits >> (64 * Wd)) /\ 0xFFFFFFFFFFFFFFFF < V << (DO mod 64)
    ->  Out is Out0 + (1 << (64 * (Wd + 1)))
    ;   Out = Out0 ).

%% Classes --------------------------------------------------------------------

% (the rows are read from a term with an argument per key, the stored row
% or [] where there is none, and the signatures from one with each row's
% number among the distinct rows, sorted: a lookup is arg/3, and a
% signature is a list of integers)
% (Max: none, or fail as soon as the classes found multiply past Max)
classes(u(T, Comps, Size, Rows, Progs, Os), Max, u(T, Comps2, Size2, Rows2, Progs, Os)) :-
    rows_terms(Size, Rows, RowT, IdT),
    length(Comps, NC),
    partitions(0, NC, Comps, Size, IdT, Max, 1, Parts),
    maplist(new_comp, Comps, Parts, Comps1),
    strides(Comps1, 1, Comps2),
    foldl([C,P0,P1]>>(comp_eff(C,E), P1 is P0*E), Comps2, 1, Size2),
    (   Size2 =:= Size -> Rows2 = Rows
    ;   S1 is Size2 - 1,
        findall(K2-Os1, ( between(0, S1, K2),
                          rep_key(Comps, Comps2, K2, 0, Raw), Raw1 is Raw + 1, arg(Raw1, RowT, Os1), Os1 \== [] ), Rows2) ).

partitions(I, NC, _, _, _, _, _, []) :- I >= NC, !.
partitions(I, NC, Comps, Size, IdT, Max, P0, [Part|Parts]) :-
    comp_partition(Comps, Size, IdT, I, Part),
    nth0(I, Comps, C), comp_raw_radix(C, R),
    ( Part = part(_, N) -> P1 is P0 * N ; P1 is P0 * R ),
    ( Max == none -> true ; P1 =< Max ),
    I1 is I + 1,
    partitions(I1, NC, Comps, Size, IdT, Max, P1, Parts).

rows_terms(Size, Rows, RowT, IdT) :-
    keysort(Rows, Sorted), rows_list(0, Size, Sorted, L), RowT =.. [rows|L],
    maplist(msort, L, SL),
    Size1 is Size - 1, numlist(0, Size1, Ks),
    pairs_keys_values(RKs, SL, Ks), keysort(RKs, ByRow),
    row_ids(ByRow, _, -1, KIs), keysort(KIs, ByKey), pairs_values(ByKey, Ids),
    IdT =.. [ids|Ids].
row_ids([], _, _, []).
row_ids([R-K|T], Prev, N0, [K-N|KIs]) :-
    ( R == Prev -> N = N0 ; N is N0 + 1 ),
    row_ids(T, R, N, KIs).
rows_list(K, Size, _, []) :- K >= Size, !.
rows_list(K, Size, [K1-Os|Rows], [Os|L]) :- K1 =:= K, !, K2 is K + 1, rows_list(K2, Size, Rows, L).
rows_list(K, Size, Rows, [[]|L]) :- K2 is K + 1, rows_list(K2, Size, Rows, L).

% Partition of component I's raw values (or none, for wide components).
comp_partition(Comps, Size, IdT, I, Part) :-
    nth0(I, Comps, C),
    ( C = k(_,_,W,R,St,id) -> true ; C = dk(_,R,St,id), W = 0 ),
    (   W > 16 -> Part = none
    ;   R1 is R - 1,
        % (the keys whose digit I is 0, in ascending order, generated
        % rather than filtered from all Size keys)
        StR is St * R, NH is Size // StR - 1, St1 is St - 1,
        findall(K0, ( between(0, NH, H), between(0, St1, L), K0 is H * StR + L ), Base),
        findall(Sig-V, ( between(0, R1, V), VSt is V*St,
                         sig_rows(Base, VSt, IdT, SigL),
                         variant_sha1(SigL, Sig) ),
                Pairs),
        number_classes(Pairs, Part) ).

sig_rows([], _, _, []).
sig_rows([B|Bs], VSt, IdT, [Os|L]) :- K is B + VSt + 1, arg(K, IdT, Os), sig_rows(Bs, VSt, IdT, L).

% Class numbers in order of first occurrence.
number_classes(Pairs, part(Classes, N)) :-
    empty_assoc(E), number_classes(Pairs, E, 0, N, Classes).
number_classes([], _, N, N, []).
number_classes([Sig-_|Ps], A0, N0, N, [C|Cs]) :-
    (   get_assoc(Sig, A0, C0) -> C = C0, A1 = A0, N1 = N0
    ;   C = N0, put_assoc(Sig, A0, C, A1), N1 is N0 + 1 ),
    number_classes(Ps, A1, N1, N, Cs).

new_comp(k(S,O,W,R,_,id), none, k(S,O,W,R,_,id)) :- !.
new_comp(k(S,O,W,R,_,id), part(Cls, N), K) :- !,
    ( N =:= R -> K = k(S,O,W,R,_,id) ; K = k(S,O,W,R,_,map(Cls, N)) ).
new_comp(dk(Ts,R,_,id), part(Cls, N), K) :-
    ( N =:= R -> K = dk(Ts,R,_,id) ; K = dk(Ts,R,_,map(Cls, N)) ).

% Raw key of the representative (first) value of each class: the class index
% comes from the new (class) strides, the raw value is placed at the old ones.
rep_key([], [], _, K, K).
rep_key([O|Os], [C|Cs], K2, Acc, Raw) :-
    comp_old_stride(O, OldSt), comp_map(C, R, St, M),
    eff_radix(R, M, E),
    Cl is (K2 // St) mod E,
    ( M = map(Cls, _) -> once(nth0(V, Cls, Cl)) ; V = Cl ),
    Acc1 is Acc + V*OldSt,
    rep_key(Os, Cs, K2, Acc1, Raw).
comp_old_stride(k(_,_,_,_,St,id), St).
comp_old_stride(dk(_,_,St,id), St).
comp_map(k(_,_,_,R,St,M), R, St, M).
comp_map(dk(_,R,St,M), R, St, M).
