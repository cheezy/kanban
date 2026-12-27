defmodule KanbanWeb.TaskLive.Components.CommentComposer do
  @moduledoc """
  The composer of `KanbanWeb.TaskLive.CommentThreadComponent`, and what takes
  its place when the viewer can no longer send the comment they were writing.

    * `composer/1` is the form: the text with `@mention` autocomplete, the
      files to attach and **Add Comment**.
    * `unsent/1` says why the comment was not sent, with the viewer's own text
      in a box they can copy from and the names of the files they had chosen.
      It has no button, since sending could only fail, and it shows nothing of
      the task.
    * `unsent_edit/1` does the same for the new text of an edit whose comment
      can no longer be changed.
    * `newer_text/1` stands above an edit that was refused because the comment
      was changed after the edit was opened.
  """
  use KanbanWeb, :html

  alias KanbanWeb.TaskLive.AttachmentUploads
  alias KanbanWeb.TaskLive.Components.AttachmentItems
  alias KanbanWeb.TaskLive.Components.MentionField

  @doc """
  Renders the composer form. `thread_id` is the thread's DOM id, from which the
  composer's own ids are made, and `target` the component its events go to.
  """
  attr :thread_id, :string, required: true
  attr :form, Phoenix.HTML.Form, required: true
  attr :target, :any, required: true
  attr :upload, :any, default: nil, doc: "the upload config, or nil when no file may be attached"
  attr :attach_room, :integer, default: 0, doc: "how many more files the task can hold"
  attr :attach_locked?, :boolean, default: false, doc: "the board's plan has no attachments"

  def composer(assigns) do
    assigns = assign(assigns, :blocker, attach_blocker(assigns.upload, assigns.attach_room))

    ~H"""
    <.form
      :let={f}
      for={@form}
      id={"#{@thread_id}-composer"}
      phx-target={@target}
      phx-change="validate"
      phx-submit="add_comment"
      style="margin-top: 16px;"
    >
      <MentionField.mention_textarea
        field={f[:content]}
        label={gettext("Add a comment")}
        placeholder={gettext("Write your comment here...")}
      />
      <div :if={@upload} style="margin-top: 8px;">
        <p
          :if={@attach_room == 0}
          id={"#{@thread_id}-attach-full"}
          style="margin: 0; padding: 10px 12px; border: 1px dashed var(--line-input); border-radius: 8px; font-size: 12.5px; color: var(--ink-2);"
        >
          {AttachmentUploads.full_message()}
        </p>
        <label
          :if={@attach_room > 0}
          for={@upload.ref}
          phx-drop-target={@upload.ref}
          class="bg-base-100"
          style="display: flex; align-items: center; gap: 8px; padding: 10px 12px; border: 1px dashed var(--line-input); border-radius: 8px; cursor: pointer; font-size: 12.5px; color: var(--ink-2);"
        >
          <.icon name="hero-paper-clip" class="w-4 h-4" />
          <span>{gettext("Attach files")}</span>
          <.live_file_input upload={@upload} class="sr-only" />
        </label>
        <AttachmentItems.upload_entries upload={@upload} target={@target} />
        <p
          :if={message = AttachmentUploads.blocked_message(@blocker)}
          id={"#{@thread_id}-attach-blocked"}
          class="upload-error"
          role="status"
          style="margin: 8px 0 0; font-size: 12px; color: var(--st-blocked);"
        >
          {message}
        </p>
      </div>
      <div :if={@attach_locked?} style="margin-top: 8px;">
        <KanbanWeb.LockedFeature.locked_feature
          feature={:attachments}
          variant={:inline}
          id={"#{@thread_id}-attach-lock"}
        />
      </div>
      <div style="margin-top: 8px;">
        <.button
          type="submit"
          disabled={not is_nil(@blocker)}
          phx-disable-with={gettext("Adding...")}
        >
          {gettext("Add Comment")}
        </.button>
      </div>
    </.form>
    """
  end

  # LiveView's client drops the post while a staged file has an error, and
  # files past the task's room would be refused after the comment exists, so
  # Add Comment waits and the composer says why (see
  # AttachmentUploads.store_blocker/2). A thread without the upload has none.
  defp attach_blocker(nil, _room), do: nil
  defp attach_blocker(upload, room), do: AttachmentUploads.store_blocker(upload, room)

  @doc """
  Renders the comment that was not sent: why (`:task_gone` or `:no_access`),
  the viewer's `text` to copy, and the names of their chosen `files`. Without a
  text or a file it only says why there is no composer any more.
  """
  attr :thread_id, :string, required: true
  attr :reason, :atom, values: [:task_gone, :no_access], required: true
  attr :text, :string, default: ""
  attr :files, :list, default: []

  def unsent(assigns) do
    ~H"""
    <.kept_text
      id={"#{@thread_id}-unsent"}
      reason={@reason}
      text={@text}
      label={gettext("Your unsent comment")}
    >
      <p :if={@text != ""}>
        {gettext("Your comment was not sent. You can still copy its text.")}
      </p>
      <p :if={@files != []} style="overflow-wrap: anywhere;">
        {gettext("Files that were not sent: %{files}", files: Enum.join(@files, ", "))}
      </p>
    </.kept_text>
    """
  end

  @doc """
  Renders the new text of an edit that closed before it was saved: why
  (`:comment_gone`, `:task_gone` or `:no_access`), the `text` to copy, and
  **Dismiss**, which sends `dismiss_edit` to `target`.
  """
  attr :thread_id, :string, required: true
  attr :reason, :atom, values: [:comment_gone, :task_gone, :no_access], required: true
  attr :text, :string, required: true
  attr :target, :any, required: true

  def unsent_edit(assigns) do
    ~H"""
    <.kept_text
      id={"#{@thread_id}-unsent-edit"}
      reason={@reason}
      text={@text}
      label={gettext("Your unsaved change")}
    >
      <p>{gettext("Your change to the comment was not saved. You can still copy its text.")}</p>
      <:action>
        <.button type="button" phx-click="dismiss_edit" phx-target={@target}>
          {gettext("Dismiss")}
        </.button>
      </:action>
    </.kept_text>
    """
  end

  @doc """
  Renders why an open edit was not saved, the comment's newer `text`, and that
  saving again replaces it.
  """
  attr :id, :string, required: true
  attr :text, :string, required: true

  def newer_text(assigns) do
    ~H"""
    <.kept_text id={@id} reason={:changed} text={@text} label={gettext("Newer text")}>
      <p>{gettext("Click Save again to replace the newer text with yours.")}</p>
    </.kept_text>
    """
  end

  attr :id, :string, required: true
  attr :reason, :atom, required: true
  attr :text, :string, required: true
  attr :label, :string, required: true
  slot :inner_block, required: true
  slot :action

  defp kept_text(assigns) do
    ~H"""
    <div
      id={@id}
      class="flex flex-col gap-2 rounded-lg p-3 text-sm"
      style="margin-top: 16px; border: 1px solid var(--line); background: var(--surface-sunken); color: var(--ink);"
    >
      <div role="alert" class="flex flex-col gap-1">
        <p>{reason(@reason)}</p>
        {render_slot(@inner_block)}
      </div>
      <.input
        :if={@text != ""}
        type="textarea"
        id={"#{@id}-text"}
        name="kept_text"
        label={@label}
        value={@text}
        rows="5"
        readonly
      />
      <div :if={@action != []}>{render_slot(@action)}</div>
    </div>
    """
  end

  defp reason(:comment_gone), do: gettext("This comment no longer exists")

  defp reason(:changed),
    do: gettext("This comment was changed after you opened it, so your text was not saved.")

  defp reason(:task_gone), do: gettext("This task was deleted.")
  defp reason(:no_access), do: gettext("You must be a board member to comment on this task")
end
