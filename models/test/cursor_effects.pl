% Reaction effects on terminals (tests/test_cursor_effects.mjs): a walker
% moves by swap (its cursor follows), collects coins for its terminal
% (gain/2), coins drifting pay everyone (all_gain/2), and a wolf removes the
% cursor of a walker beside it (remove(target)), leaving its remains.
cell(empty). cell(walker). cell(coin). cell(wolf). cell(remains).
r(walker, empty, empty, walker, 1.0) :- swap.
r(walker, coin, empty, walker, 1.0) :- swap, gain(coins, 1).
r(coin, empty, empty, coin, 0.2) :- all_gain(drift, 1).
r(wolf, walker, wolf, remains, 2.0) :- remove(target).
