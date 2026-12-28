defmodule Kanban.Imports.Report.FileSources do
  @moduledoc """
  The reads behind `Kanban.Imports.Report.Files`: what became of each staged
  Jira file of a run, loaded once. Nothing here authorizes or writes; the
  caller has already been allowed to read the run.

    * `items`: the issues that have a file, holding only their files, with each
      file a restricted comment points at marked `restricted?`; from staging, or
      from what the report keeps of it (`Kanban.Imports.Report.Ledger`) when the
      rest of the report comes from there, which `staged?` says;
    * `links`: the import link of each task the run wrote, by Jira issue id,
      with only its list of files not copied;
    * `copied`: `{task_id, file id}` of each file a task was given, those
      since removed in Stride included;
    * `rewrites`: for each open or signed-off rewrite, by its id, the files
      its bundle lists (`t:rewrite_files/0`);
    * `site`: the address of the run's Jira site, or nil when its connection
      was deleted.

  Bundles, drafts and staged data are untrusted Jira and agent text: they are
  decoded and compared, never logged, and never turned into atoms.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Item
  alias Kanban.Imports.Report.Ledger
  alias Kanban.Imports.Report.Sources
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.CitedFiles
  alias Kanban.Imports.Rewrite.SourceFiles
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Repo

  # A rewrite in one of these has a frozen bundle.
  @frozen [:pending, :drafted, :signed_off]

  @typedoc """
  The files of one frozen bundle: `held`, the ids of the files Stride held
  for each issue key, in the bundle's order; `refused`, why each other file
  was not copied, by `refused_key/2`; and, once signed off,
  `waiting`, the held ids still to be copied onto a task, and `used`, those a
  written task cites.
  """
  @type rewrite_files :: %{
          held: %{String.t() => [integer()]},
          refused: %{{String.t(), {:url | :name, term()}} => String.t()},
          waiting: MapSet.t(integer()),
          used: MapSet.t(integer())
        }

  @type t :: %{
          staged?: boolean(),
          items: [Item.t()],
          links: %{String.t() => TaskLink.t()},
          copied: MapSet.t({integer(), String.t()}),
          rewrites: %{integer() => rewrite_files()},
          site: String.t() | nil
        }

  @doc """
  Loads what the files of `run` are classified from. `sources` is what
  `Kanban.Imports.Report.Sources.load/1` loaded for the same run. With no
  file nothing else is read.
  """
  @spec load(Run.t(), Sources.t()) :: t()
  def load(%Run{} = run, sources) do
    run |> items(sources) |> load(run, sources)
  end

  # The files the ledger keeps were marked as it was written.
  defp items(run, %{staged?: false}), do: Staging.files_items(run, Ledger.source())

  defp items(run, _staged) do
    case Staging.files_items(run) do
      [] ->
        []

      items ->
        hidden = Staging.hidden_files(run)
        Enum.map(items, &SourceFiles.hide(&1, hidden))
    end
  end

  defp load([], _run, %{staged?: staged?, site: site}) do
    %{
      staged?: staged?,
      items: [],
      links: %{},
      copied: MapSet.new(),
      rewrites: %{},
      site: site
    }
  end

  defp load(items, run, sources) do
    %{
      staged?: sources.staged?,
      items: items,
      links: links(run),
      copied: copied(run),
      rewrites: rewrites(run, sources),
      site: sources.site
    }
  end

  defp links(%Run{id: run_id}) do
    from(l in TaskLink,
      where: l.run_id == ^run_id,
      select: %{
        struct(l, [:id, :task_id, :source_site, :external_id])
        | unmapped:
            type(
              fragment(
                "jsonb_build_object(?::text, ?->(?::text))",
                ^NotCopied.key(),
                l.unmapped,
                ^NotCopied.key()
              ),
              :map
            )
      }
    )
    |> Repo.all()
    |> Map.new(&{&1.external_id, &1})
  end

  defp copied(%Run{id: run_id}) do
    from(l in AttachmentLink, where: l.run_id == ^run_id, select: {l.task_id, l.external_id})
    |> Repo.all()
    |> MapSet.new()
  end

  # -- rewrites -----------------------------------------------------------------

  defp rewrites(run, %{rewrites: rewrites}) do
    case for %{id: id, status: status} <- Map.values(rewrites), status in @frozen, do: id do
      [] -> %{}
      ids -> rewrites_by_id(ids, waiting(run))
    end
  end

  defp rewrites_by_id(ids, waiting) do
    from(r in Rewrite,
      where: r.id in ^ids,
      select: %{
        id: r.id,
        bundle: r.bundle_json,
        download_results: fragment("?->'download_results'", r.draft),
        coverage_map: fragment("?->'coverage_map'", r.coverage),
        left_out: fragment("?->'review'->'left_out'", r.coverage)
      }
    )
    |> Repo.all()
    |> Map.new(&{&1.id, rewrite_files(&1, waiting)})
  end

  defp rewrite_files(row, waiting) do
    bundle = decode(row.bundle)

    %{
      held: held(bundle),
      refused: refused(bundle),
      waiting: waiting,
      used: used(row, CitedFiles.listed_ids(bundle))
    }
  end

  defp decode(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, %{} = bundle} -> bundle
      _invalid -> %{}
    end
  end

  defp decode(_json), do: %{}

  defp held(bundle) do
    for(%{"id" => id, "key" => key} when is_integer(id) <- list(bundle["files"]), do: {key, id})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp refused(bundle) do
    for %{"key" => key, "reason" => reason} = file when is_binary(reason) <-
          list(bundle["files_not_copied"]),
        into: %{},
        do: {refused_key(key, %{url: file["url"], filename: file["filename"]}), reason}
  end

  @doc """
  What a file of the issue `key` that a bundle lists as not copied is found by:
  its address, or its name when Jira gave none. The name alone would not do, as
  the report keeps none of a restricted issue's files.
  """
  @spec refused_key(String.t(), map()) :: {String.t(), {:url | :name, term()}}
  def refused_key(key, %{url: url}) when is_binary(url), do: {key, {:url, url}}
  def refused_key(key, file), do: {key, {:name, file[:filename]}}

  # The files sign-off gave to a task: downloaded by the agent and cited by a
  # task that was not left out (Kanban.Imports.Rewrite.Writer.Plan).
  defp used(row, listed_ids) do
    left_out = list(row.left_out)

    %{downloaded: cited} = CitedFiles.split(row.coverage_map, row.download_results, listed_ids)
    for {id, tasks} <- cited, tasks -- left_out != [], into: MapSet.new(), do: id
  end

  # The files of the run's signed-off rewrites not on all their tasks yet.
  defp waiting(%Run{id: run_id}) do
    from(f in RewriteFile,
      join: r in assoc(f, :rewrite),
      where: r.run_id == ^run_id and r.status == :signed_off and f.pending_task_ids != ^[],
      select: f.id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []
end
