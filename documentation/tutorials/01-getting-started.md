<!--
SPDX-FileCopyrightText: 2026 Luke Galea

SPDX-License-Identifier: MIT
-->

# Getting started

This tutorial walks through wiring `ash_events_projections` into an Ash
application that already uses [`ash_events`](https://hexdocs.pm/ash_events).

By the end you will have:

  * The library installed and configured.
  * A `notes_per_day` projection resource backed by a real Postgres table.
  * A projector that folds `Note.create` events into daily counts.
  * The supervisor running, the projector reachable, and lag observable
    from a one-liner.

## 1. Add the dependency

```elixir
# mix.exs
def deps do
  [
    {:ash_events, ">= 0.8.1 and < 1.0.0"},
    {:ash_events_projections, github: "lukegalea/ash_events_projections"}
  ]
end
```

Run `mix deps.get`, then either:

  * `mix ash_events_projections.install` if Igniter is in your app (wires
    config + supervisor for you), or
  * Wire it manually (steps below).

## 2. Configure

```elixir
# config/config.exs
config :ash_events_projections,
  repo: MyApp.Repo,
  pubsub: MyApp.PubSub,
  pubsub_topic: "myapp:projections:new_event",
  event_log: MyApp.Events.Event,
  event_table: "ash_events",
  table_prefix: "ash_projection_",
  projectors: [MyApp.Projections.NotesPerDayProjector],
  start_projectors?: true,
  start_probe?: true
```

In `config/test.exs` set `start_projectors?: false, start_probe?: false` so
tests can flush projections synchronously instead of racing the GenServer.

## 3. Add the supervisor

```elixir
# lib/my_app/application.ex
def start(_type, _args) do
  children = [
    MyApp.Repo,
    {Phoenix.PubSub, name: MyApp.PubSub},
    # ...
    AshEvents.Projections.Supervisor
  ]
  Supervisor.start_link(children, strategy: :one_for_one, name: MyApp.Supervisor)
end
```

Start the supervisor **after** the repo and the PubSub server.

Then wake projectors when an event commits, on your event log resource.
Servers drain on boot, on this wake-up, on `Server.flush/1`, and after a
rebuild, reset or bootstrap; there is no polling. The wake-up is sent after the
outermost transaction commits, when that transaction is one Ash opened (an
action, or `Ash.transaction/3`; not a plain `Repo.transaction/1`). Bulk writes
to a tracked resource need `notify?: true`. See [Wake-ups](../topics/wake-ups.md)
for the limits:

```elixir
changes do
  change AshEvents.Projections.Events.Changes.NotifyProjectors, on: [:create]
end
```

The engine reads the event table directly and selects a partition column
alongside the AshEvents columns — `practice_id` by default, configurable per
projector with `partition_column: :tenant_ref` — so the event log resource
needs that attribute (`AshEvents.Projections.Events.Changes.ExtractMetadataFields`
can fill it from `metadata`). Handlers and grain functions receive the value
as `event.practice_id` (or `event.tenant_ref` when configured).

The engine also selects `user_id` from the log, so set
`persist_actor_primary_key :user_id, MyApp.Accounts.User` in its `event_log`
block. It keeps checkpoints, dead letters and a registry in three tables: list
`AshEvents.Projections.Checkpoint`, `AshEvents.Projections.DeadLetter` and
`AshEvents.Projections.Registry` in one of your domains, so `mix ash.codegen`
writes their migration.

## 4. Define a projection target

```elixir
defmodule MyApp.Projections.NotesPerDayStats do
  use Ash.Resource,
    domain: MyApp.Projections,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshEvents.Projections.ProjectionResource]

  projection_resource do
    grain_fields [:day]
  end

  attributes do
    attribute :day, :date, primary_key?: true, allow_nil?: false, public?: true
    attribute :count, :integer, default: 0, allow_nil?: false, public?: true
    timestamps()
  end

  postgres do
    table "notes_per_day_stats"
    repo MyApp.Repo
  end
end
```

The `ProjectionResource` extension automatically adds:

  * An `:apply_projection_ops` action that the engine uses to atomically
    apply `{:increment, :field, n}` / `{:decrement, :field, n}` /
    `{:set, :field, val}` / `{:max, :field, val}` operations.
  * A `:by_grain` identity over `grain_fields` (do not declare it yourself).
  * An `:upsert_grain` action used to materialize a new grain row on demand.
  * A `truncate!/0` function the `Rebuilder` calls before replaying the log.

## 5. Define the projector

```elixir
defmodule MyApp.Projections.NotesPerDayProjector do
  use AshEvents.Projections.Projector,
    name: "notes_per_day_v1",
    event_log: MyApp.Events.Event,
    projection_resource: MyApp.Projections.NotesPerDayStats

  grain fn event ->
    case event.action do
      :create -> %{day: DateTime.to_date(event.occurred_at)}
      _ -> nil
    end
  end

  project MyApp.Notes.Note, :create, fn _event ->
    [{:increment, :count, 1}]
  end
end
```

## 6. Verify

After running migrations and starting the supervisor:

```elixir
iex> MyApp.Notes.create!(%{body: "hello"})
iex> AshEvents.Projections.Server.flush("notes_per_day_v1")
iex> AshEvents.Projections.Lag.snapshot()
[
  %{name: "notes_per_day_v1", status: :active, lag_events: 0, lag_seconds: 0.0, ...}
]
```

`Lag.snapshot/0` is also what the `mix ash_events_projections.lag` task
prints and what the `Probe` emits as `:telemetry` events.

## Next steps

  * [Attaching projections to resources](02-attaching-projections.md)
  * [Blue/green projection deploys](03-blue-green-deploys.md)
  * [Inspect the DLQ](../how-to/inspect-the-dlq.md)
