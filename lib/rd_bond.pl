:- module(rd_bond, [ bond_tables/4 ]).      % +Model, +CT, +K, -Spec (none | bonds(...))

/** <module> Directed bonds: the tables the partner fix-up reads.

A model declares ports with bond_dir(Pair, State, Dir, End): a field of the
state holding a direction or null, End in or out (spec/polymer-proposal.md,
lib/rd_load.pl carry/2). When an outcome carries a bond, the partner's end is
redirected at runtime: the generated code reads the partner's state, finds
its port of the opposite end that points back, and rewrites that field. This
module builds what that needs.

  * The back-port table: a byte for each state code, direction and end
    (code * 2K + direction * 2 + end, end 0 in and 1 out): the descriptor of
    the state's port of that end pointing in that direction, or 0.
  * The descriptors: for each distinct port field, its mask in the state's
    code and the field's bits for each direction and for null, all as i64
    already in place ((K + 2) i64s: mask, directions 0..K-1, null).

A port's field is found by encoding the state with the port set to each
value in turn: the bits that change are the field. It must be an independent
bit range that holds null, which the compiler checks; it may hold only some
directions (orthogonal ones on the Moore world, say), and carry/2 never
moves a bond to a direction its new port cannot hold.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(library(lists)).
:- use_module(library(apply)).

%!  bond_tables(+Model, +CT, +K, -Spec) is det.
%   Spec = none (no bond_dir/4), or bonds(NCodes, TableBytes, DescBytes, NDesc).
bond_tables(Model, CT, K, Spec) :-
    model_module(Model, M),
    model_hclauses(Model, hclauses(HCs, _)),
    (   \+ memberchk(hc(bond_dir(_, _, _, _), _, _), HCs) -> Spec = none
    ;   ct_width(CT, W),
        ( W =< 16 -> true ; rd_error(bond_states_too_wide, bits(W, 16)-'a model with bonds may use at most 16 state bits') ),
        NCodes is 1 << W,
        run_bounded(Model, findall(S, M:cell(S), Ss0), enumerate(cell/1)), sort(Ss0, Ss),
        findall(Pattern-X, ( member(hc(bond_dir(_, Pattern, X, _), true, _), HCs) ), _),
        findall(C-Ports, ( member(S, Ss), encode(CT, S, C),
                           findall(port(P, End, V, Desc),
                                   ( run_bounded(Model, findall(P-End-V, M:bond_dir(P, S, V, End), PEVs), bond_dir),
                                     member(P-End-V, PEVs),
                                     port_desc(M, HCs, CT, K, S, C, P, End, Desc) ), Ports) ), CPs),
        findall(D, ( member(_-Ps, CPs), member(port(_, _, _, D), Ps) ), Ds0), sort(Ds0, Descs),
        length(Descs, NDesc), ( NDesc =< 255 -> true ; rd_error(too_many_bond_ports, NDesc) ),
        Size is NCodes * 2 * K,
        findall(I-Id, ( member(C-Ps, CPs), member(port(_, End, V, D), Ps), integer(V),
                        nth1(Id, Descs, D), end_index(End, E), I is C * 2 * K + V * 2 + E ), IIs0),
        sort(1, @<, IIs0, IIs),                   % (two ports of one end pointing one way: the first)
        table_bytes(0, Size, IIs, TableBytes),
        Stride is (K + 2) * 8, Pad is Stride,     % (descriptor 0 is unused)
        length(Zeros, Pad), maplist(=(0), Zeros),
        findall(Bs, ( member(desc(Mask, Encs), Descs), maplist(i64_bytes, [Mask|Encs], Bss), append(Bss, Bs) ), DBss),
        append([Zeros|DBss], DescBytes),
        Spec = bonds(NCodes, TableBytes, DescBytes, NDesc) ).

end_index(in, 0).
end_index(out, 1).

% the descriptor of state S's port P/End: desc(Mask, [Enc0, ..., EncK-1, EncNull])
port_desc(M, HCs, CT, K, S, C, P, End, desc(Mask, Encs)) :-
    (   member(hc(bond_dir(P0, Pat, X, End0), true, _), HCs), copy_term(bond_dir(P0, Pat, X, End0), bond_dir(P1, Pat1, X1, End1)),
        P1 == P, End1 == End, var(X1), \+ Pat1 \= S, term_path(Pat1, X1, Path)
    ->  K1 is K - 1, numlist(0, K1, Dirs), append(Dirs, [null], Vals),
        maplist([V, CV]>>( set_path(S, Path, V, SV), ( catch(encode(CT, SV, CV0), _, fail) -> CV = CV0 ; CV = none ) ), Vals, CVs),
        last(CVs, NullCV),
        (   NullCV == none
        ->  rd_error(bond_port_not_free, port(P, End, S)-'a port field must hold null')
        ;   exclude(==(none), CVs, Good),
            foldl([CV, A0, A1]>>(A1 is A0 \/ (CV xor C)), Good, 0, Mask),
            Rest is C /\ \Mask,
            (   forall(member(CV, Good), CV /\ \Mask =:= Rest) -> true
            ;   rd_error(bond_port_not_free, port(P, End, S)-'a port field must be independent of the state''s other fields') ),
            % (a direction the field cannot hold, as when ports are only
            % orthogonal: written as null, should a fix-up ever need it)
            maplist([CV, E]>>( CV == none -> E is NullCV /\ Mask ; E is CV /\ Mask ), CVs, Encs) )
    ;   rd_error(bond_dir_not_a_projection, P/End-'bond_dir(Pair, State, Dir, End) must be a fact whose Dir is an argument of State'),
        _ = M ).

term_path(T, V, []) :- T == V, !.
term_path(T, V, [I|P]) :- compound(T), arg(I, T, A), term_path(A, V, P), !.
set_path(_, [], V, V) :- !.
set_path(T, [I|P], V, T1) :-
    T =.. [F|As], nth1(I, As, A), set_path(A, P, V, A1),
    nth1(I, As, _, Rest), nth1(I, As1, A1, Rest), T1 =.. [F|As1].

table_bytes(I, N, _, []) :- I >= N, !.
table_bytes(I, N, [J-Id|T], [B|Bs]) :- !,
    ( I =:= J -> B = Id, T1 = T ; B = 0, T1 = [J-Id|T] ),
    I1 is I + 1, table_bytes(I1, N, T1, Bs).
table_bytes(I, N, [], [0|Bs]) :- I1 is I + 1, table_bytes(I1, N, [], Bs).

i64_bytes(X, Bs) :- U is X /\ 0xFFFFFFFFFFFFFFFF, findall(B, ( between(0, 7, J), B is (U >> (8 * J)) /\ 255 ), Bs).
