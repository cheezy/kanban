defmodule Kanban.Imports.Rewrite.KeptDraft do
  @moduledoc """
  What becomes of a draft when the bundle it was written from is built again
  (**Rebuild bundle**, `docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 4).
  A pure function: it reads no row and writes none.

  The draft itself is never changed. Its coverage report is worked out again
  against the new bundle, so the page lists every new source id as uncovered
  and sign-off, which works it out the same way
  (`Kanban.Imports.Rewrite.Writer.Plan`), is refused until each is covered or
  dropped. The person's drops and the tasks they left out are kept: an issue
  they dropped as a whole stays dropped, with any text it has gained since.
  Their **Reviewed** ticks are cleared when the bundle is not the one they
  read, since an issue they ticked may now read differently, and kept when it
  is byte for byte the same.
  """

  alias Kanban.Imports.Review.View
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Coverage
  alias Kanban.Imports.Rewrite.Draft

  @doc """
  The changes to store with `bundle_json`, the new bundle of `rewrite`, for
  the draft it holds: its `:coverage`, and `:stale`, whether the draft was
  written from another bundle than this one. `[]` when it holds no draft.
  `rewrite` still holds the bundle it had before, whose hash says whether the
  person's ticks stand.
  """
  @spec changes(Rewrite.t(), String.t()) :: keyword()
  def changes(%Rewrite{draft: %{} = draft} = rewrite, bundle_json) when is_binary(bundle_json) do
    coverage = rewrite.coverage || %{}
    sha256 = Rewrite.sha256_hex(bundle_json)

    [
      coverage:
        Map.merge(coverage, %{
          "report" => Coverage.compute(bundle_json, struct_of(draft, coverage)),
          "review" => coverage |> View.review() |> ticks_kept(rewrite.bundle_sha256 == sha256)
        }),
      stale: draft["bundle_sha256"] != sha256
    ]
  end

  def changes(%Rewrite{}, bundle_json) when is_binary(bundle_json), do: []

  defp ticks_kept(review, true), do: review
  defp ticks_kept(review, false), do: %{review | "ticks" => []}

  # The stored draft as Kanban.Imports.RewriteDrafts had it when it computed
  # the first report.
  defp struct_of(draft, coverage) do
    %Draft{
      tasks: draft["tasks"] || [],
      coverage_map: coverage["coverage_map"] || %{},
      download_results: draft["download_results"] || []
    }
  end
end
