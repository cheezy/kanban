defmodule Kanban.JiraFixtures do
  @moduledoc """
  Loads the recorded Jira Cloud API responses in
  `test/support/fixtures/imports/jira/`.

  The files are real responses from the purpose-built Jira test site
  (`docs/plans/jira-import-test-site.md`), scrubbed of the site name,
  email address, account id, display name and avatar URLs before they
  were committed. The README beside them lists the request behind each
  file. Adapter tests feed them to `Req.Test` stubs, for example:

      Req.Test.stub(MyAdapter, fn conn ->
        Req.Test.json(conn, Kanban.JiraFixtures.load!("search_jql_page_1"))
      end)
  """

  @fixtures_dir Path.expand("fixtures/imports/jira", __DIR__)

  @doc """
  Returns the names of every recorded fixture, without the `.json`
  extension, sorted.
  """
  @spec names() :: [String.t()]
  def names do
    @fixtures_dir
    |> Path.join("*.json")
    |> Path.wildcard()
    |> Enum.map(&Path.basename(&1, ".json"))
    |> Enum.sort()
  end

  @doc """
  Returns the absolute path of the fixture directory.
  """
  @spec dir() :: String.t()
  def dir, do: @fixtures_dir

  @doc """
  Reads and decodes the named fixture, such as `"search_jql_page_1"`.

  Raises `ArgumentError` for a name that is not a recorded fixture, so a
  typo fails the test that made it instead of reading an unexpected path.
  """
  @spec load!(String.t()) :: map() | list()
  def load!(name) when is_binary(name) do
    if name in names() do
      @fixtures_dir
      |> Path.join(name <> ".json")
      |> File.read!()
      |> Jason.decode!()
    else
      raise ArgumentError,
            "no Jira fixture named #{inspect(name)}; known fixtures: #{Enum.join(names(), ", ")}"
    end
  end
end
