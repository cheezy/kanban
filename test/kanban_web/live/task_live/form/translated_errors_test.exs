defmodule KanbanWeb.TaskLive.Form.TranslatedErrorsTest do
  @moduledoc """
  What a person reads when the task form refuses a save is in their language (D549).

  The messages are made by the schemas and looked up in the errors catalog by their
  English text, so a message whose text changes without its catalog entry falls back
  to English. Each one is taken here from a real refused changeset.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Schemas.Task.BehaviourTestRow
  alias Kanban.Tasks.Dependencies
  alias Kanban.Tasks.Task
  alias Kanban.Tasks.Task.EmbedValidations
  alias KanbanWeb.BehaviourTestLabels
  alias KanbanWeb.CoreComponents
  alias KanbanWeb.TaskLive.Form.TechnicalDetails

  @row %{
    category: "Boundary",
    behaviour: "b",
    test_name: "t",
    type: "unit",
    status: "planned",
    position: 0
  }

  defp locales, do: Gettext.known_locales(KanbanWeb.Gettext) -- ["en"]

  # {what the person did, the error the form shows for it}
  defp refusals do
    [
      {"key file without a path", key_file_error(%{position: 0})},
      {"key file with an absolute path", key_file_error(%{file_path: "/etc", position: 0})},
      {"key file outside the project", key_file_error(%{file_path: "../x", position: 0})},
      {"verification step without a text", step_error(%{step_type: "command", position: 0})},
      {"row without a category", row_error(:category, %{@row | category: nil})},
      {"row without a behaviour", row_error(:behaviour, %{@row | behaviour: nil})},
      {"row without a test", row_error(:test_name, %{@row | test_name: nil})},
      {"row without a reason", row_error(:na_reason, %{@row | status: "not_applicable"})},
      {"row with an unknown type", row_error(:type, %{@row | type: "e2e"})},
      {"matrix with one category", matrix_error()},
      {"task that depends on itself", self_dependency_error()},
      {"over-long list entry", long_entry_error()},
      {"technical details that are not JSON", technical_details_error()},
      {"circular dependency", circular_dependency_error()}
    ]
  end

  defp key_file_error(attrs) do
    %Kanban.Schemas.Task.KeyFile{}
    |> EmbedValidations.validate_key_file_embed(attrs)
    |> error_on(:file_path)
  end

  defp step_error(attrs) do
    %Kanban.Schemas.Task.VerificationStep{}
    |> EmbedValidations.validate_verification_step_embed(attrs)
    |> error_on(:step_text)
  end

  defp row_error(field, attrs) do
    %BehaviourTestRow{}
    |> EmbedValidations.validate_behaviour_test_row_embed(attrs)
    |> error_on(field)
  end

  defp matrix_error,
    do: %Task{} |> Task.changeset(%{behaviour_test_matrix: [@row]}) |> matrix_error()

  defp matrix_error(changeset), do: error_on(changeset, :behaviour_test_matrix)

  defp self_dependency_error do
    %Task{identifier: "W1"}
    |> Task.changeset(%{dependencies: ["W1"]})
    |> error_on(:dependencies)
  end

  defp circular_dependency_error do
    column = user_fixture() |> board_fixture() |> column_fixture()
    first = task_fixture(column)
    second = task_fixture(column)
    second |> Ecto.Changeset.change(dependencies: [first.identifier]) |> Repo.update!()

    first
    |> Task.changeset(%{dependencies: [second.identifier]})
    |> Dependencies.validate_circular_dependencies()
    |> error_on(:dependencies)
  end

  defp technical_details_error do
    {params, outcome} =
      TechnicalDetails.decode_for_changeset(%{"title" => "t", "technical_details" => "{not json"})

    %Task{}
    |> Task.changeset(params)
    |> TechnicalDetails.maybe_add_error(outcome)
    |> error_on(:technical_details)
  end

  defp long_entry_error do
    %Task{}
    |> Task.changeset(%{security_considerations: [String.duplicate("a", 256)]})
    |> error_on(:security_considerations)
  end

  defp error_on(changeset, field), do: Keyword.fetch!(changeset.errors, field)

  defp shown(error, locale) do
    Gettext.with_locale(KanbanWeb.Gettext, locale, fn -> CoreComponents.translate_error(error) end)
  end

  defp matrix_shown(error, locale) do
    Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
      BehaviourTestLabels.matrix_error(error)
    end)
  end

  test "form errors: each refusal is worded in every web locale" do
    for {name, error} <- refusals(), english = shown(error, "en"), locale <- locales() do
      assert shown(error, locale) != english, "#{name} is in English in #{locale}"
    end
  end

  test "form errors: the English wording stays as it was" do
    assert shown(key_file_error(%{position: 0}), "en") ==
             "is required (relative path from project root)"

    assert shown(matrix_error(), "en") ==
             "must include at least one row for every category. Missing: Happy path, " <>
               "Error / exception, Null / empty, Concurrency, Lifecycle / wiring, " <>
               "Contract / serialization"
  end

  test "row without a category: the categories are named as in the select" do
    error = row_error(:category, %{@row | category: nil})

    for locale <- locales() do
      message = shown(error, locale)

      for name <- labels(BehaviourTestRow.categories(), locale) do
        assert message =~ name, "#{name} in #{locale}: #{message}"
      end
    end
  end

  describe "matrix_error/1" do
    test "matrix_error: names the missing categories as in the select" do
      missing = BehaviourTestRow.categories() -- ["Boundary"]

      for locale <- locales() do
        message = matrix_shown(matrix_error(), locale)
        names = missing |> labels(locale) |> Enum.join(", ")
        assert message =~ names, "#{locale}: #{message}"
      end
    end

    test "matrix_error: an error that names no category is worded as any other" do
      error = {"is invalid", [validation: :embed]}
      assert matrix_shown(error, "fr") == shown(error, "fr")
    end
  end

  defp labels(categories, locale) do
    Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
      Enum.map(categories, &BehaviourTestLabels.category_label/1)
    end)
  end
end
