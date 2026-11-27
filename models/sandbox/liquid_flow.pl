% The parts of the liquid module that do not depend on how evaporation is
% written (included by liquid.pl and liquid_pair.pl): the states, their
% diffusion, colours, painting and placement.
cell(liq(K)) :- member(K, [liquid, vapour]).    % one skeleton, a field for the kind
core_thing(liq(_)).

liq_evaporation(1.0).       % a lone droplet evaporates at this rate
liq_condensation(16.0).     % a vapour cell among eight liquid neighbours condenses at this rate

% diffusion: liquid seldom, vapour often (swapping with free space)
r(liq(liquid), empty, empty, liq(liquid), 0.02).
r(liq(vapour), empty, empty, liq(vapour), 1.0).

color(liq(liquid), '#4f8fe8'). color(liq(vapour), '#1f3a5e').

palette(liq(liquid)).
tool(liq(liquid), spray).
tool_rate(liq(liquid), 5, 400, 60).
overwrites(liq(liquid), empty).
overwrites(empty, liq(liquid)). overwrites(empty, liq(vapour)).

% a new world: three drops of liquid, 3 x 3 and 4 x 4
begin :-
    forall(member(S, [3, 3, 4]),
           ( core_spot(S, S, X, Y)
           -> X1 is X + S - 1, Y1 is Y + S - 1,
              forall(( between(X, X1, I), between(Y, Y1, J) ), write(I, J, liq(liquid)))
           ;  true )).
