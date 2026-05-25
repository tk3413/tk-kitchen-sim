# Runbook: M1 — OTP Application Scaffold

**Goal:** Verify that the kitchen_sim OTP application starts, registers its root supervisor, and maintains a clean empty supervision tree.

**Start state:** A cold shell. No application running. No assumed state from a prior session.

**End state:** Clean exit via `q().`.

**Time to run:** ~2 minutes.

---

## Steps

### 1. Start the REPL

```
$ rebar3 shell
```

**What it does:** Compiles the project and starts an Erlang shell. The `{shell, [{apps, [kitchen_sim]}]}` stanza in `rebar.config` instructs rebar3 to call `application:ensure_all_started(kitchen_sim)` before handing you the prompt. Without that stanza, the shell starts with only `kernel` and `stdlib` running — `kitchen_sim` would need to be started manually.

**What you should see:** The rebar3 banner followed by an Erlang prompt (`1>`).

---

### 2. Confirm the application is running

```erlang
1> application:which_applications().
```

**Tool:** `application:which_applications/0` — returns a list of `{Name, Description, Vsn}` tuples for every currently running OTP application.

**Why this tool:** It is the authoritative answer to "is my application actually started?" — not just compiled, but alive under the OTP application controller. Every production Erlang system has at least `kernel` and `stdlib` here; our goal is to see `kitchen_sim` alongside them.

**Expected output (order may vary):**
```erlang
[{kitchen_sim,"A concurrent Erlang kitchen simulation","0.1.0"},
 {stdlib,"ERTS  CXC 138 10","6.0"},
 {kernel,"ERTS  CXC 138 10","10.0"}]
```

---

### 3. Confirm the root supervisor process is alive

```erlang
2> whereis(kitchen_sim_sup).
```

**Tool:** `whereis/1` — looks up a registered process name and returns its pid, or `undefined` if no process is registered under that name.

**Why this tool:** The supervisor is registered under its module name (`{local, ?MODULE}` in `start_link/0`). `whereis` confirms that the registration happened — if it returns `undefined`, the supervisor either never started or crashed immediately.

**Expected output:**
```erlang
<0.203.0>   % pid will differ; any pid is success
```

---

### 4. Confirm zero children

```erlang
3> supervisor:which_children(kitchen_sim_sup).
```

**Tool:** `supervisor:which_children/1` — returns `[{Id, Pid, Type, Modules}]` for each child currently supervised. An empty list means no children are running.

**Why this tool:** This is the definitive check for M1's core constraint — the supervisor must start cleanly with no children before M2 adds them one by one. Using `supervisor:which_children/1` instead of inspecting state directly is correct because it uses the supervisor's own internal API rather than reaching into its state.

**Expected output:**
```erlang
[]
```

---

### 5. Open Observer (GUI)

```erlang
4> observer:start().
```

**Tool:** `observer:start/0` — launches the Observer GUI, which ships with every OTP installation. No external tools required.

**Why this tool:** Observer makes the supervision tree visual. In M1 the tree is trivially small, but establishing the habit of opening Observer early means you will reach for it instinctively when the tree grows in M2 and beyond.

**What to look at:**
- Click the **Applications** tab at the top.
- Select `kitchen_sim` in the left panel.
- You should see a single box labeled `kitchen_sim_sup` with no children beneath it — a root node with nothing hanging off it.
- Click the **Processes** tab to see all running processes. Find `kitchen_sim_sup` in the list. Note its PID matches what `whereis/1` returned.

This tree diagram is the visual equivalent of `supervisor:which_children/1` returning `[]`.

---

### 6. Exit cleanly

```erlang
5> q().
```

**What it does:** Calls `init:stop/0`, which instructs the OTP application controller to stop all running applications in reverse dependency order before terminating the VM. `kitchen_sim_app:stop/1` is called as part of this sequence.

**Expected output:** The shell exits. No crash dump is written. No error messages appear.

---

## Verification Checklist

| DoD Item | Step | Expected Result |
|---|---|---|
| `rebar3 compile` succeeds | Implicit in `rebar3 shell` startup | No compile errors |
| `kitchen_sim.app.src` declares the application | Step 2 | `kitchen_sim` visible in `which_applications()` |
| `kitchen_sim_app.erl` starts the root supervisor | Step 3 | `whereis(kitchen_sim_sup)` returns a live pid |
| `kitchen_sim_sup.erl` starts with zero children | Step 4 | `which_children/1` returns `[]` |
| `rebar3 shell` works | Step 1 | Shell opens, app is running |
| `application:which_applications()` shows kitchen_sim | Step 2 | kitchen_sim in the list |

---

## Going Deeper: Built-in Profiling Tools

Two tools ship with OTP that go below what Observer can see. Neither requires external dependencies.

### `msacc` — Microstate Accounting

**Application:** `runtime_tools` (ships with OTP, available in the shell immediately)

`msacc` measures how each scheduler thread spends its time at the VM level, broken down into states like `running` (executing Erlang code), `waiting` (sleeping, no work), `io` (blocked on I/O), `gc` (garbage collecting), and `nif` (inside a C NIF). Observer's scheduler utilization graph is a coarser view of this same data.

```erlang
msacc:start(1000).   % sample for 1000ms
msacc:print().       % print breakdown per scheduler thread
msacc:stop().
```

In M1, nearly all time will show as `waiting` — the system is idle. The oscillation you see in Observer's scheduler graph is the brief `running` spikes caused by Observer's own polling. `msacc` makes this concrete: run it while Observer is open and you will see the scheduler threads flicker into `running` on Observer's refresh interval.

`msacc` becomes essential in M8 when distinguishing CPU-bound bottlenecks (schedulers stuck in `running` or `gc`) from I/O-bound ones (schedulers stuck in `io` or `waiting` on ports).

### `fprof` — Call-Graph Profiler

**Application:** `tools` (ships with OTP, available in the shell immediately)

`fprof` instruments function calls and records exactly how long each function took, including time spent in functions it called. The output is a call graph — you can see which functions are hot paths.

```erlang
fprof:start().
fprof:trace(start).
%% ... run the code you want to profile ...
fprof:trace(stop).
fprof:profile().
fprof:analyse([totals, {sort, own}]).
fprof:stop().
```

`fprof` has non-trivial overhead — it instruments every function call — so it is a surgical tool used on specific code paths under controlled conditions, not something you leave running in production. In M8 it will be used to find hot functions inside the kitchen manager's dispatch loop.

### Observer vs. msacc vs. fprof

| Tool | What it measures | Overhead | When to use |
|---|---|---|---|
| Observer | Process tree, memory, scheduler % (coarse) | Medium — adds polling load | Always open; general situational awareness |
| `msacc` | Scheduler microstate over a time window | Very low | Determining if a bottleneck is CPU vs. I/O vs. GC |
| `fprof` | Per-function call times and call graph | High | Finding the specific hot function causing a bottleneck |

---

## What To Do If Something Goes Wrong

**`whereis(kitchen_sim_sup)` returns `undefined`:**
The supervisor crashed during startup. Run `rebar3 shell` again and look for a crash report before the prompt. The most common cause is a bad return value from `kitchen_sim_sup:init/1`.

**`application:which_applications()` does not include kitchen_sim:**
The application was not started. Check that `kitchen_sim.app.src` has `{mod, {kitchen_sim_app, []}}`. Without `mod`, the application controller starts no processes.

**`supervisor:which_children(kitchen_sim_sup)` returns something other than `[]`:**
A child spec has been accidentally added to `kitchen_sim_sup:init/1`. Remove it — M1's supervisor intentionally has no children.
