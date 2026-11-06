% Daily rates: nonnegative mixtures of a constant and four triangular pulses.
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
% 2. The basis is 1 and four triangular pulses that peak at midnight, 6:00,
%    noon and 18:00 and fall to zero at the neighbouring peaks. Each lies in
%    [0, 1], and the four add up to 1 at every hour. Nonnegative weights give
%    exactly the nonnegative rates that are straight lines between those
%    hours, and each weighted term is itself a rate: a rule is a sum of
%    Poisson channels whose time dependence is one shared function.
% 3. Rates are continuous; their slope changes four times a day. Between
%    corners every rate is linear in t, so the integrated rate is quadratic
%    and the next attempt time is one square root away. The compiler
%    recognizes this form, stores each rule's value and slope per quarter
%    day, and draws exact attempt times (see spec/rdc-spec.tex,
%    piecewise-linear mode).
% 4. The pulses are written with acos(cos(X)), which is X folded into
%    [0, pi]: the angle from midnight, 0 at midnight and pi at noon, linear
%    in t between the two.

time_via(daily_rate/3).

daily_rate(K, T, R) :- daily(K, Ws), weighted(Ws, T, R).
daily_rate(K, _, R) :- rate(K, R), \+ has_daily(K).
has_daily(K) :- daily(K, _).

weighted([], _, 0).
weighted([B-W|Ws], T, W * F + R) :- basis(B, T, F), weighted(Ws, T, R).

% t = 0 is midnight. F runs from 0 at the reference hour to 1 twelve hours later.
basis(always, _, 1).
basis(night, T, max(0, 1 - 2 * F)) :- folded(T, 0, F).        % peaks at midnight
basis(day, T, max(0, 2 * F - 1)) :- folded(T, 0, F).          % peaks at noon
basis(morning, T, max(0, 1 - 2 * F)) :- folded(T, 6, F).      % peaks at 6:00
basis(evening, T, max(0, 2 * F - 1)) :- folded(T, 6, F).      % peaks at 18:00

folded(T, Hour, acos(cos(2 * pi * (T / D - Hour / 24))) / pi) :- day_length(D).
