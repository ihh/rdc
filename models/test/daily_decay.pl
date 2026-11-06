% Day/night decay through the daily basis: an a cell decays at
% 0.25 + 0.2 cos(w t) per bond (0.45 at midnight, 0.05 at noon), with a day of
% 4 time units, w = 2 pi / 4, so the surviving fraction is
% exp(-k (0.25 t + 0.2 sin(w t) / w)).
include('../lib/daily.pl').
cell(a). cell(b).
day_length(4).
daily(decay, 0.25, 0, 0.2).
rate(none, 0).
r(a, X, b, X, R) :- time(T), daily_rate(decay, T, R).
