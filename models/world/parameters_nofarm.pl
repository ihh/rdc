% Control: farmers cannot harvest, carry or feed others (farming confers
% no advantage). Otherwise identical to parameters.pl.
% Rates are per oriented bond (a cell with k neighbours has k bonds).
tribes(8).
max_energy(15).
max_cargo(3).
max_spread(3).
max_stock(3).
max_scent(4).
food_energy(4).               % energy per unit of food
hungry(6).                    % energy below which an individual eats or is fed
portal_life(6).
portal_until(100).            % portals open only before this time

% geology (noisy biased voter)
rate(open,        0.004).     % solid next to cave opens
rate(fill,        0.004).     % cave next to solid fills in
rate(open_defect, 0.00002).   % spontaneous opening (per bond)
rate(fill_defect, 0.000025).  % spontaneous filling (per bond)
rate(enrich,      0.0002).    % rock becomes fertile
rate(deplete,     0.0006).    % fertile becomes rock

% immigration
rate(portal,      0.00005).   % per tribe, on empty cave next to empty cave
rate(emit,        0.2).       % a portal sends out one adult forager

% plants
rate(seed,        0.002).     % cave next to fertile rock grows a plant
rate(spread,      0.01).      % a plant seeds an adjacent bare cave cell
rate(regrow,      0.04).      % a plant's stock grows by one unit
rate(wither,      0.0005).    % a plant dies

% scent
rate(mark,        0.05).      % a person marks its cell
rate(fade,        0.01).      % scent weakens by one level
rate(waft,        0.02).      % scent spreads one level weaker
rate(own_scent,   2.0).       % movement factor onto own tribe's scent
rate(foreign_scent, 0.25).    % movement factor onto another tribe's scent

% people
rate(graze,       0.3).       % eat one unit from a plant here or adjacent
rate(harvest, 0).       % farmers: take a unit into cargo
rate(eat_cargo, 0).       % farmers eat from cargo when hungry
rate(give, 0).       % farmers feed a hungry neighbour from cargo
rate(metabolism,  0.04).
rate(starve,      0.2).
rate(move,        0.15).
rate(move_to_food, 0.6).      % moving onto a cell with a stocked plant
rate(mature,      0.01).      % juvenile -> adult
rate(senesce,     0.004).     % adult -> elder
rate(old_age,     0.01).      % elder dies
rate(birth,       0.03).      % adult with energy >= 10 next to empty cave
rate(imitate,     0.04).      % juvenile copies an adult neighbour's profession (x adult energy / max)
rate(innovate,    0.0005).    % per other profession: a juvenile takes it up
rate(drift,       0.0001).    % per other tribe: an individual changes tribe
