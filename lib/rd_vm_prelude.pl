% The list predicates of library(lists) and library(pairs), as the game's
% interpreter runs them (runtime/rd_vm.mjs; lib/rd_pattern.pl takes the
% clauses of those a script reaches). These are SWI-Prolog's own definitions
% (library/lists.pl, library/pairs.pl) with the cuts and single-sided heads
% written as if-then-else and the type checks left out, so that on the cases
% scripts use (proper lists, the modes below) they give the same answers in
% the same order. Internal helpers have names a model cannot clash with
% ($...). Where SWI-Prolog checks a type (must_be/2, single-sided heads),
% '$proper'/1 (a proper list) and '$integer'/1 do, and the interpreter leaves
% the error to Prolog.

member(El, [H|T]) :- '$member_'(T, El, H).
'$member_'(_, El, El).
'$member_'([H|T], El, _) :- '$member_'(T, El, H).

memberchk(El, L) :- once(member(El, L)).

append([], L, L).
append([H|T], L, [H|R]) :- append(T, L, R).

append(ListOfLists, List) :- '$proper'(ListOfLists), '$append_'(ListOfLists, List).
'$append_'([], []).
'$append_'([L|Ls], As) :- append(L, Ws, As), '$append_'(Ls, Ws).

select(X, [Head|Tail], Rest) :- '$select3_'(Tail, Head, X, Rest).
'$select3_'(Tail, Head, Head, Tail).
'$select3_'([Head2|Tail], Head, X, [Head|Rest]) :- '$select3_'(Tail, Head2, X, Rest).

selectchk(Elem, List, Rest) :- once(select(Elem, List, Rest0)), Rest = Rest0.

delete([], _, []).
delete([Elem|Tail], Del, Result) :-
    (   \+ Elem \= Del
    ->  delete(Tail, Del, Result)
    ;   Result = [Elem|Rest], delete(Tail, Del, Rest) ).

subtract(L, D, R) :-
    '$proper'(L),
    (   L == [] -> R = []
    ;   L = [E|T], ( memberchk(E, D) -> subtract(T, D, R) ; R = [E|R1], subtract(T, D, R1) ) ).

last([X|Xs], Last) :- '$last_'(Xs, X, Last).
'$last_'([], Last, Last).
'$last_'([X|Xs], _, Last) :- '$last_'(Xs, X, Last).

reverse(Xs, Ys) :- '$reverse'(Xs, Ys, [], Ys).
'$reverse'([], [], Ys, Ys).
'$reverse'([X|Xs], [_|Bound], Rs, Ys) :- '$reverse'(Xs, Bound, [X|Rs], Ys).

nth0(Index, List, Elem) :-
    (   integer(Index) -> Index >= 0, '$nth0_det'(Index, List, Elem)
    ;   List = [H|T], '$nth_gen'(T, Elem, H, 0, Index) ).
nth1(Index, List, Elem) :-
    (   integer(Index) -> Index0 is Index - 1, Index0 >= 0, '$nth0_det'(Index0, List, Elem)
    ;   List = [H|T], '$nth_gen'(T, Elem, H, 1, Index) ).
'$nth0_det'(N, [H|Tail], Elem) :-
    (   N =:= 0 -> Elem = H
    ;   M is N - 1, M >= 0, '$nth0_det'(M, Tail, Elem) ).
'$nth_gen'(_, Elem, Elem, Base, Base).
'$nth_gen'([H|Tail], Elem, _, N, Base) :- succ(N, M), '$nth_gen'(Tail, Elem, H, M, Base).

numlist(L, U, Ns) :- '$integer'(L), '$integer'(U), L =< U, '$numlist_'(L, U, Ns).
'$numlist_'(L, U, List) :-
    (   L == U -> List = [U]
    ;   List = [L|Ns], L2 is L + 1, '$numlist_'(L2, U, Ns) ).

sum_list(Xs, Sum) :- '$proper'(Xs), '$sum_list'(Xs, 0, Sum).
'$sum_list'(L, Sum0, Sum) :-
    (   L == [] -> Sum = Sum0
    ;   L = [X|Xs], Sum1 is Sum0 + X, '$sum_list'(Xs, Sum1, Sum) ).
sumlist(Xs, Sum) :- sum_list(Xs, Sum).

max_list(L, Max) :- '$proper'(L), L = [H|T], '$max_list'(T, H, Max).
'$max_list'(L, Max0, Max) :-
    (   L == [] -> Max = Max0
    ;   L = [H|T], Max1 is max(H, Max0), '$max_list'(T, Max1, Max) ).
min_list(L, Min) :- '$proper'(L), L = [H|T], '$min_list'(T, H, Min).
'$min_list'(L, Min0, Min) :-
    (   L == [] -> Min = Min0
    ;   L = [H|T], Min1 is min(H, Min0), '$min_list'(T, Min1, Min) ).

max_member(Max, L) :- '$proper'(L), L = [H|T], '$max_member_'(T, H, Max).
'$max_member_'(L, Max0, Max) :-
    (   L == [] -> Max = Max0
    ;   L = [H|T], ( H @=< Max0 -> '$max_member_'(T, Max0, Max) ; '$max_member_'(T, H, Max) ) ).
min_member(Min, L) :- '$proper'(L), L = [H|T], '$min_member_'(T, H, Min).
'$min_member_'(L, Min0, Min) :-
    (   L == [] -> Min = Min0
    ;   L = [H|T], ( H @>= Min0 -> '$min_member_'(T, Min0, Min) ; '$min_member_'(T, H, Min) ) ).

pairs_keys_values(Pairs, Keys, Values) :-
    (   nonvar(Pairs) -> '$pairs_keys_values_'(Pairs, Keys, Values)
    ;   nonvar(Keys) -> '$keys_values_pairs'(Keys, Values, Pairs)
    ;   '$values_keys_pairs'(Values, Keys, Pairs) ).
'$pairs_keys_values_'([], [], []).
'$pairs_keys_values_'([K-V|Pairs], [K|Keys], [V|Values]) :- '$pairs_keys_values_'(Pairs, Keys, Values).
'$keys_values_pairs'([], [], []).
'$keys_values_pairs'([K|Ks], [V|Vs], [K-V|Pairs]) :- '$keys_values_pairs'(Ks, Vs, Pairs).
'$values_keys_pairs'([], [], []).
'$values_keys_pairs'([V|Vs], [K|Ks], [K-V|Pairs]) :- '$values_keys_pairs'(Vs, Ks, Pairs).
