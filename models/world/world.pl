% The cavern world: autonomous geology, temporary immigration through
% portals, plants and food, and demography. Modules are spliced in with
% include/1.
%
% State: c(Geology, Occupant, Plant). Occupants and plants live only in cave.
%   Geology  rock | fertile | cave
%   Occupant none | p(Tribe, Profession, Energy, Age, Cargo) | portal(Tribe, K)
%   Plant    none | plant(Distance, Stock)
include('parameters.pl').
include('geology.pl').
include('portals.pl').
include('plants.pl').
include('demography.pl').
include('display.pl').

cell(c(G, none, none)) :- solid(G).
cell(c(cave, O, P)) :- occupant(O), flora(P).

solid(rock). solid(fertile).
occupant(none).
occupant(p(T, Pr, E, A, C)) :- tribe(T), prof(Pr), energy(E), age(A), cargo(C).
occupant(portal(T, K)) :- tribe(T), portal_life(L), between(1, L, K).
flora(none).
flora(plant(D, S)) :- max_spread(MD), between(0, MD, D), max_stock(MS), between(0, MS, S).

tribe(T) :- tribes(N), N1 is N - 1, between(0, N1, T).
prof(forager). prof(farmer). prof(builder).
energy(E) :- max_energy(M), between(0, M, E).
age(juvenile). age(adult). age(elder).
cargo(C) :- max_cargo(M), between(0, M, C).
