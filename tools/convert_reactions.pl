% Rewrites a model file's r/3, r/5 and r/6 clauses in the reaction syntax,
% in place, keeping everything else (comments, layout, other clauses) as it
% was. Each argument and the body are copied from the source text:
%
%   r(A, C, R) :- Body.               A => C @ R :- Body.
%   r(A, B, C, D, R) :- Body.         A + B => C + D @ R :- Body.
%   r(A, B, C, D, R, Dir) :- Body.    A + B => C + D @ R :- dir(Dir), Body.
%   r(A, B, C, D, R, _) :- Body.      A + B => C + D @ R :- Body.  (dir(_) implicit)
%
% An argument or body that would group differently next to the new
% operators is put in parentheses, and carry's neighbour: is spelled
% neighbor:.
%
%   swipl tools/convert_reactions.pl -- FILE...
:- initialization(main, main).

main :- current_prolog_flag(argv, Files), maplist(convert_file, Files).

convert_file(File) :-
    read_file_to_string(File, Src, [encoding(utf8)]),
    setup_call_cleanup(open_string(Src, In), clauses(In, Src, Edits), close(In)),
    (   Edits == [] -> true
    ;   apply_edits(Src, Edits, New),
        setup_call_cleanup(open(File, write, Out, [encoding(utf8)]), write(Out, New), close(Out)),
        length(Edits, N), format(user_error, "~w: ~d reactions~n", [File, N]) ).

clauses(In, Src, Edits) :-
    read_term(In, T, [subterm_positions(P), syntax_errors(error)]),
    (   T == end_of_file -> Edits = []
    ;   ( edit(T, P, Src, E) -> Edits = [E|Rest] ; Edits = Rest ),
        clauses(In, Src, Rest) ).

% edit(+Clause, +Pos, +Src, -edit(From, To, Text)): the clause's text
% replaced, up to (not including) its final full stop
edit(T, P, Src, edit(F, To, New)) :-
    (   T = (H :- B), P = term_position(F, To, _, _, [HP, BP]) -> true
    ;   H = T, B = true, BP = none, P = term_position(F, To, _, _, _), HP = P ),
    compound(H), compound_name_arity(H, r, N), memberchk(N, [3, 5, 6]),
    HP = term_position(_, _, _, _, ArgPs),
    H =.. [r|Args],
    maplist(arg_text(Src), Args, ArgPs, Ts0),
    rate_slot(N, Args, ArgPs, Src, Ts0, Ts),
    body_text(Src, B, BP, Bt),
    reaction_text(N, Ts, Bt, New).

% the rate's text, in parentheses if it would group differently under @ (550)
rate_slot(N, Args, ArgPs, Src, Ts0, Ts) :-
    ( N == 3 -> I = 3 ; I = 5 ),
    nth1(I, Args, R), nth1(I, ArgPs, RP), pos_text(Src, RP, RT0),
    ( loose(R, 550) -> format(string(RT), "(~w)", [RT0]) ; RT = RT0 ),
    nth1(I, Ts0, _, Rest), nth1(I, Ts, RT, Rest).

apply_edits(Src, Edits, New) :-
    sort(1, @>=, Edits, Desc),
    foldl([edit(F, T, X), S0, S1]>>( sub_string(S0, 0, F, _, Pre), sub_string(S0, T, _, 0, Post),
                                     atomics_to_string([Pre, X, Post], S1) ), Desc, Src, New).

% an argument's text, in parentheses if its principal operator binds as
% loosely as + (500) or more
arg_text(Src, A, P, T) :-
    pos_text(Src, P, T0),
    ( loose(A, 500) -> format(string(T), "(~w)", [T0]) ; T = T0 ).

loose(X, Max) :-
    compound(X), compound_name_arity(X, F, Ar),
    (   Ar == 2 -> current_op(Pr, Ty, F), memberchk(Ty, [xfx, xfy, yfx])
    ;   Ar == 1 -> current_op(Pr, Ty, F), memberchk(Ty, [fy, fx]) ),
    Pr >= Max.

pos_text(Src, P, T) :- arg(1, P, F), arg(2, P, To), Len is To - F, sub_string(Src, F, Len, _, T).

body_text(_, true, none, none) :- !.
body_text(Src, B, P, b(B, T)) :- pos_text(Src, P, T0), re_replace("neighbour:"/g, "neighbor:", T0, T).

reaction_text(3, [A, C, R], Bt, New) :- !,
    format(string(Head), "~w => ~w @ ~w", [A, C, R]), finish(Head, none, Bt, New).
reaction_text(5, [A, B, C, D, R], Bt, New) :- !,
    format(string(Head), "~w + ~w => ~w + ~w @ ~w", [A, B, C, D, R]), finish(Head, none, Bt, New).
reaction_text(6, [A, B, C, D, R, Dir0], Bt, New) :-
    format(string(Head), "~w + ~w => ~w + ~w @ ~w", [A, B, C, D, R]),
    ( Dir0 == "_" -> Dir = none ; Dir = Dir0 ),       % (an anonymous direction is the implicit dir(_))
    finish(Head, Dir, Bt, New).

finish(Head, none, none, Head) :- !.
finish(Head, none, b(_, T), New) :- !, format(string(New), "~w :- ~w", [Head, T]).
finish(Head, Dir, none, New) :- !, format(string(New), "~w :- dir(~w)", [Head, Dir]).
finish(Head, Dir, b(B, T), New) :-
    (   loose(B, 1001) -> format(string(New), "~w :- dir(~w), (~w)", [Head, Dir, T])
    ;   format(string(New), "~w :- dir(~w), ~w", [Head, Dir, T]) ).
