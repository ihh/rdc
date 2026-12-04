:- module(rd_wasm, [ wasm_module_bytes/2,   % +module(...), -Bytes
                     f64_bytes/2,           % +Float, -Bytes (little-endian IEEE-754)
                     u32_bytes/2,
                     u64_bytes/2,
                     instr_count/2,         % +Instrs, -Count (static, nested bodies included)
                     encode_body/2          % +Instrs, -enc(String) (a function body encoded now)
                   ]).

/** <module> Minimal WebAssembly binary encoder (no external toolchain).

A module is

  module(Types, Funcs, Memory, Globals, Exports, Data)
    Types   = [func(Params, Results)]           valtypes: i32, i64, f64
    Funcs   = [fn(TypeIdx, Locals, Body)]       Locals: list of valtypes
    Memory  = mem(MinPages)
    Globals = [global(Type, Mutable, InitInstr)]
    Exports = [export(Name, func|memory|global, Index)]
    Data    = [data(Offset, Bytes)]

Instructions are Prolog terms such as local_get(0), i64_and, block(Body),
loop(Body), if(Then), if(Then, Else), br_if(1), i64_load(Offset).
*/

:- use_module(library(lists)).
:- use_module(library(apply)).

% The module is a string of bytes (code points 0..255), which a binary
% stream writes as they are: a list of 2.8 million byte codes is 67 MB of
% Prolog terms, the string 2.8 MB. Sections are built as open lists of
% items, each a byte or str(String), a run of bytes made compact as it is
% made (each function's code, each data segment's), and the items joined
% into one string at the end.
wasm_module_bytes(module(Types, Funcs, mem(Pages), Globals, Exports, Data), Bytes) :-
    phrase(( [0x00,0x61,0x73,0x6d, 0x01,0x00,0x00,0x00],
             section(1, vec(functype, Types)),
             section(3, vec(fn_type, Funcs)),
             section(5, ([0x01, 0x00], uleb(Pages))),
             section(6, vec(global, Globals)),
             section(7, vec(export, Exports)),
             section(10, vec(code, Funcs)),
             section(11, vec(data, Data)) ), Items),
    items_strings(Items, Strs), atomics_to_string(Strs, Bytes).

% runs of bytes as strings, and the strings among them as they are
items_strings([], []).
items_strings([str(S)|T], [S|Ss]) :- !, items_strings(T, Ss).
items_strings(L, [S|Ss]) :- byte_run(L, Run, Rest), string_codes(S, Run), items_strings(Rest, Ss).
byte_run([X|T], [X|R], Rest) :- integer(X), !, byte_run(T, R, Rest).
byte_run(Rest, [], Rest).

% (a section's body and a function's code are built as open lists, their
% lengths counted, and spliced into the output after the length: no copy)
section(Id, Body, S0, S) :-
    phrase(Body, Bs, T), open_length(Bs, T, 0, N),
    S0 = [Id|S1], phrase(uleb(N), S1, Bs), S = T.

% the number of bytes in an open list of items
open_length(L, T, N0, N) :-
    (   L == T -> N = N0
    ;   L = [X|L1], ( X = str(S) -> string_length(S, K), N1 is N0 + K ; N1 is N0 + 1 ),
        open_length(L1, T, N1, N) ).

byte(C) --> [C].
local_group(N-T) --> uleb(N), valtype(T).
fn_type(fn(T,_,_)) --> uleb(T).

list([]) --> [].
list([X|Xs]) --> [X], list(Xs).

vec(G, Xs) --> { length(Xs, N) }, uleb(N), items(G, Xs).
items(_, []) --> [].
items(G, [X|Xs]) --> call(G, X), !, items(G, Xs).   % (no choice point left per item)

functype(func(Ps, Rs)) --> [0x60], vec(valtype, Ps), vec(valtype, Rs).

valtype(i32) --> [0x7F].
valtype(i64) --> [0x7E].
valtype(f32) --> [0x7D].
valtype(f64) --> [0x7C].

global(global(T, Mut, Init)) --> valtype(T), ( { Mut == true } -> [1] ; [0] ), instr(Init), [0x0B].

export(export(Name, Kind, Idx)) -->
    { atom_codes(Name, Cs) }, vec(byte, Cs), kind(Kind), uleb(Idx).
kind(func) --> [0]. kind(memory) --> [2]. kind(global) --> [3].

code(fn(_, Locals, Body), S0, S) :-
    phrase(( locals(Locals), instrs(Body), [0x0B] ), Bs), bytes_string(Bs, Str),
    string_length(Str, N),
    phrase(uleb(N), S0, [str(Str)|S]).

%!  encode_body(+Instrs, -[enc(String, Count)]) is det.
%   Instructions encoded as soon as they are made, as one instruction
%   enc(String, Count) of their bytes and their static count (the pair functions of a model with many
%   units of code are the compile's largest terms as instruction lists,
%   and a string is far smaller); instr//1 writes the bytes as they are.
encode_body(Is, [enc(Str, N)]) :- phrase(instrs(Is), Bs), bytes_string(Bs, Str), instr_count(Is, N).

% byte codes, and encoded parts as str(String) among them, as one string
% (the parts joined by writing, with no recursion over their bytes)
% (the runs of byte codes between the parts made strings, and the
% strings joined: writing each byte to a stream cost a fifth of the code)
bytes_string(Bs, Str) :-
    (   memberchk(str(_), Bs)
    ->  byte_runs(Bs, Parts), atomics_to_string(Parts, Str)
    ;   string_codes(Str, Bs) ).
byte_runs([], []).
byte_runs([str(T)|Bs], [T|Ps]) :- !, byte_runs(Bs, Ps).
byte_runs([B|Bs], [S|Ps]) :- integer(B), take_codes([B|Bs], Cs, Rest), string_codes(S, Cs), byte_runs(Rest, Ps).
take_codes([B|Bs], [B|Cs], Rest) :- integer(B), !, take_codes(Bs, Cs, Rest).
take_codes(Rest, [], Rest).

% Locals are run-length grouped by type.
locals(Ls) --> { group_locals(Ls, Gs) }, vec(local_group, Gs).
group_locals([], []).
group_locals([T|Ts], [N-T|Gs]) :- take_same(T, Ts, 1, N, Rest), group_locals(Rest, Gs).
take_same(T, [T2|Ts], N0, N, Rest) :- T2 == T, !, N1 is N0+1, take_same(T, Ts, N1, N, Rest).
take_same(_, Rest, N, N, Rest).

% (strs(Strings): the segment's bytes as strings, in order)
data(data(Off, strs(Ss)), S0, S) :- !,
    phrase(( [0x00], instr(i32_const(Off)), [0x0B] ), S0, S1),
    strs_length(Ss, 0, N),
    phrase(uleb(N), S1, S2), str_items(Ss, S2, S).
data(data(Off, Bytes)) --> [0x00], instr(i32_const(Off)), [0x0B], { length(Bytes, N) }, uleb(N), list(Bytes).

strs_length([], N, N).
strs_length([X|Xs], N0, N) :- string_length(X, K), N1 is N0 + K, strs_length(Xs, N1, N).
str_items([], S, S).
str_items([X|Xs], [str(X)|S0], S) :- str_items(Xs, S0, S).

instrs([]) --> [].
instrs([enc(S, _)|Is]) --> !, [str(S)], instrs(Is).
instrs([I|Is]) --> instr(I), instrs(Is).

% One instruction, deterministically: the encodings below are tried by the
% instruction's functor, then the simple ones, and an instruction none of
% them knows is the code generator's error. (No choice point is left per
% instruction: they kept every module's frames alive until the end.)
instr(Op) --> instr1(Op), !.
instr(Op) --> { simple(Op, Code) }, !, [Code].
instr(Op) --> { throw(rd(unknown_wasm_instruction, Op)) }.

%% Structured control (block type: empty, or a single result type)
instr1(block(B))     --> [0x02, 0x40], instrs(B), [0x0B].
instr1(block(T, B))  --> [0x02], valtype(T), instrs(B), [0x0B].
instr1(loop(B))      --> [0x03, 0x40], instrs(B), [0x0B].
instr1(if(Th))       --> [0x04, 0x40], instrs(Th), [0x0B].
instr1(if(Th, El))   --> [0x04, 0x40], instrs(Th), [0x05], instrs(El), [0x0B].
instr1(br(L))        --> [0x0C], uleb(L).
instr1(br_if(L))     --> [0x0D], uleb(L).
instr1(br_table(Ls, D)) --> [0x0E], vec(uleb, Ls), uleb(D).
instr1(return)       --> [0x0F].
instr1(unreachable)  --> [0x00].
instr1(call(F))      --> [0x10], uleb(F).
instr1(drop)         --> [0x1A].
instr1(select)       --> [0x1B].
instr1(local_get(I)) --> [0x20], uleb(I).
instr1(local_set(I)) --> [0x21], uleb(I).
instr1(local_tee(I)) --> [0x22], uleb(I).
instr1(global_get(I)) --> [0x23], uleb(I).
instr1(global_set(I)) --> [0x24], uleb(I).
instr1(i32_load(O))  --> [0x28, 0x02], uleb(O).
instr1(i64_load(O))  --> [0x29, 0x03], uleb(O).
instr1(i32_load8_u(O)) --> [0x2D, 0x00], uleb(O).
instr1(i32_load16_u(O)) --> [0x2F, 0x01], uleb(O).
instr1(f64_load(O))  --> [0x2B, 0x03], uleb(O).
instr1(i32_store(O)) --> [0x36, 0x02], uleb(O).
instr1(i64_store(O)) --> [0x37, 0x03], uleb(O).
instr1(i32_store8(O)) --> [0x3A, 0x00], uleb(O).
instr1(f64_store(O)) --> [0x39, 0x03], uleb(O).
instr1(memory_size)  --> [0x3F, 0x00].
instr1(memory_grow)  --> [0x40, 0x00].
instr1(i32_const(N)) --> [0x41], sleb32(N).
instr1(i64_const(N)) --> [0x42], sleb64(N).
instr1(f64_const(F)) --> [0x44], { f64_bytes(F, Bs) }, list(Bs).

simple(i32_lt_s,0x48). simple(i32_gt_s,0x4A). simple(i32_ge_s,0x4E). simple(i64_shr_s,0x87).
simple(f64_neg,0x9A). simple(f64_floor,0x9C). simple(f64_sqrt,0x9F).
simple(i32_trunc_f64_u,0xAB). simple(f64_convert_i64_s,0xB9). simple(f64_convert_i32_s,0xB7).
simple(i64_reinterpret_f64,0xBD). simple(f64_reinterpret_i64,0xBF).
simple(i32_eqz,0x45). simple(i32_eq,0x46). simple(i32_ne,0x47).
simple(i32_lt_u,0x49). simple(i32_gt_u,0x4B). simple(i32_le_u,0x4D). simple(i32_ge_u,0x4F).
simple(i64_eqz,0x50). simple(i64_eq,0x51). simple(i64_ne,0x52).
simple(i64_lt_s,0x53). simple(i64_lt_u,0x54). simple(i64_gt_u,0x56). simple(i64_le_u,0x58). simple(i64_ge_u,0x5A).
simple(f64_abs,0x99). simple(f64_nearest,0x9E). simple(i64_trunc_f64_s,0xB0).
simple(f64_eq,0x61). simple(f64_ne,0x62). simple(f64_min,0xA4). simple(f64_max,0xA5). simple(f64_lt,0x63). simple(f64_gt,0x64). simple(f64_le,0x65). simple(f64_ge,0x66).
simple(i32_add,0x6A). simple(i32_sub,0x6B). simple(i32_mul,0x6C). simple(i32_div_u,0x6E).
simple(i32_rem_u,0x70). simple(i32_and,0x71). simple(i32_or,0x72). simple(i32_xor,0x73).
simple(i32_shl,0x74). simple(i32_shr_u,0x76).
simple(i64_add,0x7C). simple(i64_sub,0x7D). simple(i64_mul,0x7E). simple(i64_div_u,0x80).
simple(i64_rem_u,0x82). simple(i64_and,0x83). simple(i64_or,0x84). simple(i64_xor,0x85).
simple(i64_shl,0x86). simple(i64_shr_u,0x88).
simple(f64_add,0xA0). simple(f64_sub,0xA1). simple(f64_mul,0xA2). simple(f64_div,0xA3).
simple(i32_wrap_i64,0xA7). simple(i64_extend_i32_u,0xAD).
simple(f64_convert_i32_u,0xB8). simple(f64_convert_i64_u,0xBA).
% (the code lowering's integer comparisons and division, lib/rd_lower.pl)
simple(i32_ctz,0x68).   % (the key value of a mask, rd_codegen keyv_instrs)
simple(i32_le_s,0x4C). simple(i32_div_s,0x6D). simple(i32_rem_s,0x6F). simple(i32_shr_s,0x75).

%% LEB128
uleb(E) --> { N is E, ( N < 0 -> throw(rd(negative_unsigned_immediate, N)) ; true ) }, uleb1(N).
uleb1(N) --> { N < 0x80 }, !, [N].
uleb1(N) --> { B is (N /\ 0x7F) \/ 0x80, N1 is N >> 7 }, [B], uleb1(N1).

% Signed LEB128 of the two's-complement value; unsigned inputs above the
% signed maximum are reinterpreted (i64.const takes a signed immediate).
sleb32(E) --> { N0 is E, ( N0 >= 1 << 31 -> N is N0 - (1 << 32) ; N = N0 ) }, sleb(N).
sleb64(E) --> { N0 is E,
                ( ( N0 >= 1 << 64 ; N0 < -(1 << 63) ) -> throw(rd(i64_constant_out_of_range, N0)) ; true ),
                ( N0 >= 1 << 63 -> N is N0 - (1 << 64) ; N = N0 ) }, sleb(N).
sleb(N) -->
    { B0 is N /\ 0x7F, N1 is N >> 7 },
    (   { (N1 =:= 0, B0 /\ 0x40 =:= 0) ; (N1 =:= -1, B0 /\ 0x40 =\= 0) }
    ->  [B0]
    ;   { B is B0 \/ 0x80 }, [B], sleb(N1) ).

%% IEEE-754 binary64, little-endian. Normal numbers and zero only (rates are
%% nonnegative and finite; subnormals are rejected rather than mis-encoded).
f64_bytes(inf, Bytes) :- !, u64_bytes(0x7FF0000000000000, Bytes).   % +infinity
f64_bytes(F, Bytes) :-
    X is float(F),
    (   X =:= 0.0 -> Bits = 0
    ;   X < 0.0 -> Sign = 1, Y is -X, normal_bits(Y, B0), Bits is B0 \/ (Sign << 63)
    ;   normal_bits(X, Bits) ),
    u64_bytes(Bits, Bytes).

normal_bits(X, Bits) :-
    float_parts(X, M, 2, E),               % X = M * 2^E, 0.5 =< M < 1
    S is integer(M * 2.0**53),             % 2^52 =< S < 2^53, exact
    Biased is E - 1 + 1023,
    ( Biased >= 1, Biased =< 2046 -> true ; throw(rd(float_not_normal, X)) ),
    Bits is (Biased << 52) \/ (S - (1 << 52)).

u32_bytes(N, Bs) :- le_bytes(4, N, Bs).
u64_bytes(N, Bs) :-
    ( ( N >= 1 << 64 ; N < -(1 << 63) ) -> throw(rd(u64_out_of_range, N)) ; true ),
    le_bytes(8, N, Bs).
le_bytes(0, _, []) :- !.
le_bytes(K, N, [B|Bs]) :- B is N /\ 0xFF, N1 is N >> 8, K1 is K-1, le_bytes(K1, N1, Bs).

%% Static instruction count (structured bodies counted once).
instr_count(Is, N) :- instr_count(Is, 0, N).
instr_count([], N, N).
instr_count([I|Is], N0, N) :- icount(I, C), N1 is N0 + C, instr_count(Is, N1, N).
icount(enc(_, N), N) :- !.                    % (instructions encoded already: their count)
icount(block(B), N) :- !, instr_count(B, M), N is M+1.
icount(block(_,B), N) :- !, instr_count(B, M), N is M+1.
icount(loop(B), N) :- !, instr_count(B, M), N is M+1.
icount(if(T), N) :- !, instr_count(T, M), N is M+1.
icount(if(T,E), N) :- !, instr_count(T, M1), instr_count(E, M2), N is M1+M2+1.
icount(_, 1).
