color(c(rock, none, none, none), '#3a332d').
color(c(fertile, none, none, none), '#4a5a2d').
color(c(wall, none, none, none), '#c9b48a').
color(c(cave, none, plant(_, S), _), rgb(R, G, B)) :- R is 20 + 8*S, G is 50 + 35*S, B is 30 + 6*S.
color(c(cave, none, none, scent(T, L)), rgb(R, G, B)) :-
    tribe_rgb(T, R0, G0, B0), K is 0.06 * L, R is round(18 + R0*K), G is round(26 + G0*K), B is round(36 + B0*K).
color(c(cave, none, none, none), '#121a24').
color(c(cave, portal(_, _), _, _), '#ffffff').
color(c(cave, p(T, Pr, E, A, _), _, _), rgb(R, G, B)) :-
    tribe_rgb(T, R0, G0, B0),
    max_energy(M), ( A == juvenile -> K0 = 0.55 ; A == elder -> K0 = 0.4 ; K0 = 0.7 ),
    ( Pr == farmer -> K1 = 0.1 ; K1 = 0.0 ),
    K is min(1.0, K0 + K1 + 0.2 * E / M),
    R is round(R0 * K), G is round(G0 * K), B is round(B0 * K).
tribe_rgb(T, R, G, B) :-
    nth0(T, [[255,96,96],[96,220,120],[100,160,255],[250,210,80],
             [220,110,240],[80,220,220],[255,150,60],[200,200,200]], [R,G,B]).
init(c(rock, none, none, none), 45).
init(c(fertile, none, none, none), 15).
init(c(cave, none, none, none), 40).
