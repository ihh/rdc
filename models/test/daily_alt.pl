% Two states that swap at opposite times of day: a turns into b at night and
% b turns into a by day. The rows peak twelve hours apart, so the attempt
% rate is 1 at midnight and noon and falls to its 1% minimum at 6:00 and
% 18:00, when neither rule acts.
include('../lib/daily.pl').
cell(a). cell(b).
day_length(3).
daily(dusk, [night-1.0]).
daily(dawn, [day-1.0]).
rate(none, 0).
r(a, X, b, X, R) :- time(T), daily_rate(dusk, T, R).
r(b, X, a, X, R) :- time(T), daily_rate(dawn, T, R).
