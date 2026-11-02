
% ---- display (appended by hand to the cavern models) ----
% Rock and fractured rock are earth tones; open cave is dark and tinted by its
% signal channels; people take their tribe's hue, brighter with more energy.
color(c(rock, none, _), '#4a4038').
color(c(fractured, none, _), '#7a6a58').
color(c(cave, none, S), rgb(R, G, B)) :- signal_rgb(S, R, G, B).
color(c(cave, person(T, P, E), _), rgb(R, G, B)) :-
    tribe_rgb(T, R0, G0, B0), max_energy(M),
    ( P == builder -> K is 0.55 + 0.45 * E / M ; K is 0.35 + 0.65 * E / M ),
    R is round(R0 * K), G is round(G0 * K), B is round(B0 * K).
tribe_rgb(T, R, G, B) :- N is T mod 8,
    nth0(N, [[255,96,96],[96,220,120],[100,160,255],[250,210,80],
             [220,110,240],[80,220,220],[255,150,60],[200,200,200]], [R,G,B]).
init(c(rock, none, S), 30) :- zero_signal(S).
init(c(fractured, none, S), 10) :- zero_signal(S).
init(c(cave, none, S), 55) :- zero_signal(S).
init(c(cave, person(T, farmer, 6), S), 1) :- tribe(T), zero_signal(S).
init(c(cave, person(T, builder, 6), S), 1) :- tribe(T), zero_signal(S).
