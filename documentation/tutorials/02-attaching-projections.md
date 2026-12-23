<!--
SPDX-FileCopyrightText: 2026 Luke Galea

SPDX-License-Identifier: MIT
-->

# Attaching projections to resources

Shows how to add the `AshEvents.Projections.AttachProjection` extension to a
domain resource so that columns of a projection's stats table appear on it as
calculations, looked up by the grain the `via` projector's
`current_grain_for_record/1` returns.

To read the stats from the user's row, attach the projection as a calculation:

```elixir
defmodule MyApp.Users.User do
  use Ash.Resource,
    extensions: [AshEvents.Projections.AttachProjection]

  projections do
    attach_projection MyApp.Projections.NotesPerDayStats,
                      MyApp.Projections.NotesPerDayProjector do
      field :notes_today, :notes_count, :integer, default: 0
    end
  end
end
```

The projector named second must also define `current_grain_for_record/1` and
`preload_for_grain/0`:

```elixir
# in MyApp.Projections.NotesPerDayProjector
def preload_for_grain, do: []

def current_grain_for_record(user),
  do: %{user_id: user.id, date: Date.utc_today()}
```

`user.notes_today` is now a calculation that looks up the stats row for the
grain `current_grain_for_record/1` returns.
