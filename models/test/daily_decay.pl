% Day/night decay through the daily basis: an a cell decays at
% 0.05 + 0.4 night(t) per bond, with a day of 4 time units, so the surviving
% fraction is exp(-k (0.25 t + 0.4 sin(w t) / (2 w))), w = 2 pi / 4.
include('../lib/daily.pl').
cell(a). cell(b).
day_length(4).
daily(decay, [always-0.05, night-0.4]).
rate(none, 0).
r(a, X, b, X, R) :- time(T), daily_rate(decay, T, R).
