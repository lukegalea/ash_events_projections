# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshEvents.Projections.Events.Notifier do
  @moduledoc """
  Broadcasts the projector wake-up for a committed event row.

  `AshEvents.Projections.Events.Changes.NotifyProjectors` addresses its
  notification to this module. Ash calls `notify/1` only after the outermost
  transaction has committed, so the event row is visible on other connections
  before any projector drains it. The message is
  `{:event_committed, event_log_module}`, sent to the
  `AshEvents.Projections.Config.pubsub()` topic configured by
  `AshEvents.Projections.Config.pubsub_topic/0`.
  """

  use Ash.Notifier

  alias AshEvents.Projections.Config

  @impl true
  def notify(%Ash.Notifier.Notification{data: event}) do
    Phoenix.PubSub.broadcast(
      Config.pubsub(),
      Config.pubsub_topic(),
      {:event_committed, event.__struct__}
    )

    :ok
  end
end
