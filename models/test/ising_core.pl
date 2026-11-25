% The Ising ferromagnet under Glauber dynamics, included by ising.pl and
% ising_hot.pl, which set beta(B), the inverse temperature: a spin flips at
% rate 1 / (1 + exp(beta dE)), dE = 2 s h, where the field h is the number of
% up neighbours minus the number down (tally/2 counts the up ones). The
% critical point is ln(1 + sqrt 2) / 2 = 0.4407 on the square lattice.
cell(up). cell(down).
r(up, down, R) :- tally(up, U), num_dirs(K), beta(B), H is 2 * U - K, R is 1 / (1 + exp(2 * B * H)).
r(down, up, R) :- tally(up, U), num_dirs(K), beta(B), H is 2 * U - K, R is 1 / (1 + exp(-2 * B * H)).
color(up, '#f2c14e'). color(down, '#203040').
init(up, 1). init(down, 1).
