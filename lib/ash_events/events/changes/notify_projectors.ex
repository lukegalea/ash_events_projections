# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshEvents.Projections.Events.Changes.NotifyProjectors do
  @moduledoc """
  Wakes projection Servers after an event row is committed.

  Registers an `after_action` hook on the Event resource changeset that hands
  Ash a notification for `AshEvents.Projections.Events.Notifier`. Ash holds the
  notification until the outermost transaction commits, including when the
  event is created inside a larger transaction that Ash opened, such as a
  tracked action's or `Ash.transaction/3`. A rolled-back transaction sends
  nothing.

  Limits, all from how Ash holds notifications:

    * Inside a plain `Repo.transaction/1` Ash drops the notification (and logs
      "Missed notifications"). Open the outer transaction with
      `Ash.transaction/3`.
    * A bulk write to an event-tracked resource keeps per-record notifications
      only with `notify?: true`.
    * Needs `ash_events` 0.8.1 or later, which returns the event create's
      notifications to the enclosing action.

  A dropped wake-up is not retried; the projector catches up on the next one,
  `Server.flush/1` or restart.

  The notifier broadcasts `{:event_committed, event_log_module}` to the
  `AshEvents.Projections.Config.pubsub()` topic configured by
  `AshEvents.Projections.Config.pubsub_topic/0`. Every node in the cluster runs
  a `AshEvents.Projections.PubSubListener` that subscribes to this topic and
  forwards the wake-up to the appropriate `Server` processes via
  `Server.notify/1`.

  Using Phoenix.PubSub instead of `pg_notify` avoids the extra persistent
  Postgres connection (and the DB load from LISTEN/NOTIFY) that was flagged
  as problematic in the team review.

  The notification is routed with `for:`, so the event log resource does not
  list the notifier under `notifiers`.
  """

  use Ash.Resource.Change

  alias AshEvents.Projections.Events.Notifier

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, event ->
      notification = %Ash.Notifier.Notification{
        resource: changeset.resource,
        domain: changeset.domain,
        action: changeset.action,
        data: event,
        for: [Notifier]
      }

      {:ok, event, [notification]}
    end)
  end
end
