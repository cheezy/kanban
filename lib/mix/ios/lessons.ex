defmodule Mix.Ios.Lessons do
  @moduledoc """
  Checks the iOS app's Swift against the lessons earlier tasks wrote into the
  `stride-ios` skills, so a rule that a review or a test run once caught is
  caught in seconds instead, before the build.

  Each lesson is a rule: a pattern that the lesson forbids, the folders it
  applies to, what to do instead and where the lesson is written. By default
  only the lines a branch adds are checked: the Swift lines that differ from
  `main` under `mobile/ios`, and every line of an untracked Swift file. Code
  that was there before is left alone.

  A line that must break a rule says why in a comment, on the line itself or on
  the line above it:

      .lineLimit(1) // lesson-ok: a label chip's name is one short word

  Comment lines are not checked, and neither are the generated `L10n.swift`
  and `DesignTokens.swift`.
  """

  alias Mix.Ios

  @ios "mobile/ios"

  @scopes %{
    app: "mobile/ios/Stride/",
    kit: "mobile/ios/StrideKit/Sources/",
    unit_test: ["mobile/ios/StrideTests/", "mobile/ios/StrideKit/Tests/"],
    ui_test: "mobile/ios/StrideUITests/"
  }

  @generated ["/L10n.swift", "/DesignTokens.swift"]

  @typedoc "A lesson: what it forbids, where, what to do instead, and its source."
  @type rule :: %{
          id: String.t(),
          pattern: Regex.t(),
          scopes: [atom()],
          message: String.t(),
          lesson: String.t()
        }

  @typedoc "A line that breaks a lesson."
  @type finding :: %{path: String.t(), line: pos_integer(), text: String.t(), rule: rule()}

  @doc """
  The lessons. A rule's `scopes` name the folders it applies to: `:app` is
  `Stride/`, `:kit` is StrideKit's sources, `:unit_test` is `StrideTests/` and
  StrideKit's tests, and `:ui_test` is `StrideUITests/`.
  """
  @spec rules() :: [rule()]
  def rules,
    do: text_rules() ++ design_rules() ++ swift_rules() ++ test_rules() ++ version_rules()

  defp text_rules do
    [
      rule(
        "fixed-separator",
        ~r/\.joined\(separator: "(, ?| |; ?)"\)/,
        [:app],
        "List a reading's parts with `.formatted(.list(type: .and, width: .narrow).locale(locale))`, " <>
          "or join sentences through one catalog string with placeholders",
        "stride-ios-design, Before you write (W2797)"
      ),
      rule(
        "list-unit",
        ~r/\.list\(type: \.unit/,
        [:app, :kit, :unit_test],
        "`ListFormatStyle.ListType` has only `.and` and `.or`",
        "stride-ios-design, Before you write (W2803)"
      ),
      rule(
        "plus-count",
        ~r/"\+\\\(/,
        [:app, :kit],
        "Format a signed count with `.number.sign(strategy: .always()).locale(locale)`",
        "stride-ios-design, Before you write (W2797)"
      ),
      rule(
        "literal-text",
        ~r/(?<![\w.])(Text|Button|Label|Toggle|Link|Section|TextField|SecureField|Picker|Menu)\(\s*"|\.(navigationTitle|accessibilityLabel|accessibilityHint|accessibilityValue|help)\(\s*"/,
        [:app],
        "Visible text comes from the mobile catalog (`Text(.key)` or an `L10n` accessor); " <>
          "show a server value with `Text(verbatim:)`",
        "stride-ios-design, Before you write; from mobile/ios/CLAUDE.md, all seven locales"
      )
    ]
  end

  defp design_rules do
    [
      rule(
        "hard-coded-colour",
        ~r/\bColor\((red|white|hue):|\bColor\(\.(sRGB|displayP3)|\bColor\.(red|blue|green|orange|yellow|purple|pink|gray|black|white|mint|teal|cyan|indigo|brown|primary|secondary)\b|\bUIColor\(|\.(foregroundStyle|background|fill|tint|stroke)\(\s*\.(red|blue|green|orange|yellow|purple|pink|gray|black|white|mint|teal|cyan|indigo|brown|primary|secondary|tertiary)\b/,
        [:app],
        "Use the generated token colours, such as `Color(.ink2)`, in light and dark",
        "stride-ios-design, Before you write"
      ),
      rule(
        "hard-coded-font",
        ~r/\bFont\.(system|custom)\(|\.font\(\s*\.(system|custom)\(|\.font\(\s*\.(largeTitle|title|title2|title3|headline|subheadline|body|callout|footnote|caption|caption2)\b/,
        [:app],
        "Use the generated type styles, such as `.textStyle(.body)`",
        "stride-ios, Before you write"
      ),
      rule(
        "line-limit-one",
        ~r/\.lineLimit\(1\)/,
        [:app],
        "The Dynamic Type audit reports clipped text: let it wrap with " <>
          "`.fixedSize(horizontal: false, vertical: true)` and stack at the accessibility sizes",
        "stride-ios-data, Before you write (W2800)"
      ),
      rule(
        "periodic-timeline",
        ~r/\.periodic\(from:/,
        [:app],
        "Use `TimelineView(.everyMinute)`; `.periodic(from: .now, by:)` takes a new start on every body pass",
        "stride-ios, Before you write (W2797)"
      )
    ]
  end

  defp swift_rules do
    [
      rule(
        "manual-binding",
        ~r/\bBinding\(\s*get:/,
        [:app],
        "Bind to the model's property and react in `onChange`, or take the selection and a closure",
        "stride-ios, Before you write; from swiftui-pro, data flow (W2803)"
      ),
      rule(
        "deprecated-swiftui",
        ~r/\bNavigationView\b|\.cornerRadius\(|\.foregroundColor\(|\.edgesIgnoringSafeArea\(|\.accentColor\(|\.onChange\(of:[^)]*perform:/,
        [:app],
        "Use the current API: `NavigationStack`, `clipShape(.rect(cornerRadius:))`, " <>
          "`foregroundStyle`, `ignoresSafeArea`, `tint`, two-parameter `onChange`",
        "stride-ios, Before you write; from swiftui-pro, api.md"
      ),
      rule(
        "task-in-on-appear",
        ~r/\.onAppear\s*\{\s*Task\s*\{/,
        [:app],
        "Use `.task`, which is cancelled when the view goes",
        "stride-ios, Before you write; from swiftui-pro, api.md"
      ),
      rule(
        "focus-on-open",
        ~r/\.onAppear\s*\{\s*\w*(?:[Ff]ocus|[Ee]diting)\w*\s*=\s*true/,
        [:app],
        "Leave a sheet's field unfocused until it is tapped: focused on opening, the keyboard comes up uninvited",
        "stride-ios-design, Before you write; from mobile/ios/CLAUDE.md, accessibility (W2800, W2803)"
      ),
      rule(
        "generic-body",
        ~r/<\s*Body\s*[:>,]/,
        [:app],
        "Never name a generic parameter `Body`, which shadows `View.Body`; use `Content`",
        "stride-ios, Before you write (W2797)"
      ),
      rule(
        "logging",
        ~r/(?<![\w.])(print|debugPrint|dump|NSLog)\(/,
        [:app, :kit],
        "The app does not log: a device token, refresh token, approval key or signature could reach the log",
        "stride-ios, Before you write"
      ),
      rule(
        "unchecked-sendable",
        ~r/@unchecked\s+Sendable/,
        [:app, :kit, :unit_test],
        "Use an actor, a value type or an `OSAllocatedUnfairLock`; `@unchecked Sendable` hides a race",
        "stride-ios, Before you write; from swift-concurrency-pro"
      ),
      rule(
        "main-queue",
        ~r/DispatchQueue\.main\.async/,
        [:app, :kit],
        "Use `@MainActor` and `await`, not the main queue",
        "stride-ios, Before you write; from swift-concurrency-pro"
      ),
      rule(
        "force-try",
        ~r/(?<!\w)try!/,
        [:app, :kit, :unit_test, :ui_test],
        "Handle the error, or make the test `throws`",
        "stride-ios, Before you write; from swiftui-pro, hygiene.md"
      )
    ]
  end

  defp test_rules do
    [
      rule(
        "expect-not",
        ~r/#expect\(\s*!/,
        [:unit_test],
        "Write `== false` inside `#expect`, not `!`, so a failure shows the value",
        "stride-ios, Before you write (W2797)"
      ),
      rule(
        "xctest-unit-test",
        ~r/^\s*import XCTest\b/,
        [:unit_test],
        "Unit tests use Swift Testing; only StrideUITests uses XCTest",
        "stride-ios-testing, Before you write; from swift-testing-pro"
      ),
      rule(
        "sleep-in-test",
        ~r/(?<![\w.])(sleep|usleep)\(|Thread\.sleep/,
        [:unit_test, :ui_test],
        "Wait for the state itself (a gate, `waitForExistence`, a confirmation), never a sleep",
        "stride-ios-data, Before you write (W2799)"
      ),
      rule(
        "index-through-default",
        ~r/\?\?\s*\[\]\s*\)\s*\[/,
        [:unit_test],
        "Indexing through `?? []` crashes the test host; use `try #require(x.dropFirst(n).first)`",
        "stride-ios, Before you write (W2797)"
      ),
      rule(
        "precondition-in-test",
        ~r/\bpreconditionFailure\(/,
        [:unit_test],
        "Record an issue instead; `preconditionFailure` in an injected closure crashes the test host",
        "stride-ios, Before you write (W2797)"
      ),
      rule(
        "await-try",
        ~r/\bawait\s+try\b/,
        [:app, :kit, :unit_test, :ui_test],
        "Write `try await`; `await try` builds with a warning",
        "stride-ios, Before you write (W2809)"
      ),
      rule(
        "expect-key-path-predicate",
        ~r/#(expect|require)\(.*\.(allSatisfy|contains|filter|first)\((where: )?\\\./,
        [:unit_test],
        "Pass a closure, not a key path, to a predicate inside `#expect`: " <>
          "`#expect(groups.allSatisfy(\\.showsEmpty))` fails to build with \"call can throw\"",
        "stride-ios, Before you write (W2809)"
      )
    ]
  end

  defp version_rules do
    [
      rule(
        "mutex-before-ios-18",
        ~r/\bMutex[<(]|^\s*import Synchronization\b/,
        [:app, :kit, :unit_test, :ui_test],
        "`Mutex` needs iOS 18 and the app targets iOS 17; " <>
          "use `OSAllocatedUnfairLock`, or `HeardRequests` in a test",
        "stride-ios, Before you write (W2813)"
      ),
      rule(
        "wait-for-app-to-leave",
        ~r/\.wait\(for:\s*\.runningBackground|State\.runningForeground\.rawValue/,
        [:ui_test],
        "XCUI reports the app's own state late once it opens another app " <>
          "(more than 10 seconds in CI's iOS 26.5); wait for the other app instead, " <>
          "as `safari.wait(for: .runningForeground, timeout: 30)`",
        "stride-ios-versions, Before you write (W2813, W2814)"
      ),
      rule(
        "flick-before-audit",
        ~r/\.press\(forDuration:[^\n]*thenDragTo:(?![^\n]*withVelocity)/,
        [:ui_test],
        "A drag with no `withVelocity:` coasts to a different stop each run, so an audit hang (-56) " <>
          "comes and goes; drag with `withVelocity: .slow, thenHoldForDuration: 0.6`",
        "stride-ios-versions, Before you write (W2814)"
      ),
      rule(
        "unknown-text-size",
        ~r/UICTContentSizeCategory(?!(?:XS|S|M|L|XL|XXL|XXXL|Accessibility(?:M|L|XL|XXL|XXXL))\b)/,
        [:ui_test],
        "UIKit knows only the sizes XS, S, M, L, XL, XXL, XXXL and AccessibilityM to AccessibilityXXXL " <>
          "after `UICTContentSizeCategory`; any other name launches the app at the default text, " <>
          "so the test passes without the size it names",
        "stride-ios-testing, Before you write (W2819)"
      )
    ]
  end

  defp rule(id, pattern, scopes, message, lesson) do
    %{id: id, pattern: pattern, scopes: scopes, message: message, lesson: lesson}
  end

  @doc """
  The lines of one Swift file that break a lesson. `lines` is `:all` or the line
  numbers to check, counted from 1.
  """
  @spec check_file(String.t(), String.t(), :all | [pos_integer()]) :: [finding()]
  def check_file(path, source, lines) do
    case path_scopes(path) do
      [] -> []
      scopes -> source |> numbered(lines) |> Enum.flat_map(&check_line(path, &1, scopes))
    end
  end

  defp numbered(source, lines) do
    all = source |> String.split("\n") |> Enum.with_index(1)
    numbered = Enum.zip([nil | Enum.map(all, &elem(&1, 0))], all)
    wanted(numbered, lines)
  end

  defp wanted(numbered, :all), do: numbered
  defp wanted(numbered, lines), do: Enum.filter(numbered, fn {_, {_, n}} -> n in lines end)

  defp check_line(path, {previous, {text, n}}, scopes) do
    if comment?(text) or allowed?(text) or allowed_above?(previous) do
      []
    else
      for rule <- rules(), applies?(rule, scopes), Regex.match?(rule.pattern, text) do
        %{path: path, line: n, text: String.trim(text), rule: rule}
      end
    end
  end

  defp applies?(rule, scopes), do: Enum.any?(rule.scopes, &(&1 in scopes))

  defp comment?(text) do
    trimmed = String.trim_leading(text)
    String.starts_with?(trimmed, ["//", "/*", "*"])
  end

  defp allowed?(text), do: text =~ ~r{//\s*lesson-ok:\s*\S}
  defp allowed_above?(nil), do: false
  defp allowed_above?(text), do: text =~ ~r{^\s*//\s*lesson-ok:\s*\S}

  @doc "The scopes a path is in; none for a generated or non-Swift file."
  @spec path_scopes(String.t()) :: [atom()]
  def path_scopes(path) do
    if String.ends_with?(path, ".swift") and not String.ends_with?(path, @generated) do
      for {scope, prefixes} <- @scopes, String.starts_with?(path, List.wrap(prefixes)), do: scope
    else
      []
    end
  end

  @doc """
  The added line numbers of each file in a `git diff -U0` output, by path.
  A deleted file has none.
  """
  @spec added_lines(String.t()) :: %{String.t() => [pos_integer()]}
  def added_lines(diff) do
    diff
    |> String.split("\n")
    |> Enum.reduce({nil, nil, %{}}, &diff_line/2)
    |> elem(2)
    |> Map.new(fn {path, lines} -> {path, Enum.reverse(lines)} end)
  end

  defp diff_line("+++ /dev/null", {_, _, acc}), do: {nil, nil, acc}
  defp diff_line("+++ b/" <> path, {_, _, acc}), do: {path, nil, acc}
  defp diff_line("diff --git " <> _, {_, _, acc}), do: {nil, nil, acc}

  defp diff_line("@@ " <> hunk, {path, _, acc}) do
    [_, start] = Regex.run(~r/^-\S+ \+(\d+)/, hunk)
    {path, String.to_integer(start), acc}
  end

  defp diff_line("+" <> _, {path, n, acc}) when is_binary(path) and is_integer(n) do
    {path, n + 1, Map.update(acc, path, [n], &[n | &1])}
  end

  defp diff_line(_line, state), do: state

  @doc """
  Checks the Swift a branch adds, or with `all: true` every Swift file under
  `mobile/ios`, and raises `Mix.Error` naming each broken lesson. Without git
  it says so and checks nothing.

  Options, with the ones `Mix.Ios` describes:

    * `:base` - the branch to compare with, default `main`
    * `:all` - check every line of every Swift file
  """
  @spec check!(keyword()) :: :ok
  def check!(opts) do
    case files(opts) do
      {:ok, files} ->
        files |> Enum.flat_map(&check_path(&1, opts)) |> report(opts)

      {:skip, reason} ->
        Mix.shell().info([:yellow, "The iOS lessons were not checked: #{reason}"])
    end

    :ok
  end

  defp files(opts) do
    if opts[:all] do
      {:ok, opts |> swift_files() |> Map.new(&{&1, :all})}
    else
      changed_files(opts)
    end
  end

  defp swift_files(opts) do
    root = Ios.root(opts)

    root
    |> Path.join(@ios <> "/**/*.swift")
    |> Path.wildcard()
    |> Enum.map(&Path.relative_to(&1, root))
    |> Enum.reject(&String.contains?(&1, ["/build/", "/.build/"]))
  end

  defp changed_files(opts) do
    base = opts[:base] || "main"
    diff_args = ["diff", "-U0", "--no-color", "--no-ext-diff", "--no-renames", base, "--", @ios]

    with {:ok, diff} <- git(diff_args, opts),
         {:ok, untracked} <- git(["ls-files", "--others", "--exclude-standard", "--", @ios], opts) do
      new = untracked |> String.split("\n", trim: true) |> Map.new(&{&1, :all})
      {:ok, diff |> added_lines() |> Map.merge(new)}
    end
  end

  defp git(args, opts) do
    find = Keyword.get(opts, :find_executable, &Ios.find_executable/1)

    if find.("git") do
      git_output(Ios.capture("git", args, Keyword.put(opts, :stderr, :discard)), args)
    else
      {:skip, "git is not installed"}
    end
  end

  defp git_output({output, 0}, _args), do: {:ok, output}

  defp git_output({_output, status}, [command | _]),
    do: {:skip, "git #{command} exited #{status}"}

  # The paths are git's own, or the Swift files under mobile/ios.
  # sobelow_skip ["Traversal.FileModule"]
  defp check_path({path, lines}, opts) do
    case opts |> Ios.root() |> Path.join(path) |> File.read() do
      {:ok, source} -> check_file(path, source, lines)
      {:error, _} -> []
    end
  end

  defp report([], _opts), do: Mix.shell().info([:green, "The iOS lessons hold"])

  defp report(findings, opts) do
    shell = Mix.shell()

    Enum.each(findings, fn finding ->
      shell.info([:red, "#{finding.path}:#{finding.line}: [#{finding.rule.id}] #{finding.text}"])
      shell.info("  #{finding.rule.message}. Lesson: #{finding.rule.lesson}")
    end)

    Mix.raise(
      "#{length(findings)} line(s) break an iOS lesson#{scope_note(opts)}. Fix each one, " <>
        "or say why it must stay with a `// lesson-ok: <reason>` comment"
    )
  end

  defp scope_note(opts),
    do: if(opts[:all], do: "", else: " added against #{opts[:base] || "main"}")
end
