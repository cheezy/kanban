defmodule Kanban.ChangesetDate do
  @moduledoc """
  Changeset checks for `:date` fields the database must be able to store.

  Ecto casts any `Calendar.ISO` date, including years before 1 AD, but a
  PostgreSQL `date` stops at 4713 BC and the insert then raises instead of
  returning a changeset error. Years after 9999 are already refused by the
  cast. Calendar-day fields such as a target date have no use for a year
  before 1, so `validate_calendar_year/2` refuses those as "is invalid", the
  same message the cast gives a year after 9999.
  """

  import Ecto.Changeset

  @doc """
  Adds "is invalid" to each of `fields` whose change is a date before year 1.
  """
  @spec validate_calendar_year(Ecto.Changeset.t(), [atom()]) :: Ecto.Changeset.t()
  def validate_calendar_year(%Ecto.Changeset{} = changeset, fields) when is_list(fields) do
    Enum.reduce(fields, changeset, fn field, acc ->
      validate_change(acc, field, fn
        ^field, %Date{year: year} when year < 1 -> [{field, {"is invalid", [validation: :year]}}]
        _field, _date -> []
      end)
    end)
  end
end
