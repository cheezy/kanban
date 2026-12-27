defmodule KanbanWeb.TaskLive.Components.AttachmentItems do
  @moduledoc """
  Function components for attachments, shared by the task view's Attachments
  section, the comment thread and the task form:

    * `attachment_list/1` — the stored files, each with a type icon, its
      name, size, uploader and age, a download link and an optional delete
      button. A png, jpeg, gif or webp attachment shows a thumbnail instead of
      the icon, and clicking it opens a lightbox with the full image.
    * `upload_entries/1` — the files staged in a LiveView upload, each with
      a type icon (or a `live_img_preview/1` thumbnail for a valid png, jpeg,
      gif or webp entry), its progress, a cancel button and any translated
      error.

  They render only what they are given: which attachments to list and who may
  delete each one are decided by the caller, through `Kanban.Attachments`.
  Downloads go through the authenticated `/attachments/:id/download` route
  and thumbnails through `/attachments/:id/preview`, which re-checks access
  and serves only the four raster types inline; no storage key or storage URL
  is ever rendered. Whether a stored attachment gets a thumbnail is decided by
  its server-stored content type (`KanbanWeb.AttachmentResponse.inline_image?/1`),
  never by its filename, so SVG, HTML and PDF files always keep their icon.

  The lightbox opens and closes with `Phoenix.LiveView.JS` commands only (no
  server round trip and no JS hook), so every host gets it without handling
  an event. It stays inside the attachment row, and so inside the task modal's
  `[data-modal-container]`, which keeps a backdrop click from reaching the
  modal's click-away handler. Escape closes the lightbox alone: LiveView gives a
  key to the focused element's own `phx-keydown` before any window binding, such
  as the task modal's. So everything in the lightbox that can hold the focus
  binds it (`close_on_escape/1`), the lightbox itself for a click on the image.
  """

  use KanbanWeb, :html

  alias Kanban.Accounts.User
  alias Kanban.Attachments.ContentType
  alias KanbanWeb.AttachmentResponse
  alias KanbanWeb.HoldNotice
  alias KanbanWeb.LocalTime
  alias KanbanWeb.TaskLive.AttachmentUploads
  alias KanbanWeb.TimeAgo

  @doc """
  Lists `attachments`, or "No attachments yet" when there are none.

  `can_delete` is a one-argument function answering whether the viewer may
  delete an attachment; when it is `nil` no delete control is rendered. The
  delete button sends `delete_event` with `phx-value-id` to `target`. When
  `held` (a legal hold covers the board), each Delete the viewer could use is
  disabled with a lock, and the hold sentence shows above the list.
  """
  attr :attachments, :list, required: true
  attr :dom_prefix, :string, required: true
  attr :target, :any, default: nil
  attr :can_delete, :any, default: nil
  attr :delete_event, :string, default: "delete-attachment"
  attr :held, :boolean, default: false

  def attachment_list(assigns) do
    ~H"""
    <HoldNotice.page_notice
      :if={@held and Enum.any?(@attachments, &deletable?(@can_delete, &1))}
      id={"#{@dom_prefix}-hold-notice"}
    />
    <p
      :if={@attachments == []}
      id={"#{@dom_prefix}-empty"}
      style="margin: 0; font-size: 12px; color: var(--ink-3); font-style: italic;"
    >
      {gettext("No attachments yet")}
    </p>

    <ul
      :if={@attachments != []}
      id={"#{@dom_prefix}-list"}
      style="margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 8px;"
    >
      <li
        :for={attachment <- @attachments}
        id={"#{@dom_prefix}-attachment-#{attachment.id}"}
        style="display: flex; align-items: center; gap: 10px; padding: 8px 10px; border: 1px solid var(--line); border-radius: 8px;"
      >
        <.icon
          :if={!thumbnail?(attachment)}
          name={icon_for(attachment.content_type)}
          class="w-5 h-5 shrink-0"
        />
        <.thumbnail
          :if={thumbnail?(attachment)}
          attachment={attachment}
          lightbox_id={lightbox_id(@dom_prefix, attachment)}
        />
        <div style="min-width: 0; flex: 1;">
          <div
            class="truncate"
            title={attachment.filename}
            style="font-size: 13px; font-weight: 500; color: var(--ink);"
          >
            {attachment.filename}
          </div>
          <div style="font-size: 12px; color: var(--ink-2);">
            {AttachmentUploads.format_size(attachment.byte_size)} · {uploader_name(
              attachment.uploaded_by
            )} ·
            <time
              datetime={LocalTime.utc_iso8601(attachment.inserted_at)}
              title={LocalTime.format_full(attachment.inserted_at)}
            >{TimeAgo.format_age(to_utc(attachment.inserted_at), :coarse)}</time>
          </div>
        </div>
        <.link
          href={~p"/attachments/#{attachment.id}/download"}
          aria-label={gettext("Download %{name}", name: attachment.filename)}
          class="btn btn-ghost btn-xs"
          style="color: var(--ink-2);"
        >
          {gettext("Download")}
        </.link>
        <HoldNotice.disabled_delete
          :if={@held and deletable?(@can_delete, attachment)}
          id={"#{@dom_prefix}-attachment-#{attachment.id}-delete-held"}
          label={gettext("Delete %{name}", name: attachment.filename)}
          compact
        />
        <.button
          :if={not @held and deletable?(@can_delete, attachment)}
          type="button"
          class="btn btn-ghost btn-xs"
          phx-click={@delete_event}
          phx-value-id={attachment.id}
          phx-target={@target}
          aria-label={gettext("Delete %{name}", name: attachment.filename)}
          data-confirm={gettext("Are you sure you want to delete this attachment?")}
          style="color: var(--st-blocked);"
        >
          {gettext("Delete")}
        </.button>
        <.lightbox
          :if={thumbnail?(attachment)}
          attachment={attachment}
          id={lightbox_id(@dom_prefix, attachment)}
        />
      </li>
    </ul>
    """
  end

  attr :attachment, :map, required: true
  attr :lightbox_id, :string, required: true

  defp thumbnail(assigns) do
    ~H"""
    <%!-- The class replaces <.button>'s default btn classes, so the image fills the bare 40px square. --%>
    <.button
      type="button"
      id={"#{@lightbox_id}-open"}
      class="attachment-thumbnail"
      phx-click={show_lightbox(@lightbox_id)}
      aria-haspopup="dialog"
      aria-controls={@lightbox_id}
      aria-label={gettext("Open preview of %{name}", name: @attachment.filename)}
      style="flex-shrink: 0; width: 40px; height: 40px; padding: 0; overflow: hidden; cursor: zoom-in; border: 1px solid var(--line); border-radius: 6px; background: var(--color-base-200);"
    >
      <img
        src={~p"/attachments/#{@attachment.id}/preview"}
        alt={@attachment.filename}
        loading="lazy"
        width="40"
        height="40"
        style="display: block; width: 40px; height: 40px; object-fit: cover;"
      />
    </.button>
    """
  end

  attr :attachment, :map, required: true
  attr :id, :string, required: true

  defp lightbox(assigns) do
    ~H"""
    <div
      id={@id}
      class="hidden"
      role="dialog"
      aria-modal="true"
      tabindex="-1"
      {close_on_escape(@id)}
      aria-label={gettext("Preview of %{name}", name: @attachment.filename)}
      style="position: fixed; inset: 0; z-index: 60; align-items: center; justify-content: center; padding: 24px; outline: none;"
    >
      <div
        id={"#{@id}-backdrop"}
        class="bg-base-200/90"
        phx-click={hide_lightbox(@id)}
        aria-hidden="true"
        style="position: absolute; inset: 0; cursor: zoom-out;"
      />
      <.focus_wrap
        id={"#{@id}-panel"}
        class="bg-base-100"
        style="position: relative; max-width: 100%; max-height: 100%; padding: 12px; border: 1px solid var(--line); border-radius: 12px; box-shadow: 0 10px 30px var(--color-base-300);"
      >
        <div
          id={"#{@id}-content"}
          style="display: flex; flex-direction: column; gap: 10px;"
        >
          <div style="display: flex; align-items: center; gap: 8px;">
            <.button
              type="button"
              id={"#{@id}-close"}
              class="btn btn-ghost btn-xs"
              phx-click={hide_lightbox(@id)}
              {close_on_escape(@id)}
              style="color: var(--ink-2);"
            >
              {gettext("Close")}
            </.button>
            <span
              class="truncate"
              title={@attachment.filename}
              style="flex: 1; min-width: 0; font-size: 13px; font-weight: 500; color: var(--ink);"
            >
              {@attachment.filename}
            </span>
            <.link
              href={~p"/attachments/#{@attachment.id}/download"}
              aria-label={gettext("Download %{name}", name: @attachment.filename)}
              class="btn btn-ghost btn-xs"
              {close_on_escape(@id)}
              style="color: var(--ink-2);"
            >
              {gettext("Download")}
            </.link>
          </div>
          <img
            src={~p"/attachments/#{@attachment.id}/preview"}
            alt={@attachment.filename}
            loading="lazy"
            style="display: block; max-width: min(90vw, 1200px); max-height: 80vh; object-fit: contain; margin: 0 auto;"
          />
        </div>
      </.focus_wrap>
    </div>
    """
  end

  defp close_on_escape(id), do: %{"phx-keydown" => hide_lightbox(id), "phx-key" => "escape"}

  @doc """
  The JS that opens the lightbox `id` and moves focus to its first control,
  the Close button. Focus goes to the first control inside `<id>-content`,
  past the `focus_wrap` sentinel that keeps Tab inside the dialog.
  """
  @spec show_lightbox(String.t()) :: JS.t()
  def show_lightbox(id) when is_binary(id) do
    JS.show(to: "##{id}", display: "flex")
    |> JS.focus_first(to: "##{id}-content")
  end

  @doc """
  The JS that closes the lightbox `id` and returns focus to the thumbnail
  that opened it.
  """
  @spec hide_lightbox(String.t()) :: JS.t()
  def hide_lightbox(id) when is_binary(id) do
    JS.hide(to: "##{id}")
    |> JS.focus(to: "##{id}-open")
  end

  @doc "The DOM id of an attachment's lightbox, unique per host through `dom_prefix`."
  @spec lightbox_id(String.t(), %{id: term()}) :: String.t()
  def lightbox_id(dom_prefix, %{id: id}), do: "#{dom_prefix}-attachment-#{id}-lightbox"

  @doc """
  True when a stored attachment gets a thumbnail: its server-stored content
  type is png, jpeg, gif or webp. Stored types are already lower-cased, and
  the filename is never consulted.
  """
  @spec thumbnail?(term()) :: boolean()
  def thumbnail?(%{content_type: content_type}),
    do: AttachmentResponse.inline_image?(content_type)

  def thumbnail?(_attachment), do: false

  @doc """
  True when a staged upload entry gets a `live_img_preview/1` thumbnail: it
  is valid and its type is png, jpeg, gif or webp. The type is read the way
  the server stores it (`Kanban.Attachments.ContentType.normalize/2`:
  aliases such as `image/jpg`, parameters dropped, and the extension when
  the browser sent no type or `application/octet-stream`), so a file that
  will be stored as an image previews as one. The preview is drawn in the
  browser from the user's own file, so this only decides whether to try;
  what is stored is still checked on the server.
  """
  @spec staged_preview?(term()) :: boolean()
  def staged_preview?(%{valid?: true} = entry),
    do: entry |> staged_type() |> AttachmentResponse.inline_image?()

  def staged_preview?(_entry), do: false

  defp staged_type(%{client_type: client_type} = entry),
    do: ContentType.normalize(client_type, Map.get(entry, :client_name))

  # Each staged entry with the name it would be stored under, so the row, its
  # preview's alt text and its aria-labels never show the raw client name.
  defp named_entries(entries),
    do: Enum.map(entries, &{&1, AttachmentUploads.display_name(&1.client_name)})

  @doc """
  Lists the entries staged in `upload` (a `Phoenix.LiveView.UploadConfig`)
  with a progress bar, a cancel button that sends `cancel_event` with
  `phx-value-ref` to `target`, and every error LiveView reported, translated.
  """
  attr :upload, :any, required: true
  attr :target, :any, default: nil
  attr :cancel_event, :string, default: "cancel-upload"

  def upload_entries(assigns) do
    ~H"""
    <p
      :for={error <- upload_errors(@upload)}
      class="upload-error"
      style="margin: 6px 0 0; font-size: 12px; color: var(--st-blocked);"
    >
      {AttachmentUploads.error_message(error)}
    </p>

    <ul
      :if={@upload.entries != []}
      style="margin: 8px 0 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 6px;"
    >
      <li
        :for={{entry, name} <- named_entries(@upload.entries)}
        id={"upload-entry-#{entry.ref}"}
        style="display: flex; flex-direction: column; gap: 4px;"
      >
        <div style="display: flex; align-items: center; gap: 8px;">
          <.live_img_preview
            :if={staged_preview?(entry)}
            entry={entry}
            alt={name}
            width="40"
            height="40"
            style="flex-shrink: 0; width: 40px; height: 40px; object-fit: cover; border: 1px solid var(--line); border-radius: 6px;"
          />
          <.icon
            :if={!staged_preview?(entry)}
            name={icon_for(staged_type(entry))}
            class="w-5 h-5 shrink-0"
          />
          <span
            class="truncate"
            title={name}
            style="flex: 1; min-width: 0; font-size: 13px; color: var(--ink);"
          >
            {name}
          </span>
          <span style="font-size: 12px; color: var(--ink-2);">
            {AttachmentUploads.format_size(entry.client_size)}
          </span>
          <span
            id={"upload-entry-#{entry.ref}-progress"}
            aria-hidden="true"
            style="font-size: 12px; color: var(--ink-2); font-variant-numeric: tabular-nums;"
          >
            {entry.progress}%
          </span>
          <.button
            type="button"
            class="btn btn-ghost btn-xs"
            phx-click={@cancel_event}
            phx-value-ref={entry.ref}
            phx-target={@target}
            aria-label={gettext("Cancel upload of %{name}", name: name)}
            style="color: var(--ink-2);"
          >
            {gettext("Cancel")}
          </.button>
        </div>
        <progress
          value={entry.progress}
          max="100"
          aria-label={gettext("Upload progress for %{name}", name: name)}
          class="progress w-full"
          style="color: var(--stride-orange);"
        >
          {entry.progress}%
        </progress>
        <p
          :for={error <- upload_errors(@upload, entry)}
          class="upload-error"
          style="margin: 0; font-size: 12px; color: var(--st-blocked);"
        >
          {AttachmentUploads.error_message(error)}
        </p>
      </li>
    </ul>
    """
  end

  @doc "The hero icon for a content type."
  @spec icon_for(term()) :: String.t()
  def icon_for("image/" <> _subtype), do: "hero-photo"
  def icon_for("application/pdf"), do: "hero-document"
  def icon_for("text/" <> _subtype), do: "hero-document-text"
  def icon_for("application/json"), do: "hero-document-text"

  def icon_for(type)
      when type in ["application/zip", "application/gzip", "application/x-tar"],
      do: "hero-archive-box"

  def icon_for(_type), do: "hero-paper-clip"

  @doc ~s{The uploader's name, else their email, else "Unknown" once the account is gone.}
  @spec uploader_name(term()) :: String.t()
  def uploader_name(%User{name: name}) when is_binary(name) and name != "", do: name
  def uploader_name(%User{email: email}) when is_binary(email) and email != "", do: email
  def uploader_name(_uploader), do: gettext("Unknown")

  defp deletable?(nil, _attachment), do: false

  defp deletable?(can_delete, attachment) when is_function(can_delete, 1),
    do: can_delete.(attachment) == true

  defp to_utc(%NaiveDateTime{} = naive), do: DateTime.from_naive!(naive, "Etc/UTC")
  defp to_utc(%DateTime{} = datetime), do: datetime
  defp to_utc(_missing), do: nil
end
