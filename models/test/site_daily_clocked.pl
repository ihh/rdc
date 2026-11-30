% The daily site reaction of site_daily.pl in a model with declared clocks
% (tests/test_clock.mjs), so on the clocked kernel. a declares no clock and
% decays as it does there: still a at time t with probability
% exp(-F(t)), F(t) = 0.2 t + (1 / pi) sin(pi t / 5). w waits a second
% (gamma shape 1000) and is then armed, its hazard the same daily rate:
% still w with probability exp(-(F(t) - F(1))) for t > 1.
cell(a). cell(b). cell(w).
time_basis(day, T, sinusoidal(T, 10, 0)).
clock(w, 1000, 1.0).
a => b @ R :- basis(day, G), R = 0.4 * G.
w => b @ R :- basis(day, G), R = 0.4 * G.
color(a, '#ffffff'). color(b, '#44aa44'). color(w, '#aa4444').
