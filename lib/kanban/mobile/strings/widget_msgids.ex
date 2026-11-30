defmodule Kanban.Mobile.Strings.WidgetMsgids do
  @moduledoc """
  Lists the `mobile` strings of the Home Screen widget (design section 6.13,
  W2815), for `Kanban.Mobile.Strings.Msgids`: the medium widget's header and
  the small widget's label under its count, which are count-neutral because
  the count stands apart from them; the counts by kind and how they join; a
  row's kind and "holds up" pair; the signed-out, not-yet-loaded and stale
  lines; and the widget gallery's description. The kind labels, "holds up"
  and the all-clear line are the Now screen's. Add a string here, then run
  `MIX_ENV=test mix gettext.extract --merge` and translate it in every locale.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @doc "The English text of the widget's own strings."
  @spec msgids() :: [String.t()]
  def msgids do
    [
      dpgettext_noop("mobile", "widget_waiting_title", "Waiting on you"),
      dpgettext_noop("mobile", "widget_waiting_label", "waiting on you"),
      dpngettext_noop("mobile", "widget_reviews", "%{count} review", "%{count} reviews"),
      dpngettext_noop("mobile", "widget_problems", "%{count} problem", "%{count} problems"),
      dpgettext_noop("mobile", "widget_counts", "%{reviews} · %{problems}"),
      dpgettext_noop("mobile", "widget_row", "%{kind} · %{holds_up}"),
      dpgettext_noop("mobile", "widget_signed_out", "Sign in to see what is waiting on you."),
      dpgettext_noop("mobile", "widget_open_app", "Open Stride to see what is waiting on you."),
      dpgettext_noop("mobile", "widget_updated", "Updated %{age} ago"),
      dpgettext_noop(
        "mobile",
        "widget_gallery_description",
        "See what is waiting on you, and open it."
      )
    ]
  end
end
