% describe/2, describe/3, called/2 and transmits/2 (tests/test_describe.mjs).
% A thief and a magic user walk a room with a torch, a wall, a crate,
% potions and bags. Each state reads as the first describe clause that
% holds: a potion as its kind to a magic user and as an unidentified
% potion to anyone else; a walker as its class, hit points and what it
% holds; a bag or a pair as its contents (holes the runtime fills, with
% called/2 naming values). Walls and rock faces are described by default
% (their functor). Light from the torch is stopped by the wall and halved by the
% crate (transmits/2); floor, potions and bags are clear (the default).
cell(floor). cell(wall). cell(crate). cell(torch). cell(rock_face).
cell(potion(K)) :- potion(K).
cell(me(C, H, O)) :- class(C), between(1, 5, H), object(O).
cell(bag(A, B, C)) :- slot(A), slot(B), slot(C).
cell(pair(A, B)) :- slot(A), slot(B).
class(thief). class(magic).
potion(healing). potion(strength).
object(none). object(lock_pick). object(dagger).
slot(none). slot(apple). slot(lock_pick). slot(dagger).
me(C, H, O) + floor => floor + me(C, H, O) @ R :- dir(D), key_dir(K, D), key(K, G), R = 10 * G, swap.
key_dir(right, 0). key_dir(down, 1). key_dir(left, 2). key_dir(up, 3).
character(thief, me(thief, 5, lock_pick)). character(mage, me(magic, 4, none)).
spawn(thief, 1, 1). spawn(mage, 3, 1).

called(magic, 'magic user'). called(lock_pick, 'lock-pick set'). called(none, '').
describe(floor, "bare floor").
describe(potion(K), me(magic, _, _), ['a potion of ', K]).
describe(potion(_), 'an unidentified potion').
describe(me(C, H, O), [C, ' with ', H, ' hit points', Holding]) :- holding(O, Holding).
describe(bag(A, B, C), ['a bag', and(' holding ', [A, B, C], ', empty')]).
describe(pair(A, B), ['a pair: ', and([A, B])]).
holding(none, '').
holding(O, [', holding a ', O]) :- O \== none.

transmits(wall, 0). transmits(crate, 0.5).
light(torch, 3, '#ffffff').
ambient_light(0).
world_size(12, 8).
begin :- write(4, 4, torch), write(6, 4, wall), write(4, 3, crate),
         write(1, 3, potion(healing)), write(2, 3, bag(apple, none, dagger)), write(3, 3, bag(none, none, none)).
