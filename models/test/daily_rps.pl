% Rock-paper-scissors with daily rates: invasion peaks at noon, movement at
% midnight. Every cell is active, for kernel benchmarks (tests/bench_time.mjs).
include('../lib/daily.pl').
cell(r). cell(p). cell(s).
day_length(10).
daily(invade, [always-0.1, day-1.0]).        % 0.1, rising to 1.1 at noon
daily(swap, [night-0.6]).                    % 0.6 at midnight, 0 from 6:00 to 18:00
rate(none, 0).
beats(r, s). beats(s, p). beats(p, r).
r(X, Y, X, X, R) :- beats(X, Y), time(T), daily_rate(invade, T, R).
r(X, Y, Y, X, R) :- cell(X), cell(Y), X \== Y, time(T), daily_rate(swap, T, R).
