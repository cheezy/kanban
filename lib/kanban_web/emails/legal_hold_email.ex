defmodule KanbanWeb.Emails.LegalHoldEmail do
  @moduledoc """
  Builds the retention and legal hold security emails every org-admin
  receives (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §5.3, §12.3), sent
  by `Kanban.Notifications.LegalHoldEmailWorker`.

  The legal hold kinds name the hold's matter and what it covers, read when
  the email is sent: a hold placed (who placed it), a release requested (who
  asked, their note and the release date, and that any org-admin can cancel
  it until then), a release cancelled (who cancelled it) and a release that
  took effect (sent by Stride from the nightly run). The three release kinds
  also name their release request, and every kind links to the hold's page.

  The retention kinds are the archived task retention changes: a shorter period
  scheduled (who, the period in force and the new one, the date from which
  the next nightly run applies it, and about how many archived tasks it
  would delete then, said to be an estimate), a waiting change replaced, a
  waiting change cancelled, and a waiting change that took effect (sent by
  Stride from the nightly run, with the period now in force and about how
  many archived tasks that run deletes).

  Dates are shown in UTC through `KanbanWeb.LocalTime.format/3`, since the
  nightly run works in UTC. These are security emails sent to every
  org-admin, so they carry no unsubscribe link. Every value interpolated into
  the HTML body is HTML-escaped. The email renders in the calling process's
  Gettext locale, which the worker sets to the recipient's.
  """

  use Gettext, backend: KanbanWeb.Gettext
  use KanbanWeb, :verified_routes

  import Swoosh.Email
  import KanbanWeb.Emails.EmailHelpers, only: [escape: 1]

  alias Kanban.Accounts.User
  alias KanbanWeb.Emails.EmailHelpers
  alias KanbanWeb.LocalTime

  # dark-mode-ignore: email HTML cannot use the app's CSS variables
  @rule_style "border:none;border-top:1px solid #d4d4d8;margin:24px 0 12px"
  @paragraph_style "margin:0 0 12px"
  @table_style "border-collapse:collapse;margin:0 0 16px"
  @label_style "padding:4px 16px 4px 0;vertical-align:top;font-weight:600"
  @value_style "padding:4px 0;vertical-align:top"
  @footer_style "font-size:12px;margin:0;opacity:0.75"

  @typedoc "Who acted: a user's email, Stride, or an account that no longer exists."
  @type actor :: {:user, String.t()} | :stride | :deleted_account

  @typedoc "A retention period as the worker parses it."
  @type period :: :site | :forever | {:days, pos_integer()}

  @typedoc "The alert the worker parses from a job's args."
  @type alert :: %{
          required(:kind) => atom(),
          required(:ref) => String.t(),
          required(:actor) => actor(),
          optional(:from_period) => period() | nil,
          optional(:to_period) => period() | nil,
          optional(:replaced_period) => period() | nil,
          optional(:effective_at) => DateTime.t() | nil,
          optional(:estimated_count) => non_neg_integer() | nil,
          optional(:hold_id) => pos_integer() | nil,
          optional(:release_request_id) => pos_integer() | nil,
          optional(:matter_name) => String.t(),
          optional(:scope_type) => :organization | :workspace | :board,
          optional(:scope_name) => String.t() | nil,
          optional(:request) => map() | nil
        }

  @doc "Builds the email for `alert` to `user`."
  @spec build(User.t(), alert()) :: Swoosh.Email.t()
  def build(%User{} = user, %{kind: _kind, ref: ref} = alert) do
    content = content(alert)

    new()
    |> to(user.email)
    |> from(EmailHelpers.from())
    |> subject("[Stride] " <> content.heading)
    |> html_body(render_html(content))
    |> text_body(render_text(content))
    |> header("Message-ID", "<legal-hold-#{safe_ref(ref)}-#{user.id}@stridelikeaboss.com>")
  end

  defp content(alert) do
    actor = actor_label(alert.actor)

    %{
      heading: heading(alert.kind),
      paragraphs: [lead(alert, actor) | schedule_paragraphs(alert)],
      details: details(alert),
      link: link(alert),
      notice:
        gettext(
          "You are receiving this security notice because you are an org-admin of this Organization. Every org-admin receives it, whatever their notification settings."
        )
    }
  end

  @hold_kinds [:hold_placed, :release_requested, :release_cancelled, :release_applied]

  defp link(%{kind: kind, hold_id: hold_id}) when kind in @hold_kinds,
    do: {gettext("Open the legal hold"), localized(url(~p"/org/legal-holds/#{hold_id}"))}

  defp link(_alert),
    do: {gettext("Open security settings"), localized(url(~p"/org/security"))}

  defp heading(:hold_placed), do: gettext("A legal hold was placed")
  defp heading(:release_requested), do: gettext("A legal hold's release was requested")
  defp heading(:release_cancelled), do: gettext("A legal hold's release was cancelled")
  defp heading(:release_applied), do: gettext("A legal hold was released")

  defp heading(:retention_change_scheduled),
    do: gettext("Archived tasks will be kept for a shorter time")

  defp heading(:retention_change_replaced),
    do: gettext("The waiting change to how long archived tasks are kept was replaced")

  defp heading(:retention_change_cancelled),
    do: gettext("The waiting change to how long archived tasks are kept was cancelled")

  defp heading(:retention_change_applied),
    do: gettext("The waiting change to how long archived tasks are kept took effect")

  defp lead(%{kind: :hold_placed}, actor),
    do:
      gettext(
        "%{actor} placed a legal hold. While it is active, nothing on the boards it covers can be deleted, by a person or by retention.",
        actor: actor
      )

  defp lead(%{kind: :release_requested}, actor),
    do:
      gettext(
        "%{actor} asked to release a legal hold. It is released on the date below unless an org-admin cancels the request first.",
        actor: actor
      )

  defp lead(%{kind: :release_cancelled}, actor),
    do:
      gettext(
        "%{actor} cancelled the request to release a legal hold, so the hold stays in place.",
        actor: actor
      )

  defp lead(%{kind: :release_applied}, actor),
    do:
      gettext(
        "%{actor} released a legal hold: the 7 days of its release request are up, so what it covered follows the retention rules again.",
        actor: actor
      )

  defp lead(%{kind: :retention_change_scheduled}, actor),
    do:
      gettext("%{actor} shortened how long this Organization keeps archived tasks.", actor: actor)

  defp lead(%{kind: :retention_change_replaced, effective_at: nil}, actor),
    do:
      gettext(
        "%{actor} replaced the waiting change with a period no shorter than the one in force, so the new period applies at once and nothing waits now.",
        actor: actor
      )

  defp lead(%{kind: :retention_change_replaced}, actor),
    do:
      gettext(
        "%{actor} replaced the waiting change with another shorter period, and the 7-day wait started again.",
        actor: actor
      )

  defp lead(%{kind: :retention_change_cancelled}, actor),
    do:
      gettext(
        "%{actor} cancelled the waiting change, so the period in force stays as it is.",
        actor: actor
      )

  defp lead(%{kind: :retention_change_applied}, actor),
    do:
      gettext(
        "%{actor} applied the waiting change: its 7 days are up, so this Organization now keeps archived tasks for the new period.",
        actor: actor
      )

  # What the run that applied the change deletes under the new period.
  defp schedule_paragraphs(%{kind: :retention_change_applied, estimated_count: count})
       when is_integer(count) do
    [
      ngettext(
        "Tonight's run deletes about %{count} archived task under the period now in force.",
        "Tonight's run deletes about %{count} archived tasks under the period now in force.",
        count
      )
    ]
  end

  defp schedule_paragraphs(%{kind: :release_requested}),
    do: [gettext("Until then, any org-admin can cancel the release on the legal hold's page.")]

  defp schedule_paragraphs(%{kind: kind}) when kind in @hold_kinds, do: []

  # The date, the estimate and how to stop it, for a change that waits.
  defp schedule_paragraphs(%{effective_at: %DateTime{}, estimated_count: count})
       when is_integer(count) do
    [
      ngettext(
        "The first nightly run after that date applies it, and would then delete about %{count} archived task.",
        "The first nightly run after that date applies it, and would then delete about %{count} archived tasks.",
        count
      ),
      gettext(
        "This count is an estimate: tasks archived before that date, and legal holds released before it, can add to it."
      ),
      gettext("Until then, any org-admin can cancel the change on the security page.")
    ]
  end

  defp schedule_paragraphs(_alert), do: []

  defp details(%{kind: :hold_placed} = alert), do: hold_rows(alert)

  defp details(%{kind: :release_requested, request: request} = alert) do
    hold_rows(alert) ++
      [
        request_row(alert),
        {gettext("Note"), request.note},
        {gettext("Release date"), utc(request.effective_at)}
      ]
  end

  defp details(%{kind: kind} = alert) when kind in @hold_kinds,
    do: hold_rows(alert) ++ [request_row(alert)]

  defp details(%{kind: :retention_change_cancelled} = alert) do
    [
      {gettext("Period in force"), period_label(alert.from_period)},
      {gettext("Cancelled change"), period_label(alert.to_period)}
    ]
  end

  defp details(%{kind: :retention_change_applied} = alert) do
    [
      {gettext("Period in force before"), period_label(alert.from_period)},
      {gettext("Period now in force"), period_label(alert.to_period)}
    ]
  end

  defp details(%{kind: :retention_change_replaced} = alert) do
    [
      {gettext("Period in force before"), period_label(alert.from_period)},
      {gettext("Replaced change"), period_label(alert.replaced_period)},
      {gettext("New period"), period_label(alert.to_period)}
    ] ++ date_row(alert)
  end

  defp details(alert) do
    [
      {gettext("Period in force"), period_label(alert.from_period)},
      {gettext("New period"), period_label(alert.to_period)}
    ] ++ date_row(alert)
  end

  defp date_row(%{effective_at: %DateTime{} = at}),
    do: [{gettext("Applies after"), utc(at)}]

  defp date_row(_alert), do: []

  defp utc(at), do: gettext("%{date} UTC", date: LocalTime.format(at, :datetime, "Etc/UTC"))

  defp hold_rows(alert) do
    [
      {gettext("Matter"), alert.matter_name},
      {gettext("Covers"), scope_label(alert.scope_type, alert.scope_name)}
    ]
  end

  defp request_row(%{release_request_id: id}),
    do: {gettext("Release request"), gettext("Request #%{id}", id: id)}

  defp scope_label(:organization, name),
    do: gettext("The Organization %{name}", name: name || gettext("(no longer here)"))

  defp scope_label(:workspace, name),
    do: gettext("The workspace %{name}", name: name || gettext("(no longer here)"))

  defp scope_label(:board, name),
    do: gettext("The board %{name}", name: name || gettext("(no longer here)"))

  defp period_label(:site), do: gettext("Follow the site setting")
  defp period_label(:forever), do: gettext("Forever")

  defp period_label({:days, days}),
    do: ngettext("%{count} day", "%{count} days", days)

  defp actor_label({:user, email}) when is_binary(email), do: email
  defp actor_label(:stride), do: "Stride"
  defp actor_label(_deleted), do: gettext("A deleted account")

  defp localized(url) do
    case Gettext.get_locale(KanbanWeb.Gettext) do
      "en" -> url
      locale -> url <> "?" <> URI.encode_query(locale: locale)
    end
  end

  # --- rendering --------------------------------------------------------------

  defp render_html(content) do
    {label, url} = content.link

    """
    <!DOCTYPE html>
    <html>
    <head><meta charset="utf-8"><meta name="color-scheme" content="light dark"></head>
    <body style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;line-height:1.5;max-width:600px;margin:0 auto;padding:24px">
    <h1 style="font-size:20px;margin:0 0 16px">#{escape(content.heading)}</h1>
    #{html_paragraph(hd(content.paragraphs))}
    #{html_details(content.details)}
    #{Enum.map_join(tl(content.paragraphs), "\n", &html_paragraph/1)}
    <p style="margin:24px 0"><a href="#{escape(url)}" style="#{EmailHelpers.button_style()}">#{escape(label)}</a></p>
    <hr style="#{@rule_style}">
    <p style="#{@footer_style}">#{escape(content.notice)}</p>
    </body>
    </html>
    """
  end

  defp html_paragraph(text), do: ~s(<p style="#{@paragraph_style}">#{escape(text)}</p>)

  defp html_details(details) do
    rows =
      Enum.map_join(details, "\n", fn {label, value} ->
        ~s(<tr><td style="#{@label_style}">#{escape(label)}</td><td style="#{@value_style}">#{escape(value)}</td></tr>)
      end)

    ~s(<table role="presentation" style="#{@table_style}">\n#{rows}\n</table>)
  end

  defp render_text(content) do
    [lead | rest] = content.paragraphs
    {label, url} = content.link
    details = Enum.map_join(content.details, "\n", fn {l, value} -> "#{l}: #{value}" end)

    Enum.join(
      [content.heading, lead, details | rest] ++ ["#{label}: #{url}", "--\n" <> content.notice],
      "\n\n"
    )
  end

  defp safe_ref(ref), do: String.replace(ref, ~r/[^A-Za-z0-9-]/, "")
end
