% Rates are per oriented bond (a cell with k neighbours has k bonds).
tribes(8).
max_energy(15).
portal_life(6).
portal_until(100).            % portals open only before this time

rate(crack,    0.0005).       % rock next to cave fractures
rate(erode,    0.002).        % fractured rock next to cave opens
rate(collapse, 0.0002).       % cave next to rock collapses (kills its occupant)
rate(heal,     0.0004).       % fractured rock next to rock reseals

rate(portal,   0.00005).      % per tribe, on empty cave next to empty cave
rate(emit,     0.2).          % a portal sends out one adult forager

rate(forage,   0.5).          % needs an empty cave neighbour
rate(metabolism, 0.1).
rate(starve,   0.2).
rate(move,     0.3).
rate(mature,   0.01).         % juvenile -> adult
rate(senesce,  0.004).        % adult -> elder
rate(old_age,  0.01).         % elder dies
rate(birth,    0.05).         % adult with energy >= 8 next to empty cave
rate(drift,    0.0001).       % per other tribe: an individual changes tribe
