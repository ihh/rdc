% r/6 beside site reactions (tests/test_r6.mjs): walkers crawl toward their
% heading at 2 on that bond; dust settles out of empty cells next to walkers
% (a site reaction with a tally) and fades; walkers sweep through it.
cell(empty). cell(w(D)) :- direction(D). cell(dust).
r(w(D), empty, empty, w(D), 2.0, D).
r(w(D), dust, empty, w(D), 2.0, D).                   % (dust does not slow a walker)
r(empty, dust, R) :- tally(w(_), N), R is 0.2 * N.
r(dust, empty, 1.0).
