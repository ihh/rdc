% Calibration with explicit exponential clocks: must match decay.pl exactly
% in distribution (shape 1 clocks are the Markov model).
cell(a). cell(b).
clock(_, 1).
r(a, X, b, X, 0.3).
