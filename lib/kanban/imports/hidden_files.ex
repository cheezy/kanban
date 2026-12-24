defmodule Kanban.Imports.HiddenFiles do
  @moduledoc """
  Whether a restricted comment on **another** issue of a run points at a file
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 20). A file its own
  issue's restricted comments point at is marked `restricted?` when it is
  read; those of other issues can only be compared once the whole run is
  staged.

  Until then each staged issue keeps what its restricted comments may mean on
  another issue: the attachment ids they link to (`hidden_file_ids` of
  `Kanban.Imports.Item`), and a mark (`hidden_file_marks`) for each file name
  and number they hold and each issue whose files they link to as one
  archive. `Kanban.Imports.Staging.hidden_files/1` joins them over the run.

  A mark is a digest, so staging does not hold the words of a restricted
  comment. It is not a secret from someone who can read staging: a short
  number can be found again by trying them all.
  """

  alias Kanban.Imports.FileName
  alias Kanban.Imports.Item

  @typedoc "What the restricted comments of a run may point at."
  @type t :: MapSet.t(String.t())

  # 96 bits: two different names do not meet by chance.
  @mark_bytes 12

  @doc """
  The mark of a file's name, folded already (`Kanban.Imports.FileName`), of
  an attachment's number, or of the Jira id of an issue whose files are meant
  together.
  """
  @spec mark(:name | :number | :issue, String.t()) :: String.t()
  def mark(kind, value) when kind in [:name, :number, :issue] and is_binary(value) do
    <<mark::binary-size(@mark_bytes), _rest::binary>> =
      :crypto.hash(:sha256, [Atom.to_string(kind), 0, value])

    # The colon keeps a mark from ever equalling an attachment id.
    ":" <> Base.url_encode64(mark)
  end

  @doc "Whether `hidden` holds the `file` of the issue with id `issue_id`."
  @spec hidden?(Item.attachment(), String.t(), t()) :: boolean()
  def hidden?(%{external_id: id, filename: filename}, issue_id, hidden) do
    name = FileName.fold(filename)

    id in hidden or mark(:number, id) in hidden or mark(:issue, issue_id) in hidden or
      (name != nil and mark(:name, name) in hidden)
  end
end
