defmodule KanbanWeb.ArchivePeriodTest do
  use KanbanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Kanban.Archives.RetentionStatus
  alias KanbanWeb.ArchivePeriod
  alias KanbanWeb.LocalTime

  @locales ~w(de en es fr ja pt zh)

  defp in_locale(locale, fun), do: Gettext.with_locale(KanbanWeb.Gettext, locale, fun)

  describe "sentence/1" do
    test "states the period in days, singular and plural" do
      assert ArchivePeriod.sentence(1) ==
               "Archived tasks are deleted 1 day after they are archived."

      assert ArchivePeriod.sentence(30) ==
               "Archived tasks are deleted 30 days after they are archived."
    end

    test "is nil when nothing is deleted" do
      assert ArchivePeriod.sentence(:infinity) == nil
      assert ArchivePeriod.sentence(nil) == nil
    end

    test "is translated with the count in every locale" do
      for locale <- @locales, days <- [1, 2, 3650] do
        sentence = in_locale(locale, fn -> ArchivePeriod.sentence(days) end)

        assert sentence =~ Integer.to_string(days)
        if locale != "en", do: refute(sentence =~ "Archived tasks")
      end
    end
  end

  describe "confirm/2" do
    test "adds the period sentence after the prompt" do
      assert ArchivePeriod.confirm("Archive it?", 7) ==
               "Archive it? Archived tasks are deleted 7 days after they are archived."
    end

    test "leaves the prompt alone when nothing is deleted" do
      assert ArchivePeriod.confirm("Archive it?", :infinity) == "Archive it?"
      assert ArchivePeriod.confirm("Archive it?", nil) == "Archive it?"
    end
  end

  describe "move_line/1" do
    test "states the Organization's period and when it starts to apply" do
      line = ArchivePeriod.move_line(90)

      assert line =~
               "Archived tasks in this Organization are deleted 90 days after they are archived."

      assert line =~ "7 days after the move"
    end

    test "says the Organization keeps archived tasks forever" do
      assert ArchivePeriod.move_line(:infinity) ==
               "This Organization keeps archived tasks forever."
    end

    test "is translated in every locale" do
      for locale <- @locales -- ["en"] do
        refute in_locale(locale, fn -> ArchivePeriod.move_line(1) end) =~ "Organization"
        refute in_locale(locale, fn -> ArchivePeriod.move_line(:infinity) end) =~ "Organization"
      end
    end
  end

  describe "row_state_text/1 and row_state_kind/1" do
    # The nightly run can delete a task later on the very day its period ends.
    test "a dated row reads Deleted on or after the date with the year" do
      date = ~U[2036-12-04 10:00:00Z]

      assert ArchivePeriod.row_state_text({:deleted_after, date}) ==
               "Deleted on or after #{LocalTime.format(date, :short_date)}"

      assert ArchivePeriod.row_state_text({:deleted_after, date}) =~ "2036"
      assert ArchivePeriod.row_state_kind({:deleted_after, date}) == "deleted_after"
    end

    test "each kept state has its text and kind" do
      assert ArchivePeriod.row_state_text(:kept_goal) == "Kept while a task in this goal is open"

      assert ArchivePeriod.row_state_text(:kept_dependency) ==
               "Kept while another task depends on it"

      assert ArchivePeriod.row_state_text(:kept_link) == "Kept while a task linked to it is kept"
      assert ArchivePeriod.row_state_text(:kept_forever) == "Kept forever"

      assert Enum.map(
               [:kept_goal, :kept_dependency, :kept_link, :kept_forever],
               &ArchivePeriod.row_state_kind/1
             ) ==
               ["kept_goal", "kept_dependency", "kept_link", "kept_forever"]
    end

    test "every state is translated in every locale" do
      states = [
        {:deleted_after, ~U[2036-12-04 10:00:00Z]},
        :kept_goal,
        :kept_dependency,
        :kept_link,
        :kept_forever
      ]

      for locale <- @locales -- ["en"], state <- states do
        text = in_locale(locale, fn -> ArchivePeriod.row_state_text(state) end)
        refute text =~ "Kept"
        refute text =~ "Deleted"
      end
    end
  end

  describe "period_header/1" do
    test "states the period in force" do
      html =
        render_component(&ArchivePeriod.period_header/1,
          status: %RetentionStatus{board_id: 1, days: 30}
        )

      assert html =~ "data-archive-retention-period"
      assert html =~ "Archived tasks are deleted 30 days after they are archived."
      refute html =~ "data-archive-retention-pending"
    end

    test "says a board kept forever keeps them" do
      html =
        render_component(&ArchivePeriod.period_header/1,
          status: %RetentionStatus{board_id: 1, days: :infinity}
        )

      assert html =~ "Archived tasks on this board are kept forever."
    end

    test "adds the From line for a pending change, with the year" do
      effective_at = ~U[2027-01-15 09:00:00Z]

      status = %RetentionStatus{
        board_id: 1,
        days: 365,
        pending: %{days: 1, effective_at: effective_at}
      }

      html = render_component(&ArchivePeriod.period_header/1, status: status)

      assert html =~ "data-archive-retention-pending"

      assert html =~
               "From #{LocalTime.format(effective_at, :date)}, archived tasks will be deleted 1 day after they are archived."

      assert html =~ "2027"
    end
  end
end
