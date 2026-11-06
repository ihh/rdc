% Time-dependent rates through a small fixed basis.
%
% A model includes this file and defines
%   day_length(D).                     time units per day
%   daily(Key, [Basis-Weight, ...]).   weights >= 0
%   rate(Key, R).                      constant rates, for keys with no daily/2 profile
% and writes a time-dependent rate in a reaction body as
%   r(A, B, C, D, R) :- ..., time(T), daily_rate(Key, T, R).
%
% Design decisions:
% 1. Time reaches a rate only through daily_rate/3. time_via/1 makes the
%    compiler reject any other use of T.
% 2. Every basis function lies in [0, 1] and every weight is >= 0, so a rate
%    is never negative and is bounded by the sum of its weights. The kernel
%    thins against that bound, so the share of attempts wasted on a rate is
%    1 - (its mean / the sum of its weights).
% 3. The rate is the weighted sum exactly as written, so the expression in
%    model.json reads like the profile.

time_via(daily_rate/3).

daily_rate(K, T, R) :- daily(K, Ws), weighted(Ws, T, R).
daily_rate(K, _, R) :- rate(K, R), \+ has_daily(K).
has_daily(K) :- daily(K, _).

weighted([], _, 0).
weighted([B-W|Ws], T, W * F + R) :- basis(B, T, F), weighted(Ws, T, R).

% The basis. t = 0 is midnight; H is the hour angle. sun.pl adds one more
% function, sun, for models that include it.
basis(always, _, 1).
basis(night, T, (1 + cos(H)) / 2) :- hour_angle(T, H).     % peaks at midnight
basis(day, T, (1 - cos(H)) / 2) :- hour_angle(T, H).       % peaks at noon
basis(morning, T, (1 + sin(H)) / 2) :- hour_angle(T, H).   % peaks at 6:00
basis(evening, T, (1 - sin(H)) / 2) :- hour_angle(T, H).   % peaks at 18:00

hour_angle(T, 2 * pi * T / D) :- day_length(D).
