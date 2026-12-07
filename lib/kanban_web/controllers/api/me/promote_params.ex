defmodule KanbanWeb.API.Me.PromoteParams do
  @moduledoc """
  Casts the body of `POST /api/me/boards/:id/promote` (W2759): `task_ids`, a
  list of task ids, `goal_ids`, a list of goal ids each standing for its
  Backlog tasks (W3032), and `needs_review`, a boolean (optional). Either list
  may be left out, but together they must name 1 to 100 ids. Any other key is
  ignored, so the app can never send an edit beyond `needs_review`. A failure
  is a changeset, rendered as `422 {"errors": {field: [message]}}` by
  `KanbanWeb.API.Me.FallbackController`; an empty or oversized selection is
  reported on `task_ids`, as it always was.
  """

  import Ecto.Changeset

  alias Kanban.Tasks.Promote

  @max_bigint 9_223_372_036_854_775_807
  @types %{task_ids: {:array, :integer}, goal_ids: {:array, :integer}, needs_review: :boolean}

  @doc """
  Returns `{:ok, task_ids, goal_ids, needs_review}`, where a list that was not
  sent is `[]` and `needs_review` is `true`, `false` or `nil` when it was not
  sent, or `{:error, changeset}`.
  """
  @spec cast(map()) ::
          {:ok, [pos_integer()], [pos_integer()], boolean() | nil}
          | {:error, Ecto.Changeset.t()}
  def cast(params) when is_map(params) do
    params
    |> changeset()
    |> apply_action(:insert)
    |> to_result()
  end

  defp changeset(params) do
    {%{}, @types}
    |> cast(params, Map.keys(@types))
    |> validate_selection()
    |> validate_change(:task_ids, &validate_ids/2)
    |> validate_change(:goal_ids, &validate_ids/2)
  end

  defp to_result({:ok, data}) do
    {:ok, Map.get(data, :task_ids) || [], Map.get(data, :goal_ids) || [],
     Map.get(data, :needs_review)}
  end

  defp to_result({:error, _changeset} = error), do: error

  defp validate_ids(field, ids) do
    if Enum.all?(ids, &(is_integer(&1) and &1 > 0 and &1 <= @max_bigint)),
      do: [],
      else: [{field, "is invalid"}]
  end

  # The size of the selection, across both lists, counted as sent: a repeated
  # id counts toward the 100. It runs before the per-id check, as the old
  # validate_length did, so an oversized list holding an invalid id answers
  # both messages; only a list that failed to cast, which has nothing to
  # count, skips it.
  defp validate_selection(changeset) do
    if Keyword.has_key?(changeset.errors, :task_ids) or
         Keyword.has_key?(changeset.errors, :goal_ids) do
      changeset
    else
      changeset |> selection_size() |> check_size(changeset)
    end
  end

  defp selection_size(changeset) do
    length(get_field(changeset, :task_ids) || []) + length(get_field(changeset, :goal_ids) || [])
  end

  defp check_size(0, changeset), do: add_error(changeset, :task_ids, "can't be blank")

  defp check_size(size, changeset) do
    max = Promote.max_tasks()

    if size > max,
      do:
        add_error(changeset, :task_ids, "should have at most %{count} item(s)",
          count: max,
          validation: :length,
          kind: :max,
          type: :list
        ),
      else: changeset
  end
end
