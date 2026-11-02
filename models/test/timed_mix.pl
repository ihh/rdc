% Mixed constant and time-dependent channels, with copies and keys, for the
% differential test at several times.
cell(s(K, L)) :- between(0, 2, K), member(L, [p, q]).
r(s(K, L), s(K2, L2), s(K2, L), s(K, L2), R) :- time(T), K =\= K2, R = 0.2 * exp(-T) + 0.1 * K.
r(s(K, L), B, s(K1, L), B, 0.4 * min(1, T / 5)) :- time(T), K < 2, K1 is K + 1.
r(s(K, p), B, s(K, q), B, 0.25).
r(s(K, q), B, s(K, p), B, abs(cos(T)) / (1 + K)) :- time(T).
