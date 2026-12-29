defmodule KanbanWeb.TaskLive.Form.SectionVisibility do
  @moduledoc """
  Whether the task form shows a section that appears only when one of its
  fields has a value, such as the agent names and the actual metrics.
  """

  alias Ecto.Changeset

  @doc """
  True when any of `fields` has a value in the stored task or in the form.

  The stored value counts even after the user cleared its input: a section
  that went away with its last value would take its inputs with it, and the
  cleared value would never be submitted.
  """
  @spec any_value?(Phoenix.HTML.Form.t(), [atom()]) :: boolean()
  def any_value?(%Phoenix.HTML.Form{source: %Changeset{} = changeset}, fields) do
    Enum.any?(fields, &(Map.get(changeset.data, &1) || Changeset.get_field(changeset, &1)))
  end
end
