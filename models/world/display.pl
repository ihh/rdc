color(c(rock, none), '#3a332d').
color(c(fractured, none), '#6b5d4f').
color(c(cave, none), '#121a24').
color(c(cave, portal(_, _)), '#ffffff').
color(c(cave, p(T, _, E, A)), rgb(R, G, B)) :-
    nth0(T, [[255,96,96],[96,220,120],[100,160,255],[250,210,80],
             [220,110,240],[80,220,220],[255,150,60],[200,200,200]], [R0,G0,B0]),
    max_energy(M), ( A == juvenile -> K0 = 0.55 ; A == elder -> K0 = 0.4 ; K0 = 0.7 ),
    K is K0 + 0.3 * E / M,
    R is round(R0 * K), G is round(G0 * K), B is round(B0 * K).
init(c(rock, none), 35).
init(c(fractured, none), 25).
init(c(cave, none), 40).
