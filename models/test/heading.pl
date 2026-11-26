% r/6 (tests/test_r6.mjs): a walker crawls toward its heading at 2 on that
% bond and nowhere else; dust diffuses on every bond (r/5).
cell(empty). cell(w(D)) :- direction(D). cell(dust).
r(w(D), empty, empty, w(D), 2.0, D).
r(dust, empty, empty, dust, 1.0).
