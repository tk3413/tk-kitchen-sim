-module(customer_sup).
-behaviour(supervisor).

-moduledoc """
Dynamic supervisor for customer processes.

Uses simple_one_for_one strategy. Customers are transient — a customer that
reaches the done state exits normally and is not restarted. A customer that
crashes unexpectedly is restarted by the supervisor.
""".

-export([start_link/0, start_customer/0]).
-export([init/1]).

-spec start_link() -> {ok, pid()} | {error, term()}.
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-spec start_customer() -> {ok, pid()} | {error, term()}.
start_customer() ->
    supervisor:start_child(?MODULE, []).

init([]) ->
    SupFlags = #{
        strategy  => simple_one_for_one,
        intensity => 100,
        period    => 60
    },
    ChildSpec = #{
        id      => customer,
        start   => {customer, start_link, []},
        restart => transient,
        shutdown => 5000,
        type    => worker,
        modules => [customer]
    },
    {ok, {SupFlags, [ChildSpec]}}.
