:- module(rd_keyed, [ keyed_table/5,      % +Model, +CT, +Clauses, :Eval, -Json
                      keyed_value/3,      % +Json, +Code, -Value (fails for none)
                      keyed_states/4,     % +Model, +CT, +Clauses, -States (one legal state per class)
                      keyed_states/5      % +Model, +CT, +Clauses, +Kind, -States (of the alternatives with functor Kind)
                    ]).

/** <module> Per-state tables keyed by class.

A table of a value per state (the game's view/2, sight/2, tool_for/2, the
states that read a key) is tabulated over classes of states rather than
over every state, as site reactions are (lib/rd_site.pl). The class of a
state is its top-level alternative and the values of the fields some
clause for that alternative reads: a field its pattern tests, or one whose
variable the clause's body or other arguments use. The other fields are
left open, so a model with many states keeps small tables, and a value
never depends on an open field.

Clauses: kc(Pattern, Reads) for each clause, Pattern its state argument and
Reads a term holding everything else the clause reads (its body and other
arguments). Eval: call(Eval, State, Value) for a class's State (open fields
unbound); no answer means no value (null).

Json: _{ tag_width, alts: [[AI, Base, [[Offset, Width, Radix, Stride]]]],
values }: a code's alternative AI (its low tag_width bits), if listed, gives
its class Base + sum of ((code >> Offset) mod 2^Width) Stride (no value if a
component reaches its Radix), and values its value (null for none). A
component [Offset, Width, Radix, Stride, Map] reads its digit through Map,
the class of each code of the field (-1 for a code no legal state has).

Classes of a field's values. A clause that reads a field of more than 3
codes is run once with its fields symbolic (lib/rd_lower.pl, sym_paths/4).
Every place the field occurs in its paths (guards, registers, outputs) lies
in some largest subexpression that reads no other field and no register:
two values that give every such subexpression the same value give the
clause the same answers, whatever the other fields hold. So the field's
classes are the distinct tuples of those values, over every clause that
reads it (a field a clause reads that the interpreter declines is read
whole). The bag of six slots whose pips count its objects (a sum of
one-slot lookups) has two classes per slot, not 16.
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_analyze).
:- use_module(rd_dir).
:- use_module(rd_site, [holes_decode/7]).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).

:- meta_predicate keyed_table(+, +, +, 2, -).

keyed_table(Model, CT, Cls, Eval, _{ tag_width: TagW, alts: AltsJ, values: Values }) :-
    CT = ct(_, TagW, _), TM is (1 << TagW) - 1,
    keyed_cls(Model, CT, Cls, CAs),
    model_module(Model, M),
    findall(V, ( member(ca(AI, Comps, _, Size), CAs), S1 is Size - 1,
                 findall(O-W, member(k(_, O, W, _, _), Comps), OWs),
                 foldl([O-W, K0, K1]>>(K1 is K0 \/ (((1 << W) - 1) << O)), OWs, TM, Known),
                 between(0, S1, Key), keyed_word(Comps, Key, 0, A0), A is A0 \/ AI,
                 (   holes_decode(CT, A, Known, 0, S, [], _), legal_state(M, S), call(Eval, S, V0)
                 ->  ( ground(V0) -> V = V0 ; rd_error(state_value_not_ground, S-V0) )
                 ;   V = null ) ), Values),
    findall([AI, B, CJ], ( member(ca(AI, Comps, B, _), CAs),
                           findall(J, ( member(k(K, O, W, Rx, St), Comps),
                                        ( K = cls(_, Map) -> J = [O, W, Rx, St, Map] ; J = [O, W, Rx, St] ) ), CJ) ), AltsJ).

% a class key's code: each component's digit at its offset, through a
% class component's representatives
keyed_word([], _, A, A).
keyed_word([k(K, O, _, R, St)|T], Key, A0, A) :-
    V0 is (Key // St) mod R,
    ( K = cls(Reps, _) -> nth0(V0, Reps, V) ; V = V0 ),
    A1 is A0 \/ (V << O), keyed_word(T, Key, A1, A).

% The classes: ca(AI, Comps, Base, Size) for each alternative some clause
% can match
% (a field's classes are found only for a table of more than 65,536
% classes by the fields read whole, and only in its alternatives of more
% than 4,096)
% (Kind: F/A, the alternatives of that functor only, or unbound for all)
keyed_cls(Model, CT, Cls, CAs) :- keyed_cls(Model, CT, Cls, _, CAs).
keyed_cls(Model, CT, Cls, Kind, CAs) :-
    keyed_cls(none, CT, Cls, Kind, CAs0, N0),
    (   ( N0 =< 1 << 16, \+ getenv('RDC_CLASS_MAPS', _) ; getenv('RDC_NO_CLASS_MAPS', _) ) -> CAs = CAs0, N = N0
    ;   findall(AI, ( member(ca(AI, _, _, Sz), CAs0), ( Sz > 4096 ; getenv('RDC_CLASS_MAPS', _) ) ), Big),
        keyed_cls(sig(Model, Big), CT, Cls, Kind, CAs, N) ),
    ( N =< 1 << 20 -> true ; rd_error(state_table_over_budget, N) ).
keyed_classes(CT, Cls, CAs, N) :- keyed_cls(none, CT, Cls, _, CAs, N).
% (and their number, unchecked: a character's keys count them to choose
% which fields to class by)
keyed_cls(Model, CT, Cls, Kind, CAs, N) :-
    CT = ct(_, TagW, Alts), length(Alts, NA), NA1 is NA - 1,
    TM is (1 << TagW) - 1, NotTM is \TM,
    findall(AI-R, ( member(kc(P0, Rd0), Cls), copy_term(P0-Rd0, P-Rd),
                    rd_analyze:match(P, CT, 0, a, Tests, Recs),
                    rd_analyze:combine_tests(Tests, a, MA, VA),
                    between(0, NA1, AI), ( MA /\ TM =:= 0 -> true ; VA /\ TM =:= AI ),
                    ( var(Kind) -> true ; nth0(AI, Alts, alt(Sk, _, _)), ( var(Sk) -> true ; Kind = KF/KA, functor(Sk, KF, KA) ) ),
                    term_variables(Rd, RVs),
                    include({Recs, RVs}/[Rc0]>>rec_read(Rc0, Recs, RVs), Recs, Read),
                    ( Model = sig(Mo, Big), memberchk(AI, Big) -> field_signatures(Mo, Read, Rd, Sigs) ; Sigs = [] ),
                    (   member(Rc, Read),
                        rd_analyze:key_comp(Rc, kc(_, O, W, Rx, _)),
                        ( Rc = whole(_, _, O, FCT), memberchk(O-Sig, Sigs) -> R = r(O, W, cm(Rx, Sig-FCT)) ; R = r(O, W, kc(Rx)) )
                    ;   M1 is MA /\ NotTM, rd_dir:mask_runs(M1, Runs), member(O-W, Runs), R = r(O, W, test)
                    ;   R = none ) ), Ps),
    findall(AI-Rs, ( between(0, NA1, AI), memberchk(AI-_, Ps),
                     findall(R, ( member(AI-R, Ps), R \== none ), Rs0), sort(Rs0, Rs) ), Ranges),
    foldl([AI-Rs, B0-As0, B1-[ca(AI, Comps, B0, Size)|As0]]>>(
              class_comps(CT, AI, Rs, Comps),
              foldl([k(_,_,_,Rx,_), P0, P1]>>(P1 is P0 * Rx), Comps, 1, Size),
              B1 is B0 + Size ),
          Ranges, 0-[], N-CAs0),
    reverse(CAs0, CAs).

% One legal state of each class; with Kind (F/A), of the alternatives
% whose skeleton has functor F/A only (a character's states: the classes
% of the other alternatives cost as much again for each character)
keyed_states(Model, CT, Cls, States) :- keyed_states(Model, CT, Cls, _, States).
keyed_states(Model, CT, Cls, Kind, States) :-
    CT = ct(_, TagW, _), TM is (1 << TagW) - 1,
    keyed_cls(Model, CT, Cls, Kind, CAs), model_module(Model, M),
    findall(S, ( member(ca(AI, Comps, _, Size), CAs),
                 S1 is Size - 1,
                 findall(O-W, member(k(_, O, W, _, _), Comps), OWs),
                 foldl([O-W, K0, K1]>>(K1 is K0 \/ (((1 << W) - 1) << O)), OWs, TM, Known),
                 between(0, S1, Key), keyed_word(Comps, Key, 0, A0), A is A0 \/ AI,
                 holes_decode(CT, A, Known, 0, S, [], Hs), once(complete(M, Hs, S)) ), States).
% the open fields filled in the type's order (not cell/1's, whose answers
% are tabled and come in an order that differs between Prolog versions),
% the first legal state
complete(M, Hs, S) :- maplist([h(Vs, _, FT)]>>field_value_member(FT, Vs, _), Hs), legal_state(M, S).

% a field the clause reads: one its pattern gives a value (in part), names
% twice, or whose variable the rest of the clause uses
rec_read(whole(V, _, _, _), Recs, RVs) :- !,
    ( nonvar(V) -> true ; rd_analyze:member_eq(V, RVs) -> true ; var_twice(V, Recs) ).
rec_read(joint(Hs, _, _, _, _), Recs, RVs) :-
    (   \+ rd_analyze:is_set_of_vars(Hs) -> true
    ;   member(V, Hs), ( rd_analyze:member_eq(V, RVs) ; var_twice(V, Recs) ) ), !.
var_twice(V, Recs) :-
    findall(x, ( member(R, Recs), rd_analyze:rec_vars(R, Vs), member(X, Vs), X == V ), [_, _|_]).

% The components of an alternative's classes: a field every clause that
% reads it reads through its signature (cm/2) is a class component (its
% classes the distinct tuples of the clauses' signatures over its legal
% codes, each with its first code as representative); the other ranges
% are coalesced as before
class_comps(CT, AI, Rs, Comps) :-
    findall(O-W, member(r(O, W, cm(_, _)), Rs), OWs0), sort(OWs0, OWs),
    include({Rs}/[O-W]>>( \+ ( member(r(O1, W1, K), Rs), O1 < O + W, O < O1 + W1,
                              \+ ( O1 == O, W1 == W, K = cm(_, _) ) ) ), OWs, ClsOWs),
    findall(O-W-k(cls(Reps, Map), O, W, NC, _),
            ( member(O-W, ClsOWs), findall(Sig, member(r(O, W, cm(_, Sig-_)), Rs), SigLs),
              once(member(r(O, W, cm(_, _-FCT)), Rs)), alone_at(CT, AI, O),
              field_classes(FCT, W, SigLs, Reps, Map, NC) ), CCs),
    pairs_values(CCs, ClsComps), pairs_keys(CCs, Done),
    findall(r(O, W, K1), ( member(r(O, W, K), Rs), \+ memberchk(O-W, Done),
                           ( K = cm(Rx, _) -> K1 = kc(Rx) ; K1 = K ) ), Rest),
    ( Rest == [] -> Plain = [] ; rd_dir:coalesce_ranges(Rest, Plain) ),
    append(Plain, ClsComps, Comps0),
    rd_dir:kstrides(Comps0, 1, Comps).

% a field's classes: codes with the same signature in every clause share
% one (codes no legal state has: -1)
field_classes(FCT, W, SigLs, Reps, Map, NC) :-
    N is 1 << W, N1 is N - 1,
    findall(C, type_member(FCT, _, C), Legal0), sort(Legal0, Legal),
    findall(C-Key, ( member(C, Legal), maplist({C}/[Sig, X]>>nth0(C, Sig, X), SigLs, Key) ), CKs),
    findall(Key, member(_-Key, CKs), Keys0), list_to_set(Keys0, Keys),
    findall(Rp, ( member(Key, Keys), once(member(Rp-Key, CKs)) ), Reps),
    length(Keys, NC),
    numlist(0, N1, Cs),
    maplist({CKs, Keys}/[C, I]>>( memberchk(C-Key, CKs) -> once(nth0(I, Keys, Key)) ; I = -1 ), Cs, Map).

% (a field whose bits no other state of the alternative uses for anything
% else: a field of the alternative, or of a nested union of one
% alternative; in a nested union of several, another alternative's
% states hold other fields there, which a class of this field's values
% would merge)
alone_at(ct(_, TagW, Alts), AI, O) :- nth0(AI, Alts, alt(_, Fs, _)), alone_in(Fs, TagW, O).
alone_in(Fs, Base, O) :-
    member(fld(_, FO, sub(FCT)), Fs), Abs is Base + FO,
    (   Abs =:= O -> true
    ;   FCT = ct(_, TW, [alt(_, Fs2, _)]), alone_in(Fs2, Abs + TW, O) ), !.

% A clause's signatures: for each field it reads of more than 16 codes,
% Off-[the tuple of its largest field-only subexpressions' values, per code]
field_signatures(none, _, _, []) :- !.
field_signatures(Model, Read, Rd, Sigs) :-
    (   Rd = _-Body, callable(Body),
        include([whole(_, a, _, FCT)]>>( ct_maxcode(FCT, Mx), Mx >= 3, Mx < 65536 ), Read, Big), Big \== [],
        catch(rd_lower:sym_paths(Model, Read, Rd, Paths-Leaves), _, fail),
        \+ ( sub_term(U, Paths), compound(U), U = u(_, _, _) )     % (a union read whole reads every field in it)
    ->  findall(O-Sig, ( member(whole(_, a, O, FCT), Big), ct_maxcode(FCT, Mx),
                         field_signature(Paths, Leaves, O, Mx, Sig) ), Sigs)
    ;   Sigs = [] ).
field_signature(Paths, Leaves, O, Mx, Sig) :-
    findall(T, ( member(P, Paths), only_field_terms(P, O, T) ), Ts0), sort(Ts0, Ts),
    numlist(0, Mx, Cs),
    catch(maplist({Ts, Leaves, O}/[C, Vs]>>maplist({Leaves, O, C}/[T, V]>>sig_ev(T, Leaves, [f(a, O, C)], V), Ts, Vs), Cs, Sig), _, fail).
% (a term the evaluator does not take, a guard or an output, valued
% argument by argument; a symbolic value by its expression)
sig_ev(T, L, A, V) :-
    (   atomic(T) -> V = T
    ;   T = '$sym'(X), ( X = e(E, _) ; X = s(E, _) ; X = f(E, _, _) ) -> sig_ev(E, L, A, V)
    ;   catch(rd_lower:ev(T, L, A, [], V0), ev(_), fail) -> V = V0
    ;   T = field(_, _, _, _) -> throw(sig(field))
    ;   T =.. [F|As], maplist({L, A}/[X, Y]>>sig_ev(X, L, A, Y), As, Vs), V =.. [F|Vs] ).
% the largest subterms of T that read the field at O and nothing else
% that varies (no other field, no register)
only_field_terms(T, O, X) :-
    compound(T), reads_field(T, O),
    (   \+ ( sub_term(Y, T), compound(Y), ( Y = field(_, O1, _, _), O1 \== O ; Y = rr(_, _) ; Y = ind(_) ) ),
        \+ ( sub_term(Y, T), compound(Y), Y = field(b, _, _, _) )
    ->  X = T
    ;   T =.. [_|As], member(A, As), only_field_terms(A, O, X) ).
reads_field(T, O) :- sub_term(Y, T), compound(Y), Y = field(a, O, _, _), !.

% A code's value in a keyed table (Code an integer or its decimal string)
keyed_value(T, Code0, V) :-
    ( string(Code0) -> number_string(Code, Code0) ; atom(Code0) -> atom_number(Code0, Code) ; Code = Code0 ),
    AI is Code /\ ((1 << T.tag_width) - 1),
    member([AI, Base, Cs], T.alts), !,
    foldl([C, K0, K1]>>( C = [O, W, R, St|Mp], X0 is (Code >> O) /\ ((1 << W) - 1),
                         ( Mp = [Map] -> nth0(X0, Map, X), X >= 0 ; X = X0 ), X < R, K1 is K0 + X * St ), Cs, Base, K),
    nth0(K, T.values, V), V \== null.
