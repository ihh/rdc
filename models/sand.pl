% Falling sand in a side-view world: grains fall straight down into empty
% space, or slide down a slope, and never move up. Uses the side world's
% is_down/1 and is_level/1; rotation is not available in that world.
world(side).
species(empty, '#0b1622').
species(sand, '#e7c27d').
species(stone, '#6b7280').
sand + empty => empty + sand @ 3.0 :- dir(D), is_down(D).    % falls fast,
sand + empty => empty + sand @ 0.5 :- dir(D), is_level(D).   % slides slowly, never rises
sand + sand => sand + sand @ 0.0.
init(empty, 60). init(sand, 30). init(stone, 10).
