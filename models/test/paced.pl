% Turns for a player without a clock (tests/test_game.mjs): its next update
% comes after an exponential wait at the rate an NPC of its state would
% attempt its actions: npc_rate 1.0 for a direction-free action, over four
% directions, is 4 per unit of time.
cell(empty). cell(me).
action(step, D, me, empty, empty, me, follow) :- direction(D).
npc_rate(step, me, 1.0).
turns(player).
key(right, step, 0, pressed).
key(left, step, 2, pressed).
cursor(player, first(me)).
level_size(64, 8).
level_cell(30, 3, me).
level_cell(_, _, empty).
