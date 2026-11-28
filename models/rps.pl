% Rock-paper-scissors ecology (from the RD Prolog Lab examples).
cell(empty).
cell(S) :- living(S).
living(red). living(green). living(blue).
eats(red, green). eats(green, blue). eats(blue, red).

A + empty => A + A @ 0.35 :- living(A).          % birth
A + empty => empty + A @ 1.0 :- living(A).       % diffusion
A + B => A + A @ 1.0 :- eats(A, B).              % predation
A + B => empty + B @ 0.35 :- living(A), living(B). % crowding
A + B => empty + B @ 0.02 :- living(A).          % death (unary written as pair)

% Display.
color(empty, '#091827').
color(red,   '#ff657f').
color(green, '#72e6a2').
color(blue,  '#68adff').
init(empty, 2). init(red, 1). init(green, 1). init(blue, 1).
