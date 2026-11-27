% Training gem_seeker to play gems (agent_training_plan.md): the network and
% how it learns. Compiles to the game's model.wasm and model.json, and agent.json.

include('gems.pl').

policy_value(gem_seeker, [ cells(patch(4)),        % r = 4: 3 * 16 + 2 = 50 channels per cell
                           embed(16),              % 1 x 1 on the cell channels
                           conv(16, 3, 2), conv(32, 3, 2),
                           flatten,
                           join(side),             % keys, meters, message, drive/3 features
                           dense(64),
                           heads([keys, value]) ]).   % a logit per key, and the value

learn(gem_seeker, ppo([ envs(64),                  % games run side by side
                        horizon(128),              % decisions per rollout, per game
                        epochs(4), minibatch(512),
                        discount(0.99), gae(0.95),
                        clip(0.2),
                        value_weight(0.5), entropy_weight(0.01),
                        rate(rate_at),             % the learning rate: a predicate of the step
                        decisions(every(0.1)),
                        steps(5_000_000),
                        seed(1) ])).

rate_at(Step, R) :- R is 3.0e-4 * max(0.1, 1 - Step / 5_000_000).

% the hunter's role: the same network, rewarded for catches, trained against
% an explorer that acts by its idle rates
policy_value(hunt, [ cells(patch(4)), embed(16), conv(16, 3, 2), conv(32, 3, 2), flatten,
                     join(side), dense(64), heads([keys, value]) ]).
learn(hunt, ppo([ envs(64), horizon(128), epochs(4), minibatch(512), discount(0.99), gae(0.95),
                  clip(0.2), value_weight(0.5), entropy_weight(0.01), rate(rate_at),
                  decisions(every(0.1)), steps(5_000_000), seed(2) ])).
