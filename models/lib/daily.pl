% Daily rates: nonnegative mixtures of a constant and four raised cosines.
%
% A model includes this file and defines
%   day_length(D).                      time units per day
%   daily(Key, [Basis-Weight, ...]).    weights >= 0
%   rate(Key, R).                       constant rates, for keys with no daily/2 profile
% and writes a time-dependent rate in a reaction body as
%   r(A, B, C, D, R) :- ..., time(T), daily_rate(Key, T, R).
%
% Design decisions:
% 1. Time reaches a rate only through daily_rate/3. time_via/1 makes the
%    compiler reject any other use of T.
% 2. The basis is 1 and four raised cosines that peak at midnight, 6:00, noon
%    and 18:00. Each lies in [0, 1], so nonnegative weights give a rate that is
%    never negative, and each weighted term is itself a rate: a rule is a sum
%    of Poisson channels whose time dependence is one shared function.
% 3. Every rate is then A + S sin H + C cos H at one frequency (H = 2 pi t / D),
%    which the compiler recognizes. It stores (A, S, C) per rule, scores rules
%    at the current time, and draws exact attempt times from a daily attempt
%    rate (see spec/rdc-spec.tex, harmonic mode).

time_via(daily_rate/3).

daily_rate(K, T, R) :- daily(K, Ws), weighted(Ws, T, R).
daily_rate(K, _, R) :- rate(K, R), \+ has_daily(K).
has_daily(K) :- daily(K, _).

weighted([], _, 0).
weighted([B-W|Ws], T, W * F + R) :- basis(B, T, F), weighted(Ws, T, R).

% t = 0 is midnight; H is the hour angle.
basis(always, _, 1).
basis(night, T, (1 + cos(H)) / 2) :- hour_angle(T, H).     % peaks at midnight
basis(morning, T, (1 + sin(H)) / 2) :- hour_angle(T, H).   % peaks at 6:00
basis(day, T, (1 - cos(H)) / 2) :- hour_angle(T, H).       % peaks at noon
basis(evening, T, (1 - sin(H)) / 2) :- hour_angle(T, H).   % peaks at 18:00

hour_angle(T, 2 * pi * T / D) :- day_length(D).
