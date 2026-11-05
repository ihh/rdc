% A food web with a nutrient cycle: two plants, two herbivores, two
% predators. Grazing and deaths enrich the soil; plants spread faster onto
% rich soil; rich soil leaches back to poor.
include('web_rules.pl').
mobility(1.0).
bare_color(poor, '#2a2016'). bare_color(rich, '#3e2c18').
plant(grass, '#4c9a3c').
plant(shrub, '#2f6b3a').
animal(rabbit, '#e8dcc0').
animal(deer,   '#b07a46').
animal(fox,    '#e0662c').
animal(wolf,   '#9aa3b5').

% plants: needs (soil)
spreads(grass, rich, 0.3).  spreads(grass, poor, 0.15).
spreads(shrub, rich, 0.15). spreads(shrub, poor, 0.1).
wilts(grass, 0.01).
wilts(shrub, 0.003).
leaches(0.01).

% herbivores (rows) by plants (columns)
grazes(rabbit, grass, 0.3).
grazes(deer, grass, 0.1).
grazes(deer, shrub, 0.2).

% predation matrix: predator, prey
eats(fox, rabbit, 0.3).
eats(wolf, deer, 0.3).
eats(wolf, rabbit, 0.02).
eats(wolf, fox, 0.02).

dies(rabbit, 0.05). dies(deer, 0.03).
dies(fox, 0.012).   dies(wolf, 0.02).
% self-limitation of predators
crowds(fox, 0.05).  crowds(wolf, 0.05).
moves(A, M) :- animal(A, _), mobility(M).

init(c(poor, bare, none), 30). init(c(poor, grass, none), 30). init(c(poor, shrub, none), 20).
init(c(poor, grass, rabbit), 8). init(c(poor, shrub, deer), 6).
init(c(poor, bare, fox), 3). init(c(poor, bare, wolf), 3).
