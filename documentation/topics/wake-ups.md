<!--
SPDX-FileCopyrightText: 2026 Luke Galea

SPDX-License-Identifier: MIT
-->

# Wake-ups

The wake-up is a change on your event log resource. Projectors drain on
boot, on this wake-up, on `Server.flush/1`, and after a rebuild, reset or
bootstrap; there is no polling. The wake-up is sent after the outermost
transaction commits, so it is safe when the event is created inside a larger
transaction that Ash opened (an action, or `Ash.transaction/3`):

```elixir
changes do
  change AshEvents.Projections.Events.Changes.NotifyProjectors, on: [:create]
end
```

The wake-up has three limits, all from how Ash holds notifications:

- Ash holds it only inside a transaction Ash opened. Inside a plain
  `Repo.transaction/1` the event is created while that transaction is still
  open and Ash drops the notification, logging a "Missed notifications"
  warning (silently, with `config :ash, :missed_notifications, :ignore`).
  Open the outer transaction with `Ash.transaction/3` instead.
- A bulk write to an event-tracked resource keeps its per-record notifications
  only with `notify?: true`, which defaults to `false`. Pass it, or call
  `Server.flush/1` afterwards.
- It needs `ash_events` 0.8.1 or later, which hands the event create's
  notifications back to the enclosing action.

A dropped wake-up is not retried: the projector catches up on the next wake-up,
`Server.flush/1` or restart.
