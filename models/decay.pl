% Calibration model: every a decays to b at hazard 0.3 per oriented bond, so a
% site with degree k decays at total hazard 0.3k and the a-fraction at time t
% is exp(-0.3 k t).
cell(a). cell(b).
a + X => b + X @ 0.3.
color(a, '#e7a967'). color(b, '#253648').
init(a, 1).
