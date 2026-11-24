% The painting-tool predicates (lib/rd_tools.pl): a two-field state space, a
% palette of three particles, and limits on each.
cell(empty). cell(wall). cell(sand). cell(w(N)) :- between(0, 3, N).
r(sand, empty, empty, sand, 1.0).
r(w(N), empty, empty, w(N), 0.5).
init(empty, 1).
color(empty, '#101820'). color(wall, '#777777'). color(sand, '#d8b868'). color(w(_), '#3a78c8').

palette(sand). palette(wall). palette(w(2)).
tool(wall, brush).
tool_radius(wall, 0, 2, 1).
tool_radius(_, 1, 8, 4).
tool_rate(sand, 10, 500, 50).
overwrites(sand, empty).
overwrites(w(_), X) :- soft(X).
soft(empty). soft(sand). soft(w(_)).
supply(sand, 20, 2.5).
