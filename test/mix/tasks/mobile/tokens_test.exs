defmodule Mix.Tasks.Mobile.TokensTest do
  # async: false — swaps the process-wide Mix shell and changes the working
  # directory.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Kanban.Mobile.AndroidColorResources
  alias Kanban.Mobile.AndroidDesignSystem
  alias Kanban.Mobile.IosDesignSystem
  alias Kanban.Mobile.Tokens

  @moduletag :tmp_dir

  @task Mix.Tasks.Mobile.Tokens

  @css """
  .stride-marketing,
  .stride-screen {
    --bg: oklch(98% 0 0);
    --surface: #ffffff;
    --surface-2: oklch(97% 0 0);
    --surface-sunken: oklch(96% 0 0);
    --ink: oklch(18% 0 0);
    --ink-2: oklch(35% 0 0);
    --line: oklch(81% 0 0);
    --line-input: oklch(63% 0 0);
    --st-blocked: oklch(45% 0.2 25);
    --st-blocked-soft: oklch(96% 0.03 25);
    --stride-orange-ink: oklch(45% 0.18 40);
    --stride-orange-soft: oklch(96% 0.04 60);
    --stride-violet-ink: oklch(40% 0.18 280);
    --stride-violet-soft: oklch(96% 0.04 280);
    --scrim: oklch(18% 0 0 / 0.36);
    --r-sm: 4px;
    --font-sans: 'Geist', ui-sans-serif, sans-serif;
    --font-mono: 'Geist Mono', ui-monospace, monospace;
    font-size: 13px;
    line-height: 1.45;
    letter-spacing: -0.005em;
  }

  :where([data-theme="dark"]) .stride-marketing,
  :where([data-theme="dark"]) .stride-screen {
    --bg: oklch(16% 0 0);
  }

  @media (max-width: 767px) {
    .stride-marketing,
    .stride-screen {
      font-size: 14.5px;
    }
  }
  """

  setup do
    previous_shell = Mix.shell()
    Mix.shell(Mix.Shell.IO)
    on_exit(fn -> Mix.shell(previous_shell) end)
    :ok
  end

  # Call run([]) only inside the tmp dir, and give generate/1 a :root in it:
  # elsewhere they write the repository's tokens.json, iOS files and Android
  # DesignTokens.kt.
  test "generate/1 writes the render to the output path, creating its folder", %{tmp_dir: dir} do
    source = Path.join(dir, "app.css")
    output = Path.join([dir, "nested", "tokens.json"])
    opts = [source: source, output: output, root: dir]
    File.write!(source, @css)

    printed = capture_io(fn -> assert @task.generate(opts) == :ok end)

    assert printed =~ "Wrote #{output}"
    assert File.read!(output) == Tokens.render!(@css)

    unwritten =
      for {path, content} <- @css |> Tokens.build!() |> IosDesignSystem.render!(),
          dir |> Path.join(path) |> File.read() != {:ok, content},
          do: path

    assert unwritten == []

    [{path, content}] = @css |> Tokens.build!() |> AndroidDesignSystem.render!() |> Map.to_list()
    assert printed =~ "Wrote #{Path.join(dir, path)}"
    assert dir |> Path.join(path) |> File.read!() == content

    unwritten_colors =
      for {path, content} <- @css |> Tokens.build!() |> AndroidColorResources.render!(),
          dir |> Path.join(path) |> File.read() != {:ok, content},
          do: path

    assert unwritten_colors == []

    first = File.read!(output)
    capture_io(fn -> @task.generate(opts) end)
    assert File.read!(output) == first
  end

  test "run/1 with no arguments writes the default paths relative to the working directory",
       %{tmp_dir: dir} do
    source = Path.join(dir, Tokens.source_path())
    source |> Path.dirname() |> File.mkdir_p!()
    File.write!(source, @css)

    File.cd!(dir, fn -> capture_io(fn -> assert @task.run([]) == :ok end) end)

    written = dir |> Path.join(Tokens.output_path()) |> File.read!()
    assert written == Tokens.render!(@css)
  end

  test "generate/1 writes nothing when the stylesheet lacks a token a Material role is drawn from",
       %{tmp_dir: dir} do
    source = Path.join(dir, "app.css")
    output = Path.join(dir, "tokens.json")
    File.write!(source, String.replace(@css, "  --line-input: oklch(63% 0 0);\n", ""))

    assert_raise ArgumentError, ~r/the colour scheme's outline is --line-input/, fn ->
      @task.generate(source: source, output: output, root: dir)
    end

    assert File.ls!(dir) == ["app.css"]
  end

  test "the task takes no arguments" do
    assert_raise Mix.Error, ~r/takes no arguments, got: --force/, fn -> @task.run(["--force"]) end
  end
end
