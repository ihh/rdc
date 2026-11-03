% Control: farmers cannot harvest, carry, feed others or sow, so farming
% confers no advantage.
include('parameters.pl').
include('core.pl').
override(none, 0).
override(harvest, 0).
override(eat_cargo, 0).
override(give, 0).
override(sow, 0).
