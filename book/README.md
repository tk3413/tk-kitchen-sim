# The Kitchen Book

*A field report on building concurrent, distributed systems in Erlang — written alongside the code, one milestone at a time.*

---

## What This Book Is

This book is not a tutorial. It does not assume you will follow along and type commands. It assumes you want to understand — not just what was built, but why the decisions were made, how the underlying machinery works, and what it feels like to think in a language designed for a world where things routinely go wrong.

The chapters were written alongside the code they describe. The system being built is a kitchen simulation: customers arrive, place orders, workers cook on stoves, and food is served. The domain is deliberately familiar so the focus can stay on the harder questions — concurrency, fault tolerance, hot code deployment, and observability — without the distraction of a novel problem.

Each chapter covers one milestone. They can be read in order or independently.

---

## Table of Contents

| Chapter | Title | Status |
|---|---|---|
| [1](chapters/01_why_erlang.md) | **Why Erlang** — The actor model, BEAM internals, and why a kitchen is the right problem | Complete (M1) |
| [2](chapters/02_otp_fundamentals.md) | **OTP Fundamentals** — gen_server, gen_statem, supervisors, and process isolation | Complete (M2) |
| 3 | **Designing the Kitchen** — Message passing replaces function calls; async-first architecture | Coming in M3 |
| 4 | **Seeing Inside** — ETS as an in-process time-series store, OTP logger, telemetry | Coming in M5 |
| 5 | **Let It Crash** — Erlang's fault model, supervision as circuit breaker, restart philosophy | Coming in M6 |
| 6 | **Upgrading the Engine Mid-Flight** — BEAM hot code loading, `.beam` file versioning, release_handler | Coming in M7 |
| 7 | **Under Pressure** — Reading performance data, identifying bottlenecks, throughput vs. latency | Coming in M8 |

---

## A Note on How This Book Was Written

This project was built by a human and a set of AI agents working together. The code, the chapters, and the runbooks emerged from that collaboration. The chapters aim to explain not just the Erlang and the system design, but occasionally the experience of that collaboration itself — where AI assistance was genuinely useful, where it required careful direction, and where a human still had to make the call.

The goal is a book worth reading.
