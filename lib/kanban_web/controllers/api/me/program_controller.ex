defmodule KanbanWeb.API.Me.ProgramController do
  @moduledoc """
  The app's Programs list and Program screen (W2941), the program
  counterpart of `KanbanWeb.API.Me.TargetController`:

    * `GET /api/me/programs` returns every active program the boards strip
      lists, with its status, target date, estimate, member-target count,
      `completed` and `total` task counts and `owner`
      (`Kanban.Programs.AppPrograms.list/2`);
    * `GET /api/me/programs/:id` returns a program the person owns, with its
      member-target rows (`Kanban.Programs.AppPrograms.detail/3`).

  It runs behind the `:device_api` pipeline, so `:current_scope` and
  `:current_device` come from `KanbanWeb.Plugs.AuthenticateDeviceToken`. Both
  reads derive status in the device's time zone, else UTC. Both routes are
  plan-gated with `:mobile_app` (design §10): the person's plan first. The
  list then leaves out member targets with no goal on a board inside the
  plan. The program read is owner only and answers 404, never 403, to anyone
  else, as `/programs/:id` shows its not-found page, so it never reveals that
  a program exists.

  A read that answers 200 emits `[:kanban, :status, :viewed]` with its
  `surface` (`:programs` or `:program`) and `via`, the device's platform.

  Every refusal is rendered by `KanbanWeb.API.Me.FallbackController`.
  """
  use KanbanWeb, :controller

  alias Kanban.Plans
  alias Kanban.Programs.AppPrograms
  alias KanbanWeb.IdParams

  action_fallback KanbanWeb.API.Me.FallbackController

  def index(conn, _params) do
    %{current_scope: scope, current_device: device} = conn.assigns

    with :ok <- check_user(scope) do
      programs = AppPrograms.list(scope, timezone: time_zone(device))
      viewed(:programs, device)
      render(conn, :index, programs: programs)
    end
  end

  def show(conn, %{"id" => id}) do
    %{current_scope: scope, current_device: device} = conn.assigns

    with :ok <- check_user(scope),
         {:ok, program_id} <- parse_id(id),
         {:ok, detail} <- AppPrograms.detail(scope, program_id, timezone: time_zone(device)) do
      viewed(:program, device)
      render(conn, :show, detail: detail)
    end
  end

  defp check_user(scope), do: Plans.check_user(scope, :mobile_app, surface: :controller)

  defp viewed(surface, device) do
    Kanban.Telemetry.emit([:kanban, :status, :viewed], %{count: 1}, %{
      surface: surface,
      via: device.platform
    })
  end

  defp time_zone(%{time_zone: zone}) when is_binary(zone), do: zone
  defp time_zone(_device), do: nil

  defp parse_id(id) do
    case IdParams.parse(id) do
      {:ok, program_id} -> {:ok, program_id}
      :error -> {:error, :not_found}
    end
  end
end
