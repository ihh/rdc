:- module(rd_actions, [ game_pred/1         % ?Name/Arity
                      ]).

/** <module> The predicates the game layer reads, outside the simulation.

They compile to metadata (lib/rd_game.pl) or run as triggers while the game
is played (lib/rd_play.pl); the reactions never see them. Everything else a
game does is ordinary Prolog: a command, for instance, is a relation the
model defines, which an NPC's reaction calls and a key's goal applies at a
cursor (keypress/3 in models/lib/game.pl).
*/

game_pred(key/3). game_pred(key_code/2). game_pred(paint/3).
game_pred(begin/0). game_pred(happen/3). game_pred(world_size/2).
game_pred(drive/3). game_pred(reward/2).
game_pred(policy_value/2). game_pred(learn/2).
game_pred(meter/2). game_pred(show/4).
game_pred(view/2). game_pred(icon/2). game_pred(icon/3).
game_pred(input_key/2). game_pred(key_latch/2).
game_pred(transparent/1). game_pred(sight/2). game_pred(remember/1).
game_pred(rotate/2). game_pred(rotate/3).
