% Geology alone: the world's geology module on its own state space, for
% testing its predicted statistics (spec, appendix D). Because geology is
% autonomous, its law here is the law of the geology field in every world.
include('parameters.pl').
include('geology.pl').
override(none, 0).
cell(c(G, none, none, none)) :- member(G, [rock, fertile, cave]).
color(c(rock, none, none, none), '#3a332d').
color(c(fertile, none, none, none), '#4a5a2d').
color(c(cave, none, none, none), '#121a24').
init(c(rock, none, none, none), 45).
init(c(fertile, none, none, none), 15).
init(c(cave, none, none, none), 40).
