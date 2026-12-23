<!--
SPDX-FileCopyrightText: 2026 Luke Galea

SPDX-License-Identifier: MIT
-->

# AshEvents.Projections

<!-- package-card:overview:start -->

Keep stats tables up to date from an AshEvents log, with checkpoints, a dead-letter queue and rebuilds.

- **Status:** early. Pre-1.0 and git only. The DSL may change between minor versions.
- **On the [spectrum](https://github.com/lukegalea/ash_enterprise/blob/main/docs/manifesto/08-models-observe-declarations-decide.md#the-spectrum):** underneath it: every rung uses this. It folds recorded events into tables that other layers read. It decides nothing.
- **Where it fits:** [the domain map](https://github.com/lukegalea/ash_enterprise/blob/main/docs/DOMAIN-MAP.md).

<!-- package-card:overview:end -->

## The idea in thirty seconds

A projector says which events count and what they do to a row of a stats table:

```elixir
defmodule MyApp.Projections.NotesPerDayProjector do
  use AshEvents.Projections.Projector,
    name: "notes_per_day_v1",
    event_log: MyApp.Events.Event,
    projection_resource: MyApp.Projections.NotesPerDayStats,
    partition_column: :tenant_ref

  grain fn event ->
    if event.user_id && event.action == :complete do
      %{user_id: event.user_id, date: DateTime.to_date(event.occurred_at)}
    end
  end

  project MyApp.Notes.Note, :complete, fn _event ->
    [{:increment, :notes_count, 1}]
  end
end
```

`NotesPerDayStats` is an ordinary resource with the `AshEvents.Projections.ProjectionResource` extension,
`grain_fields [:user_id, :date]` and a `notes_count` attribute
([getting started](documentation/tutorials/01-getting-started.md) shows one in full).

The engine reads the event table directly, so the log needs two columns besides the AshEvents ones: `user_id`, and a
partition column. The partition column is `practice_id` unless the projector names another, as here.

```elixir
defmodule MyApp.Events.Event do
  use Ash.Resource,
    domain: MyApp.Events,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshEvents.EventLog]

  event_log do
    persist_actor_primary_key :user_id, MyApp.Accounts.User
    advisory_lock_key_generator AshEvents.Projections.Events.RecordIdAdvisoryLockKeyGenerator
  end

  attributes do
    attribute :tenant_ref, :string, public?: true
  end

  changes do
    change {AshEvents.Projections.Events.Changes.ExtractMetadataFields,
            fields: [{:tenant_ref, cast: :string}]},
           on: [:create]

    change AshEvents.Projections.Events.Changes.NotifyProjectors, on: [:create]
  end

  postgres do
    table "ash_events"
    repo MyApp.Repo
  end
end
```

## Installation

Not yet on Hex. As a git dependency:

```elixir
def deps do
  [
    {:ash_events, ">= 0.8.1 and < 1.0.0"},
    {:ash_events_projections, github: "lukegalea/ash_events_projections"}
  ]
end
```

It needs Elixir `~> 1.20`, ash `~> 3.39` and Postgres; CI tests on Postgres 16.

Configure it, in `config/config.exs` because `repo` and `table_prefix` are read at compile time:

```elixir
config :ash_events_projections,
  repo: MyApp.Repo,
  pubsub: MyApp.PubSub,
  event_log: MyApp.Events.Event,
  projectors: [MyApp.Projections.NotesPerDayProjector]
```

Add the supervisor after the repo and PubSub:

```elixir
children = [
  MyApp.Repo,
  {Phoenix.PubSub, name: MyApp.PubSub},
  AshEvents.Projections.Supervisor
]
```

The engine keeps checkpoints, dead letters and a registry in three tables. List those resources in one of your domains,
so `mix ash.codegen` writes their migration, as ash_enterprise does:

```elixir
resources do
  resource AshEvents.Projections.Checkpoint
  resource AshEvents.Projections.DeadLetter
  resource AshEvents.Projections.Registry
end
```

In `config/test.exs`, set `start_projectors?: false` and `start_probe?: false`. With Igniter in your app,
`mix ash_events_projections.install` writes the config block and adds the supervisor.

## Works with

<!-- package-card:works-with:start -->

| With | You get | How it arrives | Where they join |
|---|---|---|---|
| `ash_events` | The event log the projectors read, with a wake-up after the transaction commits. | required dependency | [code](lib/ash_events/events/changes/notify_projectors.ex) |
| `phoenix_pubsub` | Wake-ups that reach the projector on whichever node owns it. | required dependency | [code](lib/ash_events/projections/pubsub_listener.ex) |
| `ash_compliance` | Compliance findings projected from its event log. | joined by the host, or by the other package | [code](lib/ash_events/projections/projector.ex) |
| `ash_discrete_business_events` | The same projector DSL, checkpoints and dead letters over a business-event ledger. | joined by the host, or by the other package | [code](lib/ash_events/projections/projector.ex) |

<!-- package-card:works-with:end -->

## What it adds

<!-- package-card:surfaces:start -->

| Surface | Kind |
|---|---|
| [`use AshEvents.Projections.Projector`](lib/ash_events/projections/projector.ex) | projector: which events, what they change |
| [`ProjectionResource`, `AttachProjection`](lib/ash_events/projections/projection_resource.ex) | resource extensions: a stats table, and reading it from another resource |
| [`AshEvents.Projections.Supervisor`](lib/ash_events/projections/supervisor.ex) | one projector owner per cluster |
| [`AshEvents.Projections.TimeTravel`](lib/ash_events/projections/time_travel.ex) | what a projection would have said at an earlier point |
| [`mix ash_events_projections.*`](lib/mix/tasks/ash_events_projections.lag.ex) | operations: lag, verify, gaps, rebuild, shadow, promote, dead letters |

<!-- package-card:surfaces:end -->

## Operations

Mix tasks named `ash_events_projections.*` cover `lag`, `verify`, `gaps`, `rebuild`, `bootstrap`, `reset`, `shadow`,
`promote`, `dlq` and `event_growth`. `AshEvents.Projections.Lag.snapshot/0` returns the lag data for a health endpoint
of your own. The [operations glossary](documentation/topics/operations-glossary.md) describes the tasks and helpers.

## See it working

<!-- package-card:journeys:start -->

- [See why a control is breached](https://github.com/lukegalea/ash_enterprise/blob/main/docs/journeys/en/see_why_a_control_is_breached.md)

A worked example that CI runs: [`test/ash_events/projections/server_test.exs`](test/ash_events/projections/server_test.exs).

<!-- package-card:journeys:end -->

## What it does not do

<!-- package-card:limits:start -->

- There is no polling, and a dropped wake-up is not retried. The projector catches up on the next one, a flush or a restart.
- The event log table must have a `user_id` column and a partition column, `practice_id` unless a projector names another.
- Your app owns the migrations for the projection tables and the engine's three tables.
- Postgres only: the engine reads the event table directly and uses advisory locks.
- `repo` and `table_prefix` are fixed at compile time.

<!-- package-card:limits:end -->

## Guides

- [Getting started](documentation/tutorials/01-getting-started.md)
- [Attaching projections to resources](documentation/tutorials/02-attaching-projections.md)
- [Blue/green deploys](documentation/tutorials/03-blue-green-deploys.md)
- [Wake-ups](documentation/topics/wake-ups.md): when projectors drain, and when a wake-up is lost.
- [Architecture](documentation/topics/architecture.md)
- [Projection types](documentation/topics/projection-types.md)
- [Checkpointing and replay](documentation/topics/checkpointing-and-replay.md)
- [How-to pages](documentation/how-to): rebuilds, dead letters, gaps, completeness, temporal queries, health.

## Contributing

`mix test` needs a running Postgres. Coding agents: read [AGENTS.md](AGENTS.md) before you change this repository.

## Licence

MIT © 2026 Luke Galea and ash_events_projections contributors.
