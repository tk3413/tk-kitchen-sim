# tk-kitchen-sim: Project Plan

## Vision

A concurrent, distributed kitchen simulation in pure Erlang (no external dependencies) that serves as a living laboratory for event-driven systems. The simulation exposes runtime knobs — worker count, stove count, customer arrival rate, ticket volume — so bottlenecks become observable, reproducible, and teachable. The codebase ships production-grade observability, fault tolerance, and hot code deployment from day one.

---

## Agent Strategy

Six agents collaborate on this project. Each has a bounded responsibility. No agent owns more than one concern.

| Agent | Role | Triggers |
|---|---|---|
| **Orchestrator** (main Claude) | Architecture decisions, interface contracts, milestone gating, agent coordination | Always active |
| **The Worm** | Curates all agent output into the `book/` directory — chapters, table of contents, references. Covers both Erlang internals and the AI-assisted development experience. Reads; does not write code. | After every milestone |
| **Kitchen Core** | OTP application scaffold, supervision tree, entity processes (customer, ticket, worker, stove), message flow | M1–M3 |
| **Observability** | ETS-based metrics, structured logging, process inspection, live dashboard shell | M4–M5 |
| **Fault & Deploy** | Crash scenarios, supervisor restart strategies, hot code upgrade (`.appup` / `release_handler`) | M6–M7 |
| **Pressure** | Common Test load suites, bottleneck scenario scripts, throughput/latency reports | M8 |

The Orchestrator reviews and approves all deliverables before The Worm is invoked. The Worm is always the last to act on a milestone.

### Hard Constraint: AI Disclaimer Files

`CLAUDE.md` and `README.md` carry the declaration:

> _THIS FILE HAS NOT BEEN CREATED NOR MANIPULATED IN ANY WAY BY AI. ANY AND ALL WORDS CONTAINED HEREIN ARE MY OWN_

**No agent — including The Worm — may write to or edit any file bearing this declaration.** Agents may read these files for context. This rule is absolute and applies to all future files the user marks with the same disclaimer. When in doubt, check for the declaration before modifying any human-authored file.

---

## Codebase Structure

```
tk-kitchen-sim/
├── CLAUDE.md
├── rebar.config                  # Build config (no deps — only standard_lib)
├── book/                         # Curated by The Worm
│   ├── README.md                 # Table of contents
│   └── chapters/
│       ├── 01_why_erlang.md
│       ├── 02_otp_fundamentals.md
│       ├── 03_kitchen_design.md
│       ├── 04_observability.md
│       ├── 05_fault_tolerance.md
│       ├── 06_hot_deploy.md
│       └── 07_pressure_testing.md
├── docs/
│   ├── plan.md                   # This file
│   └── interfaces.md             # Module API contracts
├── src/
│   ├── kitchen_sim.app.src       # OTP application descriptor
│   ├── kitchen_sim_app.erl       # Application behaviour callback
│   ├── kitchen_sim_sup.erl       # Root one_for_one supervisor
│   │
│   ├── customer_sup.erl          # simple_one_for_one dynamic supervisor
│   ├── customer.erl              # gen_statem: waiting→ordering→eating→done
│   │
│   ├── ticket_queue.erl          # gen_server: FIFO order queue
│   │
│   ├── worker_sup.erl            # simple_one_for_one dynamic supervisor
│   ├── worker.erl                # gen_server: idle→cooking→plating→idle
│   │
│   ├── stove_pool.erl            # gen_server: stove checkout/checkin pool
│   ├── stove.erl                 # gen_server: free|in_use with timer
│   │
│   ├── kitchen_manager.erl       # gen_server: dispatcher + config knob owner
│   ├── sim_controller.erl        # gen_server: scenario runner, rate emitters
│   │
│   ├── metrics.erl               # ETS-backed counters, histograms, gauges
│   ├── kitchen_logger.erl        # Structured logger formatter (OTP logger)
│   └── kitchen_telemetry.erl     # Internal event bus (process pub/sub)
├── test/
│   ├── kitchen_sim_SUITE.erl     # Integration: full order lifecycle
│   ├── customer_SUITE.erl        # Unit: state machine transitions
│   ├── worker_SUITE.erl          # Unit: ticket assignment, stove checkout
│   ├── stove_pool_SUITE.erl      # Unit: pool exhaustion, checkin/checkout
│   ├── metrics_SUITE.erl         # Unit: counter accuracy, histogram buckets
│   └── pressure_SUITE.erl        # Load: throughput, latency under N workers/stoves
├── priv/
│   └── scenarios/
│       ├── baseline.config       # 5 workers, 5 stoves, 10 customers/min
│       ├── stove_bottleneck.config
│       ├── worker_bottleneck.config
│       └── queue_flood.config
├── runbooks/
│   ├── m1_scaffold.md            # Step-by-step: start app, verify supervision tree in Observer
│   ├── m2_entities.md            # Step-by-step: spawn entities, inspect state/messages with sys
│   ├── m3_flow.md                # Step-by-step: trace a full order with dbg/et event tracer
│   ├── m4_controls.md            # Step-by-step: turn knobs, watch Observer load charts respond
│   ├── m5_observability.md       # Step-by-step: dashboard, ETS browser, live telemetry in shell
│   ├── m6_fault_tolerance.md     # Step-by-step: crash processes in Observer, verify recovery
│   ├── m7_hot_deploy.md          # Step-by-step: upgrade release, confirm no dropped orders
│   └── m8_pressure.md            # Step-by-step: run scenarios, read profiler and msacc output
└── rel/
    ├── kitchen_sim.rel
    └── kitchen_sim.appup         # Hot upgrade descriptor
```

### Design Principles Applied to Structure

- One module per process type. No "utils" modules.
- `metrics.erl` and `kitchen_logger.erl` have zero dependencies on simulation modules (they are infrastructure).
- `kitchen_manager.erl` is the only module that knows about both workers and stoves — it is the sole coordinator.
- Test files mirror src files 1:1.

---

## Milestones

### M1 — OTP Application Scaffold
**Goal:** A running Erlang release with an empty supervision tree.

**Definition of Done:**
- [ ] `rebar.config` builds with `rebar3 compile`
- [ ] `kitchen_sim.app.src` declares the application
- [ ] `kitchen_sim_app.erl` starts the root supervisor
- [ ] `kitchen_sim_sup.erl` starts with zero children, no crashes
- [ ] `rebar3 shell` opens a live REPL connected to the running app
- [ ] `application:info()` shows `kitchen_sim` as started

**What The Worm Writes:** Chapter 1 — Why Erlang, BEAM, the actor model, and why this is a better fit for kitchen simulation than threads.

---

### M2 — Core Entity Processes
**Goal:** All five entity types exist as runnable, message-receiving processes.

**Entities:** `customer`, `ticket_queue`, `worker`, `stove`, `stove_pool`

**Definition of Done:**
- [ ] Each entity starts under its respective supervisor
- [ ] Each entity handles its defined message protocol (see `interfaces.md`)
- [ ] Each entity logs its state transitions via `kitchen_logger`
- [ ] `customer` transitions through all states: `waiting → ordering → eating → done`
- [ ] `worker` transitions through: `idle → cooking → plating → idle`
- [ ] `stove_pool` correctly blocks checkout when pool is exhausted
- [ ] Unit tests pass for all entities (no integration required yet)
- [ ] No process leaks — all child processes terminate cleanly on supervisor shutdown

**What The Worm Writes:** Chapter 2 — OTP Fundamentals: gen_server, gen_statem, supervisors, and why process isolation beats shared memory.

---

### M3 — End-to-End Kitchen Flow
**Goal:** A customer can arrive, place an order, have it cooked, and leave. The full message chain works.

**Flow:**
```
customer:arrive() 
  → kitchen_manager:submit_order(Ticket)
    → ticket_queue:push(Ticket)
      → kitchen_manager dispatches to idle worker
        → worker:assign_ticket(Ticket)
          → stove_pool:checkout()
            → stove:cook(Duration)
          → stove_pool:checkin()
        → kitchen_manager:order_complete(Ticket)
          → customer:receive_food()
            → customer exits (done state)
```

**Definition of Done:**
- [ ] Single customer can complete the full lifecycle end-to-end
- [ ] `kitchen_sim_SUITE` integration test passes for 1 customer, 1 worker, 1 stove
- [ ] All message sends are asynchronous (`!`) except blocking stove checkout
- [ ] `kitchen_manager` correctly queues tickets when no workers are idle
- [ ] No deadlocks under the baseline scenario (5 workers, 5 stoves, 10 customers)

**What The Worm Writes:** Chapter 3 — Designing the Kitchen: how message passing replaces function calls, and why async-first thinking changes the architecture.

---

### M4 — Simulation Controls
**Goal:** Runtime knobs that change the simulation without restarting.

**Knobs:**
- Customer arrival rate (customers/minute)
- Worker count (add/remove dynamically)
- Stove count (add/remove from pool dynamically)
- Ticket processing time (simulated cook time range)

**Definition of Done:**
- [ ] `sim_controller:set_customer_rate(N)` adjusts arrival timer without restart
- [ ] `kitchen_manager:add_worker()` / `remove_worker()` via dynamic supervisor
- [ ] `stove_pool:resize(N)` adds or drains stoves without blocking active cooks
- [ ] `sim_controller:scenario(Name)` loads a config from `priv/scenarios/`
- [ ] Knob changes take effect within one tick (≤1s latency)
- [ ] All four bottleneck scenarios from `priv/scenarios/` are demonstrable

---

### M5 — Observability
**Goal:** A running system that tells you exactly what it's doing without attaching a debugger.

**Instruments:**
- Counters: orders received, orders completed, orders failed
- Gauges: queue depth, workers idle, stoves in use
- Histograms: order-to-serve latency (buckets: <1s, 1–5s, 5–15s, >15s)
- Process mailbox depth per worker (backpressure signal)
- Structured log lines with timestamp, severity, entity PID, event type, payload

**Definition of Done:**
- [ ] `metrics:snapshot()` returns a map of all current gauges and counters
- [ ] `metrics:latency_histogram()` returns bucket counts
- [ ] `kitchen_logger` emits structured maps compatible with OTP's logger
- [ ] A shell function `kitchen_sim:dashboard()` prints a live ASCII table of metrics
- [ ] Process mailbox depths are polled every 500ms and logged when > 100
- [ ] All metrics reset cleanly via `metrics:reset()`
- [ ] `kitchen_telemetry` publishes named events that any process can subscribe to

**What The Worm Writes:** Chapter 4 — Seeing Inside: ETS as an in-process time-series store, OTP logger architecture, and the difference between logging and telemetry.

---

### M6 — Fault Tolerance
**Goal:** The simulation handles crashes gracefully without data loss or deadlock.

**Scenarios to handle:**
- Worker crashes mid-cook (ticket must be requeued)
- Stove crashes while checked out (checkin must be idempotent)
- `ticket_queue` crashes (ETS-backed so state survives)
- `kitchen_manager` crashes (supervision restarts it; workers reconnect)

**Definition of Done:**
- [ ] Supervisor restart strategies are documented with rationale in code comments
- [ ] Worker crash during cooking requeues the ticket automatically
- [ ] Stove pool survives stove process crash (pool count reconciled on checkin)
- [ ] `kitchen_manager` restart does not lose in-flight tickets (ticket queue is independent)
- [ ] Common Test fault injection tests pass: kill each process type, verify recovery
- [ ] MTTR (mean time to recovery) for each entity type is measured and logged

**What The Worm Writes:** Chapter 5 — Let It Crash: Erlang's fault model, supervision trees as circuit breakers, and why "restart" beats "defensive programming."

---

### M7 — Hot Code Deployment
**Goal:** Push a code change to a running simulation without dropping a single order.

**Demonstration:**
- Change the simulated cook time range while simulation runs
- Add a new log field to `worker.erl` while workers are actively cooking
- Roll back a bad release without simulation downtime

**Definition of Done:**
- [ ] `.appup` file describes upgrade/downgrade instructions
- [ ] `release_handler:install_release/1` completes without killing any customer process
- [ ] In-flight orders survive the upgrade (gen_server state version is compatible)
- [ ] A shell script `scripts/hot_upgrade.sh` demonstrates the full upgrade cycle
- [ ] Rollback via `release_handler:revert_to/1` also works cleanly
- [ ] No messages are dropped during the upgrade window (verified by metrics counters)

**What The Worm Writes:** Chapter 6 — Upgrading the Engine Mid-Flight: how BEAM hot code loading works at the VM level, `.beam` file versioning, and `release_handler` internals.

---

### M8 — Pressure Testing
**Goal:** Quantify the system's limits and show where bottlenecks appear.

**Test Matrix:**

| Scenario | Workers | Stoves | Customer Rate | Expected Bottleneck |
|---|---|---|---|---|
| Baseline | 5 | 5 | 10/min | None |
| Stove Starved | 10 | 2 | 20/min | Stove queue depth |
| Worker Starved | 2 | 10 | 20/min | Worker mailbox depth |
| Queue Flood | 5 | 5 | 100/min | Ticket queue length |
| Cascade | 2 | 2 | 50/min | All three |

**Definition of Done:**
- [ ] `pressure_SUITE` runs all five scenarios programmatically
- [ ] Each scenario reports: throughput (orders/min), p50/p95/p99 latency, queue depth peak
- [ ] Bottleneck is clearly identifiable in metrics output for each scenario
- [ ] Results are written to `priv/pressure_results/YYYY-MM-DD.txt`
- [ ] A markdown summary is generated at `book/chapters/07_pressure_testing.md`

**What The Worm Writes:** Chapter 7 — Under Pressure: reading performance data, identifying bottlenecks in actor systems, and why throughput and latency tell different stories.

---

## Cross-Cutting Definition of Done (All Milestones)

- No external dependencies. `rebar.config` has an empty `{deps, []}`.
- `rebar3 ct` passes all tests before a milestone is closed.
- `rebar3 dialyzer` reports zero warnings (types are specified).
- Every public function has a `-spec` annotation.
- Every module has a `-moduledoc` (OTP 27+ style).
- No `io:format` in production code — all output goes through `kitchen_logger`.
- The `book/` directory has a chapter for the milestone before it is marked complete.
- A runbook in `runbooks/` exists and is walkable before the milestone is closed.

### Work Order Within Each Milestone

The sequence below is mandatory. Do not begin the next step until the previous one is complete and reviewed.

1. **Document** — write the chapter stub in `book/chapters/` and update `runbooks/` with the planned demo steps
2. **Tests** — write all Common Test suites for the milestone's DoD items; they should all fail (red)
3. **Verify alignment** — confirm that each failing test maps 1:1 to a DoD item; if a DoD item has no test, add one
4. **Stub** — implement all module skeletons with correct `-spec` annotations and `erlang:error(not_implemented)` bodies
5. **Implement** — fill in stubs until tests go green; no new code beyond what makes tests pass
6. **Runbook walkthrough** — execute the runbook from a cold shell; capture any commands that fail or produce unexpected output and fix them
7. **The Worm** — invoke The Worm to finalize the book chapter before closing the milestone

---

## Runbooks

Each milestone ships a runbook in `runbooks/`. A runbook is not a tutorial — it is a narrated walkthrough of the milestone's Definition of Done, designed to be executed top-to-bottom in a single sitting. Every step produces visible output. The sequence is deliberate: it should be screen-capturable as a 30–90 second GIF that makes the milestone's achievement immediately legible to a viewer who has never seen the code.

Completed runbook GIFs feed the **Demos** section of `README.md`. The Orchestrator is responsible for noting when a runbook is GIF-ready; the user decides when to record and post it.

### Runbook Design Rules

1. **Start from `rebar3 shell`.** Every runbook begins from a cold shell and ends with a clean `q().`. No assumed state carried from a previous session.
2. **Show the tool, not just the output.** Each step names the Erlang stdlib tool being used and why it was chosen. Runbooks are the primary venue for exploring Erlang's built-in capabilities.
3. **Mix GUI and shell.** At least one step per runbook uses a graphical tool (Observer, Debugger, Event Tracer). These create the most compelling GIF frames.
4. **No contrived commands.** Every shell expression is a real call to the public API from `interfaces.md` or to a stdlib tool. No `io:format("hello")` demos.
5. **Failure is part of the script.** For M6 and M7, the runbook deliberately induces a crash or upgrade and shows recovery. The point is that recovery is boring — which is the goal.

### Erlang Standard Library Tools by Milestone

The table below maps each milestone to the stdlib tools its runbook must feature. These are not optional — they are the point of the exercise.

| Milestone | Tools Featured | Why |
|---|---|---|
| **M1** | `observer:start()`, `application:which_applications()`, `supervisor:which_children/1` | See the supervision tree visually before there is anything complex in it |
| **M2** | `sys:get_state/1`, `sys:trace/2`, `erlang:process_info/2`, Observer process list | Inspect live process state and watch message delivery without a debugger |
| **M3** | `dbg:tracer/0`, `dbg:tp/4`, `dbg:p/2`, `:et` Event Tracer | Trace call chains and render the order lifecycle as a sequence diagram |
| **M4** | Observer Applications + Load Charts, `supervisor:count_children/1` | Watch process count and scheduler load change in real time as knobs are turned |
| **M5** | `ets:i/0`, Observer ETS Tables tab, `sys:log/2`, `logger:set_primary_config/2` | Browse live ETS metrics tables, change log level without restarting |
| **M6** | Observer (kill process via GUI), `:crashdump_viewer`, `erlang:process_info(Pid, links)` | Kill processes graphically, inspect the link graph, read a crash dump post-mortem |
| **M7** | `code:which/1`, `code:soft_purge/1`, `release_handler:which_releases/0`, Observer PIDs | Verify `.beam` file swapped, confirm process PIDs are unchanged after upgrade |
| **M8** | `msacc:start/1`, `fprof:analyse/0`, Observer load charts, `kitchen_sim:dashboard/0` | Profile scheduler microstate and call graphs under load; correlate with dashboard |

### Tool Reference

Brief descriptions for tools that may be unfamiliar:

**`observer:start()`** — GUI shipped with OTP. Shows the process tree, supervision hierarchy, ETS tables, memory graphs, and scheduler load. The single most useful tool for understanding a running BEAM system. Open it first; close it last.

**`sys:get_state(Pid)`** — Synchronous call that returns the current internal state of any `gen_server` or `gen_statem` without stopping it. Equivalent to pausing the process and peeking inside.

**`sys:trace(Pid, true)`** — Turns on message tracing for a specific process. Every incoming message and reply is printed to the shell in real time. Turn off with `sys:trace(Pid, false)`.

**`sys:log(Pid, true)` / `sys:log(Pid, get)`** — Buffers a process's recent events in memory (last N messages). `get` retrieves the buffer. Useful for post-hoc inspection without enabling live tracing.

**`dbg:tracer/0`, `dbg:tp/4`, `dbg:p/2`** — OTP's built-in tracing framework. Traces function calls and message sends across one or many processes. More surgical than `sys:trace` — you choose exactly which modules and functions to watch.

**`:et` Event Tracer** — Graphical tool that renders message flows between named processes as a sequence diagram (similar to UML sequence diagrams). Start with `et_viewer:start([])`. Requires annotating message sends with `et:trace_me/5` calls.

**`ets:i/0`** — Interactive ETS table browser in the shell. Lists all tables, lets you page through rows. The fastest way to inspect what the `metrics` module has accumulated.

**`msacc:start(DurationMs)` / `msacc:print/0`** — Microstate Accounting. Measures how each scheduler thread spends its time (running, waiting for I/O, sleeping, GC, etc.) over a sampling window. Reveals whether the system is CPU-bound or I/O-bound.

**`fprof:analyse/0`** — Call-graph profiler. Captures exact function call trees and time spent in each, including time spent in called functions. Use to find hot paths under load.

**`:crashdump_viewer`** — GUI for reading Erlang crash dumps (the `erl_crash.dump` file). Shows process states, message queues, and memory at the moment of the crash. Start with `crashdump_viewer:start()`.

**`release_handler:which_releases/0`** — Lists all installed releases with their status (`permanent`, `current`, `old`). The authoritative source of truth during a hot upgrade walkthrough.

---

## Delivery Sequence

```
M1 (Scaffold) → M2 (Entities) → M3 (Flow) → M4 (Controls)
                                                    ↓
                              M8 (Pressure) ← M5 (Observability)
                                    ↑               ↓
                              (loop back)     M6 (Fault Tolerance)
                                                    ↓
                                              M7 (Hot Deploy)
```

Observability (M5) is built immediately after the flow works (M3/M4) because it is required to make sense of fault tolerance and pressure testing. The Worm runs after each milestone closes.
