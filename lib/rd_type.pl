:- module(rd_type, [ infer_cell_type/2,    % +Model, -CT
                     type_of_set/2,        % +SortedGroundTerms, -CT
                     ct_width/2,           % +CT, -Bits
                     ct_count/2,           % +CT, -NumberOfValues
                     ct_maxcode/2,         % +CT, -MaxCode
                     encode/3,             % +CT, +GroundTerm, -Code
                     decode/3,             % +CT, +Code, -Term
                     type_member/3,        % +CT, ?Term, ?Code (enumerates)
                     field_value_member/3, % +FieldType, -HoleValues, -Code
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

infer_cell_type(Model, CT) :-
    model_cclauses(Model, CCs),
    ( CCs == [] -> rd_error(no_cell_predicate, cell/1) ; true ),
    foldl(clause_alts(Model), CCs, [], AltsRev),
    reverse(AltsRev, Alts0),
    ( Alts0 == [] -> rd_error(empty_cell_type, cell/1) ; true ),
    check_disjoint(Alts0),
    make_union(Alts0, CT).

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
    (   catch(comp_fields(Model, M, Line, TVars, Ports, Comps, Fields), rd(clause_empty, _), fail)
    ->  alt_from(T, Fields, Alts1),
        reverse(Alts1, R1), append(R1, Acc0, Acc)
    ;   Acc = Acc0 ).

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

comp_fields(Model, M, Line, TVars, Ports, Comps, Fields) :-
    foldl(comp_field(Model, M, Line, TVars, Ports), Comps, [], FieldsRev),
    reverse(FieldsRev, Fields0),
    append(Fields0, Fields).

comp_field(Model, M, Line, TVars, Ports, c(Gs, Vs), Acc, [Fs|Acc]) :-
    include({TVars}/[V]>>member_eq(V, TVars), Vs, Holes),
    list_to_conj(Gs, Goal),
    ( Holes == [] ->
        Fs = [],
        ( run_bounded(Model, (M:Goal -> R = true ; R = false), cell_guard(Line)), R == true -> true
        ; throw(rd(clause_empty, Line)) )
    ; run_bounded(Model, findall(Holes, M:Goal, Ts0), enumerate_cell_component(Line, Holes)),
      ( member(Tup, Ts0), \+ ground(Tup) -> rd_error(nonground_cell_component, line(Line, Tup)) ; true ),
      sort(Ts0, Ts),
      ( Ts == [] -> throw(rd(clause_empty, Line)) ; true ),
      fields_from_tuples(Holes, Ts, Ports, Fs) ).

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

ct_count(ct(_,_,Alts), N) :- foldl([A,N0,N1]>>(alt_count(A,C), N1 is N0+C), Alts, 0, N).
alt_count(alt(_,Fs,_), N) :- foldl([fld(_,_,FT),N0,N1]>>(field_type_count(FT,C), N1 is N0*C), Fs, 1, N).
field_type_count(sub(CT), N) :- ct_count(CT, N).
field_type_count(joint(_,Ts), N) :- length(Ts, N).

ct_maxcode(ct(_,TagW,Alts), Max) :-
    foldl([alt(_,Fs,_), I-M0, I1-M1]>>(
              foldl([fld(_,Off,FT),S0,S1]>>(field_type_maxcode(FT,FM), S1 is S0 + (FM << (TagW+Off))), Fs, I, S),
              M1 is max(M0,S), I1 is I+1),
          Alts, 0-0, _-Max).
field_type_maxcode(sub(CT), M) :- ct_maxcode(CT, M).
field_type_maxcode(joint(_,Ts), M) :- length(Ts, N), M is N-1.

encode(CT, Term, Code) :-
    ( once(type_member(CT, Term, Code0)) -> Code = Code0
    ; rd_error(not_a_legal_cell, Term) ).

decode(CT, Code, Term) :- once(type_member(CT, Term, Code)).

%% type_member(+CT, ?Term, ?Code): enumerate values with their codes; if Term
%% is ground it is matched (not enumerated); if Code is bound it is decoded.
type_member(ct(_,TagW,Alts), Term, Code) :-
    ( integer(Code) ->
        I is Code /\ ((1 << TagW) - 1), nth0(I, Alts, Alt)
    ; nth0(I, Alts, Alt) ),
    alt_member1(Alt, TagW, Term, Code, I).

alt_member(Alt, Term, Code) :- alt_member1(Alt, 0, Term, Code, 0).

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
    ; ground(Hs) -> once(nth0(J, Ts, Hs))
    ; nth0(J, Ts, Hs) ).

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
