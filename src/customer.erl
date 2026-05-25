-module(customer).
-behaviour(gen_statem).

-moduledoc """
Customer process. State machine: waiting -> ordering -> eating -> done.

waiting:  Process exists; customer has not yet placed an order.
ordering: Order submitted to kitchen_manager; awaiting food delivery.
eating:   Food received; an internal timer simulates eating duration.
done:     Eating complete; process terminates normally.

In M2, kitchen_manager may not be present. If whereis(kitchen_manager)
returns undefined, the order_request message is dropped — the test harness
calls customer:receive_food/2 directly to advance state. In M3 kitchen_manager
is always present and drives the full lifecycle.
""".

-export([start_link/0, arrive/1, receive_food/2, status/1]).
-export([callback_mode/0, init/1, waiting/3, ordering/3, eating/3]).

-type customer_id() :: reference().
-type ticket_id()   :: reference().

-define(EAT_MIN_MS, 500).
-define(EAT_MAX_MS, 1500).

-record(data, {
    id        :: customer_id(),
    ticket_id :: ticket_id() | undefined
}).

-spec start_link() -> {ok, pid()} | {error, term()}.
start_link() ->
    gen_statem:start_link(?MODULE, [], []).

-spec arrive(pid()) -> ok.
arrive(CustomerPid) ->
    gen_statem:call(CustomerPid, arrive).

-spec receive_food(pid(), ticket_id()) -> ok.
receive_food(CustomerPid, TicketId) ->
    gen_statem:call(CustomerPid, {receive_food, TicketId}).

-spec status(pid()) -> {ok, waiting | ordering | eating | done}.
status(CustomerPid) ->
    gen_statem:call(CustomerPid, status).

callback_mode() ->
    [state_functions, state_enter].

init([]) ->
    Id = make_ref(),
    kitchen_logger:info(customer_arrived, #{module => customer, customer_id => Id}),
    {ok, waiting, #data{id = Id, ticket_id = undefined}}.

%% ---- waiting state --------------------------------------------------------

waiting(enter, _OldState, Data) ->
    kitchen_logger:info(state_enter, #{module => customer, customer_id => Data#data.id, state => waiting}),
    keep_state_and_data;

waiting({call, From}, arrive, Data) ->
    TicketId   = make_ref(),
    CustomerId = Data#data.id,
    submit_order(CustomerId, TicketId),
    kitchen_logger:info(order_submitted, #{
        module      => customer,
        customer_id => CustomerId,
        ticket_id   => TicketId
    }),
    {next_state, ordering, Data#data{ticket_id = TicketId}, [{reply, From, ok}]};

waiting({call, From}, status, _Data) ->
    {keep_state_and_data, [{reply, From, {ok, waiting}}]};

waiting(EventType, EventContent, Data) ->
    handle_common(EventType, EventContent, waiting, Data).

%% ---- ordering state -------------------------------------------------------

ordering(enter, _OldState, Data) ->
    kitchen_logger:info(state_enter, #{module => customer, customer_id => Data#data.id, state => ordering}),
    keep_state_and_data;

ordering({call, From}, {receive_food, _TicketId}, Data) ->
    EatMs = ?EAT_MIN_MS + rand:uniform(?EAT_MAX_MS - ?EAT_MIN_MS + 1) - 1,
    {next_state, eating, Data, [{reply, From, ok}, {state_timeout, EatMs, done}]};

ordering({call, From}, status, _Data) ->
    {keep_state_and_data, [{reply, From, {ok, ordering}}]};

ordering(EventType, EventContent, Data) ->
    handle_common(EventType, EventContent, ordering, Data).

%% ---- eating state ---------------------------------------------------------

eating(enter, _OldState, Data) ->
    kitchen_logger:info(state_enter, #{module => customer, customer_id => Data#data.id, state => eating}),
    keep_state_and_data;

eating(state_timeout, done, Data) ->
    kitchen_logger:info(customer_done, #{module => customer, customer_id => Data#data.id}),
    {stop, normal};

eating({call, From}, status, _Data) ->
    {keep_state_and_data, [{reply, From, {ok, eating}}]};

eating(EventType, EventContent, Data) ->
    handle_common(EventType, EventContent, eating, Data).

%% ---- internal helpers -----------------------------------------------------

submit_order(CustomerId, TicketId) ->
    case whereis(kitchen_manager) of
        undefined -> ok;
        KMPid     -> KMPid ! {order_request, CustomerId, TicketId}, ok
    end.

handle_common({call, From}, status, State, _Data) ->
    {keep_state_and_data, [{reply, From, {ok, State}}]};
handle_common(_EventType, _EventContent, _State, _Data) ->
    keep_state_and_data.
