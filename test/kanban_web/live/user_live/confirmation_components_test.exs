defmodule KanbanWeb.UserLive.ConfirmationComponentsTest do
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.UserLive.ConfirmationComponents

  defp render_step(first?) do
    assigns = %{first: first?}

    rendered_to_string(~H"""
    <ConfirmationComponents.onboarding_step first={@first} number="3" title="A step">
      Body text
    </ConfirmationComponents.onboarding_step>
    """)
  end

  describe "onboarding_step/1" do
    test "renders the number, title and body in a <p>" do
      html = render_step(false)

      assert html =~ ~r{>\s*3\s*</span>}
      assert html =~ "A step"
      assert html =~ ~r{<p[^>]*>\s*Body text\s*</p>}
    end

    test "lets the body shrink and wrap so long labels fit a phone-width screen" do
      html = render_step(false)

      assert html =~ "min-width: 0"
      assert html =~ "text-wrap: pretty"
      assert ConfirmationComponents.code_style() =~ "word-break: break-word"
      assert ConfirmationComponents.code_style() =~ "min-width: 0"
    end

    test "draws a divider above every step except the first" do
      assert render_step(false) =~ "border-top: 1px solid var(--line)"
      refute render_step(true) =~ "border-top"
    end
  end

  describe "guide_link/1" do
    test "opens in a new tab with noopener noreferrer and marks the arrow decorative" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <ConfirmationComponents.guide_link href="/resources/x">A guide</ConfirmationComponents.guide_link>
        """)

      assert html =~ ~s(href="/resources/x")
      assert html =~ ~s(target="_blank")
      assert html =~ ~s(rel="noopener noreferrer")
      assert html =~ "A guide"
      assert html =~ ~s(<span aria-hidden="true")
    end
  end

  describe "code_style/0 and tab_style/1" do
    test "use theme tokens only" do
      for style <- [
            ConfirmationComponents.code_style(),
            ConfirmationComponents.tab_style(true),
            ConfirmationComponents.tab_style(false)
          ] do
        refute style =~ ~r/#[0-9a-fA-F]{3,6}\b|rgb\(|oklch\(/
        assert style =~ "var(--"
      end
    end

    test "a selected tab inverts to the ink/surface pair" do
      assert ConfirmationComponents.tab_style(true) =~
               "background: var(--ink); color: var(--surface)"

      assert ConfirmationComponents.tab_style(false) =~ "background: var(--surface-2)"
    end
  end

  describe "copy_button/1" do
    defp render_copy_button do
      assigns = %{}

      rendered_to_string(~H"""
      <ConfirmationComponents.copy_button id="c1" target="cmd-1" />
      """)
    end

    test "dispatches stride:copy at the target with its own status ids" do
      html = render_copy_button()
      doc = LazyHTML.from_fragment(html)

      [click] = doc |> LazyHTML.query("button#c1") |> LazyHTML.attribute("phx-click")
      assert click =~ "stride:copy"
      assert click =~ ~s("to":"#cmd-1")
      assert click =~ ~s("copied":"c1-copied")
      assert click =~ ~s("failed":"c1-failed")
      assert doc |> LazyHTML.query("button#c1") |> LazyHTML.text() =~ "Copy"
    end

    test "renders hidden role=status Copied and failure messages" do
      doc = LazyHTML.from_fragment(render_copy_button())

      copied = LazyHTML.query(doc, ~s(span#c1-copied[role="status"]))
      failed = LazyHTML.query(doc, ~s(span#c1-failed[role="status"]))

      assert LazyHTML.text(copied) =~ "Copied!"
      assert LazyHTML.text(failed) =~ "Couldn't copy it. Select the text and copy it yourself."
      assert [copied_style] = LazyHTML.attribute(copied, "style")
      assert [failed_style] = LazyHTML.attribute(failed, "style")
      assert copied_style =~ "display: none"
      assert failed_style =~ "display: none"
      assert failed_style =~ "var(--st-blocked)"
    end

    test "uses no inline handler and carries no copied value in an attribute" do
      html = render_copy_button()

      refute html =~ "onclick"
      refute html =~ "execCommand"
      refute html =~ "data-token-value"
    end
  end
end
