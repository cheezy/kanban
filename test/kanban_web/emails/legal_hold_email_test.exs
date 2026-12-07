defmodule KanbanWeb.Emails.LegalHoldEmailTest do
  use ExUnit.Case, async: true

  alias Kanban.Accounts.User
  alias KanbanWeb.Emails.LegalHoldEmail
  alias KanbanWeb.LocalTime

  @effective_at ~U[2026-12-14 23:59:30Z]

  defp user, do: %User{id: 7, email: "recipient@example.com"}

  defp alert(kind, attrs) do
    Map.merge(
      %{
        kind: kind,
        ref: "8a3f6a52-1b4c-4c3e-9f0e-0d1c2b3a4f5e",
        actor: {:user, "actor@example.com"},
        from_period: :site,
        to_period: {:days, 90},
        replaced_period: nil,
        effective_at: nil,
        estimated_count: nil
      },
      attrs
    )
  end

  defp scheduled(attrs \\ %{}),
    do:
      alert(
        :retention_change_scheduled,
        Map.merge(%{effective_at: @effective_at, estimated_count: 12}, attrs)
      )

  defp build_in(locale, alert),
    do:
      Gettext.with_locale(KanbanWeb.Gettext, locale, fn -> LegalHoldEmail.build(user(), alert) end)

  describe "the scheduled email" do
    test "names who, both periods, the date and the estimate" do
      email = LegalHoldEmail.build(user(), scheduled())
      date = LocalTime.format(@effective_at, :datetime, "Etc/UTC")

      assert email.to == [{"", "recipient@example.com"}]
      assert email.subject == "[Stride] Archived tasks will be kept for a shorter time"

      for body <- [email.text_body, email.html_body] do
        assert body =~
                 "actor@example.com shortened how long this Organization keeps archived tasks."

        assert body =~ "Follow the site setting"
        assert body =~ "90 days"
        assert body =~ "#{date} UTC"
        assert body =~ "would then delete about 12 archived tasks"
      end

      assert email.text_body =~ "/org/security"
      refute email.text_body =~ "unsubscribe"

      assert {"Message-ID",
              "<legal-hold-8a3f6a52-1b4c-4c3e-9f0e-0d1c2b3a4f5e-7@stridelikeaboss.com>"} in email.headers
    end

    test "says the count is an estimate" do
      email = LegalHoldEmail.build(user(), scheduled(%{estimated_count: 1}))

      assert email.text_body =~ "would then delete about 1 archived task."

      assert email.text_body =~
               "This count is an estimate: tasks archived before that date, and legal holds released before it, can add to it."
    end

    test "renders in the recipient's locale, with a localized link" do
      english = LegalHoldEmail.build(user(), scheduled())

      for locale <- ~w(ja de) do
        email = build_in(locale, scheduled())

        refute email.subject == english.subject
        refute email.text_body =~ "This count is an estimate"
        assert email.text_body =~ "actor@example.com"
        assert email.text_body =~ "/org/security?locale=#{locale}"
      end
    end

    test "names forever and a number of days as periods" do
      email =
        LegalHoldEmail.build(user(), scheduled(%{from_period: :forever, to_period: {:days, 1}}))

      assert email.text_body =~ "Period in force: Forever"
      assert email.text_body =~ "New period: 1 day"
    end
  end

  describe "the replaced and cancelled emails" do
    test "a replaced change that waits names the change, who made it and the new date" do
      email =
        LegalHoldEmail.build(
          user(),
          alert(:retention_change_replaced, %{
            replaced_period: {:days, 200},
            to_period: {:days, 100},
            effective_at: @effective_at,
            estimated_count: 3
          })
        )

      assert email.subject ==
               "[Stride] The waiting change to how long archived tasks are kept was replaced"

      assert email.text_body =~ "actor@example.com replaced the waiting change"
      assert email.text_body =~ "Replaced change: 200 days"
      assert email.text_body =~ "New period: 100 days"
      assert email.text_body =~ "about 3 archived tasks"
      assert email.text_body =~ "This count is an estimate"
    end

    test "a replaced change that applied at once says nothing waits" do
      email =
        LegalHoldEmail.build(
          user(),
          alert(:retention_change_replaced, %{replaced_period: {:days, 60}, to_period: :forever})
        )

      assert email.text_body =~ "applies at once and nothing waits now"
      assert email.text_body =~ "New period: Forever"
      refute email.text_body =~ "Applies after"
      refute email.text_body =~ "estimate"
    end

    test "the cancelled email names the cancelled change and who cancelled it" do
      email =
        LegalHoldEmail.build(
          user(),
          alert(:retention_change_cancelled, %{from_period: {:days, 365}, to_period: {:days, 30}})
        )

      assert email.subject ==
               "[Stride] The waiting change to how long archived tasks are kept was cancelled"

      assert email.text_body =~ "actor@example.com cancelled the waiting change"
      assert email.text_body =~ "Period in force: 365 days"
      assert email.text_body =~ "Cancelled change: 30 days"
    end
  end

  describe "the took-effect email" do
    defp applied(count),
      do:
        alert(:retention_change_applied, %{
          actor: :stride,
          from_period: {:days, 365},
          to_period: {:days, 30},
          estimated_count: count
        })

    test "the took-effect email names the period now in force and the tasks this run deletes" do
      email = LegalHoldEmail.build(user(), applied(12))

      assert email.subject ==
               "[Stride] The waiting change to how long archived tasks are kept took effect"

      for body <- [email.text_body, email.html_body] do
        assert body =~ "Stride applied the waiting change: its 7 days are up"
        assert body =~ "365 days"
        assert body =~ "30 days"

        assert body =~
                 "Tonight&#39;s run deletes about 12 archived tasks under the period now in force." or
                 body =~
                   "Tonight's run deletes about 12 archived tasks under the period now in force."
      end

      assert email.text_body =~ "Period in force before: 365 days"
      assert email.text_body =~ "Period now in force: 30 days"
      assert LegalHoldEmail.build(user(), applied(1)).text_body =~ "about 1 archived task under"
      refute email.text_body =~ "Applies after"
      refute email.text_body =~ "cancel the change"
    end

    test "renders in Japanese" do
      email = build_in("ja", applied(3))

      assert email.subject =~ "有効になりました"
      assert email.text_body =~ "約 3 件"
      refute email.text_body =~ "Tonight"
    end
  end

  test "a deleted actor shows as a deleted account, and Stride as Stride" do
    deleted = LegalHoldEmail.build(user(), scheduled(%{actor: :deleted_account}))
    assert deleted.text_body =~ "A deleted account shortened"

    stride = LegalHoldEmail.build(user(), scheduled(%{actor: :stride}))
    assert stride.text_body =~ "Stride shortened"
  end

  test "escapes every value in the HTML body" do
    email = LegalHoldEmail.build(user(), scheduled(%{actor: {:user, "<b>x</b>@example.com"}}))

    refute email.html_body =~ "<b>x</b>"
    assert email.html_body =~ "&lt;b&gt;x&lt;/b&gt;@example.com"
  end
end
