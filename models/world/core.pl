% The cavern world's modules and state space. world.pl and its variants
% include this after their parameters.
%
% State: c(Geology, Occupant, Plant, Scent). Occupants, plants and scent live
% only in cave.
%   Geology  rock | fertile | cave
%   Occupant none | p(Tribe, Profession, Energy, Age, Cargo) | portal(Tribe, K) | wall
%   Plant    none | plant(Distance, Stock)
%   Scent    none | scent(Tribe, Level)
include('geology.pl').
include('portals.pl').
include('plants.pl').
include('demography.pl').
include('scent.pl').
include('construction.pl').
include('display.pl').

cell(c(G, none, none, none)) :- solid(G).
cell(c(cave, O, P, S)) :- occupant(O), flora(P), odour(S).

solid(rock). solid(fertile).
occupant(none).
occupant(wall).
occupant(p(T, Pr, E, A, C)) :- tribe(T), prof(Pr), energy(E), age(A), cargo(C).
occupant(portal(T, K)) :- tribe(T), portal_life(L), between(1, L, K).
flora(none).
flora(plant(D, S)) :- max_spread(MD), between(0, MD, D), max_stock(MS), between(0, MS, S).
odour(none).
odour(scent(T, L)) :- tribe(T), max_scent(M), between(1, M, L).

tribe(T) :- tribes(N), N1 is N - 1, between(0, N1, T).
prof(forager). prof(farmer). prof(builder).
energy(E) :- max_energy(M), between(0, M, E).
age(juvenile). age(adult). age(elder).
cargo(C) :- max_cargo(M), between(0, M, C).
