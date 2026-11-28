% Key and idle indicators through the game layer (tests/test_indicators.mjs):
% the player cell of models/test/indicators.pl, played by a terminal that
% spawns at the middle of the board. Left repeats like a keyboard (a step on
% the press, another after 300 ms held, then one every 100 ms); down never
% repeats (one step a press).
include('indicators.pl').
world_size(64, 64).
key_latch(_, 200).
key_repeat(left, 300, 100).
key_repeat(down, inf, inf).
character(player, me).
spawn(player, 32, 32).
