% Excitable medium with near-regular cell clocks. Every cell ticks with
% gamma-distributed gaps of shape 12 (coefficient of variation 0.29) and mean
% 0.125, and a tick shows the first transition of the Markov chain since the
% last (rd_clock): a firing cell with four resting neighbours (total rate 5)
% excites one or stops on about 45% of its ticks. A neighbour that is
% excited restarts its clock, so a wave front advances in step. Change the
% 12 to 1 for less regular ticks, or delete the clock for the Markov chain,
% and compare.
cell(rest). cell(fire). cell(ref(K)) :- between(1, 4, K).
clock(_, 12, 0.125).
r(fire, rest, fire, fire, 1.0).              % excite a resting neighbour
r(fire, X, ref(4), X, 0.25).                 % stop firing
r(ref(K), X, ref(K1), X, 0.5) :- K > 1, K1 is K - 1.   % recover
r(ref(1), X, rest, X, 0.5).
r(rest, X, fire, X, 0.0004).                 % rare spontaneous firing
color(rest, '#0d1b2a'). color(fire, '#ffd166').
color(ref(K), C) :- nth1(K, ['#2a9d8f', '#24766c', '#1d5a54', '#163e3b'], C).
init(rest, 98). init(fire, 2).
