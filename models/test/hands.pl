% A runner shaped like Pipeline's next one (spec/pipeline-queue.md, "Hands,
% classes, pushable crafting"; tests/test_hands.mjs): r(Buff, Dominant,
% Off, Class, Level, Impulse, Hp, Facing). The buff and the two hands are
% one field of legal triples (hands/3: 2,556 of them, not a product: an
% off hand holding a debuff leaves no buff, and a rope end is held in one
% hand only), beside a class, a level, an impulse (none, or the direction
% a shove sends the runner) and hit points.
%
% Attack and defense are sums of one-field lookups, the hands read as one
% field (hand_attack/4 and hand_defense/3 read the triple): a runner
% attacks the runner it faces with the use key, a hit costing a hit point
% or the victim's life. A runner drinks a potion in front of it with the
% drink key (a buff ends a debuff and loses nothing, poison takes the off
% hand), digs out rock in front with a pick-axe in its dominant hand,
% walks and turns, and a shoved runner moves a cell the way it was pushed
% and stops.
cell(empty). cell(rock).
cell(potion(P)) :- potion(P).
cell(r(B, D, N, C, L, I, H, F)) :- hands(B, D, N), class(C), level(L), impulse(I), hp(H), direction(F).

object(none). object(food). object(pick). object(shield). object(stick). object(torch).
object(coil). object(rope_end(loose)). object(rope_end(taut)). object(bucket(empty)).
object(bucket(full)). object(bomb). object(dagger). object(bow). object(quiver(poisoned)).
object(sword). object(lockpicks). object(wand). object(quiver(plain)). object(potion(healing)).
object(potion(unknown)). object(key(copper)). object(key(brass)). object(key(iron)).
dominant(O) :- object(O), O \== shield.
off_hand(O) :- object(O), O \== pick, O \== sword.
buff(none). buff(strength). buff(fire_resistance). buff(invisible). buff(speed).
debuff(berserk). debuff(poisoned).
% (buff, dominant, off): an object in each hand and any buff, or a debuff
% in the off hand and no buff
hands(B, D, N) :- buff(B), dominant(D), off_hand(N), \+ ( rope_end(D), rope_end(N) ).
rope_end(rope_end(loose)). rope_end(rope_end(taut)).
hands(none, D, N) :- dominant(D), debuff(N).
class(fighter). class(ranger). class(thief). class(mage).
level(L) :- between(1, 4, L).
impulse(none). impulse(D) :- direction(D).
hp(H) :- between(1, 3, H).
potion(healing). potion(strength). potion(fire_resistance). potion(invisible). potion(speed). potion(poison).

% the lookups: each gives one integer for every value of its field
weapon(sword, 3). weapon(pick, 2). weapon(dagger, 2). weapon(bow, 1).
weapon(O, 0) :- dominant(O), \+ memberchk(O, [sword, pick, dagger, bow]).
buff_attack(strength, 2). buff_attack(B, 0) :- buff(B), B \== strength.
off_attack(berserk, 2). off_attack(poisoned, -1). off_attack(O, 0) :- off_hand(O).
hand_attack(B, D, N, X) :- weapon(D, W), buff_attack(B, BA), off_attack(N, NA), X is W + BA + NA.
hand_defense(B, N, X) :- ( N == shield -> S = 1 ; S = 0 ), ( B == invisible -> V = 2 ; V = 0 ),
    ( N == poisoned -> P = -1 ; P = 0 ), X is S + V + P.
class_bonus(fighter, 2, 1). class_bonus(ranger, 1, 1). class_bonus(thief, 1, 0). class_bonus(mage, 0, 0).
level_bonus(L, N) :- level(L), N is L - 1.
attack(B, D, N, C, L, A) :- hand_attack(B, D, N, HA), class_bonus(C, CA, _), level_bonus(L, LA), A is HA + CA + LA.
defense(B, N, C, L, Df) :- hand_defense(B, N, HD), class_bonus(C, _, CD), level_bonus(L, LD), Df is HD + CD + LD.
hit_chance(A, Df, P) :- X is max(-3, min(3, A - Df)), P is 1 / (1 + exp(-X)).

key_code(use, u). key_code(drink, q).
pressed(K, R) :- key(K, G), R = 10 * G.
pressed(K, Q, R) :- key(K, G), Q10 is 10 * Q, R = Q10 * G.

% attacking the runner in front
r(B, D, N, C, L, none, H, F) + r(B2, D2, N2, C2, L2, none, H2, F2) => r(B, D, N, C, L, none, H, F) + r(B2, D2, N2, C2, L2, none, H3, F2) @ R :-
    dir(F), attack(B, D, N, C, L, A), defense(B2, N2, C2, L2, Df), hit_chance(A, Df, P), H2 > 1, H3 is H2 - 1, pressed(use, P, R).
r(B, D, N, C, L, none, H, F) + r(B2, _, N2, C2, L2, none, 1, _) => r(B, D, N, C, L, none, H, F) + empty @ R :-
    dir(F), attack(B, D, N, C, L, A), defense(B2, N2, C2, L2, Df), hit_chance(A, Df, P), pressed(use, P, R).
% drinking the potion in front
drink(healing, B, N, _, B, N, 3).
drink(poison, _, _, H, none, poisoned, H).
drink(P, _, N, H, P, N2, H) :- buff(P), P \== none, ( debuff(N) -> N2 = none ; N2 = N ).
r(B, D, N, C, L, none, H, F) + potion(P) => r(B2, D, N2, C, L, none, H2, F) + empty @ R :-
    dir(F), drink(P, B, N, H, B2, N2, H2), pressed(drink, R).
% digging with a pick-axe
r(B, pick, N, C, L, none, H, F) + rock => r(B, pick, N, C, L, none, H, F) + empty @ R :- dir(F), pressed(use, R).
% walking the way it faces, and turning
r(B, D, N, C, L, none, H, F) + empty => empty + r(B, D, N, C, L, none, H, F) @ R :- dir(F), pressed(up, R), swap.
r(r(B, D, N, C, L, none, H, F), r(B, D, N, C, L, none, H, F2), R) :- num_dirs(K), F2 is (F + K - 1) mod K, pressed(left, R).
r(r(B, D, N, C, L, none, H, F), r(B, D, N, C, L, none, H, F2), R) :- num_dirs(K), F2 is (F + 1) mod K, pressed(right, R).
% a shoved runner moves a cell and stops
r(B, D, N, C, L, I, H, F) + empty => empty + r(B, D, N, C, L, none, H, F) @ 5 :- dir(I).

character(runner, r(none, none, none, fighter, 1, none, 3, 0)).
spawn(runner, 2, 2).
world_size(8, 6).
color(empty, '#101418'). color(rock, '#777777'). color(potion(_), '#cc44cc').
color(r(_, _, _, _, _, _, _, _), '#e0a040').
init(empty, 60). init(rock, 10). init(potion(P), 1) :- potion(P).
init(r(B, D, N, C, 1, none, 3, 0), 1) :- member(B-D-N, [none-none-none, strength-sword-shield, none-pick-poisoned]), class(C).
