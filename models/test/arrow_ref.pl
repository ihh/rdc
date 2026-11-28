% The model of arrow.pl written with r forms (tests/test_compiler.pl).
cell(empty). cell(s(H)) :- direction(H). cell(wall).
r(s(H), empty, empty, s(H), R, D) :- ( D == H -> R = 3.0 ; R = 0.1 ).
r(s(H), s(H2), R) :- ( is_next_dir(H, H2) ; is_next_dir(H2, H) ), R = 0.05.
r(wall, wall, 0.0).
init(empty, 70). init(s(H), W) :- direction(H), W is 30 / 4.
