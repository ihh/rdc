% Key and idle indicators through the game layer (tests/test_indicators.mjs):
% the player cell of models/test/indicators.pl, its cursor placed by begin/0.
include('indicators.pl').
world_size(64, 64).
key_latch(_, 200).
begin :- write(32, 32, me), place(player, 32, 32).
