% A plant that grows in sunlight and dies at a constant rate, on a planet
% with a 10-day year, Earth's tilt, a strongly eccentric orbit and fast
% precession, at the latitude of Scotland.
include('../lib/daily.pl').
include('../lib/sun.pl').
cell(bare). cell(plant).
day_length(1). year_length(10). tilt(0.41). eccentricity(0.1). precession(40). latitude(0.9).
daily(grow, [sun-1.0]).
rate(die, 0.1).
r(plant, bare, plant, plant, R) :- time(T), daily_rate(grow, T, R).
r(plant, B, bare, B, R) :- rate(die, R).
