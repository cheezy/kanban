defmodule Kanban.ProgramsFixtures do
  @moduledoc """
  This module defines test helpers for creating `Kanban.Programs.Program`
  entities.
  """

  alias Kanban.Programs.Program
  alias Kanban.Repo

  @doc """
  Generate a program owned by the given user.

  `owner_id` is set server-side on the struct (it is not castable), matching
  how the application assigns ownership from the authenticated user.

  The default date is always ahead of today, so a program with open work is not
  missed. Give a `target_date` when the test states the date.
  """
  def program_fixture(owner, attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        name: "Program #{System.unique_integer([:positive])}",
        target_date: Date.add(Date.utc_today(), 180)
      })

    {:ok, program} =
      %Program{owner_id: owner.id}
      |> Program.changeset(attrs)
      |> Repo.insert()

    program
  end
end
