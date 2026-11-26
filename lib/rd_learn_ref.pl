:- module(rd_learn_ref, [ ref_forward/6,     % +Layers, +Params, +In, +Side, -Logits, -Value
                          ref_loss/9,        % +Logits, +Value, +Presses, +OldLogp, +Adv, +Ret, +Coefs, -Loss, -Parts
                          ref_gae/8,         % +Rewards, +Values, +Done, +Last, +Discount, +Lambda, -Adv, -Ret
                          ref_main/1         % +JsonFile: the test driver (tests/test_learn.mjs)
                        ]).

/** <module> A Prolog reference of the policy-value network and its loss.

The definitions of runtime/rd_nn_ref.mjs, written a second time, as
directly as possible, for tiny networks: the JavaScript reference must
agree with this one (tests/test_learn.mjs), and the GPU kernels with the
JavaScript.

A map is map(H, W, C, T), T a term whose argument (I*W + J)*C + Ch + 1 is
the value at row I, column J, channel Ch; outside the map it is 0 (the
zero padding). A vector is vec(N, T), argument I + 1. Params is a term
whose argument I + 1 is parameter I, laid out as lib/rd_agent.pl says:
layer by layer, weights then biases.

  embed(E)        conv(E, 1, 1)
  conv(C, K, S)   out(I, J, O) = relu(b(O) + sum of in(I*S+KI-P, J*S+KJ-P, Ch) w(KI, KJ, Ch, O)),
                  P = (K-1)//2
  flatten, join(side), dense(U), heads(Hs)
*/

:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(aggregate)).
:- use_module(library(http/json)).

relu(X, Y) :- Y is max(0.0, X).

at(map(H, W, C, T), I, J, Ch, V) :-
    (   I >= 0, I < H, J >= 0, J < W -> K is (I * W + J) * C + Ch + 1, arg(K, T, V)
    ;   V = 0.0 ).
param(Ps, I, V) :- I1 is I + 1, arg(I1, Ps, V).
vec_at(vec(_, T), I, V) :- I1 is I + 1, arg(I1, T, V).
term_of(Xs, T) :- T =.. [v|Xs].

% ref_forward(+Layers, +Params, +In, +Side, -Logits, -Value): Layers the op
% terms after cells/1, In the cell map, Side a list.
ref_forward(Layers, Params, In, Side, Logits, Value) :-
    forward(Layers, Params, 0, In, Side, Out),
    last(Layers, heads(Hs)),
    Out = vec(_, T), T =.. [_|Os],
    split_heads(Hs, Os, Logits, Value).

split_heads([], [], _, _).
split_heads([keys|Hs], Os, Logits, Value) :- head_size(keys, _, NK), length(Logits, NK), append(Logits, Rest, Os), split_heads(Hs, Rest, _, Value).
split_heads([value|Hs], [V|Os], Logits, V) :- split_heads(Hs, Os, Logits, _).

forward([], _, _, X, _, X).
forward([L|Ls], Ps, Off, X, Side, Out) :- layer(L, Ps, Off, Off1, X, Side, Y), forward(Ls, Ps, Off1, Y, Side, Out).

layer(embed(E), Ps, Off, Off1, X, _, Y) :- layer(conv(E, 1, 1), Ps, Off, Off1, X, _, Y).
layer(conv(Co, K, S), Ps, Off, Off1, X, _, map(H1, W1, Co, T)) :-
    X = map(H, W, C, _), P is (K - 1) // 2,
    H1 is (H + 2 * P - K) // S + 1, W1 is (W + 2 * P - K) // S + 1,
    Bias is Off + K * K * C * Co, Off1 is Bias + Co,
    findall(V, ( between(1, H1, I1), I is I1 - 1, between(1, W1, J1), J is J1 - 1, between(1, Co, O1), O is O1 - 1,
                 param(Ps, Bias + O, B),
                 aggregate_all(sum(XV * WV),
                               ( between(1, K, KI1), KI is KI1 - 1, between(1, K, KJ1), KJ is KJ1 - 1, between(1, C, Ch1), Ch is Ch1 - 1,
                                 R is I * S + KI - P, Q is J * S + KJ - P, at(X, R, Q, Ch, XV),
                                 param(Ps, Off + ((KI * K + KJ) * C + Ch) * Co + O, WV) ),
                               Sum),
                 relu(B + Sum, V) ),
            Vs),
    term_of(Vs, T).
layer(flatten, _, Off, Off, map(H, W, C, T), _, vec(N, T)) :- N is H * W * C.
layer(join(side), _, Off, Off, vec(_, T), Side, vec(N, T1)) :-
    T =.. [_|Xs], append(Xs, Side, Ys), length(Ys, N), term_of(Ys, T1).
layer(dense(U), Ps, Off, Off1, X, _, vec(U, T)) :-
    X = vec(N, _), Bias is Off + N * U, Off1 is Bias + U,
    findall(V, ( between(1, U, U1), Ui is U1 - 1, param(Ps, Bias + Ui, B),
                 aggregate_all(sum(XV * WV), ( between(1, N, N1), Ni is N1 - 1, vec_at(X, Ni, XV), param(Ps, Off + Ni * U + Ui, WV) ), Sum),
                 relu(B + Sum, V) ),
            Vs),
    term_of(Vs, T).
layer(heads(Hs), Ps, Off, Off1, X, _, vec(M, T)) :-
    X = vec(N, _),
    heads(Hs, Ps, Off, Off1, X, N, Vs), length(Vs, M), term_of(Vs, T).

% each head: N x n weights then n biases; keys has a logit per key
heads([], _, Off, Off, _, _, []).
heads([H|Hs], Ps, Off, Off1, X, N, Vs) :-
    head_size(H, Ps, NO),
    Bias is Off + N * NO, Off2 is Bias + NO,
    findall(V, ( between(1, NO, K1), K is K1 - 1, param(Ps, Bias + K, B),
                 aggregate_all(sum(XV * WV), ( between(1, N, N1), Ni is N1 - 1, vec_at(X, Ni, XV), param(Ps, Off + Ni * NO + K, WV) ), Sum),
                 V is B + Sum ),
            V0s),
    heads(Hs, Ps, Off2, Off1, X, N, V1s), append(V0s, V1s, Vs).

head_size(keys, _, NK) :- nb_getval(rd_learn_keys, NK).
head_size(value, _, 1).

%% the loss

log_sigmoid(Z, L) :- L is min(Z, 0) - log(1 + exp(-abs(Z))).
sigmoid(Z, P) :- P is 1 / (1 + exp(-Z)).

% the log-probability of a press pattern: a Bernoulli per key
press_logp([], [], 0).
press_logp([Z|Zs], [A|As], L) :-
    ( A =:= 1 -> log_sigmoid(Z, L0) ; NZ is -Z, log_sigmoid(NZ, L0) ),
    press_logp(Zs, As, L1), L is L0 + L1.

% the sum of the keys' Bernoulli entropies
entropy([], 0).
entropy([Z|Zs], E) :-
    sigmoid(Z, P), log_sigmoid(Z, L1), NZ is -Z, log_sigmoid(NZ, L0),
    entropy(Zs, E1), E is E1 - (P * L1 + (1 - P) * L0).

% ref_loss(+Logits, +Value, +Presses, +OldLogp, +Adv, +Ret, coefs(Clip, VW, EW), -Loss, -Parts)
ref_loss(Zs, V, As, OldLogp, Adv, Ret, coefs(Clip, VW, EW), Loss, parts(Policy, VLoss, Entropy)) :-
    press_logp(Zs, As, Logp),
    Ratio is exp(Logp - OldLogp),
    Clipped is min(max(Ratio, 1 - Clip), 1 + Clip),
    Policy is -min(Ratio * Adv, Clipped * Adv),
    VLoss is VW * (V - Ret) ** 2 / 2,
    entropy(Zs, Entropy),
    Loss is Policy + VLoss - EW * Entropy.

%% advantages

% ref_gae(+Rewards, +Values, +Done, +Last, +Discount, +Lambda, -Adv, -Ret): one
% game's T steps, in time order; Done: 1 where the game ended after the step;
% Last: the value after the final step.
ref_gae(Rs, Vs, Ds, Last, G, L, Adv, Ret) :-
    reverse(Rs, RR), reverse(Vs, RV), reverse(Ds, RD),
    gae_back(RR, RV, RD, Last, 0, G, L, RA),
    reverse(RA, Adv), maplist([A, V, R]>>(R is A + V), Adv, Vs, Ret).

gae_back([], [], [], _, _, _, _, []).
gae_back([R|Rs], [V|Vs], [D|Ds], Next, A0, G, L, [A|As]) :-
    Keep is 1 - D,
    Delta is R + G * Next * Keep - V,
    A is Delta + G * L * Keep * A0,
    gae_back(Rs, Vs, Ds, V, A, G, L, As).

%% the test driver

% ref_main(+File): File is JSON: layers (op terms as strings), cells
% [H, W, C], keys, params, samples [{cells, side, presses, old_logp, adv,
% ret}], coefs [clip, value_weight, entropy_weight], games [{rewards,
% values, done, last}], discount, lambda. Prints JSON: per sample logits,
% value, loss; per game adv, ret.
ref_main(File) :-
    setup_call_cleanup(open(File, read, S), json_read_dict(S, J), close(S)),
    maplist([LS, L]>>term_string(L, LS), J.layers, Layers),
    J.cells = [H, W, C], nb_setval(rd_learn_keys, J.keys),
    term_of(J.params, Ps), J.coefs = [Clip, VW, EW],
    findall(_{ logits: Zs, value: V, loss: Loss },
            ( member(Sm, J.samples), term_of(Sm.cells, CT),
              ref_forward(Layers, Ps, map(H, W, C, CT), Sm.side, Zs, V),
              ref_loss(Zs, V, Sm.presses, Sm.old_logp, Sm.adv, Sm.ret, coefs(Clip, VW, EW), Loss, _) ),
            Outs),
    findall(_{ adv: A, ret: R },
            ( member(Gm, J.games), ref_gae(Gm.rewards, Gm.values, Gm.done, Gm.last, J.discount, J.lambda, A, R) ),
            Games),
    json_write_dict(current_output, _{ samples: Outs, games: Games }, [width(0)]), nl.
