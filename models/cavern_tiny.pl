% Tiny cavern: small enough for exhaustive reference checking.
tribe(0). tribe(1).
max_energy(9).
sig(s(X)) :- between(0, 2, X).
full_signal(_, s(2)).
diffuse(s(X1), s(X2), s(Y1), s(Y2)) :- X1 > X2, Y1 is X1 - 1, Y2 is X2 + 1.
rate(erode, 0.01). rate(crack, 0.001). rate(move, 0.2). rate(forage, 0.5).
rate(birth, 0.05). rate(starve, 0.1). rate(mark, 0.3). rate(diffuse, 0.4).
% ---- shared rules (appended to the domain facts by make; see Makefile) ----
% Legal states. Occupied cells must be open cave: two disjoint clauses.
cell(c(G, none, S)) :- geo(G), sig(S).
cell(c(cave, P, S)) :- person(P), sig(S).

person(person(T, Pr, E)) :- tribe(T), prof(Pr), energy(E).
energy(E) :- max_energy(M), between(0, M, E).

geo(rock). geo(fractured). geo(cave).
prof(farmer). prof(builder).

% Geology reads only geology. Occupant and signals are carried through.
r(c(fractured, none, S1), c(cave, O, S2), c(cave, none, S1), c(cave, O, S2), Rate) :-
    rate(erode, Rate).
r(c(rock, none, S1), c(cave, O, S2), c(fractured, none, S1), c(cave, O, S2), Rate) :-
    rate(crack, Rate).

% Movement into empty cave costs one unit of energy. Tribe and profession are
% never inspected, so they are copied, not tabulated.
r(c(cave, person(T,P,E), S1), c(cave, none, S2),
  c(cave, none, S1), c(cave, person(T,P,E1), S2), Rate) :-
    E >= 1, E1 is E - 1, rate(move, Rate).

% Foraging: a person on cave gains energy; builders forage half as well.
r(c(cave, person(T,P,E), S), B, c(cave, person(T,P,E1), S), B, Rate) :-
    max_energy(M), E < M, E1 is E + 1,
    rate(forage, R0), ( P == builder -> Rate is R0 / 2 ; Rate = R0 ).

% Birth into an adjacent empty cave, child inherits tribe and profession.
r(c(cave, person(T,P,E), S1), c(cave, none, S2),
  c(cave, person(T,P,E1), S1), c(cave, person(T,P,4), S2), Rate) :-
    E >= 8, E1 is E - 4, rate(birth, Rate).

% Starvation.
r(c(cave, person(_,_,0), S), B, c(cave, none, S), B, Rate) :- rate(starve, Rate).

% Signals: a person marks its cell with its tribe's signal at full strength.
r(c(cave, person(T,P,E), _), B, c(cave, person(T,P,E), S), B, Rate) :-
    full_signal(T, S), rate(mark, Rate).

% Signal diffusion down the gradient, independently for every channel.
r(c(G1,O1,S1), c(G2,O2,S2), c(G1,O1,S1n), c(G2,O2,S2n), Rate) :-
    diffuse(S1, S2, S1n, S2n), rate(diffuse, Rate).
signal_rgb(s(X), R, G, B) :- R is 18 + 10*X, G is 26 + 18*X, B is 38 + 26*X.
zero_signal(s(0)).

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
