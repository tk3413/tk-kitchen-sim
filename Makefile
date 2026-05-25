.PHONY: all compile test dialyzer shell clean check

all: check

compile:
	rebar3 compile

test:
	rebar3 ct

dialyzer:
	rebar3 dialyzer

shell:
	rebar3 shell

clean:
	rebar3 clean

# Run a single suite: make suite=worker_SUITE ct
ct:
	rebar3 ct --suite $(suite)

# compile + test + dialyzer — must all pass before closing a milestone
check: compile test dialyzer
