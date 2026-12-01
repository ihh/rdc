:- module(rd_bond, [ bond_tables/4,          % +Model, +CT, +K, -Spec (none | bonds(...))
                     bond_styles/4,          % +Model, +CT, +K, -Json (null if none)
                     live_report/4 ]).       % +Model, +CT, +IR, -Report

/** <module> Directed bonds: the tables the partner fix-up reads.

A model declares ports with bond_dir(Pair, State, Dir, End): a field of the
state holding a direction or null, End in or out (spec/polymer-proposal.md,
lib/rd_load.pl carry/2). When an outcome carries a bond, the partner's end is
redirected at runtime: the generated code reads the partner's state, finds
its port of the opposite end that points back, checks that the bond may join
the two pairs and that the partner's new state is legal, and rewrites that
field. This module builds what that needs.

  * The port descriptors: for each distinct port field, its mask in the
    state's code and the field's bits for each direction and for null, all
    already in place ((K + 2) i64s: mask, directions 0..K-1, null), and its
    kind (an index into Kinds, after the i64s of every descriptor).
  * The ports of each alternative (indexed by the tag, the code's low bits):
    MaxP slots of (descriptor, end), end 0 in and 1 out; descriptor 0 ends
    the list.
  * The kinds: a port pair's bond_type/2, or its name; and which kinds may
    meet (bond_compatible/2, either way round, or equal kinds when the model
    declares none), a byte per pair of kinds.
  * The legal codes: a bit per code up to the largest legal one (cell/1).
  * The ports by name: for each alternative, port pair and end, the
    descriptor of that port (0 if the alternative has none), so that a
    carried port whose partner does not point back can be reset to null.

A port's field is found by encoding the state with the port set to each
value in turn: the bits that change are the field. It must be an independent
bit range, which the compiler checks; it may hold only some directions (orthogonal ones on the Moore world, say), and carry/2 never
moves a bond to a direction its new port cannot hold.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).
:- use_module(library(aggregate)).

%!  bond_tables(+Model, +CT, +K, -Spec) is det.
%   Spec = none (no bond_dir/4), or bonds(Layout, Kinds, Pairs), Layout =
%   layout(TagW, MaxP, AltBytes, DescBytes, NDesc, CompatBytes, LegalBytes,
%   NameBytes).
bond_tables(Model, CT, K, Spec) :-
    model_module(Model, M),
    model_hclauses(Model, hclauses(HCs, _)),
    (   \+ memberchk(hc(bond_dir(_, _, _, _), _, _), HCs) -> Spec = none
    ;   CT = ct(_, TagW, Alts), length(Alts, NAlts),
        legality(Model, CT, Leg),
        % each alternative's ports, from a legal state of it
        findall(Tag-Ports,
                ( between(0, NAlts, Tag), Tag < NAlts,
                  alt_legal_state(CT, Leg, Tag, S, C),
                  findall(port(P, End, Desc),
                          ( run_bounded(Model, findall(P-End, M:bond_dir(P, S, _, End), PEs0), bond_dir), sort(PEs0, PEs),
                            member(P-End, PEs), port_desc(HCs, CT, K, S, C, P, End, Desc) ), Ports) ),
                TPs),
        findall(D, ( member(_-Ps, TPs), member(port(_, _, D), Ps) ), Ds0), sort(Ds0, Descs),
        length(Descs, NDesc), ( NDesc =< 255 -> true ; rd_error(too_many_bond_ports, NDesc) ),
        findall(N, ( member(_-Ps, TPs), length(Ps, N) ), Ns), max_list([1|Ns], MaxP),
        % kinds
        findall(Kd, ( member(_-Ps, TPs), member(port(P, _, _), Ps), pair_kind(HCs, P, Kd) ), Kds0), sort(Kds0, Kinds),
        length(Kinds, NK),
        findall(B, ( member(K1, Kinds), member(K2, Kinds), ( kinds_meet(Model, M, HCs, K1, K2) -> B = 1 ; B = 0 ) ), CompatBytes),
        % the alternatives' port slots
        NTags is 1 << TagW,
        findall(Bs, ( between(0, NTags, Tg), Tg < NTags,
                      ( memberchk(Tg-Ps, TPs) -> true ; Ps = [] ),
                      findall(X, ( member(port(_, End, D), Ps), nth1(Id, Descs, D), end_index(End, E), member(X, [Id, E]) ), Xs),
                      length(Xs, NX), Pad is 2 * MaxP - NX, length(Zs, Pad), maplist(=(0), Zs), append(Xs, Zs, Bs) ), AltBss),
        append(AltBss, AltBytes),
        % each alternative's ports by name: a descriptor id (0: none) per
        % (tag, pair, end), for the repair of a carried port whose partner
        % does not point back
        findall(P, ( member(_-Ps, TPs), member(port(P, _, _), Ps) ), Pairs0), sort(Pairs0, Pairs),
        findall(Id, ( between(0, NTags, Tg), Tg < NTags, member(P, Pairs), member(End, [in, out]),
                      ( memberchk(Tg-Ps, TPs), member(port(P1, End1, D), Ps), P1 == P, End1 == End
                      ->  nth1(Id, Descs, D) ; Id = 0 ) ), NameBytes),
        % descriptors: id 0 unused; then each one's kind byte, after them all
        Stride is (K + 2) * 8, length(Zeros, Stride), maplist(=(0), Zeros),
        findall(Bs, ( member(desc(Mask, Encs, _), Descs), maplist(i64_bytes, [Mask|Encs], Bss), append(Bss, Bs) ), DBss),
        findall(KI, ( member(desc(_, _, Kd), Descs), nth0(KI, Kinds, Kd) ), KIs),
        append([Zeros|DBss], DescI64s), append([DescI64s, [0], KIs], DescBytes),
        legal_tables(Leg, CT, Legal),
        Spec = bonds(layout(TagW, MaxP, AltBytes, DescBytes, NDesc, CompatBytes, Legal, NameBytes), Kinds, Pairs),
        _ = NK ).

% The model's legality test (rd_type, legal_code/2), kept for the compile:
% bond_tables, bond_styles and live_report each need it.
legality(Model, CT, Leg) :-
    model_module(Model, MM),
    (   nb_current(rd_legality, MM-CT0-Leg0), CT0 =@= CT -> Leg = Leg0
    ;   infer_cell_type(Model, CT1, Leg), nb_setval(rd_legality, MM-CT1-Leg) ).

% A legal state of alternative Tag (the first in the type's order). Every
% alternative has one: cell/1 gave it.
alt_legal_state(CT, Leg, Tag, S, C) :-
    once(( alt_member_code(CT, Tag, S, C), legal_code(Leg, C) )).

%% The legality test the kernels run ------------------------------------------
%
% legal(Bytes, RecSize, NSlots, MapOff): for each tag value, a record of
% RecSize bytes: the i64 mask of bits that must be 0, then NSlots slots of
% (i64 shift, i64 mask, i32 base), one per piece (an unused slot has mask 0
% and base 0); after the records, at MapOff, the pieces' maps, a byte per
% code (1 legal), each map once, with byte 0 set for the unused slots. A
% code is legal if its masked bits are 0 and for each slot the byte at
% base + ((code >> shift) /\ mask) is 1: a few loads and no enumeration of
% the states.
%
% A state of several words (rd_type ct_words/2): the kernels test word 0,
% which holds the ports and every field cell/1 correlates with them (rd_type,
% layout_cell_type). Its masked bits are those no field of the alternative
% uses there (with bit 63, which a port encoding that cannot be written
% sets), and its pieces those within it. The pieces elsewhere are fields
% holding codes of their type, which tabulation and copies keep, as they
% keep the bits above a payload 0: an outcome whose ports change is legal
% if word 0 is.
legal_tables(legality(TagW, AT0), CT, legal(Bytes, RecSize, NSlots, MapOff)) :-
    (   ct_words(CT, 1) -> AT = AT0
    ;   AT0 =.. [F|As0], CT = ct(_, _, Alts),
        findall(a(Hi, Ps), ( nth0(T, As0, a(_, Ps0)),
                             ( nth0(T, Alts, alt(_, Fs, _)) -> word0_used(TagW, Fs, U), Hi is 0xFFFFFFFFFFFFFFFF /\ \ U ; Hi = -1 ),
                             include([p(O, W, _)]>>( O + W =< 64 ), Ps0, Ps) ), As1),
        AT =.. [F|As1] ),
    AT =.. [_|As],
    findall(N, ( member(a(_, Ps), As), length(Ps, N) ), Ns), max_list(Ns, NSlots),
    findall(W-Set, ( member(a(_, Ps), As), member(p(_, W, Set), Ps) ), Maps0), sort(Maps0, Maps),
    forall(member(W-_, Maps), ( W =< 16 -> true ; rd_error(legality_piece_too_wide, bits(W)-'a field or correlated component of a state with bonds may use at most 16 bits') )),
    foldl([W-_, B0-L0, B1-[B0|L0]]>>(B1 is B0 + (1 << W)), Maps, 1-[], _-BasesRev), reverse(BasesRev, Bases),
    findall(Bs, ( member(W-Set, Maps), N1 is (1 << W) - 1,
                  findall(B, ( between(0, N1, V), ( set_has(Set, V) -> B = 1 ; B = 0 ) ), Bs) ), MapBss),
    append([[1]|MapBss], MapBytes),
    RecSize is 8 + 20 * NSlots,
    findall(Rb, ( member(a(Hi, Ps), As),
                  findall(SB, ( member(p(O, W, Set), Ps), nth1(I, Maps, W-Set), nth1(I, Bases, Base),
                                M is (1 << W) - 1, i64_bytes(O, B1), i64_bytes(M, B2), i32_bytes(Base, B3),
                                append([B1, B2, B3], SB) ), SBs),
                  length(Ps, NP), Pad is NSlots - NP, length(Zs, Pad), maplist([Z]>>( length(Z, 20), maplist(=(0), Z) ), Zs),
                  i64_bytes(Hi, HB), append([[HB], SBs, Zs], Rbs), append(Rbs, Rb) ), RecBss),
    append(RecBss, RecBytes),
    length(RecBytes, MapOff),
    append(RecBytes, MapBytes, Bytes),
    _ = TagW.

% the bits of word 0 an alternative's tag and fields use
word0_used(TagW, Fs, U) :-
    foldl({TagW}/[fld(_, Off, FT), U0, U1]>>( field_type_width(FT, W), A is TagW + Off,
                                             ( A < 64 -> U1 is U0 \/ ((((1 << W) - 1) << A) /\ 0xFFFFFFFFFFFFFFFF) ; U1 = U0 ) ),
          Fs, (1 << TagW) - 1, U).

i32_bytes(X, [B0, B1, B2, B3]) :- B0 is X /\ 255, B1 is (X >> 8) /\ 255, B2 is (X >> 16) /\ 255, B3 is (X >> 24) /\ 255.

end_index(in, 0).
end_index(out, 1).

%!  bond_styles(+Model, +CT, +K, -Json) is det.
%   How the viewer draws bonds: bond_style(Pair, Options) gives a port
%   pair's look, Options from color(C), width(W) (a fraction of a cell,
%   default 0.25) and radius(R) (the corner's radius where a cell's two
%   ports of the pair turn, a fraction of a cell, default 0.25). Each port
%   draws a half bond from its cell's centre to the edge it points through,
%   so a bond whose ports agree is one line and a dangling port a stub. Json:
%   null, or {tag_bits, styles: [{pair, color, width, radius, ports}]},
%   ports [{tag, end, mask, encs}] for each alternative's port of the pair
%   (encs: the field's bits for directions 0..K-1, as strings).
bond_styles(Model, CT, K, Json) :-
    model_module(Model, M),
    model_hclauses(Model, hclauses(HCs, _)),
    findall(H-B-L, ( member(hc(H, B, L), HCs), functor(H, bond_style, 2) ), SCs),
    (   SCs == [] -> Json = null
    ;   \+ memberchk(hc(bond_dir(_, _, _, _), _, _), HCs) -> SCs = [_-_-L0|_], rd_error(bond_style_without_bonds, line(L0, bond_style/2))
    ;   CT = ct(_, TagW, Alts), length(Alts, NAlts),
        legality(Model, CT, Leg),
        findall(P-O-L, ( member(H-B-L, SCs), copy_term(H-B, bond_style(P, O)-B1),
                         run_bounded(Model, findall(P-O, M:B1, POs), bond_style/2), member(P-O, POs) ), PO0),
        findall(St, ( member(P-O-L, PO0), ground(P),
                      style_json(L, P, O, St0),
                      findall(_{ tag: Tag, end: EndS, mask: MaskS, encs: EncSs },
                              ( between(0, NAlts, Tag), Tag < NAlts,
                                alt_legal_state(CT, Leg, Tag, S, C),
                                run_bounded(Model, findall(P2-End, M:bond_dir(P2, S, _, End), PEs0), bond_dir), sort(PEs0, PEs),
                                member(P3-End, PEs), P3 == P,
                                port_desc(HCs, CT, K, S, C, P, End, desc(Mask, Encs, _)),
                                atom_string(End, EndS), format(string(MaskS), '~w', [Mask]),
                                length(DirEncs, K), append(DirEncs, _, Encs),
                                maplist([E, ES]>>format(string(ES), '~w', [E]), DirEncs, EncSs) ), Ports),
                      ( Ports == [] -> rd_error(bond_style_unknown_pair, line(L, P)) ; true ),
                      St = St0.put(ports, Ports) ), Styles0),
        % (the first answer for a pair applies, as with color/2)
        dedup_pairs(Styles0, Styles),
        Json = _{ tag_bits: TagW, styles: Styles } ).

dedup_pairs([], []).
dedup_pairs([S|Ss], [S|Rs]) :- get_dict(pair, S, P), exclude({P}/[T]>>get_dict(pair, T, P), Ss, Ss1), dedup_pairs(Ss1, Rs).

style_json(L, P, O, J) :-
    ( is_list(O) -> true ; rd_error(bad_bond_style, line(L, O)-'bond_style(Pair, [color(C), width(W), radius(R)])') ),
    format(string(PS), '~w', [P]),
    foldl(style_option(L), O, _{ pair: PS, color: "#e8e0c8", width: 0.25, radius: 0.25 }, J).
style_option(_, color(C), J0, J) :- !, format(string(S), '~w', [C]), J = J0.put(color, S).
style_option(_, width(W), J0, J) :- number(W), W > 0, W =< 1, !, J = J0.put(width, W).
style_option(_, radius(R), J0, J) :- number(R), R >= 0, R =< 0.5, !, J = J0.put(radius, R).
style_option(L, O, _, _) :- rd_error(bad_bond_style_option, line(L, O)-'color(C), width(W) (0 to 1 of a cell), radius(R) (0 to 0.5)').

pair_kind(HCs, P, K) :- ( member(hc(bond_type(P1, T), true, _), HCs), P1 == P -> K = T ; K = P ).

kinds_meet(Model, M, HCs, K1, K2) :-
    (   memberchk(hc(bond_compatible(_, _), _, _), HCs)
    ->  run_bounded(Model, ( M:bond_compatible(K1, K2) ; M:bond_compatible(K2, K1) ), bond_compatible), !
    ;   K1 == K2 ).

% the descriptor of state S's port P/End: desc(Mask, [Enc0, ..., EncK-1, EncNull], Kind)
port_desc(HCs, CT, K, S, C, P, End, desc(Mask, Encs, Kind)) :-
    pair_kind(HCs, P, Kind),
    (   member(hc(bond_dir(P0, Pat, X, End0), true, _), HCs), copy_term(bond_dir(P0, Pat, X, End0), bond_dir(P1, Pat1, X1, End1)),
        P1 == P, End1 == End, var(X1), \+ Pat1 \= S, term_path(Pat1, X1, Path)
    ->  K1 is K - 1, numlist(0, K1, Dirs), append(Dirs, [null], Vals),
        maplist([V, CV]>>( set_path(S, Path, V, SV), ( catch(encode(CT, SV, CV0), _, fail) -> CV = CV0 ; CV = none ) ), Vals, CVs),
        last(CVs, NullCV0),
        (   exclude(==(none), CVs, Good),
            foldl([CV, A0, A1]>>(A1 is A0 \/ (CV xor C)), Good, 0, Mask),
            Rest is C /\ \Mask,
            (   forall(member(CV, Good), CV /\ \Mask =:= Rest) -> true
            ;   rd_error(bond_port_not_free, port(P, End, S)-'a port field must be independent of the state''s other fields') ),
            % (a direction the field cannot hold, as when ports are only
            % orthogonal: written as null, should a fix-up ever need it; a
            % port that cannot hold null either, such as a head's that is
            % always bonded: an encoding with bit 63 set, which makes the
            % new state illegal, so a release leaves the port as it is and
            % any other fix-up that would write it does not happen)
            (   NullCV0 == none -> NullE is -(1 << 63)
            ;   NullE is NullCV0 /\ Mask ),
            maplist([CV, E]>>( CV == none -> E = NullE ; E is CV /\ Mask ), CVs, Encs) )
    ;   rd_error(bond_dir_not_a_projection, P/End-'bond_dir(Pair, State, Dir, End) must be a fact whose Dir is an argument of State') ).

term_path(T, V, []) :- T == V, !.
term_path(T, V, [I|P]) :- compound(T), arg(I, T, A), term_path(A, V, P), !.
set_path(_, [], V, V) :- !.
set_path(T, [I|P], V, T1) :-
    T =.. [F|As], nth1(I, As, A), set_path(A, P, V, A1),
    nth1(I, As, _, Rest), nth1(I, As1, A1, Rest), T1 =.. [F|As1].

i64_bytes(X, Bs) :- U is X /\ 0xFFFFFFFFFFFFFFFF, findall(B, ( between(0, 7, J), B is (U >> (8 * J)) /\ 255 ), Bs).

%% Which clauses can fire ----------------------------------------------------
%
% A clause whose outputs carry ports through computed copies is checked for
% legality when it fires, not when it is compiled (rd_analyze): a rule in
% cell/1 stricter than meant would make it silently never happen. This is
% finite, so it is settled here, by the legality test (rd_type,
% legal_code/2) rather than by enumerating the states. For each case with
% computed copies and each row of its table, every combination of values of
% the input fields its outcomes copy (each over the values it takes in
% legal states) gives the two input states; where both are legal, each
% outcome's outputs are built (constant bits, copies, computed copies) and
% tested. Report: [clause(I, Line, Desc, Live, Inputs)], Inputs the legal
% input configurations a clause matches and Live those for which some
% outcome can happen. A clause that can never happen is an error.
live_report(Model, CT, ir(_, _, Cases, _, _), Report) :-
    legality(Model, CT, Leg),
    % (an r/6 case also tests its direction, in bits above the state's)
    % (in a state of several words they sit in word 0's bits 61..63)
    ct_width(CT, W), SM is ((1 << W) - 1) /\ \ (7 << 61),
    findall(I-c(Line, Desc, L, T),
            ( member(case(_, I, Line, tests(MA0, VA0, MB0, VB0), KCs, Rows, Copies, info(Desc, _, _)), Cases),
              memberchk(mp(_,_,_,_,_,_,_), Copies),
              MA is MA0 /\ SM, VA is VA0 /\ SM, MB is MB0 /\ SM, VB is VB0 /\ SM,
              case_live(Leg, KCs, Rows, Copies, MA, VA, MB, VB, L, T) ), ICs),
    keysort(ICs, Sorted), group_pairs_by_key(Sorted, ByClause),
    findall(clause(I, Line, Desc, Live, Inputs),
            ( member(I-Cs, ByClause), Cs = [c(Line, Desc, _, _)|_],
              foldl([c(_, _, L, T), L0-T0, L1-T1]>>(L1 is L0 + L, T1 is T0 + T), Cs, 0-0, Live-Inputs) ), Report),
    forall(( member(clause(I, Line, Desc, 0, Inputs), Report), Inputs > 0 ),
           rd_error(clause_never_happens, clause(I, Line, Desc)-'no legal state it matches gives legal outputs (cell/1 may be stricter than meant)')).

case_live(Leg, KCs, Rows, Copies, MA, VA, MB, VB, Live, Total) :-
    findall(F, ( member(Cp, Copies), copy_source(Cp, F) ), Fs0), sort(Fs0, Fs),
    maplist(field_domain(Leg, MA, VA, MB, VB), Fs, Doms),
    foldl(row_live(Leg, KCs, Copies, VA, VB, Fs, Doms), Rows, 0-0, Live-Total).

copy_source(cp(Src, SO, W, _, _), f(Src, SO, W)).
copy_source(mp(Src, SO, W, _, _, _, _), f(Src, SO, W)).

% the values a field takes in the legal states that pass the case's tests
% (C /\ Mk =:= Vk): each value for which some legal state has those bits
field_domain(Leg, MA, VA, MB, VB, f(Src, SO, W), Vs) :-
    ( Src == a -> Mk = MA, Vk = VA ; Mk = MB, Vk = VB ),
    Mask is (1 << W) - 1, FMask is Mask << SO,
    (   Vk /\ \ Mk =\= 0 -> Vs = []
    ;   findall(V, ( between(0, Mask, V), ((V << SO) xor Vk) /\ Mk /\ FMask =:= 0,
                     FM is Mk \/ FMask, FV is (Vk /\ \ FMask) \/ (V << SO),
                     legal_exists(Leg, FM, FV) ), Vs) ).

% some legal code has the bits FV where FM is set
legal_exists(legality(TagW, AT), FM, FV) :-
    TM is (1 << TagW) - 1, functor(AT, _, NT),
    between(1, NT, T1), T is T1 - 1,
    (T xor FV) /\ FM /\ TM =:= 0,
    arg(T1, AT, a(Hi, Ps)),
    FV /\ Hi =:= 0,
    forall(member(P, Ps), piece_exists(P, FM, FV)), !.

piece_exists(p(O, W, Set), FM, FV) :-
    Fr is (FM >> O) /\ ((1 << W) - 1),
    (   Fr =:= 0 -> true
    ;   Vr is (FV >> O) /\ Fr, Free is ((1 << W) - 1) /\ \ Fr,
        submask_hit(Free, Free, Vr, Set) ).

% some submask S of Free gives a code Vr \/ S in Set
submask_hit(S, Free, Vr, Set) :-
    C is Vr \/ S,
    (   set_has(Set, C) -> true
    ;   S =\= 0, S1 is (S - 1) /\ Free, submask_hit(S1, Free, Vr, Set) ).

% (A's fields and B's vary independently, so the legal inputs are the
% legal A's times the legal B's, each side enumerated once)
row_live(Leg, KCs, Copies, VA, VB, Fs, Doms, Key-Outs, L0-T0, L1-T1) :-
    foldl(key_bits(Key), KCs, VA-VB, A0-B0),
    findall(A, ( field_values(Fs, Doms, a, A0, A), legal_code(Leg, A) ), As), length(As, NA),
    findall(B, ( field_values(Fs, Doms, b, B0, B), legal_code(Leg, B) ), Bs), length(Bs, NB),
    T is NA * NB,
    aggregate_all(count, ( member(A, As), member(B, Bs),
                           once(( member(o(R, CB, DB, _), Outs), rate_positive(R),
                                  outputs(Copies, A, B, CB, DB, C, D), legal_code(Leg, C), legal_code(Leg, D) )) ), L),
    L1 is L0 + L, T1 is T0 + T.

rate_positive(R) :- ( number(R) -> R > 0 ; R = x(U, _) -> U > 0 ; true ).

key_bits(Key, kc(Src, Off, _, Radix, Stride), A0-B0, A1-B1) :-
    V is (Key // Stride) mod Radix,
    ( Src == a -> A1 is A0 \/ (V << Off), B1 = B0 ; B1 is B0 \/ (V << Off), A1 = A0 ).

% the codes of side Side for each combination of values of its fields
field_values([], [], _, X, X).
field_values([f(Src, SO, _)|Fs], [Dom|Doms], Side, X0, X) :-
    (   Src == Side -> member(V, Dom), X1 is X0 \/ (V << SO)
    ;   X1 = X0 ),
    field_values(Fs, Doms, Side, X1, X).

outputs(Copies, A, B, CB, DB, C, D) :- foldl(apply_copy(A, B), Copies, CB-DB, C-D).
apply_copy(A, B, cp(Src, SO, W, Dst, DO), C0-D0, C1-D1) :-
    ( Src == a -> X = A ; X = B ), V is ((X >> SO) /\ ((1 << W) - 1)) << DO,
    ( Dst == c -> C1 is C0 + V, D1 = D0 ; D1 is D0 + V, C1 = C0 ).
apply_copy(A, B, mp(Src, SO, W, Dst, DO, _, Packed), C0-D0, C1-D1) :-
    ( Src == a -> X = A ; X = B ), I is (X >> SO) /\ ((1 << W) - 1),
    E is (Packed >> (4 * I)) /\ 15, E =\= 15,
    V is E << DO,
    ( Dst == c -> C1 is C0 + V, D1 = D0 ; D1 is D0 + V, C1 = C0 ).
