% A site reaction whose rate follows the day (tests/test_clock.mjs): a turns
% b at 0.4 G(t), G a smooth daily pulse of period 10 (time_basis/3). The
% kernels store the bound 0.4 and thin each chosen outcome by G(t), so a
% cell is still a at time t with probability
% exp(-0.2 t - (1 / pi) sin(pi t / 5)).
cell(a). cell(b).
time_basis(day, T, sinusoidal(T, 10, 0)).
a => b @ R :- basis(day, G), R = 0.4 * G.
color(a, '#ffffff'). color(b, '#44aa44').
