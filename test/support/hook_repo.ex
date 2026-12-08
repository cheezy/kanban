defmodule Kanban.HookRepo do
  @moduledoc """
  Throwaway git repositories for the tests of the Stride hook sets, where a
  hook line or script can run without touching this checkout.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @root Path.expand("../..", __DIR__)

  # A git repo on main with a stub suite and a tracked .stride.md.
  def throwaway_repo(_context) do
    # The OS pid keeps two partitions of the suite, which are two VMs, apart.
    unique = "#{System.pid()}-#{System.unique_integer([:positive])}"
    repo = Path.join(System.tmp_dir!(), "stride-hooks-#{unique}")
    repo |> Path.join("test") |> File.mkdir_p!()
    on_exit(fn -> File.rm_rf!(repo) end)

    stub = """
    echo STUB_SUITE_RAN
    exit "${STUB_EXIT:-0}"
    """

    repo |> Path.join("test/partitioned_test.sh") |> File.write!(stub)
    repo |> Path.join(".stride.md") |> File.write!("the committed set\n")

    git!(repo, ["init", "--quiet", "--initial-branch", "main"])
    git!(repo, ["config", "user.name", "t"])
    git!(repo, ["config", "user.email", "t@t"])
    git!(repo, ["add", "-A"])
    git!(repo, ["commit", "--quiet", "-m", "init"])

    %{repo: repo}
  end

  def run_bash(repo, args, env) do
    System.cmd("bash", args, cd: repo, env: env, stderr_to_stdout: true)
  end

  def git!(repo, args) do
    {output, 0} = System.cmd("git", args, cd: repo, stderr_to_stdout: true)
    output
  end

  # Copies a file of this checkout to the same path in the throwaway repo.
  def copy!(repo, file) do
    @root |> Path.join(file) |> File.cp!(Path.join(repo, file))
  end

  # A stub command in bin/, which run_script/3 puts first on the PATH.
  def stub!(repo, name, body), do: executable!(repo, Path.join("bin", name), body)

  # A stub mix that echoes its MIX_ENV and arguments, and fails when its first
  # argument is $STUB_MIX_FAILS.
  def stub_mix!(repo) do
    stub!(repo, "mix", """
    echo "mix[$MIX_ENV] $*"
    [ "${STUB_MIX_FAILS:-}" != "$1" ]
    """)
  end

  # An executable bash script at any path in the repo.
  def executable!(repo, path, body) do
    path = Path.join(repo, path)
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, "#!/usr/bin/env bash\n" <> body)
    File.chmod!(path, 0o755)
  end

  # Changes, or creates, a file of the repo.
  def write!(repo, path) do
    path = Path.join(repo, path)
    path |> Path.dirname() |> File.mkdir_p!()
    File.write!(path, "changed\n")
  end

  # Runs test/SCRIPT with the stubs in bin/ first on the PATH.
  def run_script(repo, script, env \\ []) do
    path = Path.join(repo, "bin") <> ":" <> System.fetch_env!("PATH")
    run_bash(repo, ["test/" <> script], [{"PATH", path}, {"MIX_ENV", nil} | env])
  end
end
