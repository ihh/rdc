:- module(rd_actions, [ game_pred/1         % ?Name/Arity
                      ]).

/** <module> The predicates the game layer reads, outside the simulation.

They compile to metadata (lib/rd_game.pl) or run as scripts while the game
is played (lib/rd_play.pl); the reactions never see them. A player's moves
are reactions whose rates read key/2 and idle/1 (rate_unification_plan.md).
*/

game_pred(begin/0). game_pred(happen/3). game_pred(paint/3). game_pred(world_size/2).
game_pred(spectators/1).
game_pred(character/2). game_pred(spawn/3). game_pred(agents/2).
game_pred(remove_cursor_if_unresponsive/0). game_pred(may_be_unresponsive/1).
game_pred(key_code/2). game_pred(key_latch/2). game_pred(key_repeat/3).
game_pred(drive/3). game_pred(reward/2).
game_pred(policy_value/2). game_pred(learn/2).
game_pred(meter/2). game_pred(show/4).
game_pred(tool_for/2). game_pred(view/2). game_pred(sight/2). game_pred(remember/1). game_pred(transparent/1).
game_pred(light/3). game_pred(light/4). game_pred(ambient_light/1). game_pred(transmits/2).
game_pred(describe/2). game_pred(describe/3). game_pred(called/2).
game_pred(icon/2). game_pred(icon/3). game_pred(bond_style/2).
% (removed, reported with a pointer to what replaces them: rd_game)
game_pred(key/3). game_pred(input_key/2). game_pred(rotate/2). game_pred(rotate/3). game_pred(turns/1).
