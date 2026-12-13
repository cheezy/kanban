defmodule Kanban.Release.AppReviewDemo.Content do
  @moduledoc """
  The text of the App Review demo board (`Kanban.Release.AppReviewDemo`): three
  goals about an invented web store, each with child tasks spread over Backlog,
  Ready, Doing, Review and Done.

  Nothing here names a real person or company. Agent names are made up.

  A child spec is a map with `:column` and `:title`, and optionally `:type`,
  `:priority`, `:complexity` and `:description`. The Doing spec also carries
  `:agent`. A Done spec carries `:agent`, `:hours_ago` (how long ago it was
  completed) and `:approved` (a person already approved it). A Review spec
  carries `:agent`, `:minutes_ago` (how long it has waited for review),
  `:summary`, `:notes`, `:criteria`, `:files` and `:issue`; see
  `Kanban.Release.AppReviewDemo.Review`.
  """

  @board_name "Demo: Storefront Search"
  @board_description "A demo workspace: agents build a web store's search, checkout and accessibility while you review their work"

  @doc "The exact name of the demo board; `reset` finds the boards to rebuild by it."
  @spec board_name() :: String.t()
  def board_name, do: @board_name

  @doc "The board's description."
  @spec board_description() :: String.t()
  def board_description, do: @board_description

  @doc "The goals to create, each with its child task specs."
  @spec goals() :: [map()]
  def goals, do: [search_goal(), checkout_goal(), accessibility_goal()]

  defp search_goal do
    %{
      title: "Faster product search",
      description: "Make the web store's search quicker and more relevant for shoppers.",
      priority: :high,
      children: [
        %{column: "Backlog", title: "Search inside product descriptions", complexity: :large},
        %{column: "Ready", title: "Show filter counts next to each option"},
        %{
          column: "Doing",
          title: "Suggest spellings when a search finds nothing",
          priority: :high,
          agent: "Atlas"
        },
        rank_review(),
        debounce_review(),
        done("Index product titles for full-text search", "Atlas", 30, true),
        done("Show the result count above the grid", "Juniper", 52, false)
      ]
    }
  end

  defp checkout_goal do
    %{
      title: "Reliable checkout",
      description: "Fewer failed payments and clearer messages when one does fail.",
      priority: :high,
      children: [
        %{column: "Backlog", title: "Promo code field loses focus after an error", type: :defect},
        %{
          column: "Ready",
          title: "Show a clear message when a card is declined",
          priority: :high
        },
        retry_review(),
        rounding_review(),
        done("Prefetch shipping rates while the cart loads", "Atlas", 40, false),
        done("Remember the last shipping method", "Juniper", 75, true)
      ]
    }
  end

  defp accessibility_goal do
    %{
      title: "Accessible storefront",
      description: "Make search and checkout work well with a screen reader and the keyboard.",
      priority: :medium,
      children: [
        %{column: "Backlog", title: "Add keyboard navigation to the filter chips"},
        %{column: "Ready", title: "Raise the contrast of the sale badge", complexity: :small},
        labels_review(),
        done("Announce the result count to screen readers", "Juniper", 20, true)
      ]
    }
  end

  defp done(title, agent, hours_ago, approved) do
    %{
      column: "Done",
      title: title,
      agent: agent,
      hours_ago: hours_ago,
      approved: approved,
      complexity: :small
    }
  end

  defp rank_review do
    %{
      column: "Review",
      title: "Rank exact title matches above partial ones",
      priority: :high,
      complexity: :small,
      agent: "Atlas",
      minutes_ago: 25,
      summary: "Exact title matches now rank first; partial matches keep their order.",
      notes: "Benchmarked on the demo catalogue: ranking adds about 4ms to a search.",
      criteria: [
        "An exact title match ranks above every partial match",
        "Partial matches keep their current relevance order",
        "Ranking adds no more than 20ms to a search"
      ],
      issue: "The exact-match bonus is a bare number; a named module attribute would explain it.",
      files: [
        %{
          "path" => "lib/storefront/search/ranking.ex",
          "diff" => """
          --- a/lib/storefront/search/ranking.ex
          +++ b/lib/storefront/search/ranking.ex
          @@ -12,7 +12,12 @@ defmodule Storefront.Search.Ranking do
             def score(product, query) do
          -    relevance(product, query)
          +    relevance(product, query) + exact_bonus(product.title, query)
             end
          +
          +  defp exact_bonus(title, query) do
          +    if String.downcase(title) == String.downcase(query), do: 1_000, else: 0
          +  end
          """
        },
        %{
          "path" => "test/storefront/search/ranking_test.exs",
          "diff" => """
          --- a/test/storefront/search/ranking_test.exs
          +++ b/test/storefront/search/ranking_test.exs
          @@ -40,3 +40,10 @@ defmodule Storefront.Search.RankingTest do
               assert [_ | _] = Ranking.rank(products(), "boot")
             end
          +
          +  test "an exact title match comes first" do
          +    products = [product("Trail boot liner"), product("Trail boot")]
          +    assert [%{title: "Trail boot"} | _] = Ranking.rank(products, "trail boot")
          +  end
           end
          """
        }
      ]
    }
  end

  defp debounce_review do
    %{
      column: "Review",
      title: "Wait for a pause in typing before searching",
      complexity: :small,
      agent: "Juniper",
      minutes_ago: 70,
      summary: "Search-as-you-type now waits 250ms after the last key before it sends a request.",
      notes: "Checked by typing quickly: one request is sent instead of one per letter.",
      criteria: [
        "Typing quickly sends one search request, not one per letter",
        "A search starts at most 250ms after the last key",
        "Clearing the box shows the full catalogue again"
      ],
      issue: "The delay is written twice; one module attribute would keep them in step.",
      files: [
        %{
          "path" => "assets/js/search_box.js",
          "diff" => """
          --- a/assets/js/search_box.js
          +++ b/assets/js/search_box.js
          @@ -8,6 +8,14 @@ export function mountSearchBox(input, run) {
          -  input.addEventListener("input", () => run(input.value))
          +  let timer = null
          +  input.addEventListener("input", () => {
          +    clearTimeout(timer)
          +    timer = setTimeout(() => run(input.value), 250)
          +  })
          """
        }
      ]
    }
  end

  defp retry_review do
    %{
      column: "Review",
      title: "Retry failed card payments before showing an error",
      priority: :high,
      agent: "Atlas",
      minutes_ago: 140,
      summary:
        "A card payment that fails with a network error is retried once before the shopper sees a message.",
      notes: "Declined cards are never retried: only timeouts and 5xx answers are.",
      criteria: [
        "A timeout is retried once with the same idempotency key",
        "A declined card is never retried",
        "The shopper is charged at most once"
      ],
      issue: "The retry has no test for a second timeout; add one so the error path is covered.",
      files: [
        %{
          "path" => "lib/storefront/payments/charge.ex",
          "diff" => """
          --- a/lib/storefront/payments/charge.ex
          +++ b/lib/storefront/payments/charge.ex
          @@ -21,7 +21,15 @@ defmodule Storefront.Payments.Charge do
             def run(order, card) do
          -    Gateway.charge(order.total, card, order.idempotency_key)
          +    case Gateway.charge(order.total, card, order.idempotency_key) do
          +      {:error, reason} when reason in [:timeout, :server_error] ->
          +        Gateway.charge(order.total, card, order.idempotency_key)
          +
          +      other ->
          +        other
          +    end
             end
          """
        }
      ]
    }
  end

  defp rounding_review do
    %{
      column: "Review",
      title: "Order total rounds wrong for zero-decimal currencies",
      type: :defect,
      priority: :critical,
      complexity: :small,
      agent: "Atlas",
      minutes_ago: 215,
      summary:
        "Totals in currencies with no minor unit are no longer multiplied by 100 before they are sent.",
      notes: "Added a test for each of the three zero-decimal currencies the store sells in.",
      criteria: [
        "A total of 1500 in a zero-decimal currency is sent as 1500",
        "Two-decimal currencies are unchanged",
        "The order summary shows the same total the shopper is charged"
      ],
      issue:
        "The list of zero-decimal currencies is hard-coded; read it from the currency table.",
      files: [
        %{
          "path" => "lib/storefront/money.ex",
          "diff" => """
          --- a/lib/storefront/money.ex
          +++ b/lib/storefront/money.ex
          @@ -9,5 +9,9 @@ defmodule Storefront.Money do
          -  def to_minor_units(amount, _currency), do: round(amount * 100)
          +  @zero_decimal ~w(JPY KRW VND)
          +
          +  def to_minor_units(amount, currency) when currency in @zero_decimal, do: round(amount)
          +  def to_minor_units(amount, _currency), do: round(amount * 100)
          """
        },
        %{
          "path" => "test/storefront/money_test.exs",
          "diff" => """
          --- a/test/storefront/money_test.exs
          +++ b/test/storefront/money_test.exs
          @@ -15,3 +15,7 @@ defmodule Storefront.MoneyTest do
          +  test "a zero-decimal currency is not multiplied" do
          +    assert Money.to_minor_units(1500, "JPY") == 1500
          +  end
           end
          """
        }
      ]
    }
  end

  defp labels_review do
    %{
      column: "Review",
      title: "Add screen reader labels to the payment sheet",
      complexity: :small,
      agent: "Juniper",
      minutes_ago: 330,
      summary: "Every field on the payment sheet now has a label a screen reader announces.",
      notes:
        "Checked with a screen reader: the card number, expiry and security code are each announced.",
      criteria: [
        "Every payment field has an accessible name",
        "An error on a field is announced when it appears",
        "The visible labels are unchanged"
      ],
      issue:
        "The expiry field's label says \"Date\"; \"Card expiry date\" is clearer when read aloud.",
      files: [
        %{
          "path" => "lib/storefront_web/components/payment_sheet.ex",
          "diff" => """
          --- a/lib/storefront_web/components/payment_sheet.ex
          +++ b/lib/storefront_web/components/payment_sheet.ex
          @@ -18,9 +18,11 @@ defmodule StorefrontWeb.Components.PaymentSheet do
          -      <input name="card_number" />
          -      <input name="expiry" />
          -      <input name="security_code" />
          +      <input name="card_number" aria-label="Card number" />
          +      <input name="expiry" aria-label="Date" />
          +      <input name="security_code" aria-label="Security code" />
          +      <p :if={@error} role="alert">{@error}</p>
          """
        }
      ]
    }
  end
end
