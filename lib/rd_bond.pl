:- module(rd_bond, [ bond_tables/4 ]).      % +Model, +CT, +K, -Spec (none | bonds(...))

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

A port's field is found by encoding the state with the port set to each
value in turn: the bits that change are the field. It must be an independent
bit range, which the compiler checks; it may hold only some directions (orthogonal ones on the Moore world, say), and carry/2 never
moves a bond to a direction its new port cannot hold.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).

%!  bond_tables(+Model, +CT, +K, -Spec) is det.
%   Spec = none (no bond_dir/4), or bonds(Layout, Kinds), Layout =
%   layout(TagW, MaxP, AltBytes, DescBytes, NDesc, CompatBytes, LegalBytes).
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
        % descriptors: id 0 unused; then each one's kind byte, after them all
        Stride is (K + 2) * 8, length(Zeros, Stride), maplist(=(0), Zeros),
        findall(Bs, ( member(desc(Mask, Encs, _), Descs), maplist(i64_bytes, [Mask|Encs], Bss), append(Bss, Bs) ), DBss),
        findall(KI, ( member(desc(_, _, Kd), Descs), nth0(KI, Kinds, Kd) ), KIs),
        append([Zeros|DBss], DescI64s), append([DescI64s, [0], KIs], DescBytes),
        % legal codes
        findall(C, ( member(S, Ss), encode(CT, S, C) ), Cs), max_list(Cs, MaxC),
        NBits is MaxC + 1, NBytes is (NBits + 7) // 8,
        msort(Cs, SCs), legal_bytes(0, NBytes, SCs, LegalBytes),
        Spec = bonds(layout(TagW, MaxP, AltBytes, DescBytes, NDesc, CompatBytes, LegalBytes), Kinds),
        _ = NK ).

end_index(in, 0).
end_index(out, 1).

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
        % (a port that never holds null, such as a closed loop's: its null
        % entry is never written, since a fix-up writes only directions)
        ( NullCV0 == none -> NullCV = C ; NullCV = NullCV0 ),
        (   exclude(==(none), CVs, Good),
            foldl([CV, A0, A1]>>(A1 is A0 \/ (CV xor C)), Good, 0, Mask),
            Rest is C /\ \Mask,
            (   forall(member(CV, Good), CV /\ \Mask =:= Rest) -> true
            ;   rd_error(bond_port_not_free, port(P, End, S)-'a port field must be independent of the state''s other fields') ),
            % (a direction the field cannot hold, as when ports are only
            % orthogonal: written as null, should a fix-up ever need it)
            maplist([CV, E]>>( CV == none -> E is NullCV /\ Mask ; E is CV /\ Mask ), CVs, Encs) )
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
