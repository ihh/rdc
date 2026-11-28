% A swap moves the clocks with the cells (tests/test_clock.mjs): a walker w
% swaps east with a slow partner q that has no reactions of its own. After
% the swap q, now at the walker's old site, keeps its pending time and
% armed state; the walker, the cell that moved by firing, starts a new delay.
cell(empty). cell(w). cell(q).
r(w, q, q, w, 10000.0, 0) :- swap.
clock(w, 1000, 0.1).
clock(q, 1000, 5).
