# tk-kitchen-sim: Interface Contracts

This document defines the public API for every module. No implementation details. No internal functions. Specs are Erlang-style; types are defined where they appear first and reused thereafter.

The rule: if it is not in this document, it is private. Private functions are not tested directly.

---

## Type Aliases

```erlang
-type ticket_id()    :: reference().
-type customer_id()  :: reference().
-type worker_id()    :: pid().
-type stove_id()     :: pid().
-type metric_name()  :: atom().
-type scenario()     :: baseline | stove_bottleneck | worker_bottleneck | queue_flood | cascade.
-type cook_ms()      :: non_neg_integer().         %% simulated cook duration in ms
-type rate_per_min() :: pos_integer().
```

---

## `kitchen_sim_app`

OTP Application callback. No public API beyond the application behaviour.

```erlang
%% Called by the OTP application controller.
-spec start(normal, []) -> {ok, pid()} | {error, term()}.
-spec stop([])           -> ok.
```

---

## `kitchen_sim_sup`

Root supervisor. One_for_one strategy. Starts all top-level supervised children.

```erlang
%% Called by kitchen_sim_app. Not called directly.
-spec start_link() -> {ok, pid()} | {error, term()}.
```

Children started (in order):
1. `metrics` (worker)
2. `kitchen_telemetry` (worker)
3. `ticket_queue` (worker)
4. `stove_pool` (worker)
5. `worker_sup` (supervisor)
6. `customer_sup` (supervisor)
7. `kitchen_manager` (worker)
8. `sim_controller` (worker)

---

## `customer_sup`

Dynamic supervisor for customer processes. Strategy: `simple_one_for_one`.

```erlang
-spec start_link()          -> {ok, pid()} | {error, term()}.
-spec start_customer()      -> {ok, pid()} | {error, term()}.
%% Starts one customer process. Returns the customer's pid.
%% The customer immediately enters the 'waiting' state.
```

---

## `customer`

`gen_statem` with callback mode `state_functions`.

### States

```
waiting → ordering → eating → done
```

- `waiting`: Process exists; customer has not yet submitted an order.
- `ordering`: Order submitted to kitchen_manager; awaiting food.
- `eating`: Food received; timer running.
- `done`: Eating complete; process terminates normally.

### Public API

```erlang
-spec arrive(pid()) -> ok.
%% Signals the customer to leave the 'waiting' state and submit an order.
%% Sends an async event to the customer process.

-spec receive_food(pid(), ticket_id()) -> ok.
%% Delivered by kitchen_manager when the order for TicketId is complete.
%% Transitions customer from 'ordering' to 'eating'.

-spec status(pid()) -> {ok, waiting | ordering | eating | done}.
%% Synchronous query. Returns current state.
```

### Messages Emitted (to kitchen_manager)

```erlang
{order_request, CustomerId :: customer_id(), TicketId :: ticket_id()}
%% Sent when customer transitions from waiting → ordering.
```

---

## `ticket_queue`

`gen_server`. Manages a FIFO queue of pending tickets. State is also mirrored in an ETS table for crash recovery.

### Types

```erlang
-type ticket() :: #{
    id         := ticket_id(),
    customer   := customer_id(),
    submitted  := erlang:timestamp(),
    priority   := normal | high
}.
```

### Public API

```erlang
-spec start_link() -> {ok, pid()} | {error, term()}.

-spec push(ticket()) -> ok.
%% Appends a ticket to the back of the queue.
%% Always succeeds; queue is unbounded (backpressure via metrics).

-spec pop() -> {ok, ticket()} | empty.
%% Removes and returns the front ticket.
%% Returns 'empty' if the queue has no tickets.

-spec peek() -> {ok, ticket()} | empty.
%% Returns the front ticket without removing it.

-spec length() -> non_neg_integer().
%% Returns the current queue depth.

-spec flush() -> [ticket()].
%% Removes and returns all tickets. Used during fault recovery only.
```

---

## `worker_sup`

Dynamic supervisor for worker (cook) processes. Strategy: `simple_one_for_one`.

```erlang
-spec start_link()       -> {ok, pid()} | {error, term()}.
-spec start_worker()     -> {ok, worker_id()} | {error, term()}.
%% Starts one worker process in the 'idle' state.

-spec stop_worker(worker_id()) -> ok | {error, not_found}.
%% Gracefully terminates a worker. If the worker is cooking, the ticket
%% is requeued before termination.

-spec list_workers() -> [worker_id()].
%% Returns pids of all currently running workers.
```

---

## `worker`

`gen_server`. Represents one cook. Accepts one ticket at a time. Checks out a stove, cooks, returns stove, notifies manager.

### States (internal, visible via `status/1`)

```
idle → cooking → plating → idle
```

### Public API

```erlang
-spec start_link(worker_id()) -> {ok, pid()} | {error, term()}.

-spec assign_ticket(worker_id(), ticket()) -> ok | {error, busy}.
%% Assigns a ticket to this worker. Returns {error, busy} if worker is
%% already processing a ticket. kitchen_manager checks status before calling.

-spec status(worker_id()) -> {ok, idle | cooking | plating}.
%% Synchronous query. Returns current state.

-spec stats(worker_id()) -> #{
    tickets_completed := non_neg_integer(),
    tickets_failed    := non_neg_integer(),
    avg_cook_ms       := non_neg_integer(),
    current_ticket    := ticket_id() | none
}.
%% Returns lifetime statistics for this worker.
```

### Messages Emitted (to kitchen_manager)

```erlang
{worker_idle, WorkerId :: worker_id()}
%% Sent when worker returns to idle after completing or failing a ticket.

{ticket_complete, WorkerId :: worker_id(), TicketId :: ticket_id()}
%% Sent when the ticket is plated and ready.

{ticket_failed, WorkerId :: worker_id(), TicketId :: ticket_id(), Reason :: term()}
%% Sent when the worker crashes or the stove fails during cooking.
```

---

## `stove_pool`

`gen_server`. Manages a fixed pool of stove processes. Callers block on checkout if no stoves are free.

### Public API

```erlang
-spec start_link(InitialCount :: pos_integer()) -> {ok, pid()} | {error, term()}.

-spec checkout() -> {ok, stove_id()} | {error, timeout}.
%% Reserves an available stove. Blocks up to 30s before returning timeout.
%% The calling worker owns the stove until checkin/1 is called.

-spec checkin(stove_id()) -> ok.
%% Returns a stove to the pool. Idempotent — safe to call on a crashed stove.

-spec available() -> non_neg_integer().
%% Count of stoves currently not checked out.

-spec total() -> non_neg_integer().
%% Total stoves in the pool (available + checked out).

-spec resize(NewTotal :: pos_integer()) -> ok.
%% Adds or removes stoves dynamically.
%% If shrinking: only removes idle stoves; blocks until enough become free.
%% If growing: starts new stove processes immediately.

-spec pool_status() -> #{
    total     := non_neg_integer(),
    available := non_neg_integer(),
    in_use    := non_neg_integer(),
    waiters   := non_neg_integer()   %% processes blocked on checkout
}.
```

---

## `stove`

`gen_server`. Represents one cooking surface. Tracks whether it is free or in use.

### Public API

```erlang
-spec start_link() -> {ok, stove_id()} | {error, term()}.

-spec cook(stove_id(), cook_ms()) -> ok | {error, in_use | crashed}.
%% Simulates cooking for Duration ms using erlang:send_after.
%% Returns ok when the timer fires (i.e., cooking complete).
%% Synchronous from the caller's perspective; the stove process holds
%% a timer reference internally.

-spec status(stove_id()) -> free | {in_use, StartedAt :: erlang:timestamp()}.
%% Returns current stove state.
```

---

## `kitchen_manager`

`gen_server`. Central coordinator. Receives order requests from customers, dispatches tickets to idle workers, and notifies customers when orders are complete. The only module with cross-cutting knowledge of workers and tickets.

### Public API

```erlang
-spec start_link() -> {ok, pid()} | {error, term()}.

-spec submit_order(customer_id(), ticket_id()) -> ok.
%% Called by a customer process. Pushes the ticket to ticket_queue and
%% triggers dispatch if any worker is idle.

-spec add_worker() -> {ok, worker_id()} | {error, term()}.
%% Dynamically starts a new worker via worker_sup.

-spec remove_worker() -> ok | {error, no_workers}.
%% Gracefully removes one idle worker. If none are idle, waits for the
%% next worker to become idle before removing it.

-spec set_stove_count(N :: pos_integer()) -> ok.
%% Delegates to stove_pool:resize/1.

-spec status() -> #{
    workers_total   := non_neg_integer(),
    workers_idle    := non_neg_integer(),
    queue_depth     := non_neg_integer(),
    orders_complete := non_neg_integer(),
    orders_failed   := non_neg_integer()
}.
```

### Messages Handled (from workers and customers)

```erlang
{order_request, CustomerId, TicketId}   %% from customer
{worker_idle, WorkerId}                  %% from worker — triggers dispatch
{ticket_complete, WorkerId, TicketId}    %% from worker — notifies customer
{ticket_failed, WorkerId, TicketId, Reason}  %% from worker — requeues ticket
```

---

## `sim_controller`

`gen_server`. Owns the simulation clock and scenario runner. Emits customer arrival events at the configured rate.

### Public API

```erlang
-spec start_link() -> {ok, pid()} | {error, term()}.

-spec start() -> ok.
%% Begins emitting customer arrival events at the current rate.

-spec stop() -> ok.
%% Stops the arrival timer. Does not kill in-flight customers or workers.

-spec set_customer_rate(rate_per_min()) -> ok.
%% Changes the arrival rate. Takes effect on the next timer tick (<= 1s lag).

-spec set_cook_time(MinMs :: cook_ms(), MaxMs :: cook_ms()) -> ok.
%% Sets the random range for simulated cook times.

-spec load_scenario(scenario()) -> ok.
%% Loads a predefined configuration from priv/scenarios/.
%% Adjusts customer rate, worker count, and stove count atomically.

-spec get_config() -> #{
    running         := boolean(),
    customer_rate   := rate_per_min(),
    cook_time_min   := cook_ms(),
    cook_time_max   := cook_ms(),
    scenario        := scenario() | custom
}.
```

---

## `metrics`

ETS-backed, process-free metrics store. All functions are synchronous operations on named ETS tables. No gen_server — no bottleneck on the metrics path.

### Types

```erlang
-type bucket_ms() :: lt_1s | lt_5s | lt_15s | gt_15s.

-type histogram() :: #{
    lt_1s  := non_neg_integer(),
    lt_5s  := non_neg_integer(),
    lt_15s := non_neg_integer(),
    gt_15s := non_neg_integer(),
    count  := non_neg_integer(),
    sum_ms := non_neg_integer()
}.
```

### Public API

```erlang
-spec start_link() -> {ok, pid()} | {error, term()}.
%% Creates the ETS tables. The process exists only to own the tables.

-spec increment(metric_name()) -> ok.
-spec increment(metric_name(), Delta :: integer()) -> ok.
%% Atomically increments a counter.

-spec gauge(metric_name(), Value :: integer()) -> ok.
%% Sets a gauge to an absolute value.

-spec record_latency(LatencyMs :: non_neg_integer()) -> ok.
%% Records a latency sample into the order-to-serve histogram.

-spec snapshot() -> #{metric_name() => integer()}.
%% Returns all current counter and gauge values.

-spec latency_histogram() -> histogram().
%% Returns current histogram bucket counts and summary stats.

-spec throughput_per_minute() -> float().
%% Orders completed in the last 60 seconds (sliding window).

-spec reset() -> ok.
%% Zeros all counters, gauges, and histogram buckets.
```

---

## `kitchen_logger`

Wraps OTP's `logger` module. Adds structured metadata: timestamp, entity PID, module, event type. Output format is a single-line Erlang map per log entry (machine-parseable).

### Public API

All functions accept a metadata map that is merged with the standard fields.

```erlang
-spec info(Event :: atom(), Meta :: map()) -> ok.
-spec warning(Event :: atom(), Meta :: map()) -> ok.
-spec error(Event :: atom(), Meta :: map()) -> ok.

%% Example output:
%% #{level => info, ts => 1716499200000, pid => "<0.123.0>",
%%   module => worker, event => ticket_assigned,
%%   ticket_id => "#Ref<0.1.2.3>", worker_id => "<0.123.0>"}
```

### Standard Metadata Fields (always present)

| Field | Type | Description |
|---|---|---|
| `level` | atom | `info \| warning \| error` |
| `ts` | integer | Unix timestamp ms |
| `pid` | string | `erlang:pid_to_list(self())` |
| `module` | atom | Calling module |
| `event` | atom | Machine-readable event name |

---

## `kitchen_telemetry`

`gen_server`. In-process pub/sub event bus. Any process can subscribe to named events. Used to decouple observability from business logic.

### Public API

```erlang
-spec start_link() -> {ok, pid()} | {error, term()}.

-spec subscribe(EventName :: atom()) -> ok.
%% The calling process will receive {telemetry, EventName, Payload} messages
%% for all future publish/2 calls with that event name.

-spec unsubscribe(EventName :: atom()) -> ok.
%% Removes the calling process from the subscriber list for EventName.

-spec publish(EventName :: atom(), Payload :: map()) -> ok.
%% Sends {telemetry, EventName, Payload} to all current subscribers.
%% Async — does not wait for subscribers to handle the message.
```

### Standard Event Names

| Event | Published By | Payload Keys |
|---|---|---|
| `customer_arrived` | `sim_controller` | `customer_id` |
| `order_submitted` | `customer` | `customer_id`, `ticket_id` |
| `ticket_dispatched` | `kitchen_manager` | `ticket_id`, `worker_id` |
| `stove_checked_out` | `stove_pool` | `stove_id`, `worker_id` |
| `stove_checked_in` | `stove_pool` | `stove_id`, `worker_id` |
| `ticket_complete` | `worker` | `ticket_id`, `worker_id`, `latency_ms` |
| `ticket_failed` | `worker` | `ticket_id`, `worker_id`, `reason` |
| `worker_idle` | `worker` | `worker_id` |
| `queue_depth_high` | `metrics` | `depth` |
| `mailbox_depth_high` | `metrics` | `pid`, `depth` |

---

## Invariants

These must hold at all times. Tests verify them.

1. **One ticket, one worker.** A ticket is never assigned to more than one worker simultaneously.
2. **One stove, one worker.** A stove is never checked out by more than one worker simultaneously.
3. **No orphaned tickets.** A ticket in flight (assigned to a worker) is either completed, failed and requeued, or the worker has crashed and the ticket is requeued before the supervisor restarts the worker.
4. **Customer lifecycle completes.** Every customer process started eventually reaches the `done` state or is explicitly killed via `customer_sup`.
5. **Metrics consistency.** `orders_received = orders_complete + orders_failed + orders_in_flight` at all times.
6. **No io:format in production modules.** All output goes through `kitchen_logger`.
