% Time-dependent decay: an a cell decays at 0.3 (1 + sin t) per bond, so the
% surviving fraction is exp(-0.3 k (t + 1 - cos t)).
cell(a). cell(b).
r(a, X, b, X, 0.3 * (1 + sin(T))) :- time(T).
