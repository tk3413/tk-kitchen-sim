-module(stove_pool_SUITE).
-behaviour(ct_suite).

-export([all/0, suite/0, init_per_suite/1, end_per_suite/1]).
-export([checkout_returns_a_stove_pid/1,
         checkin_restores_availability/1,
         available_count_tracks_checkouts/1,
         pool_exhaustion_causes_timeout/1,
         checkin_is_idempotent/1,
         resize_grows_pool/1]).

suite() ->
    [{timetrap, {seconds, 60}}].

all() ->
    [checkout_returns_a_stove_pid,
     checkin_restores_availability,
     available_count_tracks_checkouts,
     pool_exhaustion_causes_timeout,
     checkin_is_idempotent,
     resize_grows_pool].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(kitchen_sim),
    Config.

end_per_suite(_Config) ->
    application:stop(kitchen_sim),
    ok.

%% DoD: checkout returns a live stove pid
checkout_returns_a_stove_pid(_Config) ->
    {ok, StovePid} = stove_pool:checkout(),
    true = is_pid(StovePid),
    true = is_process_alive(StovePid),
    ok = stove_pool:checkin(StovePid).

%% DoD: checkin restores availability
checkin_restores_availability(_Config) ->
    Before = stove_pool:available(),
    {ok, StovePid} = stove_pool:checkout(),
    During = stove_pool:available(),
    ok = stove_pool:checkin(StovePid),
    After = stove_pool:available(),
    true = During < Before,
    Before = After.

%% DoD: available() and total() track state correctly
available_count_tracks_checkouts(_Config) ->
    Total = stove_pool:total(),
    {ok, S1} = stove_pool:checkout(),
    {ok, S2} = stove_pool:checkout(),
    2 = Total - stove_pool:available(),
    ok = stove_pool:checkin(S1),
    ok = stove_pool:checkin(S2),
    Total = stove_pool:total().

%% DoD: checkout times out when pool is exhausted
pool_exhaustion_causes_timeout(_Config) ->
    Total = stove_pool:total(),
    Stoves = [begin {ok, P} = stove_pool:checkout(), P end
              || _ <- lists:seq(1, Total)],
    0 = stove_pool:available(),
    %% next checkout must time out (pool is a fresh test pool with short timeout)
    {error, timeout} = stove_pool:checkout(),
    [stove_pool:checkin(P) || P <- Stoves].

%% DoD: checkin is idempotent — safe to call twice on the same stove
checkin_is_idempotent(_Config) ->
    {ok, StovePid} = stove_pool:checkout(),
    ok = stove_pool:checkin(StovePid),
    ok = stove_pool:checkin(StovePid).

%% DoD: resize/1 grows the pool
resize_grows_pool(_Config) ->
    Before = stove_pool:total(),
    ok = stove_pool:resize(Before + 2),
    After = stove_pool:total(),
    true = After > Before,
    ok = stove_pool:resize(Before).
