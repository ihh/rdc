% Decay with a rate mixing a constant, an exponential, two triangular pulses
% of different periods (4 and 30) and |sin|. No single time mode covers it;
% basis mode (--basis) splits it into channels: the clocks of the pulses
% and the exponential are inverted exactly, |sin| is thinned. A cell survives to t with
% probability exp(-k int_0^t r).
cell(a). cell(b).
r(a, X, b, X, R) :- time(T),
    R = 0.005 + 0.03 * exp(-T / 3)
              + 0.02 * max(0, 1 - 2 * acos(cos(2 * pi * T / 4)) / pi)
              + 0.015 * max(0, 2 * acos(cos(2 * pi * T / 30)) / pi - 1)
              + 0.01 * abs(sin(T)).
