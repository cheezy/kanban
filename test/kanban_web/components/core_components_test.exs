defmodule KanbanWeb.CoreComponentsTest do
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.CoreComponents

  describe "flash/1" do
    test "info flash uses the muted Stride status tokens, not the bright daisyUI alert" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.flash kind={:info}>Saved</CoreComponents.flash>
        """)

      assert html =~ "Saved"
      # Dedicated flash surface + blue accent + ink text — flips with the theme (D104).
      assert html =~ "background: var(--flash-info-bg)"
      assert html =~ "color: var(--st-ready)"
      assert html =~ "color: var(--ink)"
      # No bright solid daisyUI alert (the thing that looked garish in dark).
      refute html =~ "alert-info"
    end

    test "error flash uses the muted red Stride status tokens, not the bright daisyUI alert" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.flash kind={:error}>Nope</CoreComponents.flash>
        """)

      assert html =~ "Nope"
      assert html =~ "background: var(--flash-error-bg)"
      assert html =~ "color: var(--st-blocked)"
      refute html =~ "alert-error"
    end

    test "breaks a long unbroken word in the message, such as a file name, inside the card" do
      assigns = %{name: String.duplicate("a", 255) <> ".txt"}

      html =
        rendered_to_string(~H"""
        <CoreComponents.flash kind={:error}>Could not upload {@name}: too big</CoreComponents.flash>
        """)

      [paragraph] =
        html |> LazyHTML.from_fragment() |> LazyHTML.query("[role=alert] p") |> Enum.to_list()

      assert paragraph |> LazyHTML.attribute("class") == ["break-words"]
      assert LazyHTML.text(paragraph) =~ String.duplicate("a", 255)
    end

    test "renders an optional title above the message" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.flash kind={:error} title="Heads up">Something broke</CoreComponents.flash>
        """)

      assert html =~ "Heads up"
      assert html =~ "Something broke"
    end

    test "an info flash hides itself" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.flash kind={:info}>Saved</CoreComponents.flash>
        """)

      assert html =~ ~s(phx-hook="AutoDismissFlash")
    end

    test "an error flash stays until the user dismisses it" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.flash kind={:error}>Nope</CoreComponents.flash>
        """)

      refute html =~ "AutoDismissFlash"
      # Dismissing by click still works.
      assert html =~ "lv:clear-flash"
    end

    # The X is the close control's only visible part, so it must clear 3:1.
    # At opacity-40 it measured 2.50:1 in the light theme; an opacity is
    # invisible to mix dark_mode.contrast (D214), so it takes a gated token.
    test "draws its close control in a gated ink token, not a faded opacity" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.flash kind={:error}>Nope</CoreComponents.flash>
        """)

      assert_close_control_uses_ink(html, ~s(button[aria-label="close"]))
    end
  end

  describe "modal/1" do
    test "draws its close control in a gated ink token, not a faded opacity" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.modal id="m" label="Confirm">Body</CoreComponents.modal>
        """)

      assert_close_control_uses_ink(html, ~s(#m button[aria-label="close"]))
    end
  end

  describe "input/1 for a password" do
    defp password_button_name(locale) do
      assigns = %{}

      Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
        ~H"""
        <CoreComponents.input type="password" id="pw" name="pw" value="" label="Password" />
        """
        |> rendered_to_string()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("button[data-toggle-password]")
        |> LazyHTML.attribute("aria-label")
      end)
    end

    test "password button: its name follows the language" do
      assert password_button_name("en") == ["Toggle password visibility"]
      assert password_button_name("fr") == ["Afficher ou masquer le mot de passe"]
    end

    test "both names have a translation in every web locale" do
      for name <- ["Close", "Toggle password visibility"],
          locale <- ~w(de es fr ja pt zh) do
        translated =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            Gettext.gettext(KanbanWeb.Gettext, name)
          end)

        refute translated == name, "#{name} is not translated in #{locale}"
      end
    end
  end

  defp assert_close_control_uses_ink(html, selector) do
    doc = LazyHTML.from_fragment(html)
    [class] = doc |> LazyHTML.query(selector) |> LazyHTML.attribute("class")
    assert class =~ "text-[var(--ink-3)]"
    assert class =~ "hover:text-[var(--ink)]"
    refute class =~ "opacity-"

    [icon_class] =
      doc
      |> LazyHTML.query(selector <> " .hero-x-mark, " <> selector <> " .hero-x-mark-solid")
      |> LazyHTML.attribute("class")

    refute icon_class =~ "opacity-"
  end

  describe "flash/1 auto_dismiss" do
    test "an info flash auto-dismisses by default" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.flash kind={:info}>Saved</CoreComponents.flash>
        """)

      assert html =~ ~s(phx-hook="AutoDismissFlash")
    end

    test "auto_dismiss={false} keeps an info flash up" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.flash kind={:info} auto_dismiss={false}>Waiting</CoreComponents.flash>
        """)

      assert html =~ "Waiting"
      assert html =~ "background: var(--flash-info-bg)"
      refute html =~ "phx-hook"
    end
  end

  describe "auto_dismiss_hook/1" do
    test "names the hook only for info" do
      assert CoreComponents.auto_dismiss_hook(:info) == "AutoDismissFlash"
      assert CoreComponents.auto_dismiss_hook(:error) == nil
      assert CoreComponents.auto_dismiss_hook(nil) == nil
    end
  end

  describe "show_modal/2 and hide_modal/2 (W1079 — promoted to public)" do
    test "show_modal builds the reveal command chain with the original timings" do
      ops = CoreComponents.show_modal("my-modal").ops
      encoded = Jason.encode!(ops)

      assert encoded =~ "#my-modal-bg"
      assert encoded =~ "#my-modal-container"
      assert encoded =~ ~s("time":300)
      assert encoded =~ "duration-300"
      assert encoded =~ "focus_first"
      assert encoded =~ "#my-modal-content"
    end

    test "hide_modal builds the dismiss command chain with the original timings" do
      ops = CoreComponents.hide_modal("my-modal").ops
      encoded = Jason.encode!(ops)

      assert encoded =~ "#my-modal-bg"
      assert encoded =~ "#my-modal-container"
      assert encoded =~ ~s("time":200)
      assert encoded =~ "duration-200"
      assert encoded =~ "pop_focus"
    end

    # D482: the scroll lock is an attribute on the modal itself, never a class
    # on <body>, so a closing modal cannot unlock the page under a modal that
    # has just opened.
    test "show_modal locks scrolling with an attribute on the modal, not on body" do
      ops = CoreComponents.show_modal("my-modal").ops

      assert ["set_attr", %{to: "#my-modal", attr: ["data-scroll-lock", ""]}] in ops
      refute Enum.any?(ops, fn [_kind, args] -> args[:to] == "body" end)
    end

    test "hide_modal releases only its own modal's scroll lock" do
      ops = CoreComponents.hide_modal("my-modal").ops

      assert ["remove_attr", %{to: "#my-modal", attr: "data-scroll-lock"}] in ops
      refute Enum.any?(ops, fn [_kind, args] -> args[:to] == "body" end)
    end

    test "hide_modal releases focus inside the modal before hiding anything" do
      [first | rest] = CoreComponents.hide_modal("my-modal").ops

      assert first == ["dispatch", %{event: "stride:release-focus", to: "#my-modal"}]
      refute Enum.any?(rest, &match?(["dispatch", %{event: "stride:release-focus"}], &1))
    end

    test "show_modal saves the focus before it moves it into the modal" do
      ops = CoreComponents.show_modal("my-modal").ops

      assert hd(ops) == ["dispatch", %{event: "stride:save-focus", to: "#my-modal"}]
      assert ["focus_first", _] = List.last(ops)
    end

    test "hide_modal ends with the return of the focus, the pushed one first" do
      assert [["pop_focus", _], ["dispatch", returned]] =
               "my-modal" |> CoreComponents.hide_modal() |> Map.get(:ops) |> Enum.take(-2)

      assert returned == %{event: "stride:return-focus", to: "#my-modal"}
    end

    test "modal/1 leaves the return of the focus to its removal" do
      assigns = %{cancel: Phoenix.LiveView.JS.push("cancel")}

      html =
        ~H"""
        <CoreComponents.modal id="my-modal" label="Confirm" show on_cancel={@cancel}>
          Body
        </CoreComponents.modal>
        """
        |> rendered_to_string()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#my-modal")

      [cancel] = LazyHTML.attribute(html, "data-cancel")
      assert Jason.decode!(cancel) == concealed(assigns.cancel)

      [removed] = LazyHTML.attribute(html, "phx-remove")
      assert removed |> Jason.decode!() |> Enum.count(&match?(["pop_focus", _], &1)) == 1
    end

    defp concealed(js),
      do:
        js
        |> CoreComponents.conceal_modal("my-modal")
        |> Map.get(:ops)
        |> Jason.encode!()
        |> Jason.decode!()

    test "conceal_modal is hide_modal without the return of the focus" do
      concealed = CoreComponents.conceal_modal("my-modal").ops

      assert concealed ==
               "my-modal" |> CoreComponents.hide_modal() |> Map.get(:ops) |> Enum.drop(-2)

      refute Enum.any?(concealed, &match?(["pop_focus", _], &1))
    end

    test "hide_modal keeps a caller's commands ahead of the focus release" do
      [first, second | _] =
        Phoenix.LiveView.JS.push("closed")
        |> CoreComponents.hide_modal("my-modal")
        |> Map.get(:ops)

      assert match?(["push", _], first)
      assert second == ["dispatch", %{event: "stride:release-focus", to: "#my-modal"}]
    end
  end

  describe "header/1" do
    test "lets the actions wrap below the title and colors the subtitle with a token" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.header>
          Title
          <:subtitle>Sub</:subtitle>
          <:actions><button>Go</button></:actions>
        </CoreComponents.header>
        """)

      assert html =~ "flex flex-wrap items-center justify-between"
      assert html =~ ~s(<div class="flex flex-wrap gap-2">)
      assert html =~ "color: var(--ink-2);"
      refute html =~ "opacity-70"
      refute html =~ "flex-none"
    end
  end

  describe "error/1" do
    test "uses the AA-checked error ink, not the error fill colour" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.error>can't be blank</CoreComponents.error>
        """)

      assert html =~ "can't be blank"
      assert html =~ "text-[var(--color-error-ink)]"
      refute html =~ ~r/\btext-error\b/
    end
  end
end
