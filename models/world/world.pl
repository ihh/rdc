% The cavern world, phase C: autonomous geology, temporary immigration through
% portals, and demography. Modules are spliced in with include/1.
%
% State: c(Geology, Occupant). Occupants live only in open cave.
%   Geology  rock | fractured | cave
%   Occupant none | p(Tribe, Profession, Energy, Age) | portal(Tribe, K)
include('parameters.pl').
include('geology.pl').
include('portals.pl').
include('demography.pl').
include('display.pl').

cell(c(G, none)) :- geo(G).
cell(c(cave, P)) :- person(P).
cell(c(cave, portal(T, K))) :- tribe(T), portal_life(L), between(1, L, K).

geo(rock). geo(fractured). geo(cave).
person(p(T, Pr, E, A)) :- tribe(T), prof(Pr), energy(E), age(A).
tribe(T) :- tribes(N), N1 is N - 1, between(0, N1, T).
prof(forager). prof(farmer). prof(builder).
energy(E) :- max_energy(M), between(0, M, E).
age(juvenile). age(adult). age(elder).
