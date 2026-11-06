% Daily rates: a constant plus one sine and one cosine of the time of day.
%
% A model includes this file and defines
%   day_length(D).            time units per day
%   daily(Key, A, S, C).      Key's rate is A + S sin(H) + C cos(H), H = 2 pi t / D
%   rate(Key, R).             constant rates, for keys with no daily/4 profile
% and writes a time-dependent rate in a reaction body as
%   r(A, B, C, D, R) :- ..., time(T), daily_rate(Key, T, R).
%
% Design decisions:
% 1. Time reaches a rate only through daily_rate/3. time_via/1 makes the
%    compiler reject any other use of T.
% 2. Every rate is a vector (A, S, C) on one basis: 1, sin H, cos H. The
%    compiler recognizes this form, stores the vectors in its tables, and the
%    kernel scores a rule as A + S sin H + C cos H with sin H and cos H kept
%    current by one rotation per attempt. Rules are selected exactly as for
%    constant rates, with no rejection step.
% 3. A rate must stay nonnegative over the day: A >= sqrt(S^2 + C^2). The
%    compiler checks this and bounds the rate by A + sqrt(S^2 + C^2).
%
% t = 0 is midnight, so with amplitude W:
%   peaks at midnight   daily(K, W, 0, W)      (night)
%   peaks at noon       daily(K, W, 0, -W)     (day)
%   peaks at 6:00       daily(K, W, W, 0)      (morning)
%   peaks at 18:00      daily(K, W, -W, 0)     (evening)

time_via(daily_rate/3).

daily_rate(K, T, A + S * sin(2 * pi * T / D) + C * cos(2 * pi * T / D)) :-
    daily(K, A, S, C), day_length(D).
daily_rate(K, _, R) :- rate(K, R), \+ has_daily(K).
has_daily(K) :- daily(K, _, _, _).
