% Site reactions with declared clocks (tests/test_clock.mjs): a waits one
% second (gamma shape 1000) and then becomes b at rate 50, a site reaction;
% the clocked kernel runs it once a is armed.
cell(a). cell(b).
clock(a, 1000, 1.0).
a => b @ 50.0.
color(a, '#ffffff'). color(b, '#44aa44').
