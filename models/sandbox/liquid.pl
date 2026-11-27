% sandbox: liquid
% title: Liquid
% about: Drops that evaporate from their surface and grow from the vapour.
% variant-with-bonds: liquid_pair
% label: liq(liquid) = liquid
%
% A liquid that keeps together (models/test/liquid.pl): a liquid cell
% evaporates at a rate proportional to the share of its eight neighbours
% that are not liquid (tally/2, a site reaction), so a cell deep in a drop
% never does and a lone droplet soon does; vapour condenses back at a rate
% proportional to its liquid neighbours. Small drops evaporate and large
% ones grow from the vapour. Site reactions cannot yet be combined with
% bonds, so with a bond module the page uses liquid_pair.pl instead, which
% writes the same rates as pair reactions.
include('liquid_flow.pl').

r(liq(liquid), liq(vapour), R) :- tally(liq(liquid), N), liq_evaporation(E), R is E * (8 - N) / 8.
r(liq(vapour), liq(liquid), R) :- tally(liq(liquid), N), liq_condensation(C), R is C * N / 8.
