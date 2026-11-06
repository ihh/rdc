% With the daily basis included, T may reach a rate only through daily_rate/3.
include('../lib/daily.pl').
cell(a). cell(b).
day_length(4).
daily(decay, 0.2, 0, 0.2).
rate(none, 0).
r(a, X, b, X, R) :- time(T), R = 0.1 * (1 + cos(T)).
