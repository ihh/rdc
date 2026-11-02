% Falling sand in a side-view world: grains fall straight down into empty
% space, or slide down a slope, and never move up. Uses the side world's
% is_down/1 and is_level/1; rotation is not available in that world.
world(side).
species(empty, '#0b1622').
species(sand, '#e7c27d').
species(stone, '#6b7280').
dir(sand, D, 6) :- is_down(D).
dir(sand, D, 1) :- is_level(D).
dir(_, _, 0).
r(sand, empty, empty, sand, 1.0).
r(sand, sand, sand, sand, 0.0).
init(empty, 60). init(sand, 30). init(stone, 10).
