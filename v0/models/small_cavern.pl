% Deliberately small domain example. No hardcoded geological predicates in compiler.
% The static properties become independent finite relation tables.
rate(move, 0.22).
rate(excavate, 0.015).
rate(birth, 0.008).
rate(erode, 0.00005).

porous(cave).
porous(door).
soft(fractured).

role(builder).
role(farmer).
role(quarryman).

% Occupants and substrate are arbitrary nested Prolog terms.
% The ontology isn't flattened into an enumerated list of cell states.
r(cell(rock(fractured),empty),cell(cave,empty),
  cell(cave,empty),cell(cave,empty),erode) :- soft(fractured).

r(cell(cave,agent(T,P,E)),cell(cave,empty),
  cell(cave,empty),cell(cave,agent(T,P,E)),move) :- role(P), ge(E,1).

r(cell(cave,agent(T,P,E)),cell(cave,empty),
  cell(cave,agent(T,P,E)),cell(cave,agent(T,P,4)),birth) :-
  role(P),ge(E,8).

% A builder reacts differently to fractured rock.
r(cell(cave,agent(T,builder,E)),cell(rock(fractured),empty),
  cell(cave,agent(T,builder,E)),cell(cave,empty),excavate) :- ge(E,3).
