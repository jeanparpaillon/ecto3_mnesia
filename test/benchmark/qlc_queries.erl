%% The reference of the join in `mix benchmark`: QLC as a developer would
%% write it. `=:=` on the key, and on the indexed parent_id, is what lets QLC
%% read by key and join by lookup rather than traverse the tables: with `==`
%% it scans both (docs/performance.md §3). `info/1` shows the plan.
-module(qlc_queries).

-include_lib("stdlib/include/qlc.hrl").

-export([join/1, info/1]).

join(Parent) ->
    qlc:e(handle(Parent)).

info(Parent) ->
    qlc:info(handle(Parent)).

handle(Parent) ->
    qlc:q([
        {P, C}
     || P <- mnesia:table(test_table),
        element(2, P) =:= Parent,
        C <- mnesia:table(child_table),
        element(3, C) =:= element(2, P)
    ]).
