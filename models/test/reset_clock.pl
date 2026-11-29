% reset_clock/1 (tests/test_clock.mjs): s waits a delay of one second
% (gamma shape 1000) and then becomes done. A neighbor p pokes it ten times
% a second without changing it, restarting its clock each time
% (reset_clock(neighbor)), so it never gets a whole second; q pokes the same
% way without reset_clock, which changes nothing, so its s finishes on time.
cell(empty). cell(s). cell(done). cell(p). cell(q).
clock(s, 1000, 1.0).
s + X => done + X @ 100.0 :- member(X, [empty, p, q]).
p + s => p + s @ 10.0 :- reset_clock(neighbor).
q + s => q + s @ 10.0.
color(empty, '#000000'). color(s, '#ffffff'). color(done, '#44aa44'). color(p, '#aa4444'). color(q, '#4444aa').
