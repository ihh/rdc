% Tabled left recursion in a guard: walk to any node reachable in a directed graph.
cell(at(N)) :- node(N).
node(N) :- edge(N, _).
node(N) :- edge(_, N).
edge(a, b). edge(b, c). edge(c, a). edge(c, d). edge(e, d).
reach(X, Y) :- reach(X, Z), edge(Z, Y).
reach(X, Y) :- edge(X, Y).
r(at(X), B, at(Y), B, 0.5) :- reach(X, Y), X \== Y.
