defmodule KanbanWeb.TaskLive.CommentThreadComponent do
  @moduledoc """
  The task comment thread: the list of comments plus the composer and the
  inline edit and delete controls, shared by the task view modal
  (`KanbanWeb.TaskLive.ViewComponent`), the task edit form
  (`KanbanWeb.TaskLive.FormComponent`) and the live agent panel's Comment on
  task dialog (`KanbanWeb.LiveAgentPanel.Actions`) so they can no longer
  diverge.

  Each comment shows its author's avatar and name ("Unknown" for legacy rows
  with no author; the agent name plus "via <user>" for comments an agent
  posted through the API), a relative time, and an "edited" marker once
  `edited_at` is set. A `@[Name](user:ID)` mention of a current board member
  renders as a chip showing that member's current name; any other token stays
  plain text. Each row is rendered by
  `KanbanWeb.TaskLive.Components.CommentRow`.

  The composer and the edit form use
  `KanbanWeb.TaskLive.Components.MentionField`, whose autocomplete hook asks
  this component's `mention_search` event for up to eight
  matching board members. The reply is `%{members: [%{id: id, label: label}]}`,
  `label` being safe to place in a mention token; a viewer who is not a member
  of the task's board gets an empty list.

  Data and permissions come from `Kanban.Tasks.list_comment_thread/2`, which
  resolves the viewer's board access once. The rendered controls are a hint
  only: every event calls the authorizing `Kanban.Tasks` comment functions,
  so a forged event for a control that was never rendered is still refused.

  ## Attachments

  Files staged in the composer are stored on the comment the server creates,
  only once it is saved. Each comment lists its files. Its author may
  remove one while editing it, and the board's owner (an org-admin counts)
  may remove any comment's file without editing; a deleted comment's files
  go with it through the foreign key cascade. A locked board shows the inline
  `KanbanWeb.LockedFeature`. The helpers live in
  `KanbanWeb.TaskLive.CommentAttachments`.

  ## Assigns

    * `id` — use `dom_id/2`, which keeps the hosts' ids distinct.
    * `task_id` — the task whose comments to show.
    * `current_scope` — the viewer's scope; `nil` renders read-only.
    * `opening` — optional; a new value starts with an empty draft.
    * `host_form` — optional; the `@myself` of the task form around the thread.

  ## A text that can no longer be sent

  The composer and the edit form send their text as it is typed. When the task
  or the edited comment is deleted, or the viewer leaves the board, a thread
  that stays open shows the viewer's own text to copy and the reason, and
  nothing of a deleted task (see `KanbanWeb.TaskLive.CommentDrafts`). Another
  edit does not open while the open one has a changed text. An edit of a comment
  that was saved elsewhere meanwhile is refused once, over the newer text (see
  `KanbanWeb.TaskLive.CommentEditing`).

  The task form closes when it is saved, and the thread below it with it, so
  the thread tells `host_form` whether it holds something unsaved through
  `send_update/2` with `unsaved_comment?`.

  ## The live agent panel host

  The `:agent_panel` host is a dialog that must not lose a draft unasked.
  Its Close controls send `request_close` to this component, which answers
  with `{CommentThreadComponent, {:close_requested, id, unsaved?}}` (see
  `KanbanWeb.TaskLive.CommentDrafts`). A new comment sends
  `{CommentThreadComponent, {:comment_created, task_id}}`, and a saved edit
  that leaves nothing unsaved sends `{:drafts_saved, task_id}` the same way.
  An action of the thread sends `{{:answered, at}, task_id}` before its messages, if any, so
  that the host takes earlier ones away (`KanbanWeb.AgentsLive.ActionMessage`).
  The other hosts get none of them.

  The thread does not authorize reading for the `:view` and `:form` hosts: they
  must show it only to a member of the task's board. For the `:agent_panel`
  host a viewer who is no longer a member is shown no comment and no file, and
  the host gets `{CommentThreadComponent, {:access_lost, task_id}}`, on which it
  closes the dialog.

  ## Live refresh

  `refresh/1` re-reads the thread in every host that may have it open. The
  board LiveView calls it on a `:comment_changed` or `:attachment_changed`
  broadcast, and on a membership change, which can change the board's plan.
  A refresh keeps an open composer draft and an open edit form, unless the
  comment being edited is gone or no longer editable.
  """
  use KanbanWeb, :live_component

  alias Kanban.Attachments
  alias Kanban.Decisions
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.ActionMessage
  alias KanbanWeb.SectionHead
  alias KanbanWeb.TaskLive.AttachmentUploads
  alias KanbanWeb.TaskLive.CommentAttachments
  alias KanbanWeb.TaskLive.CommentDrafts
  alias KanbanWeb.TaskLive.CommentEditing
  alias KanbanWeb.TaskLive.Components.CommentComposer
  alias KanbanWeb.TaskLive.Components.CommentRow

  @hosts [:view, :form, :agent_panel]

  # The most suggestions one mention_search reply carries.
  @mention_limit 8

  @doc """
  The component id for the thread mounted in `host` (`:view`, `:form` or
  `:agent_panel`).
  """
  def dom_id(host, task_id) when host in @hosts, do: "comment-thread-#{host}-#{task_id}"

  @doc """
  The DOM id of one comment's row inside the thread whose component id is
  `thread_id`. See `KanbanWeb.TaskLive.Components.CommentRow.comment_dom_id/2`.
  """
  defdelegate comment_dom_id(thread_id, comment), to: CommentRow

  @doc """
  Asks every mounted thread for the task in `payload` to reload its comments.

  Accepts the `:comment_changed` broadcast payload (`%{task_id: id}`) or a
  bare task id. Must be called from the LiveView process hosting the
  components; a thread that is not mounted is skipped by LiveView.
  """
  def refresh(%{task_id: task_id}), do: refresh(task_id)

  def refresh(task_id) when is_integer(task_id) do
    Enum.each(@hosts, fn host ->
      send_update(__MODULE__, id: dom_id(host, task_id), refresh: true)
    end)
  end

  def refresh(_payload), do: :ok

  @impl true
  def update(%{refresh: true}, socket), do: {:ok, load_thread(socket)}

  @impl true
  def update(%{id: id, task_id: task_id} = assigns, socket) do
    opening = Map.get(assigns, :opening)

    same_draft? =
      Map.get(socket.assigns, :task_id) == task_id and
        Map.get(socket.assigns, :opening) == opening

    socket =
      assign(socket,
        id: id,
        task_id: task_id,
        current_scope: Map.get(assigns, :current_scope),
        opening: opening,
        agent_panel?: id == dom_id(:agent_panel, task_id),
        host_form: Map.get(assigns, :host_form)
      )

    # A re-render for the same task and opening must not wipe a draft or an open edit.
    socket = if same_draft?, do: socket, else: CommentDrafts.reset(socket)

    {:ok, load_thread(socket)}
  end

  @impl true
  def handle_event("add_comment", %{"task_comment" => params}, socket) when is_map(params) do
    scope = socket.assigns.current_scope
    # A reply is a person's action, counted as the first action on a released
    # task or a failed goal it answers (Kanban.Decisions.acted_on/3).
    act = [action: :reply, via: :web, task_id: socket.assigns.task_id]

    scope
    |> Decisions.acted_on(act, fn -> Tasks.create_comment(scope, task_ref(socket), params) end)
    |> handle_create_result(CommentDrafts.put(socket, params))
  end

  @impl true
  def handle_event("edit_comment", %{"id" => raw_id}, socket) do
    case CommentEditing.find_entry(socket.assigns, raw_id) do
      %{can_edit: true, comment: comment} -> {:noreply, open_edit(socket, comment)}
      _not_editable -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("cancel_edit", _params, socket),
    do:
      {:noreply,
       socket
       |> tap(&notify_answered/1)
       |> CommentEditing.close()
       |> CommentDrafts.report_unsaved()}

  @impl true
  def handle_event("dismiss_edit", _params, socket),
    do:
      {:noreply,
       socket
       |> tap(&notify_answered/1)
       |> CommentDrafts.discard_edit()
       |> CommentDrafts.report_unsaved()}

  # Both texts are kept here as they are typed, so that they outlive their form
  # when it goes, and so that the hosts know whether there is one.
  @impl true
  def handle_event("validate", %{"task_comment" => params}, socket) when is_map(params),
    do: {:noreply, socket |> CommentDrafts.put(params) |> CommentDrafts.report_unsaved()}

  @impl true
  def handle_event("validate_edit", %{"task_comment" => params}, socket) when is_map(params),
    do: {:noreply, socket |> CommentEditing.put(params) |> CommentDrafts.report_unsaved()}

  # The agent panel's dialog asks before it closes.
  @impl true
  def handle_event("request_close", _params, %{assigns: %{agent_panel?: true}} = socket) do
    %{id: id} = socket.assigns
    send(self(), {__MODULE__, {:close_requested, id, CommentDrafts.dirty?(socket.assigns)}})
    {:noreply, socket}
  end

  @impl true
  def handle_event("cancel-upload", %{"ref" => ref}, socket) when is_binary(ref),
    do:
      {:noreply, socket |> CommentAttachments.cancel_entry(ref) |> CommentDrafts.report_unsaved()}

  # The attachment must be on the comment the viewer is editing, which only
  # its author can (CommentAttachments.find_removable/2); the plan and
  # Kanban.Attachments.delete_attachment/2 then decide again.
  @impl true
  def handle_event("remove_comment_attachment", %{"id" => raw_id}, socket) do
    with :ok <- CommentAttachments.check_plan(socket.assigns.board_id),
         {:ok, attachment} <- CommentAttachments.find_removable(socket.assigns, raw_id),
         {:ok, _deleted} <-
           Attachments.delete_attachment(socket.assigns.current_scope, attachment) do
      {:noreply, socket |> load_thread() |> notify_flash(:info, gettext("Attachment deleted"))}
    else
      {:error, reason} -> {:noreply, removal_refused(socket, reason)}
    end
  end

  # The target is the server-held editing_id, never an id from the client.
  @impl true
  def handle_event("save_comment", %{"task_comment" => params}, socket) when is_map(params) do
    case socket.assigns.editing_id do
      nil ->
        {:noreply, socket}

      _editing_id ->
        socket.assigns
        |> CommentEditing.save(params)
        |> handle_save_result(CommentEditing.put(socket, params))
    end
  end

  # The comment must belong to this thread, but whether the viewer may delete
  # it is decided by Tasks.delete_comment/2, not by which buttons rendered.
  @impl true
  def handle_event("delete_comment", %{"id" => raw_id}, socket) do
    case CommentEditing.find_entry(socket.assigns, raw_id) do
      %{comment: comment} ->
        socket.assigns.current_scope
        |> Tasks.delete_comment(comment)
        |> handle_delete_result(socket)

      nil ->
        {:noreply, comment_gone(socket)}
    end
  end

  # The mention autocomplete (assets/js/hooks/mention_autocomplete.js) asks
  # for board members matching what follows an @. The board comes from the
  # server-held task id, and Tasks.search_mentionable_members/4 refuses a
  # viewer who is not a member of it, so any refusal is an empty list: the
  # reply never says why, and members cannot be enumerated from outside.
  @impl true
  def handle_event("mention_search", params, socket) do
    members =
      case Tasks.search_mentionable_members(
             socket.assigns.current_scope,
             task_ref(socket),
             mention_query(params),
             @mention_limit
           ) do
        {:ok, members} -> members
        {:error, _reason} -> []
      end

    {:reply, %{members: members}, socket}
  end

  @impl true
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp mention_query(%{"query" => query}) when is_binary(query), do: query
  defp mention_query(_params), do: ""

  # Staged files are stored on the server-returned comment before the reload
  # lists them; one that fails is named in a flash and the comment stays.
  # The thread scrolls on its own, so the new comment can land below the
  # visible rows; the browser is told to bring it into view (see app.js).
  defp handle_create_result({:ok, comment}, socket) do
    {socket, failed} = CommentAttachments.store(socket, comment)
    notify_panel(socket, :comment_created)

    {:noreply,
     socket
     |> CommentDrafts.put(%{})
     |> load_thread()
     |> push_event("comment-thread:scroll-to", %{id: comment_dom_id(socket.assigns.id, comment)})
     |> notify_flash(:info, gettext("Comment added successfully"))
     |> notify_failed_files(CommentAttachments.failure_message(failed))}
  end

  defp handle_create_result({:error, %Ecto.Changeset{} = changeset}, socket),
    do: {:noreply, socket |> tap(&notify_answered/1) |> CommentDrafts.put_changeset(changeset)}

  # The text stays in both refusals below: the submitted text is already the
  # draft, and a reload that finds no composer to show keeps it to be copied.
  defp handle_create_result({:error, :unauthorized}, socket) do
    {:noreply,
     notify_flash(socket, :error, gettext("You must be a board member to comment on this task"))}
  end

  defp handle_create_result({:error, :not_found}, socket),
    do: {:noreply, socket |> load_thread() |> notify_flash(:error, gettext("Task not found"))}

  defp handle_save_result({:ok, _comment}, socket) do
    socket = socket |> CommentEditing.close() |> load_thread()
    notify_answered(socket)
    if not CommentDrafts.dirty?(socket.assigns), do: notify_panel(socket, :drafts_saved)
    {:noreply, socket}
  end

  defp handle_save_result({:error, %Ecto.Changeset{} = changeset}, socket),
    do: {:noreply, socket |> tap(&notify_answered/1) |> CommentEditing.put_changeset(changeset)}

  # The comment was saved elsewhere, such as in another tab. The typed text stays.
  defp handle_save_result({:error, {:changed, comment}}, socket) do
    notify_answered(socket)
    {:noreply, socket |> CommentEditing.put_newer(comment.content) |> load_thread()}
  end

  defp handle_save_result({:error, :not_found}, socket), do: {:noreply, comment_gone(socket)}
  defp handle_save_result({:error, :unauthorized}, socket), do: {:noreply, not_allowed(socket)}

  defp handle_delete_result({:ok, _comment}, socket),
    do: {:noreply, socket |> tap(&notify_answered/1) |> load_thread()}

  defp handle_delete_result({:error, :not_found}, socket), do: {:noreply, comment_gone(socket)}
  defp handle_delete_result({:error, :unauthorized}, socket), do: {:noreply, not_allowed(socket)}

  defp handle_delete_result({:error, :legal_hold}, socket),
    do: {:noreply, removal_refused(socket, :legal_hold)}

  defp notify_panel(%{assigns: %{agent_panel?: true, task_id: task_id}}, saved),
    do: send(self(), {__MODULE__, {saved, task_id}})

  defp notify_panel(_socket, _saved), do: :ok

  defp notify_answered(socket), do: notify_panel(socket, {:answered, ActionMessage.now()})

  defp notify_failed_files(socket, nil), do: socket
  defp notify_failed_files(socket, message), do: send_flash(socket, :error, message)

  defp removal_refused(socket, :unauthorized), do: not_allowed(socket)

  # A vanished comment closes the edit form on reload; a gone file does not.
  defp removal_refused(socket, :not_found) do
    was_editing? = not is_nil(socket.assigns.editing_id)
    socket = load_thread(socket)

    message =
      if was_editing? and is_nil(socket.assigns.editing_id),
        do: gettext("This comment no longer exists"),
        else: gettext("This attachment no longer exists.")

    notify_flash(socket, :error, message)
  end

  defp removal_refused(socket, reason),
    do: socket |> load_thread() |> notify_flash(:error, AttachmentUploads.error_message(reason))

  # The load closes the open edit when it is what can no longer be saved, and
  # keeps its text to be copied.
  defp comment_gone(socket) do
    socket
    |> load_thread()
    |> notify_flash(:error, gettext("This comment no longer exists"))
  end

  defp not_allowed(socket) do
    socket
    |> load_thread()
    |> notify_flash(:error, gettext("You are not allowed to change this comment"))
  end

  # LiveView discards a live component's own flash unless the component also
  # redirects or patches, so the message goes to the hosting LiveView, which
  # owns the flash and handles {CommentThreadComponent, {:flash, kind, message}}.
  defp notify_flash(socket, kind, message) do
    notify_answered(socket)
    send_flash(socket, kind, message)
  end

  defp send_flash(socket, kind, message) do
    send(self(), {__MODULE__, {:flash, kind, message}})
    socket
  end

  defp load_thread(socket) do
    before = CommentDrafts.before_load(socket.assigns)
    result = Tasks.list_comment_thread(socket.assigns.current_scope, task_ref(socket))

    socket
    |> assign_thread(result)
    |> assign_attachments()
    |> CommentAttachments.sync_upload()
    |> CommentDrafts.keep_unsent(before, result)
    |> CommentDrafts.report_unsaved()
  end

  # The open edit's changed text would be lost to the next one.
  defp open_edit(socket, comment) do
    message = gettext("Save or cancel the comment you are editing first.")

    if CommentEditing.changed?(socket.assigns),
      do: notify_flash(socket, :error, message),
      else: CommentEditing.open(socket, comment)
  end

  # Any member may comment, so a viewer who may not is off the board. The
  # /agents pages can show a card of a board whose access changes they have not
  # heard of, so there the thread checks the access itself (W3310).
  defp assign_thread(
         %{assigns: %{agent_panel?: true, task_id: task_id}} = socket,
         {:ok, %{can_comment: false}}
       ) do
    send(self(), {__MODULE__, {:access_lost, task_id}})
    assign_thread(socket, {:error, :not_found})
  end

  defp assign_thread(socket, {:ok, %{board_id: board_id, can_comment: can, entries: entries}}) do
    socket
    |> assign(board_id: board_id, can_comment: can, entries: entries)
    |> CommentEditing.close_unless_editable()
  end

  defp assign_thread(socket, {:error, :not_found}) do
    socket
    |> assign(board_id: nil, can_comment: false, entries: [])
    |> CommentEditing.close()
  end

  defp assign_attachments(%{assigns: %{current_scope: scope, board_id: board_id}} = socket),
    do: assign(socket, CommentAttachments.load(scope, task_ref(socket), board_id))

  defp task_ref(socket), do: %Task{id: socket.assigns.task_id}

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} data-comment-thread phx-hook="CommentAnchor">
      <SectionHead.section_head title={gettext("Comments")} count_label={count_label(@entries)} />
      <KanbanWeb.HoldNotice.page_notice
        :if={@board_held? and Enum.any?(@entries, & &1.can_delete)}
        id={"#{@id}-hold-notice"}
      />

      <p
        :if={@entries == []}
        style="margin: 0; font-size: 12px; color: var(--ink-3); font-style: italic;"
      >
        {gettext("No comments yet")}
      </p>

      <div
        :if={@entries != []}
        style="display: flex; flex-direction: column; gap: 14px; max-height: 28rem; overflow-y: auto;"
      >
        <CommentRow.comment_row
          :for={entry <- @entries}
          entry={entry}
          editing={entry.comment.id == @editing_id}
          edit_form={@edit_form}
          edit_newer={@edit_newer}
          target={@myself}
          dom_prefix={@id}
          attachments={Map.get(@comment_attachments, entry.comment.id, [])}
          moderate={@moderates_files?}
          held={@board_held?}
        />
      </div>

      <CommentComposer.composer
        :if={@can_comment}
        thread_id={@id}
        form={@comment_form}
        target={@myself}
        upload={if @can_attach?, do: @uploads.comment_attachments}
        attach_room={@attach_room}
        attach_locked?={@attach_locked?}
      />
      <CommentComposer.unsent
        :if={@unsent}
        thread_id={@id}
        reason={@unsent}
        text={CommentDrafts.text(@comment_form)}
        files={CommentDrafts.file_names(assigns)}
      />
      <CommentComposer.unsent_edit
        :if={@unsent_edit}
        thread_id={@id}
        reason={@unsent_edit.reason}
        text={@unsent_edit.text}
        target={@myself}
      />
    </section>
    """
  end

  defp count_label([]), do: nil
  defp count_label(entries), do: entries |> length() |> Integer.to_string()
end
