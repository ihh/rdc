% Asynchronous and synchronous at once (tests/test_tally.mjs): an a turns b at
% 0.1 at any time, and at each spike (once a time unit) with probability
% 1 - exp(-0.5); after t (between spikes n and n + 1) a cell is still a with
% probability exp(-0.1 t - 0.5 n).
cell(a). cell(b).
time_basis(pulse, _, spike(1)).
r(a, b, R) :- basis(pulse, G), R = 0.1 + 0.5 * G.
