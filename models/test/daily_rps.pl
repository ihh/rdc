% Rock-paper-scissors with daily rates: invasion peaks at noon, movement at
% midnight. Every cell is active, for kernel benchmarks (tests/bench_time.mjs).
include('../lib/daily.pl').
cell(r). cell(p). cell(s).
day_length(10).
daily(invade, 0.6, 0, -0.5).
daily(swap, 0.3, 0, 0.3).
rate(none, 0).
beats(r, s). beats(s, p). beats(p, r).
r(X, Y, X, X, R) :- beats(X, Y), time(T), daily_rate(invade, T, R).
r(X, Y, Y, X, R) :- cell(X), cell(Y), X \== Y, time(T), daily_rate(swap, T, R).
