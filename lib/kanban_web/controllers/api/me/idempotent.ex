defmodule KanbanWeb.API.Me.Idempotent do
  @moduledoc """
  The `Idempotency-Key` header of the app's review decisions (W2755,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.5):
  `POST /api/me/reviews/:task_id/approve` and `.../request_changes`, of a
  captured task, `POST /api/me/tasks` (W3443, "A captured task" below), and
  of a photo attached to a task (W3444, the last section).

  A request may send one `Idempotency-Key` of 1 to 255 visible ASCII
  characters, such as a UUID. A retry with the same key from the same device,
  for the same decision on the same task, within 24 hours, is answered with
  the first request's status and body instead of being run again, so a
  response lost on the way back never turns into a 409. Only a successful
  result is stored: a refused request stores nothing, and its retry runs
  again. A request without the header runs as it always did.

  The key is bound to the request it was sent with: the `review_requested_at`
  and a hash of the `signature` of an approval, and the `review_requested_at`
  and `notes` of a request for changes. The same key sent with others is a
  new request, so new notes are never answered with the first request's 200
  while being dropped, and an approval resent with other signature bytes (a
  bad signature, a high-s twin of the first, or none) runs as a new request
  and is refused, never answered with the first request's 200 unchecked
  (W2923, design doc §24 decision 18). Only the signature's SHA-256 enters the
  binding, and the binding itself is hashed again before it is stored. A
  replay answers the first result as it was: it does not check that the
  review is still current. Before a stored result is replayed, the person's access to the task and their plan
  are checked again (`Kanban.Reviews.DecisionChecks.replayable/2`), so a
  person removed from the board or downgraded since is refused rather than
  answered from the store.

  An empty, malformed or repeated header is `400 Bad Request`. The key is
  read here and handed to `Kanban.Devices.Nonces`, which keeps only its hash;
  it is never logged, stored or put in telemetry metadata.

  ## A captured task

  A retry with the same key and task from the same device within 24 hours is
  answered with the task the first request made, and makes no other. Nothing
  about a board refuses a second task, as a decided review refuses a second
  decision, so the same key sent with another board, type, title or
  description is refused here with `409 idempotency_key_reused`. Only the
  task's id and a digest of the request are stored; the task is read again for
  the answer, so a person who can no longer see it gets the `404` or `403`
  that `GET /api/me/tasks/:id` gives them.

  ## A photo attached to a task

  An upload (`POST /api/me/tasks/:id/attachments`, W3444) is kept as a
  capture is: a retry with the same key and file stores no second file and is
  answered with the attachment the first request stored, read again. The key
  is bound to the task and the file's contents, so the same key sent with
  another file or for another task is `409 idempotency_key_reused`. The
  file's name is neither bound nor stored.
  """

  import Plug.Conn
  import Phoenix.Controller, only: [json: 2]

  alias Kanban.Attachments.FileChecks
  alias Kanban.Devices.Device
  alias Kanban.Devices.DeviceToken
  alias Kanban.Devices.IdempotencyKey
  alias Kanban.Devices.Nonce
  alias Kanban.Devices.Nonces
  alias KanbanWeb.API.Me.CaptureParams

  @header "idempotency-key"
  @typep render :: (term() -> map())
  @typep decide :: (IdempotencyKey.t() | nil -> {:ok, term()} | {:error, term()})
  @typep replayable :: (-> :ok | {:error, term()})

  # The body fields each decision's key is bound to. A `{:hashed, field}`
  # field is bound by the SHA-256 of its string value, so the approval
  # signature never enters the binding as sent.
  @bound_fields %{
    approve: ["review_requested_at", {:hashed, "signature"}],
    request_changes: ["review_requested_at", "notes"]
  }

  @bad_key_message "Idempotency-Key must be sent at most once, as 1 to 255 visible ASCII characters, such as a UUID."

  @doc "The 400 message for an unacceptable `Idempotency-Key`."
  @spec bad_key_message() :: String.t()
  def bad_key_message, do: @bad_key_message

  @doc """
  The request's idempotency key for `action` on task `task_id`:
  `{:ok, nil}` when the header is absent, `{:ok, key}` for one acceptable
  header, or `{:error, {:bad_request, message}}`. `render` turns the decided
  task into the response body.
  """
  @spec key(Plug.Conn.t(), Device.t(), Nonces.action(), integer(), render()) ::
          {:ok, IdempotencyKey.t() | nil} | {:error, {:bad_request, String.t()}}
  def key(%Plug.Conn{} = conn, %Device{} = device, action, task_id, render) do
    with {:ok, value} when is_binary(value) <- sent_key(conn) do
      {:ok, Nonces.idempotency_key(device, action, task_id, value, render, bound(conn, action))}
    end
  end

  @doc """
  The idempotency key of a request to capture a task (W3443), bound to
  `attrs`, the task's fields as `KanbanWeb.API.Me.CaptureParams.cast/1`
  returned them: `{:ok, nil}` when the header is absent, `{:ok, key}` for one
  acceptable header, or `{:error, {:bad_request, message}}`.
  """
  @spec capture_key(Plug.Conn.t(), Device.t(), CaptureParams.t()) ::
          {:ok, IdempotencyKey.t() | nil} | {:error, {:bad_request, String.t()}}
  def capture_key(%Plug.Conn{} = conn, %Device{} = device, attrs) do
    with {:ok, value} when is_binary(value) <- sent_key(conn) do
      request = Jason.encode!([attrs.board_id, attrs.type, attrs.title, attrs.description])
      {:ok, Nonces.capture_key(device, value, request)}
    end
  end

  @doc """
  The idempotency key of a photo attached to task `task_id` (W3444), from the
  header value `sent_key/1` returned and the file at `path`, bound to the task
  and the file's contents: `{:ok, nil}` when no key was sent, `{:ok, key}`, or
  `{:error, :unreadable}` when the file cannot be read. The file's name is not
  part of it.
  """
  @spec attachment_key(String.t() | nil, Device.t(), integer(), Path.t()) ::
          {:ok, IdempotencyKey.t() | nil} | {:error, :unreadable}
  def attachment_key(nil, %Device{}, _task_id, _path), do: {:ok, nil}

  def attachment_key(value, %Device{} = device, task_id, path) when is_binary(value) do
    with {:ok, sha256} <- FileChecks.sha256(path),
         do: {:ok, Nonces.attachment_key(device, value, task_id, sha256)}
  end

  @doc """
  The value of the request's `Idempotency-Key` header, `{:ok, nil}` when it
  was not sent, or `{:error, {:bad_request, message}}`. An upload checks it
  before it reads the file the key is bound to.
  """
  @spec sent_key(Plug.Conn.t()) ::
          {:ok, String.t() | nil} | {:error, {:bad_request, String.t()}}
  def sent_key(%Plug.Conn{} = conn) do
    case get_req_header(conn, @header) do
      [] -> {:ok, nil}
      [value] -> if Nonces.valid_key?(value), do: {:ok, value}, else: bad_key()
      _repeated -> bad_key()
    end
  end

  @doc """
  Runs `decide`, given the key, and answers its result: `{:ok, task}` is 200
  with the body `key.render` makes of it (or `render` when no key was sent),
  and a stored result is replayed once `replayable` returns `:ok` (its error
  is returned instead). With a key, a stored result is looked up before
  `decide` runs, and again when `decide` fails, since a parallel request with
  the same key may have succeeded meanwhile; every other refusal is returned
  for the fallback controller.
  """
  @spec run(Plug.Conn.t(), IdempotencyKey.t() | nil, render(), decide(), replayable()) ::
          Plug.Conn.t() | {:error, term()}
  def run(%Plug.Conn{} = conn, nil, render, decide, _replayable) do
    with {:ok, task} <- decide.(nil), do: json(conn, render.(task))
  end

  def run(%Plug.Conn{} = conn, %IdempotencyKey{} = key, _render, decide, replayable) do
    case Nonces.find_replay(key) do
      {:ok, nonce} -> replay(conn, nonce, replayable)
      :none -> decide_once(conn, key, decide, replayable)
    end
  end

  @doc """
  Answers the stored result of `key` when there is one and `replayable`
  returns `:ok`: `{:ok, conn}`, else `:none`. Nothing is run and nothing is
  stored. The controller uses it for a request the rate limit refused, so
  the retry of a decision that already landed still gets its first answer.
  """
  @spec replay_stored(Plug.Conn.t(), IdempotencyKey.t() | nil, replayable()) ::
          {:ok, Plug.Conn.t()} | :none
  def replay_stored(%Plug.Conn{} = conn, %IdempotencyKey{} = key, replayable) do
    with {:ok, nonce} <- Nonces.find_replay(key),
         %Plug.Conn{} = answered <- replay(conn, nonce, replayable) do
      {:ok, answered}
    else
      _none_or_refused -> :none
    end
  end

  def replay_stored(%Plug.Conn{}, nil, _replayable), do: :none

  @doc """
  Captures one task, or attaches one photo, for `key`: `create`, given the
  key, makes it, and `read` returns the task or attachment with an id as the
  person may see it now. The first request is answered with `create`'s
  result. A repeat is answered with what the first one made, read again, so
  `read`'s refusal is returned when the person can no longer see it, or with
  `{:error, :idempotency_key_reused}` when it sends something else. Without a
  key `create` just runs.

  The stored result is looked up before `create` runs and again when it
  fails, as `run/5` does.
  """
  @spec capture(IdempotencyKey.t() | nil, decide(), (integer() -> result)) :: result
        when result: {:ok, term()} | {:error, term()}
  def capture(nil, create, _read), do: create.(nil)

  def capture(%IdempotencyKey{} = key, create, read) do
    with :none <- captured(key, read), do: capture_once(key, create, read)
  end

  # A parallel request with the same key may have stored its result while this
  # one ran, and may have taken Backlog's last place with it.
  defp capture_once(key, create, read) do
    case create.(key) do
      {:ok, _made} = created -> created
      {:error, {:replay, %Nonce{} = nonce}} -> read_captured(key, nonce, read)
      {:error, _reason} = refused -> with(:none <- captured(key, read), do: refused)
    end
  end

  # What an earlier request with this key made, or :none.
  defp captured(key, read) do
    with {:ok, nonce} <- Nonces.find_replay(key), do: read_captured(key, nonce, read)
  end

  defp read_captured(key, nonce, read) do
    with {:ok, id} <- Nonces.captured_id(key, nonce), do: read.(id)
  end

  defp decide_once(conn, key, decide, replayable) do
    case decide.(key) do
      {:ok, task} -> json(conn, key.render.(task))
      {:error, {:replay, %Nonce{} = nonce}} -> replay(conn, nonce, replayable)
      {:error, :revoked} = revoked -> revoked
      {:error, _reason} = refused -> replay_or(conn, key, refused, replayable)
    end
  end

  defp replay_or(conn, key, refused, replayable) do
    case Nonces.find_replay(key) do
      {:ok, nonce} -> replay(conn, nonce, replayable)
      :none -> refused
    end
  end

  defp replay(conn, %Nonce{response_status: status, response_body: body}, replayable) do
    with :ok <- replayable.() do
      conn
      |> put_status(status)
      |> json(body)
    end
  end

  defp bound(%Plug.Conn{body_params: params}, action) do
    @bound_fields
    |> Map.fetch!(action)
    |> Enum.map(&bound_field(params, &1))
    |> Jason.encode!()
  end

  defp bound_field(params, {:hashed, field}), do: params |> Map.get(field) |> hashed_value()
  defp bound_field(params, field), do: params |> Map.get(field) |> bound_value()

  # A string is bound by its hash alone, so its bytes decide the binding
  # without being kept in it. Any other value (nil when the field is missing,
  # or a value the decision refuses anyway) is bound as `bound_value/1` binds
  # it, under another name, so no value sent can bind as a hash does.
  defp hashed_value(value) when is_binary(value),
    do: %{"sha256" => DeviceToken.hash_token(value)}

  defp hashed_value(value), do: %{"as_sent" => bound_value(value)}

  # What a bound field contributes to the key's hash. A value a JSON or form
  # body can carry (a string, number, boolean, nil, or a map or list of them)
  # is bound as sent. A struct, such as the `%Plug.Upload{}` of a multipart
  # file part, cannot be encoded, so it is bound by its kind alone: neither
  # decision accepts anything but a string there, so the request is refused
  # with the same 422 as without a key, and nothing is ever stored under it.
  defp bound_value(%module{}), do: %{"unencodable" => inspect(module)}

  defp bound_value(map) when is_map(map),
    do: Map.new(map, fn {field, value} -> {field, bound_value(value)} end)

  defp bound_value(list) when is_list(list), do: Enum.map(list, &bound_value/1)
  defp bound_value(value), do: value

  defp bad_key, do: {:error, {:bad_request, @bad_key_message}}
end
