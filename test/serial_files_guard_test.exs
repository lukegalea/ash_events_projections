# SPDX-FileCopyrightText: 2026 Luke Galea
#
# SPDX-License-Identifier: MIT

defmodule AshEvents.Projections.SerialFilesGuardTest do
  # The checks are ScopedEnv.Guard.Case's (plain file reads, no database). Every list only
  # shrinks: make a file async, or move its write to ScopedEnv.Test, then delete its line.
  use ScopedEnv.Guard.Case,
    # Serial test files when the guard went in.
    serial_seed: ~w(
      test/ash_events/projections/attach_projection_test.exs
      test/ash_events/projections/config_test.exs
      test/ash_events/projections/dlq_test.exs
      test/ash_events/projections/lag_test.exs
      test/ash_events/projections/leader_monitor_test.exs
      test/ash_events/projections/notify_projectors_test.exs
      test/ash_events/projections/partition_column_test.exs
      test/ash_events/projections/probe_test.exs
      test/ash_events/projections/promotion_test.exs
      test/ash_events/projections/pubsub_listener_test.exs
      test/ash_events/projections/server_test.exs
      test/ash_events/projections/verify_test.exs
    )
end
