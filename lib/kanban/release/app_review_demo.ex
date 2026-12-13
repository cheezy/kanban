defmodule Kanban.Release.AppReviewDemo do
  @moduledoc """
  Creates and resets the demo account Apple's App Review team signs in with to
  try the Stride iPhone app, for `Kanban.Release.create_app_review_demo/1` and
  `Kanban.Release.reset_app_review_demo/1` (W2824).

  `create/1` registers a confirmed user with a random password, no
  Organization, no two-factor setup and no devices, and builds one demo board
  for them (`Kanban.Release.AppReviewDemo.Content`): three goals with tasks
  over every column, five tasks waiting in Review with a written report and a
  diff each, and one task in Doing that an agent claimed minutes ago. The Now
  screen lists the Review tasks as decisions
  (`Kanban.Decisions.build_with_summary/2`), and the Agents screen shows the
  agent at work.

  The password is printed once with `IO.puts/1`, after the transaction commits,
  for the operator to paste into App Store Connect. It is not logged, stored
  anywhere but as a hash, or part of any return value.

  `reset/1` restores the starting state after Apple has approved tasks: it
  deletes the user's demo boards (owned by them, named exactly
  `Kanban.Release.AppReviewDemo.Content.board_name/0`) and builds the board
  again, leaving the password alone. It only acts on a user who owns such a
  board, so it can never add a board to someone else's account.

  Both go through the `Kanban.Accounts`, `Kanban.Boards` and `Kanban.Tasks`
  contexts. Neither sends an email or a push, creates an Organization, or
  creates an API token. Neither touches any other user's data: the boards to
  delete come from the demo user's own board list.
  """

  alias Kanban.Accounts
  alias Kanban.Accounts.User
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Columns
  alias Kanban.Release.AppReviewDemo.Content
  alias Kanban.Release.AppReviewDemo.Review
  alias Kanban.Repo
  alias Kanban.Tasks

  @user_name "App Review Demo"
  # 20 random bytes in base32: 32 lower-case letters and digits, 160 bits.
  @password_bytes 20

  @type result :: {:ok, %{user_id: integer(), board_id: integer()}} | {:error, term()}

  @doc """
  Creates the demo user and board for `email`. Returns `{:error, :email_taken}`
  and changes nothing when an account with that email exists.
  """
  @spec create(String.t()) :: result()
  def create(email) when is_binary(email) do
    case Accounts.get_user_by_email(email) do
      %User{} -> {:error, :email_taken}
      nil -> create_new(email)
    end
  end

  @doc """
  Deletes the demo boards of the user with `email` and builds the board again.
  Returns `{:error, :not_found}` for an unknown email, or for a user with no
  demo board.
  """
  @spec reset(String.t()) :: result()
  def reset(email) when is_binary(email) do
    with %User{} = user <- Accounts.get_user_by_email(email),
         [_ | _] = boards <- demo_boards(user) do
      Repo.transact(fn -> rebuild(user, boards) end)
    else
      _none -> {:error, :not_found}
    end
  end

  defp rebuild(%User{} = user, boards) do
    with :ok <- each_ok(boards, &Boards.delete_board(&1, user)) do
      build_board(user, now())
    end
  end

  defp create_new(email) do
    password = generate_password()
    now = now()

    result =
      Repo.transact(fn ->
        with {:ok, user} <- register(email, password),
             {:ok, user} <- prepare_account(user, now) do
          build_board(user, now)
        end
      end)

    announce(result, email, password)
  end

  defp register(email, password) do
    case Accounts.register_user(%{email: email, name: @user_name, password: password}) do
      {:ok, user} -> {:ok, user}
      {:error, %Ecto.Changeset{} = changeset} -> {:error, register_error(changeset)}
    end
  end

  # Only the fields in error, never the changeset: its changes hold the password.
  defp register_error(%Ecto.Changeset{errors: errors}) do
    if Enum.any?(errors, &email_taken?/1),
      do: :email_taken,
      else: {:invalid_user, Keyword.keys(errors)}
  end

  defp email_taken?({:email, {_message, opts}}),
    do: opts[:constraint] == :unique or opts[:validation] == :unsafe_unique

  defp email_taken?(_error), do: false

  # Confirmed, so the app can sign in at once; the two-factor reminder banner
  # is dismissed. No two-factor method is ever set up, and registration creates
  # no Organization.
  defp prepare_account(%User{} = user, now) do
    with {:ok, user} <- user |> User.confirm_changeset() |> Repo.update() do
      user |> User.two_factor_reminder_dismissed_changeset(now) |> Repo.update()
    end
  end

  defp announce({:ok, _ids} = result, email, password) do
    IO.puts("App Review demo account created. Paste these into App Store Connect.")
    IO.puts("Email:    #{email}")
    IO.puts("Password: #{password}")
    IO.puts("The password is shown only now and cannot be looked up again.")
    result
  end

  defp announce(error, _email, _password), do: error

  defp generate_password do
    @password_bytes |> :crypto.strong_rand_bytes() |> Base.encode32(case: :lower, padding: false)
  end

  defp now, do: DateTime.utc_now(:second)

  defp demo_boards(%User{} = user) do
    name = Content.board_name()

    user
    |> Boards.list_boards()
    |> Enum.filter(&(&1.name == name and &1.user_access == :owner))
  end

  # --- The board -----------------------------------------------------------

  defp build_board(%User{} = user, now) do
    attrs = %{name: Content.board_name(), description: Content.board_description()}

    with {:ok, board} <- Boards.create_ai_optimized_board(user, attrs),
         ctx = %{user: user, now: now, columns: columns_by_name(board)},
         :ok <- each_ok(Content.goals(), &create_goal(&1, ctx)) do
      {:ok, %{user_id: user.id, board_id: board_id(board)}}
    end
  end

  defp board_id(%Board{id: id}), do: id

  defp columns_by_name(%Board{} = board) do
    board |> Columns.list_columns() |> Map.new(&{&1.name, &1})
  end

  defp create_goal(goal, ctx) do
    attrs = %{
      title: goal.title,
      description: goal.description,
      type: :goal,
      priority: goal.priority,
      complexity: :large,
      created_by_id: ctx.user.id
    }

    with {:ok, parent} <- Tasks.create_task(ctx.columns["Backlog"], attrs) do
      each_ok(goal.children, &create_child(&1, parent, ctx))
    end
  end

  defp create_child(spec, parent, ctx) do
    attrs = attrs(spec, ctx)

    with {:ok, task} <-
           Tasks.create_task(ctx.columns[spec.column], Map.put(attrs, :parent_id, parent.id)) do
      write_server_fields(task, spec, ctx.now)
    end
  end

  defp attrs(spec, ctx) do
    base = %{
      type: Map.get(spec, :type, :work),
      priority: Map.get(spec, :priority, :medium),
      complexity: Map.get(spec, :complexity, :medium),
      title: spec.title,
      description: Map.get(spec, :description, "#{spec.title}."),
      created_by_id: ctx.user.id
    }

    Map.merge(base, column_attrs(spec, ctx))
  end

  defp column_attrs(%{column: "Doing"} = spec, ctx) do
    %{
      status: :in_progress,
      assigned_to_id: ctx.user.id,
      created_by_agent: spec.agent,
      claimed_at: minutes_ago(ctx.now, 8),
      claim_expires_at: minutes_ago(ctx.now, -52)
    }
  end

  defp column_attrs(%{column: "Review"} = spec, ctx), do: Review.attrs(spec, ctx.user, ctx.now)

  defp column_attrs(%{column: "Done"} = spec, ctx) do
    completed = minutes_ago(ctx.now, spec.hours_ago * 60)

    %{
      status: :completed,
      assigned_to_id: ctx.user.id,
      claimed_at: DateTime.add(completed, -2 * 3600, :second),
      completed_at: completed,
      completed_by_agent: spec.agent,
      completed_by_id: ctx.user.id
    }
    |> Map.merge(approval(spec, ctx, completed))
  end

  defp column_attrs(_backlog_or_ready, _ctx), do: %{}

  defp approval(%{approved: true}, ctx, completed) do
    %{
      needs_review: true,
      review_status: :approved,
      reviewed_at: DateTime.add(completed, 30 * 60, :second),
      reviewed_by_id: ctx.user.id
    }
  end

  defp approval(_spec, _ctx, _completed), do: %{}

  # The fields no create changeset casts: which agent holds the claim, when it
  # last signalled, and when the review was requested.
  defp write_server_fields(task, %{column: "Doing"} = spec, _now) do
    # last_signal_at keeps microseconds; the other timestamps are whole seconds.
    signalled_at = DateTime.add(DateTime.utc_now(), -120, :second)
    update_task(task, claimed_by_agent: spec.agent, last_signal_at: signalled_at)
  end

  defp write_server_fields(task, %{column: "Review"} = spec, now) do
    update_task(task,
      claimed_by_agent: spec.agent,
      review_requested_at: minutes_ago(now, spec.minutes_ago)
    )
  end

  defp write_server_fields(_task, _spec, _now), do: :ok

  defp update_task(task, changes) do
    with {:ok, _task} <- task |> Ecto.Changeset.change(changes) |> Repo.update(), do: :ok
  end

  defp minutes_ago(now, minutes), do: DateTime.add(now, -minutes * 60, :second)

  # Runs `fun` on each element, stopping at the first error. `fun` returns
  # `:ok` or `{:ok, _}`, or `{:error, reason}`.
  defp each_ok(list, fun) do
    Enum.reduce_while(list, :ok, fn item, :ok ->
      case fun.(item) do
        {:error, _reason} = error -> {:halt, error}
        _ok -> {:cont, :ok}
      end
    end)
  end
end
