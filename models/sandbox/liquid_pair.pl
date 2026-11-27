% sandbox: liquid_pair
% title: Liquid
% about: Drops that evaporate from their surface and grow from the vapour.
% variant-of: liquid
% label: liq(liquid) = liquid
%
% The liquid module with evaporation and condensation written as pair
% reactions, for worlds with bonds (which run with pair reactions only).
% It is the same process as liquid.pl: every oriented bond is a proposal
% site, so a liquid cell with k neighbours that are not liquid evaporates
% at k times E / 8, which is E (8 - N) / 8 with N liquid neighbours, the
% site reaction's rate; likewise vapour condenses at C N / 8.
include('liquid_flow.pl').

r(liq(liquid), empty, liq(vapour), empty, R) :- liq_evaporation(E), R is E / 8.
r(liq(liquid), X, liq(vapour), X, R) :- core_thing(X), X \== liq(liquid), liq_evaporation(E), R is E / 8.
r(liq(vapour), liq(liquid), liq(liquid), liq(liquid), R) :- liq_condensation(C), R is C / 8.
