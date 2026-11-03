% Rates are per oriented bond (a cell with k neighbours has k bonds).
% A world file may replace any rate with override/2 facts (world.pl declares
% override(none, 0) so the predicate always exists).
rate(K, V) :- ( override(K, V0) -> V = V0 ; base_rate(K, V) ).
tribes(8).
max_energy(15).
max_cargo(3).
max_spread(3).
max_stock(3).
max_scent(4).
build_cost(3).                % energy a builder spends on a wall
food_energy(4).               % energy per unit of food
hungry(6).                    % energy below which an individual eats or is fed
portal_life(6).
portal_until(100).            % portals open only before this time

% geology (noisy biased voter)
base_rate(open,        0.004).     % solid next to cave opens
base_rate(fill,        0.004).     % cave next to solid fills in
base_rate(open_defect, 0.00002).   % spontaneous opening (per bond)
base_rate(fill_defect, 0.000025).  % spontaneous filling (per bond)
base_rate(enrich,      0.0002).    % rock becomes fertile
base_rate(deplete,     0.0006).    % fertile becomes rock

% immigration
base_rate(portal,      0.00005).   % per tribe, on empty cave next to empty cave
base_rate(emit,        0.2).       % a portal sends out one adult forager

% plants
base_rate(seed,        0.002).     % cave next to fertile rock grows a plant
base_rate(spread,      0.01).      % a plant seeds an adjacent bare cave cell
base_rate(regrow,      0.04).      % a plant's stock grows by one unit
base_rate(wither,      0.0005).    % a plant dies

% scent
base_rate(mark,        0.05).      % a person marks its cell
base_rate(fade,        0.01).      % scent weakens by one level
base_rate(waft,        0.02).      % scent spreads one level weaker
base_rate(own_scent,   2.0).       % movement factor onto own tribe's scent
base_rate(foreign_scent, 0.25).    % movement factor onto another tribe's scent

% construction
base_rate(build,     0.05).       % a builder walls off cave scented by another tribe
base_rate(wall_decay, 0.0005).    % a wall crumbles back to cave

% people
base_rate(graze,       0.3).       % eat one unit from a plant here or adjacent
base_rate(harvest,     0.3).       % farmers: take a unit into cargo
base_rate(eat_cargo,   0.3).       % farmers eat from cargo when hungry
base_rate(sow,       0.1).       % farmers sow a unit of cargo on a bare neighbour
base_rate(give,        0.3).       % farmers feed a hungry neighbour from cargo
base_rate(metabolism,  0.04).
base_rate(starve,      0.2).
base_rate(move,        0.15).
base_rate(move_to_food, 0.6).      % moving onto a cell with a stocked plant
base_rate(mature,      0.01).      % juvenile -> adult
base_rate(senesce,     0.004).     % adult -> elder
base_rate(old_age,     0.01).      % elder dies
base_rate(birth,       0.03).      % adult with energy >= 10 next to empty cave
base_rate(imitate,     0.04).      % juvenile copies an adult neighbour's profession (x adult energy / max)
base_rate(innovate,    0.0005).    % per other profession: a juvenile takes it up
base_rate(drift,       0.0001).    % per other tribe: an individual changes tribe
