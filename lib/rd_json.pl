:- module(rd_json, [ json_write_compact/3    % +Stream, +Dict, +Width
                   ]).

/** <module> The JSON writer for model.json and agent.json.

The same bytes as library(http/json)'s json_write_dict(Stream, Dict,
[width(Width)]) for the terms the compiler writes (dicts, lists, numbers,
atoms, strings, and true, false and null), in a third of the time: the
library's writer keeps its layout state in a record, tries a hook and the
option lookups for every value, and measures each list and object for
the line before writing it. The layout is the library's: a list or object
that fits on the rest of the line (Width, counting from the indent) is
written on one line, "[a, b, c ]" and "{"k":v, "k":v}"; otherwise one item
per line, indented by 2 more, with a tab for every 8 columns of indent,
and a space before a list or object that does not start a line.
*/

:- use_module(library(http/json)).

json_write_compact(S, Term, Width) :- jw(Term, S, 0, Width).

% jw(+Term, +Stream, +Indent, +Width): Width 0 is one line
jw(T, S, Ind, W) :-
    (   is_dict(T)
    ->  dict_pairs(T, _, Pairs), jw_object(Pairs, S, Ind, W)
    ;   is_list(T)
    ->  space_unless_margin(S, Ind),
        put_char(S, '['),
        (   ( W =:= 0 ; L0 is Ind + 2, L0 =< W, array_len(T, W, L0, _) )
        ->  jw_array_hor(T, S, Ind),
            put_char(S, ']')
        ;   Ind2 is Ind + 2,
            jw_array_ver(T, S, Ind2, W),
            json:json_write_indent(S, Ind, 8),
            put_char(S, ']') )
    ;   number(T) -> ( rational(T), \+ integer(T) -> F is float(T), write(S, F) ; write(S, T) )
    ;   T == true -> write(S, true)
    ;   T == false -> write(S, false)
    ;   T == null -> write(S, null)
    ;   ( atom(T) ; string(T) ) -> json:json_write_string(S, T)
    ;   type_error(json_term, T) ).

jw_object(Pairs, S, Ind, W) :-
    space_unless_margin(S, Ind),
    put_char(S, '{'),
    (   ( W =:= 0 ; L0 is Ind + 2, L0 =< W, pairs_len(Pairs, W, L0, _) )
    ->  jw_pairs_hor(Pairs, S, Ind),
        put_char(S, '}')
    ;   Ind2 is Ind + 2,
        jw_pairs_ver(Pairs, S, Ind2, W),
        json:json_write_indent(S, Ind, 8),
        put_char(S, '}') ).

% (one line: the indent stays, the width is 0)
jw_pairs_hor([], _, _).
jw_pairs_hor([K-V|T], S, Ind) :-
    json:json_write_string(S, K), put_char(S, ':'),
    jw(V, S, Ind, 0),
    (   T == [] -> true
    ;   write(S, ', '), jw_pairs_hor(T, S, Ind) ).

jw_pairs_ver([], _, _, _).
jw_pairs_ver([K-V|T], S, Ind, W) :-
    json:json_write_indent(S, Ind, 8),
    json:json_write_string(S, K), put_char(S, ':'),
    jw(V, S, Ind, W),
    (   T == [] -> true
    ;   put_char(S, ','), jw_pairs_ver(T, S, Ind, W) ).

jw_array_hor([], _, _).
jw_array_hor([H|T], S, Ind) :-
    jw(H, S, Ind, 0),
    (   T == [] -> put_char(S, ' ')
    ;   write(S, ', '), jw_array_hor(T, S, Ind) ).

jw_array_ver([], _, _, _).
jw_array_ver([H|T], S, Ind, W) :-
    json:json_write_indent(S, Ind, 8),
    jw(H, S, Ind, W),
    (   T == [] -> true
    ;   put_char(S, ','), jw_array_ver(T, S, Ind, W) ).

% (the library's space_if_not_at_left_margin/2)
space_unless_margin(S, Ind) :-
    line_position(S, Pos),
    ( ( Pos =:= 0 ; Pos =:= Ind ) -> true ; put_char(S, ' ') ).

% The print length on one line, failing past Max (json_print_length/5)
plen(T, Max, L0, L) :-
    (   is_dict(T) -> dict_pairs(T, _, Pairs), L1 is L0 + 2, L1 =< Max, pairs_len(Pairs, Max, L1, L)
    ;   is_list(T) -> L1 is L0 + 2, L1 =< Max, array_len(T, Max, L1, L)
    ;   T == null -> L is L0 + 4, L =< Max
    ;   T == false -> L is L0 + 5, L =< Max
    ;   T == true -> L is L0 + 4, L =< Max
    ;   number(T) -> write_length(T, AL, []), L is L0 + AL, L =< Max
    ;   atom(T) -> atom_length(T, AL), L is L0 + AL + 2, L =< Max
    ;   string(T) -> string_length(T, AL), L is L0 + AL + 2, L =< Max
    ;   write_length(T, AL, []), L is L0 + AL + 2, L =< Max ).

pairs_len([], _, L, L).
pairs_len([K-V|T], Max, L0, L) :-
    key_len(K, L0, L1), L2 is L1 + 2, L2 =< Max,
    plen(V, Max, L2, L3),
    (   T == [] -> L = L3
    ;   L4 is L3 + 2, L4 =< Max, pairs_len(T, Max, L4, L) ).
key_len(K, L0, L) :- ( atom(K) -> atom_length(K, N) ; string(K) -> string_length(K, N) ; write_length(K, N, []) ), L is L0 + N + 2.

array_len([], _, L, L).
array_len([H|T], Max, L0, L) :-
    plen(H, Max, L0, L1),
    (   T == [] -> L = L1
    ;   L2 is L1 + 2, L2 =< Max, array_len(T, Max, L2, L) ).
