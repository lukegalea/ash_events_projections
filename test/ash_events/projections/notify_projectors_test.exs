# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshEvents.Projections.NotifyProjectorsTest do
  # async: false because every event create broadcasts on one global resource,
  # the PubSub topic from `Config.pubsub_topic/0`; concurrent tests would see
  # each other's wake-ups.
  use AshEvents.Projections.DataCase, async: false

  alias AshEvents.Projections.Config
  alias AshEvents.Projections.TestApp.Accounts.TrackedUser
  alias AshEvents.Projections.TestApp.Events.Event
  alias AshEvents.Projections.TestRepo

  import AshEvents.Projections.TestApp.EventFactory
  import ExUnit.CaptureLog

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

  describe "an event-tracked resource" do
    test "a single create wakes once, after the action commits" do
      Ash.create!(TrackedUser, %{email: unique_email()}, authorize?: false)

      assert_receive {:event_committed, Event}
      refute_receive {:event_committed, _}, 100
    end

    test "a bulk create with notify?: true wakes once per event" do
      result =
        Ash.bulk_create(
          [%{email: unique_email()}, %{email: unique_email()}],
          TrackedUser,
          :create,
          authorize?: false,
          notify?: true,
          return_errors?: true
        )

      assert result.status == :success
      assert_receive {:event_committed, Event}
      assert_receive {:event_committed, Event}
      refute_receive {:event_committed, _}, 100
    end

    # Limit, pinned on purpose: Ash keeps per-record bulk notifications only
    # with `notify?: true`, so a bulk write without it sends no wake. The README
    # and usage rules tell hosts to pass `notify?: true`.
    test "a bulk create without notify?: true writes the events and sends no wake" do
      result =
        Ash.bulk_create(
          [%{email: unique_email()}],
          TrackedUser,
          :create,
          authorize?: false,
          return_errors?: true
        )

      assert result.status == :success
      refute_receive {:event_committed, _}, 200
    end
  end

  # Limit, pinned on purpose: Ash holds a notification only while a transaction
  # that Ash opened is running. Inside a plain `Repo.transaction/1` the event
  # create notifies while that transaction is still open, so Ash drops the
  # notification. Hosts open the outer transaction with `Ash.transaction/3`.
  test "inside a plain Repo transaction the wake is not sent" do
    log =
      capture_log(fn ->
        {:ok, _} =
          TestRepo.transaction(fn ->
            log_event!(action: :note_created)
          end)
      end)

    refute_receive {:event_committed, _}, 200
    assert log =~ "Missed 1 notifications"
  end

  defp unique_email, do: "user-#{System.unique_integer([:positive])}@example.com"
end
