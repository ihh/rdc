:- module(rd_type, [ infer_cell_type/2,    % +Model, -CT
                     infer_cell_type/3,    % +Model, -CT, -Legality
                     type_legal/3,         % +Module, +State, -true|false (on the type, without enumerating)
                     legal_code/2,         % +Legality, +Code
                     alt_member_code/4,    % +CT, +Tag, ?Term, ?Code (enumerates)
                     set_has/2,            % +CodeSet, +Code (Legality's pieces)
                     type_of_set/2,        % +SortedGroundTerms, -CT
                     ct_width/2,           % +CT, -Bits
                     ct_words/2,           % +CT, -Words (64 bits each)
                     ct_count/2,           % +CT, -NumberOfValues
                     ct_maxcode/2,         % +CT, -MaxCode
                     encode/3,             % +CT, +GroundTerm, -Code
                     decode/3,             % +CT, +Code, -Term
                     type_member/3,        % +CT, ?Term, ?Code (enumerates)
                     field_value_member/3, % +FieldType, -HoleValues, -Code
                     joint_index/3,        % +Tuples, +Tuple, -Index
                     alt_holes_copy/3,     % +Alt, -Skeleton, -Fields (fresh holes, field types shared)
                     field_type_count/2,
                     field_type_maxcode/2,
                     field_type_width/2,
                     print_type/1,
                     print_type/2
                   ]).

/** <module> Finite cell types: factored tagged unions with a bit layout.

A cell type is

    ct(Width, TagWidth, Alts)
    Alts   = [alt(Skeleton, Fields, PayloadWidth), ...]
    Fields = [fld(Holes, Offset, FieldType), ...]
    FieldType = sub(CT)              % one hole, its own finite type
              | joint(Width, Tuples) % several correlated holes, dense index

Skeleton is a term whose variables are the Holes of its fields. A value of the
type is encoded as  AltIndex  in the low TagWidth bits, followed by each field's
code at TagWidth+Offset. Alternatives are pairwise disjoint (checked), so every
legal value has exactly one encoding.

Structure is discovered two ways:
  * syntactically, from cell/1 clause bodies: goals that share no variables are
    independent, so the clause's state set is a product and is never enumerated;
  * semantically, for each enumerated component: values are grouped by principal
    functor, and argument positions are split into the finest product partition.
Constant fields are folded into the skeleton and single-alternative sub-types are
inlined, so a rule pattern such as agent(T,builder,E) can be matched statically.
*/

:- use_module(rd_load).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).

clog2(N, B) :- N =< 1, !, B = 0.
clog2(N, B) :- B0 is msb(N-1), B is B0+1.

ct_width(ct(W,_,_), W).

%% ---------------------------------------------------------------------------
%% Inference from cell/1

infer_cell_type(Model, CT) :- cell_type(Model, CT, _).

%!  infer_cell_type(+Model, -CT, -Legality) is det.
%   Legality is the exact test of cell/1 on codes (legal_code/2), from the
%   type and the components of cell/1 that correlate a port with other
%   fields (see "Legality" below).
infer_cell_type(Model, CT, Legality) :-
    cell_type(Model, CT, Cons),
    legality(CT, Cons, Legality).

% (each direction's model has the cell type of the whole model: the type
% is kept for the last inputs it was made from, the module, cell/1 and the
% helper clauses, and what the layout reads)
cell_type(Model, CT, Cons) :-
    model_cclauses(Model, CCs), model_module(Model, M), model_hclauses(Model, HCs),
    ( nb_current(rd_layout, L) -> true ; L = [] ), ( nb_current(rd_layout_priority, P) -> true ; P = [] ),
    ( model_dir_rclauses(Model, _) -> DF = true ; DF = false ),
    variant_sha1(t(M, CCs, HCs, L, P, DF), Key),
    (   nb_current(rd_cell_type_memo, Key-CT0-Cons0-Inexact0)
    ->  copy_term(CT0-Cons0, CT-Cons), nb_setval(rd_legal_type, M-CT-Inexact0)
    ;   cell_type1(Model, CT, Cons),
        nb_getval(rd_legal_type, _-_-Inexact), nb_setval(rd_cell_type_memo, Key-CT-Cons-Inexact) ).
cell_type1(Model, CT, Cons) :-
    model_cclauses(Model, CCs),
    ( CCs == [] -> rd_error(no_cell_predicate, cell/1) ; true ),
    foldl(clause_alts(Model), CCs, [], AltsRev),
    reverse(AltsRev, Pairs),
    pairs_keys_values(Pairs, Alts0, Cons),
    ( Alts0 == [] -> rd_error(empty_cell_type, cell/1) ; true ),
    check_disjoint(Alts0),
    make_union(Alts0, CT0),
    layout_cell_type(Model, Cons, CT0, CT),
    % (the type, for legality tests of states with open fields: exact for
    % every alternative but those whose ports cell/1 correlates)
    model_module(Model, M), findall(I, ( nth0(I, Cons, C), C \== [] ), Inexact),
    nb_setval(rd_legal_type, M-CT-Inexact).

%!  type_legal(+M, +S, -Legal) is semidet.
%   Legal = true if some state of the type matches S (a state with open
%   fields, each open field a variable of its own), false if none does,
%   decided on the type of model module M without enumerating its states;
%   fails when the type cannot decide (no type, an alternative whose ports
%   cell/1 correlates, a variable twice).
type_legal(M, S, Legal) :-
    nb_current(rd_legal_type, M1-CT-Inexact), M1 == M,
    term_variables(S, Vs), length(Vs, NV),
    var_occurrences(S, 0, NO), NO =:= NV,
    ( type_matches(CT, S, Inexact) -> Legal = true ; Legal = false ).
% the occurrences of variables in a term (a plain walk: this runs for every
% legality test of the analysis)
var_occurrences(X, N0, N) :- var(X), !, N is N0 + 1.
var_occurrences(X, N0, N) :- atomic(X), !, N = N0.
var_occurrences(X, N0, N) :- functor(X, _, A), var_occurrences_args(1, A, X, N0, N).
var_occurrences_args(I, A, X, N0, N) :-
    (   I > A -> N = N0
    ;   arg(I, X, Y), var_occurrences(Y, N0, N1), I1 is I + 1, var_occurrences_args(I1, A, X, N1, N) ).
type_matches(_, S, _) :- var(S), !.
type_matches(ct(_, _, Alts), S, Inexact) :-
    (   atomic(S), Alts = [_, _, _, _, _, _, _, _, _|_], constant_index(Alts, S, I0) -> I0 >= 0, \+ memberchk(I0, Inexact)
    ;   functor(S, N, A), alt_with_functor_t(Alts, N, A, 0, I, Alt),
        ( memberchk(I, Inexact) -> throw(type_legal_inexact) ; true ),
        alt_holes_copy(Alt, Sk, Fs), \+ \+ ( Sk = S, maplist(field_matches, Fs) ) ), !.
field_matches(fld([H], _, sub(CT))) :- !, type_matches(CT, H, []).
field_matches(fld(Hs, _, joint(_, Ts))) :- ( ground(Hs) -> joint_index(Ts, Hs, _) ; \+ \+ memberchk(Hs, Ts) ).
alt_with_functor_t([Alt|As], N, A, I0, I, Out) :-
    Alt = alt(S, _, _),
    (   ( var(S) -> true ; functor(S, N, A) )
    ->  ( I = I0, Out = Alt ; I1 is I0 + 1, alt_with_functor_t(As, N, A, I1, I, Out) )
    ;   I1 is I0 + 1, alt_with_functor_t(As, N, A, I1, I, Out) ).

%% ---------------------------------------------------------------------------
%% Layout: where each field's bits go
%
% The kernels hold a cell in words of 64 bits (ct_words/2). make_union lays
% each alternative's fields out one after another, after the tag; a type of
% at most 64 bits keeps that layout under the default mode (packed), so its
% codes are the same as ever. Wider types, and every type under the other
% modes, are laid out again here (relayout/5):
%
%   packed   each field in the first word with room for it, in field order,
%            so that no field straddles a word boundary (a field wider than
%            a word, a nested union, starts a word of its own and is laid
%            out by the same rule inside); fewest words, fields at any bit
%   aligned  each field in a slot of 8, 16, 32 or 64 bits (its width
%            rounded up) at a multiple of the slot's size; more words, and
%            a key on a field in a word past the first is a narrow load
%
% Word 0 is the one the kernels pass in a local and the one every per-cell
% table reads (bond ports, legality, clock and direction classes, site
% classes): an alternative's ports and the fields cell/1 correlates with
% them go there first, packed under either mode, and then any field the
% layout's priority names
% (rd_layout_priority: AltIndex-FieldIndex pairs, set by rdc.pl for the
% fields those tables read); word 0 keeps bits 61..63 free in a model with
% r/6 (the direction rides there, rd_analyze dir_shift/1) and bit 63 in a
% model with bonds (a port encoding that cannot be written sets it).
%
% The mode is the global rd_layout (packed, the default, or aligned).

%!  ct_words(+CT, -Words) is det.
%   The number of 64-bit words a cell of type CT takes.
ct_words(ct(W, _, _), K) :- K is max(1, (W + 63) // 64).

layout_cell_type(Model, Cons, CT0, CT) :-
    ( nb_current(rd_layout, Mode0), Mode0 \== [] -> Mode = Mode0 ; Mode = packed ),
    CT0 = ct(W0, _, Alts),
    (   Mode == packed, W0 =< 64 -> CT = CT0
    ;   ( nb_current(rd_layout_priority, P0), P0 \== [] -> Extra = P0 ; Extra = [] ),
        ( model_dir_rclauses(Model, _) -> Cap = 61
        ; model_hclauses(Model, hclauses(HCs, _)), memberchk(hc(bond_dir(_, _, _, _), _, _), HCs) -> Cap = 63
        ; Cap = 64 ),
        length(Alts, NA), NA1 is NA - 1,
        findall(Is, ( between(0, NA1, AI), nth0(AI, Alts, Alt),
                      ( nth0(AI, Cons, C0) -> true ; C0 = [] ),
                      copy_term(Alt-C0, alt(S, Fs, _)-C),
                      port_vars(Model, S, Ports),
                      findall(FI, ( nth0(FI, Fs, fld(Hs, _, _)),
                                    ( member(AI-FI, Extra) -> true ; port_field(Ports, C, Hs) ) ), Is) ), Prios),
        relayout(Mode, CT0, Prios, Cap, CT) ).

% a field that holds a port, or that cell/1 correlates with one (Cons: the
% alternative's pc(FieldHoles, Holes, Tuples) components)
port_field(Ports, _, Hs) :- member(H, Hs), member_eq(H, Ports), !.
port_field(_, Cons, Hs) :- member(pc(FHss, _, _), Cons), member(FHs, FHss), FHs == Hs, !.

%!  relayout(+Mode, +CT0, +Prios, +Cap, -CT) is det.
%   CT0 laid out again under Mode; Prios, a list of field indices per
%   alternative, go to word 0 first; Cap, the bits of word 0 fields may use.
relayout(Mode, ct(_, TagW, Alts0), Prios, Cap, ct(W, TagW, Alts)) :-
    length(Alts0, NA), length(Prios0, NA), maplist(=([]), Prios0),
    ( Prios == [] -> Ps = Prios0 ; Ps = Prios ),
    maplist(relayout_alt(Mode, TagW, Cap), Alts0, Ps, Alts),
    foldl([alt(_, _, PW), M0, M1]>>(M1 is max(M0, PW)), Alts, 0, MaxPW),
    W is TagW + MaxPW.

relayout_alt(Mode, TagW, Cap, alt(S, Fs0, _), Prio, alt(S, Fs, PW)) :-
    length(Fs0, NF), NF1 is NF - 1,
    ( NF =:= 0 -> Order = [] ; numlist(0, NF1, All), exclude([I]>>memberchk(I, Prio), All, Rest), append(Prio, Rest, Order) ),
    foldl(place_field(Mode, Cap, Fs0, Prio), Order, [TagW]-[], _-Placed),
    % (no findall: the fields' holes are the skeleton's variables)
    ( NF =:= 0 -> Fs = [] ; numlist(0, NF1, Ix), maplist(placed_field(Fs0, Placed, TagW), Ix, Fs) ),
    foldl([_-Abs-FT, E0, E1]>>( field_type_width(FT, FW), E1 is max(E0, Abs + FW) ), Placed, TagW, End),
    PW is End - TagW.

placed_field(Fs0, Placed, TagW, I, fld(Hs, Off, FT)) :-
    nth0(I, Fs0, fld(Hs, _, _)), memberchk(I-Abs-FT, Placed), Off is Abs - TagW.

% place_field(+Mode, +Cap, +Fields, +I, +Free0-Placed0, -Free-Placed): field
% I at the first position that fits; Free is the next free bit of each word
% (absolute), Placed I-Position-FieldType (the type laid out again where its
% own layout must change). The fields word 0 must hold (Prio) are packed
% there under either mode: word 0 is in a local, where a byte boundary
% saves nothing.
place_field(Mode0, Cap, Fs, Prio, I, Free0-P0, Free-[I-Pos-FT|P0]) :-
    nth0(I, Fs, fld(_, _, FT0)),
    ( memberchk(I, Prio) -> Mode = packed ; Mode = Mode0 ),
    field_relayout(Mode, FT0, FT),
    field_type_width(FT, W),
    (   W =:= 0 -> Free0 = [F0|_], Pos = F0, Free = Free0
    ;   Mode == aligned, W =< 64 -> slot(W, R), fit(Free0, 0, Cap, R, R, Pos, Free)
    ;   W =< 64 -> fit(Free0, 0, Cap, W, 1, Pos, Free)
    ;   length(Free0, NW), Pos is NW * 64, NFull is W // 64, End is Pos + W,
        length(Full, NFull), maplist(=(full), Full),
        ( End mod 64 =:= 0 -> Last = [] ; Last = [End] ),
        append([Free0, Full, Last], Free) ).

% the slot of a field of W bits under the aligned layout
slot(W, R) :- ( W =< 8 -> R = 8 ; W =< 16 -> R = 16 ; W =< 32 -> R = 32 ; R = 64 ).

% fit(+Free, +K, +Cap, +W, +Align, -Pos, -Free1): the first word (from K)
% whose next free bit, rounded up to Align, leaves room for W bits within
% the word (word 0 within Cap bits); a new word if none does
fit([], K, _, W, _, Pos, [End]) :- !, Pos is K * 64, End is Pos + W.
fit([F|Fs], K, Cap, W, A, Pos, Free) :-
    ( K =:= 0 -> WordEnd = Cap ; WordEnd is K * 64 + 64 ),
    (   F \== full, P is (F + A - 1) // A * A, P + W =< WordEnd
    ->  Pos = P, F1 is P + W, Free = [F1|Fs]
    ;   K1 is K + 1, fit(Fs, K1, Cap, W, A, Pos, Free1), Free = [F|Free1] ).

% a nested union laid out again: always under the aligned layout (its
% fields' slots inside the field's), and under the packed one when it is
% wider than a word (it starts a word of its own)
field_relayout(Mode, sub(CT0), sub(CT)) :-
    CT0 = ct(W0, _, _),
    ( Mode == aligned ; W0 > 64 ), !,
    relayout(Mode, CT0, [], 64, CT).
field_relayout(_, FT, FT).

% Each alternative comes with the components of its clause that correlate
% a port with other fields: pc(FieldHoles, Holes, Tuples), FieldHoles the
% hole lists of the component's fields, Tuples its values of Holes.
clause_alts(Model, cc(cell(T0), B0, Line), Acc0, Acc) :-
    copy_term(T0-B0, T-B),
    conj_list(B, Goals),
    term_variables(T, TVars),
    components(Goals, Comps),
    model_module(Model, M),
    ( forall(member(V, TVars), (member(c(_,Vs), Comps), member_eq(V, Vs)))
    -> true
    ; rd_error(unconstrained_cell_variable, line(Line, T)) ),
    port_vars(Model, T, Ports),
    (   catch(comp_fields(Model, M, Line, TVars, Ports, Comps, Fields, Cons), rd(clause_empty, _), fail)
    ->  alt_from(T, Fields, Alts1),
        ( Alts1 = [_] -> Cons1 = Cons ; Cons1 = [] ),     % (spliced: no ports)
        alt_pairs(Alts1, Cons1, P1),
        reverse(P1, R1), append(R1, Acc0, Acc)
    ;   Acc = Acc0 ).

alt_pairs([], _, []).
alt_pairs([A|As], Cons, [A-Cons|Ps]) :- alt_pairs(As, Cons, Ps).

conj_list(true, []) :- !.
conj_list((A,B), L) :- !, conj_list(A, L1), conj_list(B, L2), append(L1, L2, L).
conj_list(G, [G]).

member_eq(X, [Y|T]) :- ( X == Y -> true ; member_eq(X, T) ).

% Group goals into connected components by shared variables. Each
% component keeps the clause's order of its goals: they are not all pure
% (==/2, if-then-else), so running them in another order can change their
% answers.
components(Goals, Comps) :-
    length(Goals, NG), ( NG =:= 0 -> Is = [] ; numlist(1, NG, Is) ),
    pairs_keys_values(IGs0, Is, Goals),        % (no findall: keep the variables)
    maplist([I-G, c([I-G],Vs)]>>term_variables(G,Vs), IGs0, Cs0),
    merge_comps(Cs0, Comps0),
    maplist([c(IGs,Vs), c(Gs,Vs)]>>( keysort(IGs, Sorted), pairs_values(Sorted, Gs) ), Comps0, Comps).

merge_comps([], []).
merge_comps([c(Gs,Vs)|Rest], Out) :-
    partition({Vs}/[c(_,V2)]>>(member(X,Vs), member_eq(X,V2)), Rest, Overlap, Disjoint),
    ( Overlap == [] -> Out = [c(Gs,Vs)|Out1], merge_comps(Disjoint, Out1)
    ; foldl([c(G2,V2), c(GA,VA), c(GB,VB)]>>(append(GA,G2,GB), append(VA,V2,VB0), term_variables(VB0,VB)),
            Overlap, c(Gs,Vs), Merged),
      merge_comps([Merged|Disjoint], Out) ).

% The ports of a state (bond_dir/4 facts whose pattern matches it: the
% variables of T they name). A port is always a field of its own, even where
% cell/1 correlates it with others (no base points in and out the same
% way): the bonds' fix-ups and computed copies rewrite it alone. Its
% alternative then holds some illegal combinations, which models with bonds
% check against cell/1 (rd_analyze, and at runtime against the legal codes).
port_vars(Model, T, Ports) :-
    model_hclauses(Model, hclauses(HCs, _)),
    foldl(port_var(T), HCs, [], Vs),            % (no findall: T's own variables)
    term_variables(Vs, Ports).
port_var(T, HC, Vs0, Vs) :-
    (   HC = hc(bond_dir(_, Pat, X, _), true, _), copy_term(Pat-X, P1-X1), var(X1), \+ P1 \= T,
        term_path(P1, X1, Path), path_sub(T, Path, V), var(V)
    ->  Vs = [V|Vs0]
    ;   Vs = Vs0 ).
term_path(T, V, []) :- T == V, !.
term_path(T, V, [I|P]) :- compound(T), arg(I, T, A), term_path(A, V, P), !.
path_sub(T, [], T).
path_sub(T, [I|P], S) :- compound(T), arg(I, T, A), path_sub(A, P, S).

comp_fields(Model, M, Line, TVars, Ports, Comps, Fields, Cons) :-
    foldl(comp_field(Model, M, Line, TVars, Ports), Comps, []-[], FieldsRev-ConsRev),
    reverse(FieldsRev, Fields0),
    append(Fields0, Fields),
    reverse(ConsRev, Cons).

comp_field(Model, M, Line, TVars, Ports, c(Gs, Vs), Acc-CAcc, [Fs|Acc]-CAcc1) :-
    include({TVars}/[V]>>member_eq(V, TVars), Vs, Holes),
    list_to_conj(Gs, Goal),
    ( Holes == [] ->
        Fs = [], CAcc1 = CAcc,
        ( run_bounded(Model, (M:Goal -> R = true ; R = false), cell_guard(Line)), R == true -> true
        ; throw(rd(clause_empty, Line)) )
    ; Holes = [H1], Gs = [G1], structural_type(Model, G1, H1, SCT), ct_count(SCT, SN), SN > 4096
    ->  % (a component that is one call of a predicate whose clauses are
        % products, with more values than are worth enumerating: its type
        % from the clauses, never enumerated)
        inline_or_sub(H1, SCT, Fs), CAcc1 = CAcc
    ; run_bounded(Model, findall(Holes, M:Goal, Ts0), enumerate_cell_component(Line, Holes)),
      ( member(Tup, Ts0), \+ ground(Tup) -> rd_error(nonground_cell_component, line(Line, Tup)) ; true ),
      sort(Ts0, Ts),
      ( Ts == [] -> throw(rd(clause_empty, Line)) ; true ),
      fields_from_tuples(Holes, Ts, Ports, Fs),
      % (a port split from fields cell/1 correlates it with: the
      % component's tuples are kept for the legality test)
      (   Fs = [_, _|_], member(H, Holes), member_eq(H, Ports)
      ->  field_holes(Fs, FHss), CAcc1 = [pc(FHss, Holes, Ts)|CAcc]
      ;   CAcc1 = CAcc ) ).

field_holes([], []).
field_holes([f(Hs, _)|Fs], [Hs|Hss]) :- field_holes(Fs, Hss).

%% Structural types. A component p(H) of a cell/1 clause (or of such a
%% component's clauses, recursively) whose predicate's clauses are each a
%% product of independent goals has as values the union of the clauses'
%% products: its type is made from the clauses as cell/1's is, each
%% clause's components enumerated (or made structurally in turn), so that
%% the states are never listed. The clauses' heads must be distinct in
%% their principal functors (so that the alternatives are disjoint without
%% enumerating them) and carry no cut; otherwise, or past a depth of 8,
%% the component is enumerated. The alternatives are in the order
%% type_of_set/2 gives them (by functor). Only components of more than
%% 4,096 values take this route, so a smaller one has the type its
%% enumeration gives.
structural_type(Model, G, H, CT) :-
    ( nb_current(rd_struct_depth, D0) -> true ; D0 = 0 ), D0 < 8,
    compound(G), G =.. [P, A], A == H,
    model_hclauses(Model, hclauses(HCs, _)),
    findall(hc(Hd, B, L), ( member(hc(Hd, B, L), HCs), functor(Hd, P, 1) ), Cs), Cs \== [],
    \+ ( member(hc(_, B, _), Cs), sub_term(X, B), X == ! ),
    findall(F/N, ( member(hc(Hd, _, _), Cs), arg(1, Hd, T), ( var(T) -> F = '$var', N = 0 ; functor(T, F, N) ) ), FNs),
    \+ memberchk('$var'/0, FNs), msort(FNs, S1), sort(FNs, S2), length(S1, N1), length(S2, N1),
    D1 is D0 + 1,
    setup_call_cleanup(nb_setval(rd_struct_depth, D1),
        catch(foldl([hc(Hd, B, L), A0, A1]>>( arg(1, Hd, T), clause_alts(Model, cc(cell(T), B, L), A0, A1) ), Cs, [], AltsRev), _, fail),
        nb_setval(rd_struct_depth, D0)),
    reverse(AltsRev, Pairs), pairs_keys(Pairs, Alts0), Alts0 \== [],
    map_list_to_pairs([alt(S, _, _), F/N]>>functor(S, F, N), Alts0, FAs), keysort(FAs, FAs1), pairs_values(FAs1, Alts),
    make_union(Alts, CT).

list_to_conj([G], G) :- !.
list_to_conj([G|Gs], (G,R)) :- list_to_conj(Gs, R).

%% An alternative skeleton that is a bare hole over a union is spliced into
%% its parent (the parent sees the sub-union's alternatives directly).
alt_from(T, Fields, Alts) :-
    ( var(T), Fields = [f([H], sub(ct(_,_,SubAlts)))], H == T ->
        Alts = SubAlts
    ; layout(Fields, Fields1, PW), Alts = [alt(T, Fields1, PW)] ).

layout(Fields, Out, Total) :- foldl(lay1, Fields, Out, 0, Total).
lay1(f(Hs,FT), fld(Hs,Off,FT), Off, Next) :- !, field_type_width(FT, W), Next is Off+W.
lay1(fld(Hs,_,FT), fld(Hs,Off,FT), Off, Next) :- field_type_width(FT, W), Next is Off+W.

%% ---------------------------------------------------------------------------
%% Semantic factorization of finite sets of ground terms

type_of_set(Terms, CT) :-
    map_list_to_pairs([T,K]>>(functor(T,F,A), K=F/A), Terms, Keyed0),
    keysort(Keyed0, Keyed),
    group_pairs_by_key(Keyed, Groups),
    maplist(group_alts, Groups, AltLists),
    append(AltLists, Alts),
    make_union(Alts, CT).

group_alts(_/0-[T], [alt(T, [], 0)]) :- !.
group_alts(F/A-Ts, Alts) :-
    length(Hs, A), Skel =.. [F|Hs],
    maplist([T,As]>>(T =.. [_|As]), Ts, Tuples0), sort(Tuples0, Tuples),
    fields_from_tuples(Hs, Tuples, Fs),
    alt_from(Skel, Fs, Alts).

make_union(Alts0, ct(W, TagW, Alts)) :-
    maplist(norm_alt, Alts0, Alts),
    length(Alts, N), clog2(N, TagW),
    foldl([alt(_,_,PW), M0, M1]>>(M1 is max(M0,PW)), Alts, 0, MaxPW),
    W is TagW + MaxPW.

norm_alt(alt(S,Fs,PW), alt(S,Fs,PW)).

%% fields_from_tuples(+Holes, +SortedTuples, -Fields)
%  Finest product partition of positions; constant positions are bound into
%  the skeleton; single-alternative sub-types are inlined.
fields_from_tuples(Holes, Tuples, Fields) :- fields_from_tuples(Holes, Tuples, [], Fields).
% (Forced: variables that are fields of their own whatever the tuples, the
% ports of bonds)
fields_from_tuples(Holes, Tuples, Forced, Fields) :-
    length(Holes, K), numlist(1, K, Ps0),
    partition({Holes, Forced}/[P]>>( nth1(P, Holes, H), member_eq(H, Forced) ), Ps0, Fs1, Ps),
    findall([P], member(P, Fs1), Single),
    ( Ps == [] -> Blocks0 = [] ; product_blocks(Ps, Tuples, Blocks0) ),
    append(Single, Blocks0, Blocks1), sort(Blocks1, Blocks),
    foldl(block_fields(Holes, Tuples), Blocks, [], Rev),
    reverse(Rev, Fields0), append(Fields0, Fields).

block_fields(Holes, Tuples, Block, Acc, [Fs|Acc]) :-
    project(Tuples, Block, Proj),
    maplist({Holes}/[P,H]>>nth1(P,Holes,H), Block, Hs),
    ( Block = [_] ->
        Hs = [H], maplist([[V],V]>>true, Proj, Vals),
        type_of_set(Vals, CT),
        inline_or_sub(H, CT, Fs)
    ; length(Proj, N), clog2(N, W),
      Fs = [f(Hs, joint(W, Proj))] ).

inline_or_sub(H, ct(_,_,[alt(S, SubFields, _)]), Fs) :- !,
    H = S,
    maplist([fld(Hs,_,FT), f(Hs,FT)]>>true, SubFields, Fs).
inline_or_sub(H, CT, [f([H], sub(CT))]).

project(Tuples, Block, Proj) :-
    maplist([T,P]>>maplist([I,V]>>nth1(I,T,V), Block, P), Tuples, P0),
    sort(P0, Proj).

product_blocks([], _, []) :- !.
product_blocks(Ps, Tuples, [Block|Blocks]) :-
    project(Tuples, Ps, All), length(All, N), length(Ps, K),
    MaxK is K // 2,
    (   between(1, MaxK, Size),
        ( K > 10, Size > 1 -> fail ; true ),
        sub_list(Size, Ps, S),
        subtract(Ps, S, Rest),
        project(Tuples, S, PS), project(Tuples, Rest, PR),
        length(PS, NS), length(PR, NR), NS*NR =:= N
    ->  Block = S, product_blocks(Rest, Tuples, Blocks)
    ;   Block = Ps, Blocks = [] ).

sub_list(0, _, []) :- !.
sub_list(N, [X|Xs], [X|Ys]) :- N1 is N-1, sub_list(N1, Xs, Ys).
sub_list(N, [_|Xs], Ys) :- N > 0, sub_list(N, Xs, Ys).

%% ---------------------------------------------------------------------------
%% Legality
%
% The states of an alternative are the product of its clause's components,
% each enumerated exactly. So a code is a legal state if and only if its tag
% names an alternative, the bits above that alternative's payload are 0,
% and each field holds one of its type's codes; except where a port is a
% field of its own although cell/1 correlates it with other fields
% (port_vars): there the component's fields together must hold one of its
% tuples. The test never enumerates the states. It reads pieces, bit ranges
% each with the set of codes it may hold: a field, or a correlated
% component. A piece that may hold every code of its range is left out, and
% adjacent pieces are joined (their sets multiply) while the joined range
% has at most 12 bits, so most alternatives have one piece or none.
%
% Legality = legality(TagW, Alts): Alts a term with an argument per tag
% value (2^TagW), each a(HiMask, Pieces), HiMask the bits that must be 0
% (all of them for a tag that names no alternative) and Pieces
% [p(Off, Width, Set)], Set the codes bits Off..Off+Width-1 may hold, as a
% bit set (code_set/3, set_has/2).

legality(ct(_, TagW, Alts), Cons, legality(TagW, AT)) :-
    NT is 1 << TagW, length(Alts, NA),
    findall(A, ( between(1, NT, T1), T is T1 - 1,
                 (   T < NA -> nth0(T, Alts, Alt), nth0(T, Cons, C), alt_legality(TagW, Alt, C, A)
                 ;   A = a(-1, []) ) ), As),
    AT =.. [alts|As].

alt_legality(TagW, Alt0, Cons0, a(HiMask, Pieces)) :-
    copy_term(Alt0-Cons0, alt(_, Fs, PW)-Cons),
    HiMask is \ ((1 << (TagW + PW)) - 1),
    % (no findall where the holes' identity matters: it would copy them)
    foldl([pc(FHss, _, _), A0, A1]>>append(A0, FHss, A1), Cons, [], ConsHs),
    exclude({ConsHs}/[fld(Hs, _, _)]>>member_eq(Hs, ConsHs), Fs, Free),
    findall(P, ( member(F, Free), field_piece(TagW, F, P) ), P1),
    maplist(cons_piece(TagW, Fs), Cons, P2),
    append(P1, P2, P3), msort(P3, P4),
    exclude([p(_, W, Set)]>>( length(Set, N), N =:= 1 << W ), P4, P5),
    join_pieces(P5, P6),
    maplist([p(O, W, Set), p(O, W, Bits)]>>code_set(W, Set, Bits), P6, Pieces).

% a set of codes below 2^W as words of 32 bits: bits(Word0, Word1, ...)
code_set(W, Codes, Bits) :-
    NW is max(1, (1 << W) // 32),
    msort(Codes, Sorted), words(0, NW, Sorted, Ws),
    Bits =.. [bits|Ws].
words(I, NW, _, []) :- I >= NW, !.
words(I, NW, Cs, [Wd|Ws]) :-
    Hi is (I + 1) << 5, word(Cs, Hi, 0, Wd, Rest),
    I1 is I + 1, words(I1, NW, Rest, Ws).
word([C|Cs], Hi, W0, W, Rest) :- C < Hi, !, W1 is W0 \/ (1 << (C /\ 31)), word(Cs, Hi, W1, W, Rest).
word(Cs, _, W, W, Cs).


field_piece(TagW, fld(_, Off, FT), p(Abs, W, Set)) :-
    Abs is TagW + Off, field_type_width(FT, W), field_type_count(FT, N),
    N < 1 << W,                                   % (else every code is legal)
    ( W > 16 -> rd_error(cell_field_too_wide_for_legality, field(Off, W)) ; true ),
    findall(C, field_code(FT, C), Set0), sort(Set0, Set).

field_code(sub(CT), C) :- type_member(CT, _, C).
field_code(joint(_, Ts), C) :- length(Ts, N), N1 is N - 1, between(0, N1, C).

% a correlated component: the codes of its fields' range, one per tuple
cons_piece(TagW, Fs, pc(FHss, Holes, Ts), p(Abs, W, Set)) :-
    include({FHss}/[fld(Hs, _, _)]>>member_eq(Hs, FHss), Fs, CFs),
    findall(O-E, ( member(fld(_, O, FT), CFs), field_type_width(FT, FW), E is O + FW ), OEs),
    pairs_keys_values(OEs, Os, Es), min_list(Os, O0), max_list(Es, E0),
    W is E0 - O0, Abs is TagW + O0,
    ( W > 16 -> rd_error(cell_component_too_wide_for_legality, field(O0, W)) ; true ),
    findall(C, ( member(Tup, Ts), copy_term(Holes-CFs, Tup-CFs1),
                 foldl({O0}/[fld(Hs, O, FT), A0, A1]>>( once(field_value_member(FT, Hs, FC)), A1 is A0 + (FC << (O - O0)) ), CFs1, 0, C) ),
            Set0),
    sort(Set0, Set).

join_pieces([p(O1, W1, S1), p(O2, W2, S2)|Ps], Out) :-
    O2 =:= O1 + W1, W1 + W2 =< 12, O1 // 64 =:= (O2 + W2 - 1) // 64, !,   % (within a word)
    W is W1 + W2,
    findall(C, ( member(B, S2), member(A, S1), C is A + (B << W1) ), S),
    join_pieces([p(O1, W, S)|Ps], Out).
join_pieces([P|Ps], [P|Out]) :- !, join_pieces(Ps, Out).
join_pieces([], []).

%!  legal_code(+Legality, +Code) is semidet.
%   Code is the code of a state cell/1 allows.
legal_code(legality(TagW, AT), C) :-
    T is C /\ ((1 << TagW) - 1), T1 is T + 1,
    arg(T1, AT, a(HiMask, Pieces)),
    C /\ HiMask =:= 0,
    legal_pieces(Pieces, C).
legal_pieces([], _).
legal_pieces([p(O, W, Set)|Ps], C) :-
    V is (C >> O) /\ ((1 << W) - 1), set_has(Set, V),
    legal_pieces(Ps, C).

%!  set_has(+Set, +Code) is semidet.
set_has(Set, V) :- I is (V >> 5) + 1, arg(I, Set, Wd), (Wd >> (V /\ 31)) /\ 1 =:= 1.

%% ---------------------------------------------------------------------------
%% Disjointness of alternatives (needed for an injective encoding)

check_disjoint(Alts) :-
    forall(( nth1(I, Alts, A1), nth1(J, Alts, A2), I < J ),
           disjoint_pair(A1, A2)).

disjoint_pair(A1, A2) :-
    copy_term(A1, alt(S1,_,_)), copy_term(A2, alt(S2,_,_)),
    ( \+ S1 = S2 -> true
    ; alt_count(A1, N1), alt_count(A2, N2),
      ( N1 =< N2 -> Small = A1, Big = A2 ; Small = A2, Big = A1 ),
      Limit = 200000,
      ( min(N1,N2) > Limit -> rd_error(cannot_prove_cell_clauses_disjoint, S1-S2) ; true ),
      ( alt_member(Small, T, _), alt_member(Big, T, _) -> rd_error(overlapping_cell_clauses, T)
      ; true ) ).

%% ---------------------------------------------------------------------------
%% Sizes, widths, codes

field_type_width(sub(CT), W) :- ct_width(CT, W).
field_type_width(joint(W,_), W).

% (plain recursion: a field of thousands of integers is counted for every
% draw of a random state)
ct_count(ct(_,_,Alts), N) :- alts_count(Alts, 0, N).
alts_count([], N, N).
alts_count([A|As], N0, N) :- alt_count(A, C), N1 is N0 + C, alts_count(As, N1, N).
alt_count(alt(_,Fs,_), N) :- flds_count(Fs, 1, N).
flds_count([], N, N).
flds_count([fld(_,_,FT)|Fs], N0, N) :- field_type_count(FT, C), N1 is N0 * C, flds_count(Fs, N1, N).
field_type_count(sub(CT), N) :- ct_count(CT, N).
field_type_count(joint(_,Ts), N) :- length(Ts, N).

ct_maxcode(ct(_,TagW,Alts), Max) :- alts_maxcode(Alts, TagW, 0, 0, Max).
% (plain recursion: the analysis asks for this for every key field)
alts_maxcode([], _, _, M, M).
alts_maxcode([alt(_,Fs,_)|As], TagW, I, M0, M) :-
    flds_maxcode(Fs, TagW, I, S), M1 is max(M0, S), I1 is I + 1,
    alts_maxcode(As, TagW, I1, M1, M).
flds_maxcode([], _, S, S).
flds_maxcode([fld(_,Off,FT)|Fs], TagW, S0, S) :-
    field_type_maxcode(FT, FM), S1 is S0 + (FM << (TagW+Off)),
    flds_maxcode(Fs, TagW, S1, S).
field_type_maxcode(sub(CT), M) :- ct_maxcode(CT, M).
field_type_maxcode(joint(_,Ts), M) :- length(Ts, N), M is N-1.

encode(CT, Term, Code) :-
    ( once(type_member(CT, Term, Code0)) -> Code = Code0
    ; rd_error(not_a_legal_cell, Term) ).

decode(CT, Code, Term) :- once(type_member(CT, Term, Code)).

%% type_member(+CT, ?Term, ?Code): enumerate values with their codes; if Term
%% is ground it is matched (not enumerated); if Code is bound it is decoded.
type_member(ct(_,_,Alts), Term, Code) :-
    var(Code), atomic(Term), Alts = [_, _, _, _, _, _, _, _, _|_],
    constant_index(Alts, Term, I0), !,
    I0 >= 0, Code = I0.
type_member(ct(_,TagW,Alts), Term, Code) :-
    ( integer(Code) ->
        I is Code /\ ((1 << TagW) - 1), nth0(I, Alts, Alt)
    ; nth0(I, Alts, Alt) ),
    alt_member1(Alt, TagW, Term, Code, I).

% constant_index(+Alts, +Constant, -Index): the code of a constant in a
% union of constants (a field of integers, say), -1 if it is not one, by
% a table made once per union (kept by its length and first and last
% constants, and checked); fails if the union is not all constants. A
% search of its thousands of alternatives made encoding a wide state's
% outcomes slow.
constant_index(Alts, Term, I) :-
    Alts = [alt(F, [], _)|_], atomic(F), last(Alts, alt(L, [], _)), atomic(L),
    length(Alts, N), K = N-F-L,
    ( catch(nb_getval(rd_cidx, C0), _, fail) -> true ; empty_assoc(C0) ),
    (   get_assoc(K, C0, A) -> true
    ;   (   forall(member(alt(S, Fs, _), Alts), ( Fs == [], atomic(S) ))
        ->  findall(S-J, nth0(J, Alts, alt(S, _, _)), Ps), list_to_assoc(Ps, A)
        ;   A = none ),
        put_assoc(K, C0, A, C1), nb_setval(rd_cidx, C1) ),
    A \== none,
    (   get_assoc(Term, A, I), nth0(I, Alts, alt(S1, _, _)), S1 == Term -> true
    ;   % (another union of the same length and ends: searched)
        nth0(I, Alts, alt(S2, _, _)), S2 == Term -> true
    ;   I = -1 ).

alt_member(Alt, Term, Code) :- alt_member1(Alt, 0, Term, Code, 0).

% the values of the alternative with tag Tag, with their codes
alt_member_code(ct(_, TagW, Alts), Tag, Term, Code) :-
    nth0(Tag, Alts, Alt), alt_member1(Alt, TagW, Term, Code, Tag).

alt_member1(Alt, TagW, Term, Code, I) :-
    copy_term(Alt, alt(S, Fs, _)),
    ( ground(Term) -> S = Term ; true ),
    fields_member(Fs, TagW, Code, I, Sum),
    S = Term,
    ( integer(Code) -> true ; Code = Sum ).

fields_member([], _, _, Acc, Acc).
fields_member([fld(Hs,Off,FT)|Fs], TagW, Code, Acc0, Acc) :-
    Shift is TagW + Off,
    ( integer(Code) ->
        field_type_width(FT, W), Sub is (Code >> Shift) /\ ((1 << W) - 1)
    ; true ),
    field_value_member(FT, Hs, Sub),
    Acc1 is Acc0 + (Sub << Shift),
    fields_member(Fs, TagW, Code, Acc1, Acc).

field_value_member(sub(CT), [H], Code) :- type_member(CT, H, Code).
field_value_member(joint(_,Ts), Hs, J) :-
    ( integer(J) -> nth0(J, Ts, Hs)
    ; ground(Hs) -> joint_index(Ts, Hs, J)
    ; nth0(J, Ts, Hs) ).

% an alternative's skeleton and fields with fresh holes, the field types
% shared rather than copied (encoding and decoding only read them, and
% copying a joint field's thousands of tuples for every outcome dominated
% them)
alt_holes_copy(alt(S0, Fs0, _), S, Fs) :-
    fld_holes(Fs0, Hss0), copy_term(S0-Hss0, S-Hss), fld_with(Fs0, Hss, Fs).
fld_holes([], []).
fld_holes([fld(Hs, _, _)|Fs], [Hs|Hss]) :- fld_holes(Fs, Hss).
fld_with([], [], []).
fld_with([fld(_, O, FT)|Fs], [Hs|Hss], [fld(Hs, O, FT)|Fs2]) :- fld_with(Fs, Hss, Fs2).

%!  joint_index(+Tuples, +Tuple, -Index)
%   A ground tuple's index among a joint field's tuples (fails if it is
%   not one), by a table made once per list of tuples and kept in a
%   global table by its length and first tuple; an index found there is
%   checked against the list (encoding an outcome of a field of thousands
%   of tuples would otherwise search the list)
joint_index(Ts, Hs, J) :-
    length(Ts, N),
    (   N < 64 -> once(nth0(J, Ts, Hs))
    ;   Ts = [T0|_], K = N-T0,
        ( catch(nb_getval(rd_jidx, I0), _, fail) -> true ; empty_assoc(I0) ),
        ( get_assoc(K, I0, As) -> true ; As = [] ),
        (   member(A, As), get_assoc(Hs, A, J), nth0(J, Ts, Hs) -> true
        ;   once(nth0(J, Ts, Hs)),
            \+ ( member(A, As), get_assoc(Hs, A, J) ),
            findall(T-I, nth0(I, Ts, T), Ps), list_to_assoc(Ps, A1),
            put_assoc(K, I0, [A1|As], I1), nb_setval(rd_jidx, I1) ) ).

%% ---------------------------------------------------------------------------
%% Pretty printing

print_type(CT) :- print_type(CT, 0).
print_type(ct(W,TagW,Alts), Ind) :-
    ct_count(ct(W,TagW,Alts), N),
    format('~*c~w bits (tag ~w), ~D values~n', [Ind,0' ,W,TagW,N]),
    Ind2 is Ind+2,
    forall(nth0(I, Alts, Alt), print_alt(I, Alt, Ind2)).

print_alt(I, Alt, Ind) :-
    copy_term(Alt, alt(S,Fs,PW)),
    name_holes(Fs, 0),
    format('~*c[~w] ~W  (payload ~w bits)~n', [Ind,0' ,I,S,[quoted(true),numbervars(true)],PW]),
    Ind2 is Ind+4,
    forall(member(fld(Hs,Off,FT), Fs), print_field(Hs, Off, FT, Ind2)).

name_holes([], _).
name_holes([fld(Hs,_,_)|Fs], N0) :-
    foldl([H,K0,K1]>>(H = '$VAR'(K0), K1 is K0+1), Hs, N0, N1), name_holes(Fs, N1).

print_field(Hs, Off, sub(CT), Ind) :-
    ct_width(CT, W), ct_count(CT, N), CT = ct(_,_,As), length(As, NA),
    ( NA =< 6, maplist([alt(S,[],_)]>>atomic(S), As) ->
        maplist([alt(S,_,_),S]>>true, As, Vals),
        format('~*c~W @~w:~w  one of ~w~n', [Ind,0' ,Hs,[numbervars(true)],Off,W,Vals])
    ; format('~*c~W @~w:~w  ~D values~n', [Ind,0' ,Hs,[numbervars(true)],Off,W,N]),
      Ind2 is Ind+2, print_type(CT, Ind2) ).
print_field(Hs, Off, joint(W,Ts), Ind) :-
    length(Ts, N),
    format('~*c~W @~w:~w  joint, ~D tuples~n', [Ind,0' ,Hs,[numbervars(true)],Off,W,N]).
