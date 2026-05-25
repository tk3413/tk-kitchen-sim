-module(stove_pool).
-behaviour(gen_server).

-moduledoc """
Pool of stove processes with blocking checkout.

Callers that request a stove when the pool is exhausted are queued internally.
When a stove is returned via checkin/1, it is handed directly to the first
waiter rather than being placed back in the available list. This avoids a
queue->available->checkout round-trip and prevents starvation.

Checkout times out after 5 seconds and returns {error, timeout}.

checkin/1 is idempotent: calling it on a stove that is already available (or
that has crashed) is safe and returns ok.
""".

-export([start_link/1, checkout/0, checkin/1, available/0, total/0,
         resize/1, pool_status/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2]).

-type stove_id() :: pid().

-record(state, {
    available :: [stove_id()],
    in_use    :: #{stove_id() => true},
    waiters   :: queue:queue({gen_server:from(), reference(), reference()})
    %% Each waiter: {From, UniqueRef, TimerRef}
    %% UniqueRef prevents double-reply when cancel_timer loses the race.
}).

-define(CHECKOUT_TIMEOUT_MS, 5000).

-spec start_link(InitialCount :: pos_integer()) -> {ok, pid()} | {error, term()}.
start_link(InitialCount) ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [InitialCount], []).

-spec checkout() -> {ok, stove_id()} | {error, timeout}.
checkout() ->
    gen_server:call(?MODULE, checkout, ?CHECKOUT_TIMEOUT_MS + 1000).

-spec checkin(stove_id()) -> ok.
checkin(StovePid) ->
    gen_server:call(?MODULE, {checkin, StovePid}).

-spec available() -> non_neg_integer().
available() ->
    gen_server:call(?MODULE, available).

-spec total() -> non_neg_integer().
total() ->
    gen_server:call(?MODULE, total).

-spec resize(NewTotal :: pos_integer()) -> ok.
resize(NewTotal) ->
    gen_server:call(?MODULE, {resize, NewTotal}).

-spec pool_status() -> #{
    total     := non_neg_integer(),
    available := non_neg_integer(),
    in_use    := non_neg_integer(),
    waiters   := non_neg_integer()
}.
pool_status() ->
    gen_server:call(?MODULE, pool_status).

init([InitialCount]) ->
    Stoves = start_stoves(InitialCount),
    kitchen_logger:info(pool_started, #{module => stove_pool, count => InitialCount}),
    State = #state{
        available = Stoves,
        in_use    = #{},
        waiters   = queue:new()
    },
    {ok, State}.

handle_call(checkout, _From, #state{available = [Stove | Rest]} = State) ->
    NewInUse = maps:put(Stove, true, State#state.in_use),
    kitchen_logger:info(stove_checked_out, #{module => stove_pool, stove => Stove}),
    {reply, {ok, Stove}, State#state{available = Rest, in_use = NewInUse}};

handle_call(checkout, From, #state{available = []} = State) ->
    Ref  = make_ref(),
    TRef = erlang:send_after(?CHECKOUT_TIMEOUT_MS, self(), {checkout_timeout, Ref}),
    NewWaiters = queue:in({From, Ref, TRef}, State#state.waiters),
    {noreply, State#state{waiters = NewWaiters}};

handle_call({checkin, StovePid}, _From, State) ->
    NewInUse = maps:remove(StovePid, State#state.in_use),
    case queue:out(State#state.waiters) of
        {empty, _} ->
            kitchen_logger:info(stove_checked_in, #{module => stove_pool, stove => StovePid}),
            {reply, ok, State#state{
                available = [StovePid | State#state.available],
                in_use    = NewInUse
            }};
        {{value, {WaiterFrom, _Ref, TRef}}, RestWaiters} ->
            _ = erlang:cancel_timer(TRef),
            gen_server:reply(WaiterFrom, {ok, StovePid}),
            kitchen_logger:info(stove_dispatched_to_waiter, #{module => stove_pool, stove => StovePid}),
            {reply, ok, State#state{
                in_use  = maps:put(StovePid, true, NewInUse),
                waiters = RestWaiters
            }}
    end;

handle_call(available, _From, State) ->
    {reply, erlang:length(State#state.available), State};

handle_call(total, _From, State) ->
    {reply, erlang:length(State#state.available) + maps:size(State#state.in_use), State};

handle_call({resize, NewTotal}, _From, State) ->
    CurrentTotal = erlang:length(State#state.available) + maps:size(State#state.in_use),
    NewState = if
        NewTotal > CurrentTotal ->
            Extra = start_stoves(NewTotal - CurrentTotal),
            State#state{available = State#state.available ++ Extra};
        NewTotal < CurrentTotal ->
            %% Only remove from available (idle) stoves.
            ToRemove = min(CurrentTotal - NewTotal, erlang:length(State#state.available)),
            {Removing, Keeping} = lists:split(ToRemove, State#state.available),
            [exit(S, shutdown) || S <- Removing],
            State#state{available = Keeping};
        true ->
            State
    end,
    {reply, ok, NewState};

handle_call(pool_status, _From, State) ->
    Avail = erlang:length(State#state.available),
    InUse = maps:size(State#state.in_use),
    {reply, #{
        total     => Avail + InUse,
        available => Avail,
        in_use    => InUse,
        waiters   => queue:len(State#state.waiters)
    }, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info({checkout_timeout, Ref}, State) ->
    case find_and_remove_waiter(Ref, State#state.waiters) of
        {found, From, NewWaiters} ->
            gen_server:reply(From, {error, timeout}),
            {noreply, State#state{waiters = NewWaiters}};
        not_found ->
            %% Already dispatched; cancel_timer lost the race. Ignore.
            {noreply, State}
    end;

handle_info(_Msg, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

start_stoves(Count) ->
    [begin {ok, Pid} = stove:start_link(), Pid end
     || _ <- lists:seq(1, Count)].

find_and_remove_waiter(Ref, Waiters) ->
    find_and_remove_waiter(Ref, Waiters, queue:new()).

find_and_remove_waiter(Ref, Waiters, Acc) ->
    case queue:out(Waiters) of
        {empty, _} ->
            not_found;
        {{value, {From, Ref, _TRef}}, Rest} ->
            NewWaiters = queue:join(queue:reverse(Acc), Rest),
            {found, From, NewWaiters};
        {{value, Item}, Rest} ->
            find_and_remove_waiter(Ref, Rest, queue:in(Item, Acc))
    end.
