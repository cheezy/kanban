defmodule KanbanWeb.API.Me.AttachmentController do
  @moduledoc """
  The app's upload of a photo to a task and its download of a task's files.

  ## The upload

  `POST /api/me/tasks/:id/attachments`: the app attaches one photo to a task
  (W3444), through the same `Kanban.Attachments.create_attachment/4` as the
  web, with its rights, plan, type, size, count and quota rules.

  The body is one `multipart/form-data` file in a part named `file`. It is
  read only after everything that can be checked without it
  (`KanbanWeb.Plugs.AttachmentUploadBody`), in this order:

    1. the device's rate limit, 20 uploads a minute (`429`), before any
       lookup;
    2. the person's plan (`403 plan_required`);
    3. the task, which the person must see as on the web (`404`);
    4. the web's own checks for an upload
       (`Kanban.Attachments.check_upload/2`): the board's plan (`403
       plan_required`) and owner or modify access (`403 Forbidden`);
    5. the board's plan for the app (`403 plan_required`);
    6. the `Idempotency-Key` header (`400`).

  Then the file is read, and `create_attachment/4` checks the rights again,
  since they may have changed while it arrived. As the row is inserted, the
  device is locked and the rights are read once more, so a device revoked or an
  account disabled meanwhile stores nothing (`401`). The type comes from the
  file's contents alone and must be a PNG, JPEG, GIF or WebP. The photo is
  stored as sent: the app removes its location before it uploads.

  With an `Idempotency-Key` (`KanbanWeb.API.Me.Idempotent`), a retry with the
  same key and file within 24 hours is answered with the attachment the first
  request stored.

  Refusals about the file, and the web's own two about the person, carry the
  web's sentence in the device's language
  (`KanbanWeb.API.Me.AttachmentRefusal`).

  ## The download

  `GET /api/me/tasks/:id/attachments/:attachment_id` (W3445) sends one file's
  bytes, with the headers of the agents' download
  (`KanbanWeb.API.TaskAttachmentController`, from
  `KanbanWeb.AttachmentResponse`): the stored type when it is allow-listed,
  `nosniff`, an attachment disposition with a sanitised file name, a
  sandboxing CSP and `private, no-store`. A `HEAD` gets the headers alone. The
  checks run in this order:

    1. the device's rate limit, 60 downloads a minute (`429`), before any
       lookup;
    2. the person's plan (`403 plan_required`);
    3. the task, which the person must see as on the web (`404`);
    4. the board's plan for the app (`403 plan_required`);
    5. the board's plan for attachments (`403 plan_required`, feature
       `attachments`), and then the attachment, found by its id, this task
       and a board the person can read in one read (`404`);
    6. the stored object, opened before any header is sent, so a missing one
       is still a `404` and a storage failure a `503`
       (`KanbanWeb.AttachmentStream`);
    7. the device again, so one revoked, or an account disabled, meanwhile
       gets the `401` its token would and no bytes.
  """
  use KanbanWeb, :controller

  alias Kanban.Attachments
  alias Kanban.Attachments.Usage
  alias Kanban.Devices.Activity
  alias Kanban.Plans
  alias Kanban.RateLimit
  alias Kanban.Tasks
  alias KanbanWeb.API.Me.FallbackController
  alias KanbanWeb.API.Me.Idempotent
  alias KanbanWeb.AttachmentStream
  alias KanbanWeb.IdParams
  alias KanbanWeb.Plugs.AttachmentUploadBody
  alias KanbanWeb.Plugs.HeadRequest

  # For an upload, only a refusal made before the body is read. A later one is
  # answered by answer/2: action_fallback uses the conn from before the
  # action, which would read a body that is already gone.
  action_fallback FallbackController

  def create(conn, %{"id" => id}) do
    with {:ok, task} <- authorize(conn.assigns, id),
         {:ok, sent_key} <- Idempotent.sent_key(conn) do
      receive_file(conn, task, sent_key)
    end
  end

  def download(conn, %{"id" => id, "attachment_id" => attachment_id}) do
    with {:ok, attachment} <- find(conn, id, attachment_id),
         {:ok, body} <- open(conn, attachment) do
      AttachmentStream.send_attachment(conn, attachment, :attachment, body)
    end
  end

  defp authorize(%{current_scope: scope, current_device: device}, id) do
    with :ok <- RateLimit.check(:attachment_upload, identity: "device:#{device.id}"),
         :ok <- Plans.check_user(scope, :mobile_app, surface: :controller),
         {:ok, task_id} <- parse_id(id) do
      authorize_task(scope, task_id)
    end
  end

  defp authorize_task(scope, task_id) do
    with {:ok, task, board} <- Tasks.get_task_for_app(scope, task_id),
         :ok <- scope |> Attachments.check_upload(task) |> refusal(task),
         :ok <- Plans.check_board(board, :mobile_app, surface: :controller) do
      {:ok, task}
    end
  end

  defp receive_file(conn, task, sent_key) do
    case AttachmentUploadBody.read(conn) do
      {:ok, upload, conn} -> store(conn, task, sent_key, upload)
      {:error, reason, conn} -> answer(conn, {:error, {:attachment, reason}})
    end
  end

  defp store(conn, task, sent_key, upload) do
    %{current_scope: scope, current_device: device} = conn.assigns

    answer(conn, scope |> store_once(device, task, sent_key, upload) |> refusal(task))
  after
    Plug.Upload.delete(upload)
  end

  defp store_once(scope, device, task, sent_key, upload) do
    with {:ok, key} <- Idempotent.attachment_key(sent_key, device, task.id, upload.path) do
      Idempotent.capture(
        key,
        &create_attachment(scope, device, task, upload, &1),
        &Attachments.get_task_attachment(scope, task, &1)
      )
    end
  end

  defp create_attachment(scope, device, task, upload, key) do
    file = %{path: upload.path, filename: upload.filename, content_type: nil}
    opts = [images_only: true, device: device, idempotency: key]
    Attachments.create_attachment(scope, task, file, opts)
  end

  # Only this device can have stored it, now or in an earlier request with the
  # same key, so its person is who added it.
  defp answer(conn, {:ok, attachment}) do
    conn
    |> put_status(:created)
    |> render(:create, attachment: %{attachment | uploaded_by: conn.assigns.current_scope.user})
  end

  defp answer(conn, {:error, _reason} = refused), do: FallbackController.call(conn, refused)

  # A missing task and a person who left the board are the same 404 as on
  # every other route, and a device signed out while its file arrived gets the
  # 401 its token would. Everything else is answered in the web's words, and a
  # full quota names the storage legal holds keep, as the web does.
  defp refusal({:error, reason} = refused, _task) when reason in [:not_found, :revoked],
    do: refused

  defp refusal({:error, :quota_exceeded}, task),
    do: {:error, {:attachment, {:quota_exceeded, Usage.held_bytes_for_task(task.id)}}}

  defp refusal({:error, reason}, _task), do: {:error, {:attachment, reason}}
  defp refusal(allowed, _task), do: allowed

  defp find(conn, id, attachment_id) do
    scope = conn.assigns.current_scope

    with :ok <- check_downloader(conn.assigns),
         {:ok, task_id} <- parse_id(id),
         {:ok, attachment_id} <- parse_id(attachment_id),
         {:ok, task} <- readable_task(scope, task_id) do
      scope
      |> Attachments.fetch_for_download_on_task(task, attachment_id, via(conn))
      |> refusal(task)
    end
  end

  defp check_downloader(%{current_scope: scope, current_device: device}) do
    with :ok <- RateLimit.check(:attachment_download, identity: "device:#{device.id}") do
      Plans.check_user(scope, :mobile_app, surface: :controller)
    end
  end

  defp readable_task(scope, task_id) do
    with {:ok, task, board} <- Tasks.get_task_for_app(scope, task_id),
         :ok <- Plans.check_board(board, :mobile_app, surface: :controller) do
      {:ok, task}
    end
  end

  # Checked here, before the first header: once the bytes are on their way
  # nothing can turn the answer into a 401.
  defp open(conn, attachment) do
    with {:ok, body} <- attachment |> AttachmentStream.open(HeadRequest.head?(conn)) |> opened() do
      if Activity.signed_in?(conn.assigns.current_device) do
        {:ok, body}
      else
        AttachmentStream.close(body)
        {:error, :revoked}
      end
    end
  end

  defp opened({:error, :storage_unavailable = reason}), do: {:error, {:attachment, reason}}
  defp opened(opened_or_missing), do: opened_or_missing

  defp via(conn), do: if(HeadRequest.head?(conn), do: :head, else: :download)

  defp parse_id(id) do
    case IdParams.parse(id) do
      {:ok, parsed} -> {:ok, parsed}
      :error -> {:error, :not_found}
    end
  end
end
