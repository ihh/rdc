% Two states that swap at opposite times of day: a turns into b at night and
% b turns into a by day. The rows peak twelve hours apart, so the best daily
% attempt-rate bound is the constant 1 (tests the constant-envelope clock).
include('../lib/daily.pl').
cell(a). cell(b).
day_length(3).
daily(dusk, [night-1.0]).
daily(dawn, [day-1.0]).
rate(none, 0).
r(a, X, b, X, R) :- time(T), daily_rate(dusk, T, R).
r(b, X, a, X, R) :- time(T), daily_rate(dawn, T, R).
