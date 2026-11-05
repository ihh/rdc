% A three-level food chain: grass spreads over bare ground, rabbits graze it,
% foxes eat rabbits. Included by chain.pl and its variants, which set
% mobility/1 (the per-bond rate at which animals step).
include('foodweb_rules.pl').
bare_color('#2a2016').
plant(grass, '#4c9a3c').
animal(rabbit, '#e8dcc0').
animal(fox, '#e0662c').

spreads(grass, 0.25).
wilts(grass, 0.01).
grazes(rabbit, grass, 0.3).
eats(fox, rabbit, 0.3).
dies(rabbit, 0.05).
dies(fox, 0.03).
moves(rabbit, M) :- mobility(M).
moves(fox, M) :- mobility(M).

init(c(bare, none), 40). init(c(grass, none), 40). init(c(grass, rabbit), 15). init(c(bare, fox), 5).
