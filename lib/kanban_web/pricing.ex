defmodule KanbanWeb.Pricing do
  @moduledoc """
  The one place the public plan prices are written down.

  A plan has a main price in `@currency` (CAD) and may list `other_prices`
  in other currencies: the Organization plan is $12 CAD or $10 USD. The
  pricing page shows every price of a plan side by side through `prices/1`
  and `price_label/1`, and its `SoftwareApplication` structured data (see
  `KanbanWeb.PageHTML`) turns each price of each `fixed_price_plans/0` plan
  into one schema.org `Offer`, so the page and the block cannot disagree.

  `price_label/1` only has a clause for a currency it knows how to word, so a
  price in a new currency without a matching label raises instead of
  rendering a page whose text no longer matches its structured data.

  Plan names are English literals rather than gettext, because the structured
  data stays in one language whatever the page locale is.
  """
  use Gettext, backend: KanbanWeb.Gettext

  @currency "CAD"

  @plans [
    %{key: :free, name: "Free", amount: 0, currency: @currency, other_prices: [], unit: nil},
    %{
      key: :organization,
      name: "Organization",
      amount: 12,
      currency: @currency,
      other_prices: [%{amount: 10, currency: "USD"}],
      unit: :user_month
    },
    # More than 250 users is priced on request, so it has no fixed amount and
    # is never offered in structured data.
    %{
      key: :organization_over_250,
      name: "Organization, more than 250 users",
      amount: nil,
      currency: nil,
      other_prices: [],
      unit: nil
    }
  ]

  @type price :: %{amount: non_neg_integer(), currency: String.t()}

  @type plan :: %{
          key: atom(),
          name: String.t(),
          amount: non_neg_integer() | nil,
          currency: String.t() | nil,
          other_prices: [price()],
          unit: :user_month | nil
        }

  @doc """
  Every public plan, in the order the pricing page shows them.
  """
  @spec plans() :: [plan()]
  def plans, do: @plans

  @doc """
  The plan with the given key. Raises `ArgumentError` for an unknown key.
  """
  @spec plan!(atom()) :: plan()
  def plan!(key) do
    Enum.find(@plans, &(&1.key == key)) ||
      raise ArgumentError, "unknown plan #{inspect(key)}"
  end

  @doc """
  The plans that have a fixed price, which are the only ones offered in
  structured data. A plan priced on request (`amount: nil`) is left out.
  """
  @spec fixed_price_plans([plan()]) :: [plan()]
  def fixed_price_plans(plans \\ @plans) do
    Enum.filter(plans, &(is_integer(&1.amount) and is_binary(&1.currency)))
  end

  @doc """
  Every price of a fixed-price plan, the main one first and then its
  `other_prices`, each as `%{amount: amount, currency: currency}`. A plan
  priced on request has none.
  """
  @spec prices(plan()) :: [price()]
  def prices(%{amount: amount, currency: currency} = plan)
      when is_integer(amount) and is_binary(currency) do
    [%{amount: amount, currency: currency} | Map.get(plan, :other_prices, [])]
  end

  def prices(_plan), do: []

  @doc """
  The translated text for one price, or for a fixed-price plan's main price,
  for example "$12 CAD" or "$10 USD" in English.
  """
  @spec price_label(plan() | price()) :: String.t()
  def price_label(%{amount: amount, currency: "CAD"}) when is_integer(amount) do
    gettext("$%{amount} CAD", amount: amount)
  end

  def price_label(%{amount: amount, currency: "USD"}) when is_integer(amount) do
    gettext("$%{amount} USD", amount: amount)
  end
end
