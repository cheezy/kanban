defmodule KanbanWeb.DelayedModalTest do
  @moduledoc """
  Covers the public `delayed_modal/1` component, including the
  `mobile_fullscreen` branch and every `max_width` mapping that
  `md_max_width/1` knows how to translate. Tailwind v4's
  `source(none)` scanner only picks up literal class strings, so
  these tests double as a guard against accidentally trimming a
  clause from `md_max_width/1`.
  """
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest

  alias KanbanWeb.DelayedModal

  describe "delayed_modal/1 — opening (D482)" do
    defp root(html) do
      [root] =
        html |> LazyHTML.from_fragment() |> LazyHTML.query("[phx-remove]") |> Enum.to_list()

      root
    end

    test "dom_id/2 keeps the id without an opening and suffixes it with one" do
      assert DelayedModal.dom_id("board-settings-modal", nil) == "board-settings-modal"
      assert DelayedModal.dom_id("board-settings-modal", 42) == "board-settings-modal-42"
    end

    test "an opening is added to every id the modal and its JS commands use" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "board-settings-modal",
          label: "Board settings",
          show: true,
          opening: 7,
          inner_block: simple_inner("Body")
        )

      for suffix <- ["", "-bg", "-container", "-content"] do
        assert html =~ ~s(id="board-settings-modal-7#{suffix}")
      end

      assert html =~ "#board-settings-modal-7-bg"
      refute html =~ ~s(id="board-settings-modal")
      refute html =~ ~s("#board-settings-modal")
    end

    test "each opening gives the modal root a different id" do
      ids =
        for opening <- [1, 2] do
          render_component(&DelayedModal.delayed_modal/1,
            id: "column-modal",
            label: "Edit column",
            show: true,
            opening: opening,
            inner_block: simple_inner("Body")
          )
          |> root()
          |> LazyHTML.attribute("id")
        end

      assert ids == [["column-modal-1"], ["column-modal-2"]]
    end

    test "keeps its cancel wiring, role and label with an opening" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "board-integrations-modal",
          label: "Integrations",
          show: true,
          opening: 3,
          inner_block: simple_inner("Body")
        )

      root = root(html)
      assert [cancel] = LazyHTML.attribute(root, "data-cancel")
      assert cancel =~ "#board-integrations-modal-3"
      assert [remove] = LazyHTML.attribute(root, "phx-remove")
      assert remove =~ "#board-integrations-modal-3"

      [dialog] =
        html |> LazyHTML.from_fragment() |> LazyHTML.query(~s([role="dialog"])) |> Enum.to_list()

      assert LazyHTML.attribute(dialog, "aria-label") == ["Integrations"]
      assert LazyHTML.attribute(dialog, "aria-modal") == ["true"]

      [close] =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s(button[aria-label="Close"]))
        |> Enum.to_list()

      assert [click] = LazyHTML.attribute(close, "phx-click")
      assert click =~ "#board-integrations-modal-3"
      assert click =~ "data-cancel"
    end
  end

  describe "delayed_modal/1 — iPad stacking (D498)" do
    test "the modal root carries data-delayed-modal, with or without an opening" do
      for {opening, id} <- [{nil, "stack-modal"}, {7, "stack-modal-7"}] do
        html =
          render_component(&DelayedModal.delayed_modal/1,
            id: "stack-modal",
            label: "Edit task",
            opening: opening,
            inner_block: simple_inner("Body")
          )

        [root] =
          html
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("[data-delayed-modal]")
          |> Enum.to_list()

        assert LazyHTML.attribute(root, "id") == [id]
        assert LazyHTML.attribute(root, "phx-remove") != []
      end
    end

    test "Layouts.app renders the :modals slot in the shell, outside the scrolling <main>" do
      assigns = %{}

      doc =
        ~H"""
        <KanbanWeb.Layouts.app flash={%{}}>
          <p id="page-body">Body</p>
          <:modals>
            <DelayedModal.delayed_modal id="slot-modal" label="Edit task" show>
              Content
            </DelayedModal.delayed_modal>
          </:modals>
        </KanbanWeb.Layouts.app>
        """
        |> rendered_to_string()
        |> LazyHTML.from_fragment()

      count = fn selector -> doc |> LazyHTML.query(selector) |> Enum.count() end

      assert count.("#app-shell main #page-body") == 1
      assert count.("#app-shell > #slot-modal[data-delayed-modal]") == 1
      assert count.("main [data-delayed-modal]") == 0
    end

    test "app.css no longer lifts <main> over the sidebar: the slot replaces that rule" do
      css = "../../../assets/css/app.css" |> Path.expand(__DIR__) |> File.read!()

      refute css =~ "main:has([data-delayed-modal])"
    end
  end

  describe "delayed_modal/1 — server_cancel" do
    # What the close button and Escape run.
    defp data_cancel(extra) do
      assigns =
        [
          id: "comment-modal",
          label: "Comment",
          show: true,
          on_cancel: Phoenix.LiveView.JS.push("request_close"),
          inner_block: simple_inner("Body")
        ] ++ extra

      [cancel] =
        (&DelayedModal.delayed_modal/1)
        |> render_component(assigns)
        |> root()
        |> LazyHTML.attribute("data-cancel")

      cancel
    end

    test "leaves the dialog for the server to remove" do
      assert [["push", %{"event" => "request_close"}]] =
               [server_cancel: true] |> data_cancel() |> Jason.decode!()
    end

    test "hides the dialog at once by default" do
      assert [["push", _], ["dispatch", _] | hidden] = [] |> data_cancel() |> Jason.decode!()
      assert "#comment-modal" in for(["hide", args] <- hidden, do: args["to"])
    end
  end

  # Closing runs data-cancel, then the server removes the dialog, which runs its
  # phx-remove. assets/js/return_modal_focus.test.mjs covers what the browser does.
  describe "delayed_modal/1 — return of the focus (D547)" do
    defp dialog(extra \\ [], body \\ "Body") do
      assigns =
        Keyword.merge(
          [
            id: "focus-modal",
            label: "Release task",
            show: true,
            close_on_click_away: true,
            on_cancel: Phoenix.LiveView.JS.push("cancel"),
            inner_block: simple_inner(body)
          ],
          extra
        )

      (&DelayedModal.delayed_modal/1) |> render_component(assigns) |> LazyHTML.from_fragment()
    end

    defp commands(html, selector, attribute) do
      [commands] = html |> LazyHTML.query(selector) |> LazyHTML.attribute(attribute)
      Jason.decode!(commands)
    end

    defp returns(commands) do
      Enum.count(commands, &match?(["pop_focus", _], &1)) +
        Enum.count(commands, &match?(["dispatch", %{"event" => "stride:return-focus"}], &1))
    end

    test "delayed modal: each way of closing returns focus once" do
      html = dialog()

      # Escape and the × run data-cancel, and so does the click-away hook.
      for {selector, attribute} <- [
            {"[data-modal-container]", "phx-window-keydown"},
            {"button[aria-label=Close]", "phx-click"}
          ] do
        assert [["exec", %{"attr" => "data-cancel", "to" => "#focus-modal"}]] =
                 commands(html, selector, attribute)
      end

      cancel = commands(html, "#focus-modal", "data-cancel")
      assert returns(cancel) == 0
      refute Enum.any?(cancel, &match?(["exec", _], &1))

      removed = commands(html, "#focus-modal", "phx-remove")
      assert Enum.count(removed, &match?(["pop_focus", _], &1)) == 1
      assert returns(removed) == 2
    end

    test "delayed modal: a dialog opened without a saved focus closes cleanly" do
      html = dialog(on_cancel: %Phoenix.LiveView.JS{})

      assert ["dispatch", %{"event" => "stride:save-focus", "to" => "#focus-modal"}] =
               html |> commands("#focus-modal", "phx-mounted") |> hd()

      assert html |> commands("#focus-modal", "data-cancel") |> returns() == 0

      assert ["dispatch", %{"event" => "stride:return-focus", "to" => "#focus-modal"}] =
               html |> commands("#focus-modal", "phx-remove") |> List.last()
    end

    test "delayed modal: a nested dialog returns focus to the first one" do
      [first, second] = for opening <- [1, 2], do: dialog(opening: opening)

      # Each one saves and returns its own, by its own id.
      for {html, id} <- [{first, "#focus-modal-1"}, {second, "#focus-modal-2"}],
          attribute <- ["phx-mounted", "phx-remove"] do
        targets =
          for ["dispatch", %{"event" => event, "to" => to}] <- commands(html, id, attribute),
              event != "stride:release-focus",
              do: to

        assert targets == [id]
      end
    end
  end

  describe "delayed_modal/1 — close on click away" do
    test "is off by default, so a click outside a form never closes it" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "demo-modal",
          label: "Demo dialog",
          inner_block: simple_inner("Hello")
        )

      refute html =~ "phx-hook"
    end

    test "close_on_click_away attaches the click-away hook beside the cancel commands" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "demo-modal",
          label: "Demo dialog",
          close_on_click_away: true,
          on_cancel: Phoenix.LiveView.JS.push("close_demo"),
          inner_block: simple_inner("Hello")
        )

      assert html =~ ~s(phx-hook="DelayedModalClickAway")
      # The hook reads data-cancel from its own element, so both sit on the root.
      assert html =~ ~r/<div[^>]*id="demo-modal"[^>]*data-cancel="[^"]*close_demo[^>]*phx-hook=/s
    end

    test "the hook runs data-cancel from its own element and ignores scrollbar presses" do
      js = File.read!("assets/js/hooks/delayed_modal_click_away.js")

      assert js =~ "this.el.getAttribute('data-cancel')"
      refute js =~ "querySelector('[data-cancel]')"
      assert js =~ "onScrollbar(event)"
    end
  end

  describe "delayed_modal/1 — base render" do
    test "renders with default max_width when not mobile_fullscreen" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "demo-modal",
          label: "Demo dialog",
          inner_block: simple_inner("Hello")
        )

      assert html =~ ~s(id="demo-modal")
      assert html =~ ~s(id="demo-modal-bg")
      assert html =~ ~s(id="demo-modal-container")
      assert html =~ ~s(id="demo-modal-content")
      assert html =~ "max-w-3xl"
      # default branch must NOT emit any md:max-w-* variant
      refute html =~ "md:max-w-3xl"
      # default outer padding from non-mobile_fullscreen branch
      assert html =~ "p-4 sm:p-6"
      # close button + dialog wrapper
      assert html =~ ~s(role="dialog")
      assert html =~ ~s(aria-label="Close")
      assert html =~ "Hello"
    end

    # The X is the close control's only visible part, so it must clear 3:1.
    # At opacity-20 it was close to invisible in the light theme, and an
    # opacity is invisible to mix dark_mode.contrast (D214).
    test "draws its close control in a gated ink token, not a faded opacity" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "close-modal",
          label: "Task",
          inner_block: simple_inner("Body")
        )

      [class] =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s(#close-modal button[aria-label="Close"]))
        |> LazyHTML.attribute("class")

      assert class =~ "text-[var(--ink-3)]"
      assert class =~ "hover:text-[var(--ink)]"
      refute class =~ "opacity-"
    end

    test "delayed modal: the close button's name follows the language" do
      for {locale, name} <- [{"en", "Close"}, {"fr", "Fermer"}, {"ja", "閉じる"}] do
        html =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            render_component(&DelayedModal.delayed_modal/1,
              id: "close-modal",
              label: "Task",
              inner_block: simple_inner("Body")
            )
          end)

        assert html
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("#close-modal button")
               |> LazyHTML.attribute("aria-label") == [name]
      end
    end

    test "names the dialog with its label and points at no missing elements" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "named-modal",
          label: "Edit task",
          inner_block: simple_inner("Body")
        )

      [dialog] =
        html |> LazyHTML.from_fragment() |> LazyHTML.query(~s([role="dialog"])) |> Enum.to_list()

      assert LazyHTML.attribute(dialog, "aria-label") == ["Edit task"]
      assert LazyHTML.attribute(dialog, "aria-labelledby") == []
      assert LazyHTML.attribute(dialog, "aria-describedby") == []
    end

    test "renders with show: true (phx-mounted shows the modal)" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "shown-modal",
          label: "Demo dialog",
          show: true,
          inner_block: simple_inner("Body")
        )

      # phx-mounted attribute is only present when show: true
      assert html =~ "phx-mounted"
      assert html =~ "Body"
    end

    test "delegated JS helpers emit the same modal command content as before (W1079)" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "delegated-modal",
          label: "Demo dialog",
          show: true,
          inner_block: simple_inner("Body")
        )

      # The phx-mounted/phx-remove commands now come from
      # CoreComponents.show_modal/hide_modal; the encoded JS must keep the
      # original targets, transitions, and focus behavior.
      assert html =~ "#delegated-modal-bg"
      assert html =~ "#delegated-modal-container"
      assert html =~ "duration-300"
      assert html =~ "duration-200"
      assert html =~ "focus_first"
      assert html =~ "pop_focus"
      assert html =~ "stride:release-focus"

      # D482: the scroll lock is set on this modal's own root when it opens.
      [mounted] = html |> root() |> LazyHTML.attribute("phx-mounted")
      ops = Jason.decode!(mounted)

      assert ["set_attr", %{"to" => "#delegated-modal", "attr" => ["data-scroll-lock", ""]}] in ops

      refute Enum.any?(ops, fn [_kind, args] -> args["to"] == "body" end)
    end

    test "renders with a custom non-default max_width that md_max_width passes through" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "unknown-width-modal",
          label: "Demo dialog",
          max_width: "max-w-prose",
          inner_block: simple_inner("X")
        )

      # Non-fullscreen branch uses max_width as-is
      assert html =~ "max-w-prose"
    end

    test "applies custom padding when provided" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "padded-modal",
          label: "Demo dialog",
          padding: "p-2",
          inner_block: simple_inner("X")
        )

      # Custom padding appears on the inner container
      assert html =~ "p-2"
    end
  end

  describe "delayed_modal/1 — mobile_fullscreen branch" do
    test "renders mobile_fullscreen markers and switches to min-h-screen" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "mf-modal",
          label: "Demo dialog",
          mobile_fullscreen: true,
          inner_block: simple_inner("Body")
        )

      # mobile_fullscreen wrapper switches outer padding and corner
      # rounding so the container fills the viewport on small screens.
      assert html =~ "rounded-none"
      assert html =~ "md:rounded-2xl"
      assert html =~ "min-h-screen"
      assert html =~ "md:min-h-0"
      assert html =~ "p-0 md:p-6"
    end

    # Every clause in `md_max_width/1` must be exercised so the literal
    # `md:max-w-*` class strings remain in source for Tailwind v4's
    # static scanner. The catch-all is covered above by `max-w-prose`.
    for size <-
          ~w(max-w-sm max-w-md max-w-lg max-w-xl max-w-2xl max-w-3xl max-w-4xl max-w-5xl max-w-6xl max-w-7xl) do
      test "mobile_fullscreen emits md:-prefixed variant for #{size}" do
        size = unquote(size)
        md_variant = "md:" <> size

        html =
          render_component(&DelayedModal.delayed_modal/1,
            id: "mf-#{size}",
            label: "Demo dialog",
            max_width: size,
            mobile_fullscreen: true,
            inner_block: simple_inner("X")
          )

        assert html =~ md_variant,
               "expected #{md_variant} in rendered output for max_width=#{size}"
      end
    end

    test "mobile_fullscreen with an unmapped max_width passes the value through unchanged" do
      html =
        render_component(&DelayedModal.delayed_modal/1,
          id: "mf-unknown",
          label: "Demo dialog",
          max_width: "max-w-prose",
          mobile_fullscreen: true,
          inner_block: simple_inner("X")
        )

      # The catch-all clause returns the raw value; no md: prefix added.
      assert html =~ "max-w-prose"
      refute html =~ "md:max-w-prose"
    end
  end

  defp simple_inner(text) do
    [
      %{
        __slot__: :inner_block,
        inner_block: fn _assigns, _ -> text end
      }
    ]
  end
end
