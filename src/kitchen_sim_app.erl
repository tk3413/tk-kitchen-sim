-module(kitchen_sim_app).
-behaviour(application).

-moduledoc """
OTP Application callback for kitchen_sim.

Starts and stops the root supervision tree. The application module is the
entry point wired up via `mod` in kitchen_sim.app.src. It delegates all
process supervision to kitchen_sim_sup.
""".

-export([start/2, stop/1]).

-spec start(normal | {failover, node()} | {takeover, node()}, []) ->
    {ok, pid()} | {error, term()}.
start(_StartType, _StartArgs) ->
    kitchen_sim_sup:start_link().

-spec stop([]) -> ok.
stop(_State) ->
    ok.
