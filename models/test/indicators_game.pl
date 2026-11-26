% Key and idle indicators through the game layer (tests/test_indicators.mjs):
% the player cell of models/test/indicators.pl, played by a terminal that
% spawns at the middle of the board.
include('indicators.pl').
world_size(64, 64).
key_latch(_, 200).
character(player, me).
spawn(player, 32, 32).
