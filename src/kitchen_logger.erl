-module(kitchen_logger).

-moduledoc """
Structured logger wrapper around OTP's logger.

Adds standard metadata fields (level, ts, pid, event) to every log call.
Callers are expected to include `module` and any domain-specific fields in Meta.
All production output goes through this module — io:format is never used.
""".

-export([info/2, warning/2, error/2]).

-spec info(Event :: atom(), Meta :: map()) -> ok.
info(Event, Meta) ->
    logger:info(enrich(info, Event, Meta)).

-spec warning(Event :: atom(), Meta :: map()) -> ok.
warning(Event, Meta) ->
    logger:warning(enrich(warning, Event, Meta)).

-spec error(Event :: atom(), Meta :: map()) -> ok.
error(Event, Meta) ->
    logger:error(enrich(error, Event, Meta)).

enrich(Level, Event, Meta) ->
    maps:merge(Meta, #{
        level => Level,
        ts    => erlang:system_time(millisecond),
        pid   => erlang:pid_to_list(self()),
        event => Event
    }).
