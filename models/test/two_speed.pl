% Kernel switching (tests/test_kernels.mjs): x turns into y slowly and y into z
% fast, per oriented bond. Starting from half x and half y, the uniformized
% kernel is cheaper while y is common (cells M / sum M_s is about 2), and the
% clocked kernel once y has gone (the ratio rises to 1,000). With k = 4,
% a = 0.2 and b = 200 per cell:
%   x(t) = e^(-a t) / 2
%   y(t) = e^(-b t) / 2 + a / (2 (b - a)) (e^(-a t) - e^(-b t)).
cell(x). cell(y). cell(z).
r(x, X, y, X, 0.05).
r(y, X, z, X, 50.0).
init(x, 1). init(y, 1).
