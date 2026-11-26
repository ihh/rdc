% Game helpers in plain Prolog (included by models that use them).
%
% keypress(Cursor, Name, Dir): apply the model's command(Name, Dir, A, B, C, D) at
% the cursor: its cell A and the neighbour B in direction Dir become C and D
% (the first answer; nothing is written if nothing changes). move(Cursor) in
% the command's proof moves the cursor to the other cell, as in a reaction.
% Fails if the command has no answer for the two cells.
keypress(Cu, Name, D) :-
    locate(Cu, X, Y), offset(D, d(DX, DY)), X2 is X + DX, Y2 is Y + DY,
    read(X, Y, A), read(X2, Y2, B),
    '$cells'(X, Y, X2, Y2),
    once(command(Name, D, A, B, C, E)),
    ( C == A, E == B -> true ; write(X, Y, C), write(X2, Y2, E) ).
