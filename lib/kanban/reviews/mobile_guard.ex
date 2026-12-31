defmodule Kanban.Reviews.MobileGuard do
  @moduledoc """
  The large-change guard for reviews made in the app
  (`docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md` §7.6).

  `check/2` decides whether a device may approve a change under the limits
  `Kanban.Reviews.MobileLimits` worked out for it. `max_files/0` and
  `max_changed_lines/0` are Stride's own limits for a phone, which count where
  the Organization set none.

  A task is a **large change** when any of these holds:

    * it changed more than `max_files/0` files, counted from `changed_files`,
      or from `actual_files_changed` when `changed_files` stores nothing
      usable;
    * its files are unknown: a stored entry carries a diff but no usable
      path, or `changed_files` stores nothing usable and
      `actual_files_changed` is not a list of paths (a count such as `"14"`
      or `"14 files"`, or any word that does not read as a path), so the
      change cannot be shown to be small;
    * it changed more than `max_changed_lines/0` lines, counted as added plus
      deleted lines across every stored diff;
    * its lines are unknown: a stored diff is not a unified patch this module
      can read (`Kanban.Reviews.DiffLines`), so it may hold changes the count
      missed;
    * any stored diff was cut at the per-diff cap (its last line is
      `Kanban.ChangedFiles.Backfill.truncation_marker/0`), because its true
      size is then unknown.

  The rule behind the unknowns: what the guard cannot read is never small.

  Lines are counted only from the diffs stored in `changed_files`, never
  from `actual_files_changed`, which names files but carries no lines.
  `Kanban.Reviews.DiffLines` says which lines count.

  Files are counted as the review detail lists them
  (`Kanban.Reviews.MobileReview.files/1`). A stored entry's path is a file's
  name: only its spelling is normalized (`normalize_path/1`), so
  `./lib/a.ex`, `lib\\a.ex` and `lib//a.ex` are one file, while `data/t:1`
  and `data/t:2` are two. `actual_files_changed` is free text: it is split on
  commas, semicolons, newlines and other whitespace, list markers are
  dropped, and a trailing location such as `:40` or `#L3` is dropped from
  each word (`listed_files/1`, `normalize_file/1`).

  The module is pure: it reads only the task and the limits it is given and
  never touches the database.
  """

  alias Kanban.Reviews.DiffLines
  alias Kanban.Tasks.Task

  @max_files 10
  @max_changed_lines 500

  # A word of actual_files_changed that is a count, not a path: digits,
  # optionally wrapped in punctuation such as "(14)", "#14" or "14.".
  @bare_count ~r/\A[^\w\/]*\d+[^\w\/]*\z/u

  # What separates the words of actual_files_changed: commas (the fullwidth
  # and ideographic ones too), semicolons, whitespace, and a newline that
  # reached the text as the two characters `\n`.
  @list_separator ~r/[,;\s\x{FF0C}\x{3001}]+|\\r\\n|\\n/u

  @line_end ~r/\r\n|\n|\r/
  @bullet ~r/\A\s*[-*\x{2022}\x{2013}]\s+/u
  @numbered ~r/\A\s*(\d+)[.)]\s+(?=\S)/u
  @quotes ["`", "'", "\""]

  # The characters a listed path may hold, and the names that are files
  # though they have no directory and no extension.
  @path_characters ~r/\A[\p{L}\p{N}._\-\/+@~()\[\]$#%=!&]+\z/u
  @extension ~r/\.[\p{L}\p{N}_-]+\z/u
  @bare_file_names ~w(Makefile Dockerfile Gemfile Rakefile Procfile Brewfile Vagrantfile
                      Jenkinsfile LICENSE README CHANGELOG NOTICE AUTHORS VERSION CODEOWNERS)

  @type size :: %{
          files: non_neg_integer(),
          files_unknown: boolean(),
          changed_lines: non_neg_integer(),
          lines_unknown: boolean(),
          truncated: boolean()
        }

  @type diff_stats :: %{
          additions: non_neg_integer(),
          deletions: non_neg_integer(),
          truncated: boolean()
        }

  @typedoc "A device's class; `nil` is the web."
  @type device_class :: :phone | :tablet | nil

  @typedoc """
  What a device may approve, as `Kanban.Reviews.MobileLimits` works it out: a
  `nil` number is no limit.
  """
  @type limits :: %{
          :max_files => non_neg_integer() | nil,
          :max_changed_lines => non_neg_integer() | nil,
          optional(atom()) => term()
        }

  @doc "The most files a phone may approve where the Organization set no limit: #{@max_files}."
  @spec max_files() :: pos_integer()
  def max_files, do: @max_files

  @doc """
  The most changed lines a phone may approve where the Organization set no
  limit: #{@max_changed_lines}.
  """
  @spec max_changed_lines() :: pos_integer()
  def max_changed_lines, do: @max_changed_lines

  @doc """
  The size of `task`'s change: how many distinct files it touched, whether
  those files are unknown (`files` is then 0), how many lines its stored
  diffs add or delete, whether a stored diff could not be read (so the lines
  are unknown), and whether any diff was cut at the cap.
  """
  @spec size(Task.t()) :: size()
  def size(%Task{} = task) do
    {files, files_unknown} = file_count(task)

    task
    |> stored_entries()
    |> Enum.flat_map(&diff_text/1)
    |> Enum.map(&DiffLines.scan/1)
    |> line_counts()
    |> Map.merge(%{files: files, files_unknown: files_unknown})
  end

  defp line_counts(scans) do
    %{
      changed_lines: scans |> Enum.map(&(&1.additions + &1.deletions)) |> Enum.sum(),
      lines_unknown: Enum.any?(scans, & &1.unreadable),
      truncated: Enum.any?(scans, & &1.truncated)
    }
  end

  defp file_count(task) do
    case file_paths(task) do
      {:ok, paths} -> {length(paths), false}
      :unknown -> {0, true}
    end
  end

  @doc """
  Whether `task` (or a size from `size/1`) is a large change: more than
  #{@max_files} files, more than #{@max_changed_lines} lines, files or lines
  that are unknown, or a diff cut at the cap.
  """
  @spec large_change?(Task.t() | size()) :: boolean()
  def large_change?(%Task{} = task), do: task |> size() |> large_change?()

  def large_change?(%{files: files, changed_lines: lines, truncated: truncated} = size) do
    files > @max_files or lines > @max_changed_lines or truncated == true or
      Map.get(size, :files_unknown) == true or Map.get(size, :lines_unknown) == true
  end

  @doc """
  The label the app shows for a size from `size/1` on a device with `limits`:
  whether it is a large change (`large_change?/1`), or one `check/2` refuses on
  that device. Both, because the app labels a review only by this value: a
  device under a lower limit says why it cannot approve, and a tablet without a
  limit still says a change is large.
  """
  @spec large_change?(size(), limits()) :: boolean()
  def large_change?(size, limits), do: large_change?(size) or check(size, limits) != :ok

  @doc """
  Whether `task`'s files come from its stored `changed_files`: it stores at
  least one entry with a usable path or a diff. Otherwise they come from
  `actual_files_changed`.
  """
  @spec stored_files?(Task.t()) :: boolean()
  def stored_files?(%Task{} = task), do: usable_entries(task) != []

  @doc """
  The distinct paths `task` changed, in first-seen order: from the stored
  `changed_files` entries (`normalize_path/1`), or, when none is usable,
  from `actual_files_changed` (`listed_files/1`).

  `:unknown` when a stored entry carries a diff but no usable path, since
  that diff belongs to a file the count would miss, or when
  `actual_files_changed` is not a list of paths. An entry with neither a
  path nor a diff is not counted at all.
  """
  @spec file_paths(Task.t()) :: {:ok, [String.t()]} | :unknown
  def file_paths(%Task{} = task) do
    case usable_entries(task) do
      [] -> listed_files(task.actual_files_changed)
      entries -> stored_paths(entries)
    end
  end

  defp stored_paths(entries) do
    paths = Enum.map(entries, &entry_path/1)

    if Enum.any?(paths, &is_nil/1), do: :unknown, else: {:ok, Enum.uniq(paths)}
  end

  @doc """
  The distinct paths a free-text `actual_files_changed` value names,
  normalized (`normalize_file/1`) and in order. The value is split on
  commas, semicolons, newlines and any other whitespace, so a list written
  one path per line or separated by spaces counts path by path. A bullet
  (`-`, `*`) at the start of a line is dropped, and so are the numbers of a
  list numbered from 1, and quotes or backticks around a word.

  Returns `:unknown` when any word is not a path: a bare count (a word made
  of digits, as in `"14"`, `"14 files"`, `"(14)"` or `"14."`), or a word
  that is no file name, such as `"eleven"` or paths joined by a character
  this function does not split on. The value then says nothing the guard
  can count. A word reads as a path when it holds only path characters and a
  letter, and has a directory, an extension or one of a few well-known bare
  names such as `Makefile`. A non-string or blank value is `{:ok, []}`.
  """
  @spec listed_files(term()) :: {:ok, [String.t()]} | :unknown
  def listed_files(text) when is_binary(text) do
    paths =
      text
      |> without_list_markers()
      |> String.split(@list_separator, trim: true)
      |> Enum.map(&listed_path/1)

    if :unknown in paths,
      do: :unknown,
      else: {:ok, paths |> Enum.reject(&is_nil/1) |> Enum.uniq()}
  end

  def listed_files(_text), do: {:ok, []}

  defp without_list_markers(text) do
    text
    |> String.split(@line_end)
    |> without_numbers()
    |> Enum.map_join("\n", &String.replace(&1, @bullet, ""))
  end

  # Numbers are list markers only when every line that is not blank carries
  # one and they run 1, 2, 3: "14." alone, or "14. files", is a count.
  defp without_numbers(lines) do
    numbers =
      lines
      |> Enum.reject(&(String.trim(&1) == ""))
      |> Enum.map(&Regex.run(@numbered, &1, capture: :all_but_first))

    if numbers != [] and numbers == Enum.map(1..length(numbers), &[Integer.to_string(&1)]),
      do: Enum.map(lines, &String.replace(&1, @numbered, "")),
      else: lines
  end

  defp listed_path(word) do
    word = unquoted(word)

    if Regex.match?(@bare_count, word) do
      :unknown
    else
      case normalize_file(word) do
        nil -> nil
        path -> if path_like?(path), do: path, else: :unknown
      end
    end
  end

  defp unquoted(word) do
    word
    |> String.trim_leading()
    |> trim_quotes(&String.trim_leading/2)
    |> trim_quotes(&String.trim_trailing/2)
  end

  defp trim_quotes(word, trim), do: Enum.reduce(@quotes, word, &trim.(&2, &1))

  # A "+" belongs to a file's own name, as in `Screen+Review.swift`: one
  # with a directory after it joins two paths.
  defp path_like?(path) do
    Regex.match?(@path_characters, path) and String.match?(path, ~r/\p{L}/u) and
      not String.match?(path, ~r"\+.*/") and
      (String.contains?(path, "/") or Regex.match?(@extension, path) or
         path in @bare_file_names)
  end

  @doc """
  One spelling per stored path: backslashes become slashes, `//` and `/./`
  collapse, and leading `./` and trailing `/` go. Nothing else is taken
  away, so a name that ends in `:12` or `#L3` keeps it. A blank or
  non-string is `nil`.
  """
  @spec normalize_path(term()) :: String.t() | nil
  def normalize_path(path) when is_binary(path) do
    normalized =
      path
      |> String.trim()
      |> String.replace("\\", "/")
      |> String.replace(~r"/(\./)+", "/")
      |> String.replace(~r"/{2,}", "/")
      |> String.replace(~r"\A(\./)+", "")
      |> String.replace(~r"/+\z", "")
      |> String.trim()

    if normalized in ["", "."], do: nil, else: normalized
  end

  def normalize_path(_path), do: nil

  @doc """
  One spelling per file a reviewer's issue or a free-text list names:
  `normalize_path/1`, and then a trailing location (`:12`, `:12:3`,
  `:12-15`, `#L12`, a bare `:`) is dropped. A blank or non-string is `nil`.
  The review detail matches the reviewer's issue files under these
  spellings.
  """
  @spec normalize_file(term()) :: String.t() | nil
  def normalize_file(file) when is_binary(file) do
    case normalize_path(file) do
      nil -> nil
      path -> path |> String.replace(~r/(#L\d.*|:[\d:-]*)\z/, "") |> normalize_path()
    end
  end

  def normalize_file(_file), do: nil

  @doc """
  The size of one stored diff: the lines it adds, the lines it deletes, and
  whether it was cut at the per-diff cap. Counts exactly as `size/1` does, so
  the additions plus deletions of every diff a task stores sum to its
  `changed_lines`.
  """
  @spec diff_stats(String.t()) :: diff_stats()
  def diff_stats(diff) when is_binary(diff),
    do: diff |> DiffLines.scan() |> Map.take([:additions, :deletions, :truncated])

  @doc """
  Whether a device with `limits` may approve `task` (or a size from `size/1`):
  `:ok`, or `{:error, :too_large_for_phone}`, the reason app 1.0 knows, on a
  phone and on a tablet alike. Request changes is never limited.

    * Exactly the limit is allowed; one file or line more is refused.
    * Zero, for files or for lines, refuses every change, an empty one too: that
      kind of device cannot approve.
    * Unknown files are over any limit, of files or of lines: the change may
      hold files, and lines in them, that were not counted. Lines that are
      unknown or cut are over any limit of lines. A phone always has both
      limits.
    * A change that stored no diff has 0 lines, not unknown ones, so of the
      limits of lines only zero refuses it. An Organization that refuses code
      diffs stores none: its limits of files are the ones that count.
    * With no limit at all, every change is allowed.

  This is the one rule: the review detail's `approvable_here` and the Now list's
  actions read it, and the app's approve route refuses with the same reason.
  """
  @spec check(Task.t() | size(), limits()) :: :ok | {:error, :too_large_for_phone}
  def check(%Task{} = task, limits), do: task |> size() |> check(limits)

  def check(size, %{max_files: max_files, max_changed_lines: max_lines}) do
    if over_files?(size, max_files) or over_lines?(size, max_lines),
      do: {:error, :too_large_for_phone},
      else: :ok
  end

  defp over_files?(_size, nil), do: false
  defp over_files?(_size, 0), do: true
  defp over_files?(size, max), do: files_unknown?(size) or size.files > max

  defp over_lines?(_size, nil), do: false
  defp over_lines?(_size, 0), do: true

  defp over_lines?(size, max) do
    files_unknown?(size) or Map.get(size, :lines_unknown) == true or size.truncated == true or
      size.changed_lines > max
  end

  defp files_unknown?(size), do: Map.get(size, :files_unknown) == true

  defp stored_entries(%Task{changed_files: entries}) when is_list(entries), do: entries
  defp stored_entries(%Task{}), do: []

  # An entry that names a file or carries a diff. Anything else stored in
  # the list (a blank map, a non-map) is as good as absent.
  defp usable_entries(task) do
    task
    |> stored_entries()
    |> Enum.filter(&(is_map(&1) and (entry_path(&1) != nil or diff_text(&1) != [])))
  end

  defp entry_path(entry), do: entry |> Map.get("path", Map.get(entry, :path)) |> normalize_path()

  defp diff_text(entry) when is_map(entry) do
    case Map.get(entry, "diff") || Map.get(entry, :diff) do
      diff when is_binary(diff) -> [diff]
      _ -> []
    end
  end

  defp diff_text(_entry), do: []
end
