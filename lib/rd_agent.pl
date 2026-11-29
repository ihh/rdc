:- module(rd_agent, [ compile_agents/4 ]).   % +Model, +CT, +GameJson, -AgentJson (null if none)

/** <module> Agents: policy_value/2 and learn/2, compiled to agent.json.

A trainer file includes a game and declares, per policy (a name in the
game's drive/3), its network and how it learns:

  policy_value(Policy, Layers).     the layers, input to output
  learn(Policy, Method).            ppo(Options)

The input is not written in Layers: it comes from the game, as the training
environment (runtime/rd_env.mjs) builds it. The cells are the view of
view/2 for the states the policy plays, (2R+1) x (2R+1), each 3 r^2 + 2
channels for the patch size r of cells(patch(r)); the side vector holds one
number per observed meter (the meters terminal scripts read with
measure/3, then the count meters), the message flag and the policy's drive/3
features. The policy's actions are the keys that rates read (key/2), in the
kernel's order. Each layer's shape follows from the one before:

  cells(patch(R))      the cell input (first)
  embed(E)             1 x 1 convolution to E channels, ReLU
  conv(C, K, S)        K x K convolution, stride S, zero padding (K-1)//2, ReLU;
                       K and S no larger than the map
  flatten              to a vector
  join(side)           the side vector appended
  dense(H)             H units, ReLU
  heads(Hs)            the outputs, Hs a list of keys (a logit per key) and
                       value (one number) (last)

Each layer in agent.json has its text (layer), its operator and arguments
(op, args: conv(16, 3, 2) is "conv", [16, 3, 2]; heads takes the head
names), its output shape and its parameter count. Parameters are laid out
layer by layer, weights then biases: a convolution's (and embed's, a 1 x 1
convolution) weight W[ki][kj][c][o], a dense layer's W[n][u], each head's
W[n][k] then its biases, in the order of the heads list
(runtime/rd_nn_ref.mjs, lib/rd_learn_ref.pl).

The agent.json for each policy records the input, the shapes, parameter
counts, the memory for a minibatch, the learning options with schedule
predicates tabulated (every thousandth step), and an interface signature: a
hash of what the network's shape depends on (the view, the patch size, the
keys, the shown meters and their ranges, the feature length, the decision
interval). Agents are shared between worlds whose signatures agree.
*/

:- use_module(rd_load).
:- use_module(rd_type, [encode/3]).
:- use_module(rd_game, [drive_states/4]).
:- use_module(rd_keyed, [keyed_value/3]).
:- use_module(library(lists)).
:- use_module(library(apply)).

compile_agents(Model, CT, Game, Json) :-
    model_hclauses(Model, hclauses(HCs, _)),
    findall(P-L, ( member(hc(policy_value(P0, L0), B, _), HCs), model_module(Model, M),
                   run_bounded(Model, findall(P0-L0, M:B, Ans), policy_value), member(P-L, Ans) ), PLs),
    findall(P-Me, ( member(hc(learn(P0, Me0), B, _), HCs), model_module(Model, M),
                    run_bounded(Model, findall(P0-Me0, M:B, Ans), learn), member(P-Me, Ans) ), PMs),
    (   PLs == [], PMs == [] -> Json = null
    ;   Game == null -> rd_error(agents_without_a_game, policy_value/2)
    ;   forall(member(P-_, PMs), ( memberchk(P-_, PLs) -> true ; rd_error(learn_without_policy_value, P) )),
        maplist(policy_json(Model, CT, Game, PMs), PLs, Policies),
        Json = _{ policies: Policies } ).

policy_json(Model, CT, Game, PMs, P-Layers, J) :-
    ( atom(P), ground(Layers), is_list(Layers) -> true ; rd_error(bad_policy_value, policy_value(P, Layers)) ),
    atom_string(P, PS),
    % the states it plays, and its features
    (   member(D, Game.drive), get_dict(policy, D, PS) -> get_dict(features, D, NF)
    ;   rd_error(policy_plays_no_state, P-'no drive/3 answer names it') ),
    % the view: one radius among the view/2 answers for the states it plays
    % (one state of each class of drive/3: rd_game drive_states/4)
    drive_states(Model, CT, P, PStates),
    findall(R, ( member(S-_, PStates), encode(CT, S, C), keyed_value(Game.views, C, R) ), Rs0), sort(Rs0, Rs),
    (   Rs = [Rad] -> true
    ;   Rs == [] -> rd_error(policy_without_a_view, P-'agents see the view of view/2')
    ;   rd_error(policy_view_ambiguous, P-Rs) ),
    % the keys (those rates read, in the kernel's order) and the observed
    % meters: those terminal scripts read, then the count meters
    findall(K, ( member(B, Game.keys), get_dict(key, B, K) ), Ks),
    length(Ks, NK),
    % the starting policy: each key's press probability from the idle rates
    key_prior(Model, CT, PS, Game, Ks, Prior),
    findall(Me, ( member(MS, Game.observed_meters), member(Me, Game.meters), get_dict(name, Me, MS) ), Ob1),
    findall(Me, ( member(Me, Game.meters), get_dict(kind, Me, "count"), \+ memberchk(Me, Ob1) ), Ob2),
    append(Ob1, Ob2, Obs),
    findall(_{ meter: MS, range: Range }, ( member(Me, Obs), get_dict(name, Me, MS), meter_range(Me, Range) ), Meters),
    length(Meters, NM),
    NSide is NM + 1 + NF,
    % the layers
    (   Layers = [cells(patch(Pa))|Rest], integer(Pa), Pa >= 1
    ->  true
    ;   rd_error(policy_layers_start_with_cells, P-Layers) ),
    D0 is 2 * Rad + 1, C0 is 3 * Pa * Pa + 2,
    format(string(CellsS), "~w", [cells(patch(Pa))]),
    Cells = _{ layer: CellsS, op: "cells", args: [Pa], shape: [D0, D0, C0], params: 0 },
    layers(Rest, P, map(D0, D0, C0), NSide, NK, Shapes, Total, Acts),
    % learning
    (   memberchk(P-Method, PMs) -> learn_json(Model, P, Method, Learn) ; Learn = null ),
    ( Learn \== null, get_dict(minibatch, Learn, MB) -> true ; MB = 512 ),
    ( Learn \== null, get_dict(decision_ticks, Learn, DT) -> true ; DT = 6 ),
    ActBytes is 4 * MB * 2 * (D0 * D0 * C0 + Acts),
    WB is Total * 4, AB is Total * 8,
    Memory = _{ weights: WB, gradients: WB, adam: AB, activations: ActBytes },
    % the interface signature
    findall(MS-Rg, ( member(Mt, Meters), get_dict(meter, Mt, MS), get_dict(range, Mt, Rg) ), MRs),
    Sig0 = sig(view(Rad), patch(Pa), keys(Ks), meters(MRs), features(NF), decision_ticks(DT)),
    term_to_atom(Sig0, SigA), variant_sha1(SigA, Hash), sub_atom(Hash, 0, 16, _, Sig),
    J = _{ policy: PS, input: _{ cells: [D0, D0, C0], side: NSide, view: Rad, patch: Pa, keys: Ks,
                                 meters: Meters, features: NF, prior: Prior },
           layers: [Cells|Shapes], parameters: Total, memory: Memory, learn: Learn, signature: Sig }.

% The starting policy (rate_unification_plan.md): a key held with
% probability p gives its outcomes rate p k, where k is the key's
% coefficient; the same outcomes under no cursor have the idle coefficient
% i. Over the states the policy plays and every answer of their reactions
% (each neighbour state and direction), p_K = sum of i over the answers K
% gates / sum of K's coefficients, in [0.001, 0.5]: the agent starts out
% doing what its state does when no one plays it. Without idle rates the
% prior is null (presses start at even odds).
key_prior(Model, CT, PS, Game, Ks, Prior) :-
    model_module(Model, M),
    member(D, Game.drive), get_dict(policy, D, PS), !,
    atom_string(PA, PS), drive_states(Model, CT, PA, PStates),
    % the clauses for each direction (r/6 models: a list per direction, each
    % with the r/5 clauses), tagged by direction
    (   model_dir_rclauses(Model, Rs)
    ->  findall(H-B-Dd, ( nth0(Dd, Rs, RD), member(rc(_, H, B, _, _), RD) ), Cls)
    ;   model_rclauses(Model, R0), findall(H-B-all, member(rc(_, H, B, _, _), R0), Cls) ),
    % each answer as Outcome-Rate, the outcome (neighbour, new states,
    % direction) matching key answers with idle ones
    findall(O-Rt, ( member(S-_, PStates), member(H-B-Dd, Cls), copy_term(H-B, H1-B1),
                    arg(1, H1, A), \+ A \= S, A = S,
                    catch(run_bounded(Model, findall(O0-Rt0, ( M:B1, H1 =.. [_, _, Bn, Cn, Dn, Rt0|Dir],
                                                             O0 = o(S, Bn, Cn, Dn, Dd-Dir) ), Ans), prior), _, Ans = []),
                    member(O-Rt, Ans), \+ number(Rt) ), ORs),
    findall(O, member(O-_, ORs), Os0), sort(Os0, Os),
    findall(O-I-KCs, ( member(O, Os), sum_coef(ORs, O, idle, I),
                       findall(KC, ( member(KS, Ks), atom_string(K, KS), sum_coef(ORs, O, key(K), KC) ), KCs) ), Tab),
    (   \+ ( member(_-I-_, Tab), I > 0 ) -> Prior = null
    ;   length(Ks, NK), NK1 is NK - 1,
        findall(P, ( between(0, NK1, J),
                     findall(KC-I, ( member(_-I-KCs, Tab), nth0(J, KCs, KC), KC > 0 ), Ps),
                     findall(KC, member(KC-_, Ps), KCs1), sum_list(KCs1, KT),
                     findall(I, member(_-I, Ps), IIs), sum_list(IIs, IT),
                     ( KT > 0 -> P0 is IT / KT ; P0 = 0.0 ), P is max(0.001, min(0.5, P0)) ), Prior) ).
key_prior(_, _, _, _, _, null).

sum_coef(ORs, O, W, V) :-
    findall(V1, ( member(O1-Rt, ORs), O1 == O, coef(Rt, W, V1) ), Vs), sum_list(Vs, V).

% the coefficient of an indicator in a rate: its value with that indicator
% at 1 and the others 0, less its value with all at 0
coef(Rt, Which, V) :-
    ind_at(Rt, Which, R1), ind_at(Rt, none, R0),
    catch(( V1 is R1, V0 is R0 ), _, fail), V is V1 - V0.
ind_at(X, _, X) :- number(X), !.
ind_at('$idle', W, V) :- !, ( W == idle -> V = 1 ; V = 0 ).
ind_at('$key'(K), W, V) :- !, ( W == key(K) -> V = 1 ; V = 0 ).
ind_at(T, W, T1) :- compound(T), !, T =.. [F|As], maplist([A, B]>>ind_at(A, W, B), As, Bs), T1 =.. [F|Bs].
ind_at(T, _, T).

% the first occurrence of each, in order
distinct_in_order([], []).
distinct_in_order([X|Xs], [X|Ys]) :- exclude(==(X), Xs, Xs1), distinct_in_order(Xs1, Ys).

meter_range(Me, [Lo, Hi]) :- get_dict(kind, Me, "stock"), !, get_dict(min, Me, Lo), get_dict(max, Me, Hi).
meter_range(_, [0, board]).

% the shapes through the layers: map(H, W, C) or vec(N)
layers([], P, _, _, _, _, _, _) :- !, rd_error(policy_layers_end_with_heads, P).
layers([heads(Hs)], P, vec(N), _, NK, [_{ layer: LS, op: "heads", args: Hs, shape: [Out], params: Pr }], Pr, Out) :- !,
    ( is_list(Hs), Hs \== [], forall(member(H, Hs), memberchk(H, [keys, value])), memberchk(keys, Hs)
    -> true ; rd_error(bad_heads, P-Hs) ),
    heads(Hs, N, NK, Out, Pr),
    format(string(LS), '~w', [heads(Hs)]).
layers([L|Ls], P, In, NSide, NK, [_{ layer: LS, op: Op, args: As, shape: Shape, params: Pr }|Shapes], Total, Acts) :-
    layer(L, P, In, NSide, Out, Pr),
    ( Out = map(H, W, C) -> Shape = [H, W, C], A is H * W * C ; Out = vec(N), Shape = [N], A = N ),
    format(string(LS), '~w', [L]), L =.. [Op|As],
    layers(Ls, P, Out, NSide, NK, Shapes, T1, A1),
    Total is Pr + T1, Acts is A + A1.

% the outputs and parameters of the heads on an N-vector
heads([], _, _, 0, 0).
heads([keys|Hs], N, NK, Out, Pr) :- heads(Hs, N, NK, O1, P1), Out is O1 + NK, Pr is P1 + N * NK + NK.
heads([value|Hs], N, NK, Out, Pr) :- heads(Hs, N, NK, O1, P1), Out is O1 + 1, Pr is P1 + N + 1.

layer(embed(E), _, map(H, W, C), _, map(H, W, E), Pr) :- integer(E), E > 0, !, Pr is C * E + E.
layer(conv(Co, K, S), P, map(H, W, C), _, map(H1, W1, Co), Pr) :-
    integer(Co), integer(K), integer(S), Co > 0, K > 0, S > 0, !,
    Pad is (K - 1) // 2, H1 is (H + 2 * Pad - K) // S + 1, W1 is (W + 2 * Pad - K) // S + 1,
    ( K =< H, K =< W, S =< H, S =< W -> true ; rd_error(conv_too_large_for_its_map, P-conv(Co, K, S)-map(H, W)) ),
    Pr is K * K * C * Co + Co.
layer(flatten, _, map(H, W, C), _, vec(N), 0) :- !, N is H * W * C.
layer(join(side), _, vec(N), NSide, vec(N1), 0) :- !, N1 is N + NSide.
layer(dense(U), _, vec(N), _, vec(U), Pr) :- integer(U), U > 0, !, Pr is N * U + U.
layer(L, P, In, _, _, _) :- rd_error(policy_layer_does_not_fit, P-L-In).

% ppo(Options): every option known, schedules tabulated
learn_json(Model, P, ppo(Opts), J) :- !,
    ( is_list(Opts) -> true ; rd_error(bad_learn, learn(P, ppo(Opts))) ),
    Defaults = [envs-64, horizon-128, epochs-4, minibatch-512, discount-0.99, gae-0.95, clip-0.2,
                value_weight-0.5, entropy_weight-0.01, rate-3.0e-4, decisions-every(0.1),
                steps-1_000_000, seed-1, grad_clip-0.5, episode_limit-2000],
    forall(member(O, Opts), ( O =.. [K, _], memberchk(K-_, Defaults) -> true ; rd_error(unknown_learn_option, P-O) )),
    findall(K-V, ( member(K-D, Defaults), ( member(O, Opts), O =.. [K, V] -> true ; V = D ) ), KVs),
    memberchk(steps-Steps, KVs),
    model_module(Model, M),
    findall(K-VJ, ( member(K-V, KVs), option_json(Model, M, P, K, V, Steps, VJ) ), Pairs0),
    memberchk(decisions-Dec, KVs),
    (   Dec = every(T), number(T), T > 0 -> DT is max(1, round(T * 60))
    ;   rd_error(bad_decisions, P-Dec) ),
    dict_pairs(J0, learn, [method-"ppo", decision_ticks-DT|Pairs0]), J = J0.
learn_json(_, P, M, _) :- rd_error(unknown_learn_method, P-M).

% a schedule: a number, or a predicate Name(Step, Value) tabulated every 1000 steps
option_json(Model, M, P, K, V, Steps, J) :- K == rate, !,
    (   number(V) -> J = V
    ;   atom(V) -> N is Steps // 1000,
        findall(X, ( between(0, N, I), St is I * 1000, G =.. [V, St, X],
                     ( run_bounded(Model, findall(X, M:G, [X|_]), learn), number(X) -> true
                     ; rd_error(schedule_without_a_number, P-V-St) ) ), Xs),
        J = _{ every: 1000, values: Xs }
    ;   rd_error(bad_schedule, P-K-V) ).
option_json(_, _, _, decisions, every(T), _, _{ every: T }) :- !.
option_json(_, _, _, _, V, _, V).
