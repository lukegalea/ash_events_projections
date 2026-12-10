# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshEvents.Projections.NotifyProjectorsTest do
  # async: false because every event create broadcasts on one global resource,
  # the PubSub topic from `Config.pubsub_topic/0`; concurrent tests would see
  # each other's wake-ups.
  use AshEvents.Projections.DataCase, async: false

  alias AshEvents.Projections.Config
  alias AshEvents.Projections.TestApp.Events.Event

  import AshEvents.Projections.TestApp.EventFactory

  # `Ash.transaction/3` is the outer transaction here because it is what a
  # tracked action opens: Ash holds notifications raised inside it until it
  # commits.
  @outer [Event]

  setup do
    :ok = Phoenix.PubSub.subscribe(Config.pubsub(), Config.pubsub_topic())
  end

  test "nested in an outer transaction, nothing is broadcast until the outermost commit" do
    {:ok, :done} =
      Ash.transaction(@outer, fn ->
        log_event!(action: :note_created)

        refute_receive {:event_committed, _}, 100
        :done
      end)

    assert_receive {:event_committed, Event}
    refute_receive {:event_committed, _}, 100
  end

  test "nested twice, the wake waits for the outermost commit" do
    {:ok, :done} =
      Ash.transaction(@outer, fn ->
        {:ok, :inner} =
          Ash.transaction(@outer, fn ->
            log_event!(action: :note_created)
            :inner
          end)

        refute_receive {:event_committed, _}, 100
        :done
      end)

    assert_receive {:event_committed, Event}
    refute_receive {:event_committed, _}, 100
  end

  test "several events in one outer transaction wake only after the commit" do
    {:ok, :done} =
      Ash.transaction(@outer, fn ->
        log_event!(action: :note_created)
        log_event!(action: :note_created)

        refute_receive {:event_committed, _}, 100
        :done
      end)

    assert_receive {:event_committed, Event}
    assert_receive {:event_committed, Event}
    refute_receive {:event_committed, _}, 100
  end

  test "a rolled-back outer transaction broadcasts nothing" do
    {:error, _} =
      Ash.transaction(@outer, fn ->
        log_event!(action: :note_created)
        Ash.DataLayer.rollback(@outer, :boom)
      end)

    refute_receive {:event_committed, _}, 100
  end

  test "a top-level create broadcasts once after commit" do
    log_event!(action: :note_created)

    assert_receive {:event_committed, Event}
    refute_receive {:event_committed, _}, 100
  end
end
