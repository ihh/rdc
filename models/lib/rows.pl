% Drawing a board from rows of characters in a begin/0 clause (included by
% models that use it).
%
% draw_rows(Rows): Rows is a list of atoms, one per row from the top; each
% character's state is the model's legend(Char, State), written at column X,
% row Y (both from 0). Characters without a legend are left alone.
draw_rows(Rows) :-
    forall(( nth0(Y, Rows, Row), sub_atom(Row, X, 1, _, Ch) ),
           ( legend(Ch, S) -> write(X, Y, S) ; true )).

% find_in_rows(Rows, Ch, X, Y): where character Ch is.
find_in_rows(Rows, Ch, X, Y) :- nth0(Y, Rows, Row), sub_atom(Row, X, 1, _, Ch).
