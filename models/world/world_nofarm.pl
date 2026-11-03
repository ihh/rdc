% Control: farmers cannot harvest, carry or feed others, so farming
% confers no advantage.
include('parameters.pl').
include('core.pl').
override(none, 0).
override(harvest, 0).
override(eat_cargo, 0).
override(give, 0).
