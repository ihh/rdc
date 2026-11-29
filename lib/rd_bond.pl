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
        run_bounded(Model, findall(S, M:cell(S), Ss0), enumerate(cell/1)), sort(Ss0, Ss),
        TagMask is (1 << TagW) - 1,
        % each alternative's ports, from its first legal state
        findall(Tag-Ports,
                ( between(0, NAlts, Tag), Tag < NAlts,
                  once(( member(S, Ss), encode(CT, S, C), C /\ TagMask =:= Tag )),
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
        % legal codes
        findall(C, ( member(S, Ss), encode(CT, S, C) ), Cs), max_list(Cs, MaxC),
        NBits is MaxC + 1, NBytes is (NBits + 7) // 8,
        msort(Cs, SCs), legal_bytes(0, NBytes, SCs, LegalBytes),
        Spec = bonds(layout(TagW, MaxP, AltBytes, DescBytes, NDesc, CompatBytes, LegalBytes, NameBytes), Kinds, Pairs),
        _ = NK ).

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
    ;   CT = ct(_, TagW, Alts), length(Alts, NAlts), TagMask is (1 << TagW) - 1,
        run_bounded(Model, findall(S, M:cell(S), Ss0), enumerate(cell/1)), sort(Ss0, Ss),
        findall(P-O-L, ( member(H-B-L, SCs), copy_term(H-B, bond_style(P, O)-B1),
                         run_bounded(Model, findall(P-O, M:B1, POs), bond_style/2), member(P-O, POs) ), PO0),
        findall(St, ( member(P-O-L, PO0), ground(P),
                      style_json(L, P, O, St0),
                      findall(_{ tag: Tag, end: EndS, mask: MaskS, encs: EncSs },
                              ( between(0, NAlts, Tag), Tag < NAlts,
                                once(( member(S, Ss), encode(CT, S, C), C /\ TagMask =:= Tag )),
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

% a bit per code, from code 0, set for the legal ones
legal_bytes(I, N, _, []) :- I >= N, !.
legal_bytes(I, N, Cs, [B|Bs]) :-
    Lo is I * 8, Hi is Lo + 8,
    take_below(Cs, Hi, In, Rest),
    foldl([C, B0, B1]>>(B1 is B0 \/ (1 << (C - Lo))), In, 0, B),
    I1 is I + 1, legal_bytes(I1, N, Rest, Bs).
take_below([C|Cs], Hi, [C|In], Rest) :- C < Hi, !, take_below(Cs, Hi, In, Rest).
take_below(Cs, _, [], Cs).

i64_bytes(X, Bs) :- U is X /\ 0xFFFFFFFFFFFFFFFF, findall(B, ( between(0, 7, J), B is (U >> (8 * J)) /\ 255 ), Bs).

%% Which clauses can fire ----------------------------------------------------
%
% A clause whose outputs carry ports through computed copies is checked for
% legality when it fires, not when it is compiled (rd_analyze): a rule in
% cell/1 stricter than meant would make it silently never happen. This is
% finite, so it is settled here by enumeration. For each case with computed
% copies and each row of its table, every combination of values of the
% input fields its outcomes copy (each over the values it takes in legal
% states) gives the two input states; where both are legal, each outcome's
% outputs are built (constant bits, copies, computed copies) and tested.
% Report: [clause(I, Line, Desc, Live, Inputs)], Inputs the legal input
% configurations a clause matches and Live those for which some outcome can
% happen. A clause that can never happen is an error.
:- dynamic legal_code/1.
live_report(Model, CT, ir(_, _, Cases, _, _), Report) :-
    model_module(Model, M),
    retractall(legal_code(_)),
    run_bounded(Model, findall(S, M:cell(S), Ss), enumerate(cell/1)),
    forall(( member(S, Ss), encode(CT, S, C) ), assertz(legal_code(C))),
    % (an r/6 case also tests its direction, in bits above the state's)
    ct_width(CT, W), SM is (1 << W) - 1,
    findall(I-c(Line, Desc, L, T),
            ( member(case(_, I, Line, tests(MA0, VA0, MB0, VB0), KCs, Rows, Copies, info(Desc, _, _)), Cases),
              memberchk(mp(_,_,_,_,_,_,_), Copies),
              MA is MA0 /\ SM, VA is VA0 /\ SM, MB is MB0 /\ SM, VB is VB0 /\ SM,
              case_live(KCs, Rows, Copies, MA, VA, MB, VB, L, T) ), ICs),
    keysort(ICs, Sorted), group_pairs_by_key(Sorted, ByClause),
    findall(clause(I, Line, Desc, Live, Inputs),
            ( member(I-Cs, ByClause), Cs = [c(Line, Desc, _, _)|_],
              foldl([c(_, _, L, T), L0-T0, L1-T1]>>(L1 is L0 + L, T1 is T0 + T), Cs, 0-0, Live-Inputs) ), Report),
    retractall(legal_code(_)),
    forall(( member(clause(I, Line, Desc, 0, Inputs), Report), Inputs > 0 ),
           rd_error(clause_never_happens, clause(I, Line, Desc)-'no legal state it matches gives legal outputs (cell/1 may be stricter than meant)')).

case_live(KCs, Rows, Copies, MA, VA, MB, VB, Live, Total) :-
    findall(F, ( member(Cp, Copies), copy_source(Cp, F) ), Fs0), sort(Fs0, Fs),
    maplist(field_domain(MA, VA, MB, VB), Fs, Doms),
    foldl(row_live(KCs, Copies, VA, VB, Fs, Doms), Rows, 0-0, Live-Total).

copy_source(cp(Src, SO, W, _, _), f(Src, SO, W)).
copy_source(mp(Src, SO, W, _, _, _, _), f(Src, SO, W)).

% the values a field takes in the legal states that pass the case's tests
field_domain(MA, VA, MB, VB, f(Src, SO, W), Vs) :-
    ( Src == a -> Mk = MA, Vk = VA ; Mk = MB, Vk = VB ),
    Mask is (1 << W) - 1,
    findall(V, ( legal_code(C), C /\ Mk =:= Vk, V is (C >> SO) /\ Mask ), Vs0), sort(Vs0, Vs).

row_live(KCs, Copies, VA, VB, Fs, Doms, Key-Outs, L0-T0, L1-T1) :-
    foldl(key_bits(Key), KCs, VA-VB, A0-B0),
    aggregate_all(count, ( field_values(Fs, Doms, A0, B0, A, B), legal_code(A), legal_code(B) ), T),
    aggregate_all(count, ( field_values(Fs, Doms, A0, B0, A, B), legal_code(A), legal_code(B),
                           once(( member(o(R, CB, DB, _), Outs), rate_positive(R),
                                  outputs(Copies, A, B, CB, DB, C, D), legal_code(C), legal_code(D) )) ), L),
    L1 is L0 + L, T1 is T0 + T.

rate_positive(R) :- ( number(R) -> R > 0 ; R = x(U, _) -> U > 0 ; true ).

key_bits(Key, kc(Src, Off, _, Radix, Stride), A0-B0, A1-B1) :-
    V is (Key // Stride) mod Radix,
    ( Src == a -> A1 is A0 \/ (V << Off), B1 = B0 ; B1 is B0 \/ (V << Off), A1 = A0 ).

field_values([], [], A, B, A, B).
field_values([f(Src, SO, _)|Fs], [Dom|Doms], A0, B0, A, B) :-
    member(V, Dom),
    ( Src == a -> A1 is A0 \/ (V << SO), B1 = B0 ; B1 is B0 \/ (V << SO), A1 = A0 ),
    field_values(Fs, Doms, A1, B1, A, B).

outputs(Copies, A, B, CB, DB, C, D) :- foldl(apply_copy(A, B), Copies, CB-DB, C-D).
apply_copy(A, B, cp(Src, SO, W, Dst, DO), C0-D0, C1-D1) :-
    ( Src == a -> X = A ; X = B ), V is ((X >> SO) /\ ((1 << W) - 1)) << DO,
    ( Dst == c -> C1 is C0 + V, D1 = D0 ; D1 is D0 + V, C1 = C0 ).
apply_copy(A, B, mp(Src, SO, W, Dst, DO, _, Packed), C0-D0, C1-D1) :-
    ( Src == a -> X = A ; X = B ), I is (X >> SO) /\ ((1 << W) - 1),
    E is (Packed >> (4 * I)) /\ 15, E =\= 15,
    V is E << DO,
    ( Dst == c -> C1 is C0 + V, D1 = D0 ; D1 is D0 + V, C1 = C0 ).
