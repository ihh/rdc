% The reaction syntax (tests/test_compiler.pl): a pair reaction with dir, a
% site reaction whose rate is given by rate/1 in the body, and one with @.
% It compiles to the same tables as arrow_ref.pl, written with r forms.
cell(empty). cell(s(H)) :- direction(H). cell(wall).
s(H) + empty => empty + s(H) @ R :- dir(D), ( D == H -> R = 3.0 ; R = 0.1 ).
s(H) => s(H2) :- ( is_next_dir(H, H2) ; is_next_dir(H2, H) ), rate(0.05).
wall => wall @ 0.0.
init(empty, 70). init(s(H), W) :- direction(H), W is 30 / 4.
