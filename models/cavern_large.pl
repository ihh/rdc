% Larger cavern: 8 tribes, 32 energy levels, three 8-level signal channels.
tribe(T) :- between(0, 7, T).
max_energy(31).
lvl(X) :- between(0, 7, X).
sig(s(A,B,C)) :- lvl(A), lvl(B), lvl(C).
% Tribe T marks the channel T mod 3 (several tribes share a channel).
full_signal(T, S) :- K is T mod 3, mark_channel(K, S).
mark_channel(0, s(7,0,0)). mark_channel(1, s(0,7,0)). mark_channel(2, s(0,0,7)).
diffuse(s(A1,B,C), s(A2,D,E), s(A3,B,C), s(A4,D,E)) :- A1 > A2, A3 is A1-1, A4 is A2+1.
diffuse(s(A,B1,C), s(D,B2,E), s(A,B3,C), s(D,B4,E)) :- B1 > B2, B3 is B1-1, B4 is B2+1.
diffuse(s(A,B,C1), s(D,E,C2), s(A,B,C3), s(D,E,C4)) :- C1 > C2, C3 is C1-1, C4 is C2+1.
rate(erode, 0.01). rate(crack, 0.001). rate(move, 0.5). rate(forage, 0.2).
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
