-module(stove).
-behaviour(gen_server).

-moduledoc """
A single cooking surface.

Tracks whether it is free or in use. The cook/2 function is synchronous from
the caller's perspective: it returns only when the simulated cook time elapses.
Internally this uses erlang:send_after so the stove gen_server remains
responsive to status queries while a cook is in progress.
""".

-export([start_link/0, cook/2, status/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-type stove_id() :: pid().
-type cook_ms()  :: non_neg_integer().

-record(state, {
    status :: free | {in_use, erlang:timestamp()}
}).

-spec start_link() -> {ok, stove_id()} | {error, term()}.
start_link() ->
    gen_server:start_link(?MODULE, [], []).

-spec cook(stove_id(), cook_ms()) -> ok | {error, in_use | crashed}.
cook(StovePid, Duration) ->
    gen_server:call(StovePid, {cook, Duration}, Duration + 5000).

-spec status(stove_id()) -> free | {in_use, StartedAt :: erlang:timestamp()}.
status(StovePid) ->
    gen_server:call(StovePid, status).

init([]) ->
    {ok, #state{status = free}}.

handle_call({cook, _Duration}, _From, #state{status = {in_use, _}} = State) ->
    {reply, {error, in_use}, State};

handle_call({cook, Duration}, From, #state{status = free} = State) ->
    %% Delayed reply: send a message to self when the timer fires,
    %% then reply to From from handle_info. This keeps the gen_server
    %% responsive to status queries during the cook window.
    erlang:send_after(Duration, self(), {cook_done, From}),
    {noreply, State#state{status = {in_use, erlang:timestamp()}}};

handle_call(status, _From, State) ->
    {reply, State#state.status, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info({cook_done, From}, State) ->
    gen_server:reply(From, ok),
    {noreply, State#state{status = free}};

handle_info(_Msg, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.
