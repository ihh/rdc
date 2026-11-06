% Day/night decay through the daily basis: an a cell decays at
% 0.05 + 0.4 night(t) per bond, with a day of 4 time units: 0.45 at midnight,
% falling linearly to 0.05 at 6:00 (t = 1), 0.05 until 18:00 (t = 3), rising
% back by midnight. The surviving fraction is exp(-k int_0^t rate).
include('../lib/daily.pl').
cell(a). cell(b).
day_length(4).
daily(decay, [always-0.05, night-0.4]).
rate(none, 0).
r(a, X, b, X, R) :- time(T), daily_rate(decay, T, R).
