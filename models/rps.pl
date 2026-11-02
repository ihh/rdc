% Rock-paper-scissors ecology (from the RD Prolog Lab examples).
cell(empty).
cell(S) :- living(S).
living(red). living(green). living(blue).
eats(red, green). eats(green, blue). eats(blue, red).

r(A, empty, A, A, 0.35) :- living(A).          % birth
r(A, empty, empty, A, 1.0) :- living(A).       % diffusion
r(A, B, A, A, 1.0) :- eats(A, B).              % predation
r(A, B, empty, B, 0.35) :- living(A), living(B). % crowding
r(A, B, empty, B, 0.02) :- living(A).          % death (unary written as pair)
