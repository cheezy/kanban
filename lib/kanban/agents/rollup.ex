defmodule Kanban.Agents.Rollup do
  @moduledoc """
  The subagent roll-up rule (W3171): a subagent's work counts under its parent
  agent instead of being hidden.

  A subagent is named after its parent with the subagent's own name in a
  trailing parenthesised part, as in `"Claude Opus 5.5 (stride:task-runner)"`:
  the parent is `"Claude Opus 5.5"` and the subagent, listed in the parent's
  `via`, is `"stride:task-runner"`. `split/1` is the one place that reads a
  name this way. A name it cannot split, such as `"Bot ()"` or
  `"Claude (Opus) 5.5"`, is not a subagent and keeps its own roster entry, so
  no name's work vanishes.

  The roll-up keeps the owner: identities are `{name, owner_key}` (W1244), and
  only the name is rolled, so two humans' agents never merge.

  Every function here is pure and works on binaries only; nothing creates an
  atom from an agent name.
  """

  # A base name with no parentheses, then one trailing parenthesised part that
  # ends the name. The inner part is checked for balance separately.
  @subagent_name ~r/\A(?<base>[^()]+?)\s*\((?<via>.*)\)\s*\z/us

  @doc """
  Splits a subagent name into `{:ok, {parent, subagent}}`, or returns `:error`
  when the name is not a subagent's.

  The name must end in one parenthesised part whose content is non-empty and
  balanced, preceded by a non-empty parent name with no parentheses. Both
  parts are trimmed.

      iex> Kanban.Agents.Rollup.split("Claude Opus 5.5 (stride:task-runner)")
      {:ok, {"Claude Opus 5.5", "stride:task-runner"}}

      iex> Kanban.Agents.Rollup.split("Bot ()")
      :error
  """
  @spec split(term()) :: {:ok, {String.t(), String.t()}} | :error
  def split(name) when is_binary(name) do
    with %{"base" => base, "via" => via} <- Regex.named_captures(@subagent_name, name),
         base = String.trim(base),
         via = String.trim(via),
         true <- base != "" and via != "" and balanced?(via) do
      {:ok, {base, via}}
    else
      _ -> :error
    end
  end

  def split(_name), do: :error

  @doc """
  The name an agent's work is counted under: the parent's name for a
  subagent, the name itself otherwise.
  """
  @spec parent_name(String.t()) :: String.t()
  def parent_name(name) do
    case split(name) do
      {:ok, {parent, _subagent}} -> parent
      :error -> name
    end
  end

  @doc """
  The identity an agent identity's work is counted under: the parent's name
  under the same owner key for a subagent, the identity itself otherwise.
  """
  @spec rolled_identity({String.t(), String.t()}) :: {String.t(), String.t()}
  def rolled_identity({name, owner_key}), do: {parent_name(name), owner_key}

  @doc """
  Whether an actor's work is counted under the roster entry `name`: the actor
  is that agent, or one of its subagents.
  """
  @spec rolls_up_to?(String.t() | nil, String.t()) :: boolean()
  def rolls_up_to?(actor, name) when is_binary(actor), do: parent_name(actor) == name
  def rolls_up_to?(_actor, _name), do: false

  @doc """
  The subagent names an entry worked through: the subagent part of every
  member identity that splits, sorted and without duplicates, so the order is
  stable from one render to the next.
  """
  @spec via([{String.t(), String.t()}]) :: [String.t()]
  def via(members) do
    members
    |> Enum.flat_map(fn {name, _owner_key} ->
      case split(name) do
        {:ok, {_parent, subagent}} -> [subagent]
        :error -> []
      end
    end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  Re-keys a map from agent identity to a list (such as
  `Kanban.Targets.DeliveryRollup`'s `agent_targets`) by rolled identity,
  joining the lists of a parent and its subagents without duplicates.
  """
  @spec roll_up_keys(%{{String.t(), String.t()} => list()}) ::
          %{{String.t(), String.t()} => list()}
  def roll_up_keys(map) do
    map
    |> Enum.group_by(fn {identity, _list} -> rolled_identity(identity) end, &elem(&1, 1))
    |> Map.new(fn {identity, lists} -> {identity, lists |> Enum.concat() |> Enum.uniq()} end)
  end

  # Parentheses inside the subagent part must pair up, so "A (b) (c)", whose
  # captured part is "b) (c", is not split.
  defp balanced?(text) do
    text
    |> String.graphemes()
    |> Enum.reduce_while(0, fn
      "(", depth -> {:cont, depth + 1}
      ")", 0 -> {:halt, -1}
      ")", depth -> {:cont, depth - 1}
      _char, depth -> {:cont, depth}
    end)
    |> Kernel.==(0)
  end
end
