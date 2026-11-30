% Derived keys (lib/rd_derived.pl; tests/test_derived.mjs): a fighter
% f(Class, Level, Gear, Buff, Hp, Facing) attacks the fighter it faces. The
% attack bonus is a sum of one-field lookups on the attacker (class, level,
% gear, buff), the defense bonus a sum on the victim (class, level, a
% shield, buff) less 1 when the victim faces partly away and 2 when fully
% away, and a hit lands with a chance that depends on the difference,
% clamped to -3 .. 3. A hit costs the victim a hit point (or its life), and
% then, each independently, the victim turns to face the attacker with
% chance 0.8 and an unbuffed victim goes berserk with chance 0.8. The
% outcome depends on the attacker's fields only through the difference, so
% the table is keyed on it and on the victim's buff, hit points and facing
% (the fields the follow-ups read) rather than on every field of both.
cell(empty).
cell(f(C, L, G, B, H, F)) :- class(C), level(L), gear(G), buff(B), hp(H), direction(F).

class(fighter). class(mage).
level(1). level(2).
gear(none). gear(sword). gear(shield).
buff(none). buff(berserk). buff(poisoned).
hp(1). hp(2).

% class_bonus(Class, Attack, Defense), buff_bonus(Buff, Attack, Defense)
class_bonus(fighter, 2, 1). class_bonus(mage, 0, 0).
buff_bonus(none, 0, 0). buff_bonus(berserk, 2, -1). buff_bonus(poisoned, -1, -1).
level_bonus(L, N) :- N is L - 1.
gear_attack(sword, 2). gear_attack(none, 0). gear_attack(shield, 0).
gear_defense(G, N) :- ( G == shield -> N = 1 ; N = 0 ).

attack(C, L, G, B, A) :- class_bonus(C, CA, _), level_bonus(L, LA), gear_attack(G, GA), buff_bonus(B, BA, _),
    A is CA + LA + GA + BA.
defense(C, L, G, B, D) :- class_bonus(C, _, CD), level_bonus(L, LD), gear_defense(G, GD), buff_bonus(B, _, BD),
    D is CD + LD + GD + BD.
% the victim facing F, attacked across direction Dir: toward the attacker,
% partly away or fully away
facing_penalty(Dir, F, 0) :- is_opposite(Dir, F).
facing_penalty(Dir, F, 2) :- F == Dir.
facing_penalty(Dir, F, 1) :- direction(F), F \== Dir, \+ is_opposite(Dir, F).
hit_chance(A, D, P) :- X is max(-3, min(3, A - D)), P is 1 / (1 + exp(-X)).
% the follow-ups: turn to face the attacker (0.8), go berserk if unbuffed (0.8)
turns(Dir, F, F2, Q) :- is_opposite(Dir, Back), ( F2 = Back, Q = 0.8 ; F2 = F, Q = 0.2 ).
enraged(none, berserk, 0.8).
enraged(none, none, 0.2).
enraged(B, B, 1.0) :- buff(B), B \== none.

f(C, L, G, B, H, Dir) + f(C2, L2, G2, B2, H2, F2) => f(C, L, G, B, H, Dir) + f(C2, L2, G2, B3, H3, F3) @ R :-
    dir(Dir), attack(C, L, G, B, A), defense(C2, L2, G2, B2, D0), facing_penalty(Dir, F2, Pen), D is D0 - Pen,
    hit_chance(A, D, P), H2 > 1, H3 is H2 - 1, turns(Dir, F2, F3, Q1), enraged(B2, B3, Q2), R is 2 * P * Q1 * Q2.
f(C, L, G, B, H, Dir) + f(C2, L2, G2, B2, 1, F2) => f(C, L, G, B, H, Dir) + empty @ R :-
    dir(Dir), attack(C, L, G, B, A), defense(C2, L2, G2, B2, D0), facing_penalty(Dir, F2, Pen), D is D0 - Pen,
    hit_chance(A, D, P), R is 2 * P.
% walking: a fighter steps into an empty cell, facing its way
f(C, L, G, B, H, _) + empty => empty + f(C, L, G, B, H, Dir) @ 1 :- dir(Dir).
% recovering beside an empty cell: a hurt fighter heals, a buff wears off
f(C, L, G, B, 1, F) + empty => f(C, L, G, B, 2, F) + empty @ 0.05.
f(C, L, G, B, H, F) + empty => f(C, L, G, none, H, F) + empty @ 0.02 :- B \== none.

color(empty, '#101418'). color(f(fighter, _, _, _, _, _), '#e0a040'). color(f(mage, _, _, _, _, _), '#8080ff').
init(empty, 80). init(f(C, L, G, none, 2, 0), 1) :- class(C), level(L), gear(G).
