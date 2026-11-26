% Key and idle indicators in site reactions (tests/test_indicators.mjs): a
% lamp lights at 5 a unit while its cell's key `l` is active and, when idle,
% at 0.5 for each lit neighbour; it goes out at 1. With `s` active it lights
% surely at each spike (every time unit).
cell(dark). cell(lit).
time_basis(tick, _, spike(1.0)).
r(dark, lit, R) :- key(l, G), idle(I), tally(lit, N), R = 5 * G + 0.5 * N * I.
r(dark, lit, R) :- key(s, G), basis(tick, B), R = inf * G * B.
r(lit, dark, 1.0).
