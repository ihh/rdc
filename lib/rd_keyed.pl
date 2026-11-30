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
component reaches its Radix), and values its value (null for none).
*/

:- use_module(rd_load).
:- use_module(rd_type).
:- use_module(rd_analyze).
:- use_module(rd_dir).
:- use_module(rd_site, [holes_decode/7]).
:- use_module(library(lists)).
:- use_module(library(apply)).

:- meta_predicate keyed_table(+, +, +, 2, -).

keyed_table(Model, CT, Cls, Eval, _{ tag_width: TagW, alts: AltsJ, values: Values }) :-
    CT = ct(_, TagW, _), TM is (1 << TagW) - 1,
    keyed_classes(CT, Cls, CAs),
    model_module(Model, M),
    findall(V, ( member(ca(AI, Comps, _, Size), CAs), S1 is Size - 1,
                 findall(O-W, member(k(_, O, W, _, _), Comps), OWs),
                 foldl([O-W, K0, K1]>>(K1 is K0 \/ (((1 << W) - 1) << O)), OWs, TM, Known),
                 between(0, S1, Key), rd_dir:key_word(Comps, Key, 0, A0), A is A0 \/ AI,
                 (   holes_decode(CT, A, Known, 0, S, [], _), legal_state(M, S), call(Eval, S, V0)
                 ->  ( ground(V0) -> V = V0 ; rd_error(state_value_not_ground, S-V0) )
                 ;   V = null ) ), Values),
    findall([AI, B, CJ], ( member(ca(AI, Comps, B, _), CAs),
                           findall([O, W, Rx, St], member(k(_, O, W, Rx, St), Comps), CJ) ), AltsJ).

% The classes: ca(AI, Comps, Base, Size) for each alternative some clause
% can match
keyed_classes(CT, Cls, CAs) :-
    keyed_classes(CT, Cls, CAs, N),
    ( N =< 1 << 20 -> true ; rd_error(state_table_over_budget, N) ).
% (and their number, unchecked: a character's keys count them to choose
% which fields to class by)
keyed_classes(CT, Cls, CAs, N) :-
    CT = ct(_, TagW, Alts), length(Alts, NA), NA1 is NA - 1,
    TM is (1 << TagW) - 1, NotTM is \TM,
    findall(AI-R, ( member(kc(P0, Rd0), Cls), copy_term(P0-Rd0, P-Rd),
                    rd_analyze:match(P, CT, 0, a, Tests, Recs),
                    rd_analyze:combine_tests(Tests, a, MA, VA),
                    between(0, NA1, AI), ( MA /\ TM =:= 0 -> true ; VA /\ TM =:= AI ),
                    term_variables(Rd, RVs),
                    (   member(Rc, Recs), rec_read(Rc, Recs, RVs),
                        rd_analyze:key_comp(Rc, kc(_, O, W, Rx, _)), R = r(O, W, kc(Rx))
                    ;   M1 is MA /\ NotTM, rd_dir:mask_runs(M1, Runs), member(O-W, Runs), R = r(O, W, test)
                    ;   R = none ) ), Ps),
    findall(AI-Rs, ( between(0, NA1, AI), memberchk(AI-_, Ps),
                     findall(R, ( member(AI-R, Ps), R \== none ), Rs0), sort(Rs0, Rs) ), Ranges),
    foldl([AI-Rs, B0-As0, B1-[ca(AI, Comps, B0, Size)|As0]]>>(
              rd_dir:coalesce_ranges(Rs, Comps),
              foldl([k(_,_,_,Rx,_), P0, P1]>>(P1 is P0 * Rx), Comps, 1, Size),
              B1 is B0 + Size ),
          Ranges, 0-[], N-CAs0),
    reverse(CAs0, CAs).

% One legal state of each class; with Kind (F/A), of the alternatives
% whose skeleton has functor F/A only (a character's states: the classes
% of the other alternatives cost as much again for each character)
keyed_states(Model, CT, Cls, States) :- keyed_states(Model, CT, Cls, _, States).
keyed_states(Model, CT, Cls, Kind, States) :-
    CT = ct(_, TagW, Alts), TM is (1 << TagW) - 1,
    keyed_classes(CT, Cls, CAs), model_module(Model, M),
    findall(S, ( member(ca(AI, Comps, _, Size), CAs),
                 ( var(Kind) -> true ; nth0(AI, Alts, alt(Sk, _, _)), ( var(Sk) -> true ; Kind = KF/KA, functor(Sk, KF, KA) ) ),
                 S1 is Size - 1,
                 findall(O-W, member(k(_, O, W, _, _), Comps), OWs),
                 foldl([O-W, K0, K1]>>(K1 is K0 \/ (((1 << W) - 1) << O)), OWs, TM, Known),
                 between(0, S1, Key), rd_dir:key_word(Comps, Key, 0, A0), A is A0 \/ AI,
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

% A code's value in a keyed table (Code an integer or its decimal string)
keyed_value(T, Code0, V) :-
    ( string(Code0) -> number_string(Code, Code0) ; atom(Code0) -> atom_number(Code0, Code) ; Code = Code0 ),
    AI is Code /\ ((1 << T.tag_width) - 1),
    member([AI, Base, Cs], T.alts), !,
    foldl([[O, W, R, St], K0, K1]>>( X is (Code >> O) /\ ((1 << W) - 1), X < R, K1 is K0 + X * St ), Cs, Base, K),
    nth0(K, T.values, V), V \== null.
