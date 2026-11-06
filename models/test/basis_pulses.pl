% Rock-paper-scissors driven by narrow pulses of two periods (4 and 30) and
% a transient that dies away: the rate's maximum is far above its mean, so
% thinning wastes most proposals. Basis mode proposes per channel in
% proportion to each time profile.
cell(r). cell(p). cell(s).
beats(r, s). beats(s, p). beats(p, r).
r(A, B, A, A, R) :- beats(A, B), time(T),
    R = 0.02 + 2.0 * max(0, 1 - 8 * acos(cos(2 * pi * T / 4)) / pi)
              + 1.5 * max(0, 8 * acos(cos(2 * pi * T / 30)) / pi - 7)
              + 3.0 * exp(-T / 2).
