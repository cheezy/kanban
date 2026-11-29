defmodule Kanban.ChangesetDateTest do
  use ExUnit.Case, async: true

  import Ecto.Changeset

  alias Kanban.ChangesetDate

  defp changeset(date) do
    {%{}, %{due: :date, name: :string}}
    |> cast(%{due: date, name: "x"}, [:due, :name])
    |> ChangesetDate.validate_calendar_year([:due])
  end

  describe "validate_calendar_year/2" do
    test "refuses a date before year 1 as is invalid" do
      for date <- ["-5000-01-01", "-4714-01-01", "-0001-06-15", "0000-12-31"] do
        changeset = changeset(date)

        refute changeset.valid?, date
        assert [due: {"is invalid", [validation: :year]}] = changeset.errors
      end
    end

    test "keeps dates from year 1 to 9999" do
      for date <- ["0001-01-01", "1900-01-01", "2027-03-31", "9999-12-31"] do
        assert changeset(date).valid?, date
      end
    end

    test "leaves an unchanged or missing date alone" do
      assert changeset(nil).valid?
    end
  end
end
