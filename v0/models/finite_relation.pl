% A finite nondeterministic relation: each row contributes one reaction channel.
rate(copy, 0.1).
output(red, red).
output(red, blue).
output(blue, red).
r(cell(A),cell(B),cell(C),cell(B),copy) :- output(A,C).
