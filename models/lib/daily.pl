% Daily rates: nonnegative mixtures of a constant and four triangular pulses.
%
% A model includes this file and defines
%   day_length(D).                      time units per day
%   daily(Key, [Basis-Weight, ...]).    weights >= 0
%   rate(Key, R).                       constant rates, for keys with no daily/2 profile
% and writes a time-dependent rate in a reaction body as
%   r(A, B, C, D, R) :- ..., daily_rate(Key, R).
%
% Design decisions:
% 1. The four pulses are declared as time basis functions (time_basis/3).
%    A rate reaches them only through basis/2, which stands for the
%    function's value at the reaction's time; the compiler checks that each
%    rate is a constant plus time-free multiples of basis values, so the
%    time dependence is known exactly, not inferred.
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
% 4. Each pulse is written as periodic(T, D, Knots): its values at knots
%    placed at fractions of a day of length D, linear in between and
%    repeating every day, so the compiler reads it as a piecewise-linear
%    function directly.

daily_rate(K, R) :- daily(K, Ws), weighted(Ws, R).
daily_rate(K, R) :- rate(K, R), \+ has_daily(K).
has_daily(K) :- daily(K, _).

weighted([], 0).
weighted([B-W|Ws], W * F + R) :- pulse(B, F), weighted(Ws, R).

pulse(always, 1).
pulse(B, F) :- B \== always, basis(B, F).

% t = 0 is midnight; knots are fractions of the day (0.25 is 6:00).
time_basis(night, T, periodic(T, D, [0-1, 0.25-0, 0.75-0])) :- day_length(D).    % peaks at midnight
time_basis(day, T, periodic(T, D, [0.25-0, 0.5-1, 0.75-0])) :- day_length(D).    % peaks at noon
time_basis(morning, T, periodic(T, D, [0-0, 0.25-1, 0.5-0])) :- day_length(D).   % peaks at 6:00
time_basis(evening, T, periodic(T, D, [0-0, 0.5-0, 0.75-1])) :- day_length(D).   % peaks at 18:00
