% Derived keys at their edges (tests/test_compiler.pl): which clauses are
% keyed on a sum (lib/rd_derived.pl) and which keep their raw keys. Each
% must agree with the reference semantics on every pair.
cell(empty).
cell(u(A, B, T)) :- member(A, [0, 1, 2]), member(B, [a, b, c]), member(T, [x, y]).
bonus(a, 1). bonus(b, 2). bonus(c, -1).
partial(a, 1). partial(b, 2).                % (no value for c)

% keyed on (A + X) - (A2 + Y): a comparison of two sums
u(A, B, T) + u(A2, B2, T2) => u(A, B, T) + empty @ 1 :-
    bonus(B, X), bonus(B2, Y), S is A + X, S2 is A2 + Y, S > S2.
% raw keys: the sum is an output
u(A, B, T) + empty => u(S, B, T) + empty @ 0.5 :-
    bonus(B, X), S is A + X, S >= 0, S =< 2.
% raw keys: the lookup fails for c
u(A, B, T) + u(A2, B2, T2) => empty + u(A2, B2, T2) @ R :-
    partial(B, X), partial(B2, Y), K is X - Y + A - A2, R is exp(K / 4).
% keyed on X - Y, with T read raw by the rate as well
u(A, B, T) + u(A2, B2, T2) => u(A, B, x) + u(A2, B2, T2) @ R :-
    bonus(B, X), bonus(B2, Y), D is X - Y + A2, ( T == y -> W = 2 ; W = 1 ), R is W / (1 + exp(-D)).
