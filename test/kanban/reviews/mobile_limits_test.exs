defmodule Kanban.Reviews.MobileLimitsTest do
  @moduledoc """
  Tests for `Kanban.Reviews.MobileLimits.resolve/3` and `for_organization/2`.
  What the limits do to a change, and which board they follow, is in
  `Kanban.Reviews.MobileGuardTest`.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Reviews.MobileLimits

  defp phone(files, lines, checked?) do
    %{phone_max_files: files, phone_max_lines: lines}
    |> MobileLimits.resolve(:phone, checked?)
    |> numbers()
  end

  defp tablet(files, lines, checked?) do
    %SecurityPolicy{tablet_max_files: files, tablet_max_lines: lines}
    |> MobileLimits.resolve(:tablet, checked?)
    |> numbers()
  end

  defp numbers(limits) do
    {{limits.max_files, limits.max_files_set_by},
     {limits.max_changed_lines, limits.max_changed_lines_set_by}}
  end

  describe "resolve/3 on a phone" do
    test "without a value it is Stride's limit, checked or not" do
      assert phone(nil, nil, false) == {{10, :stride}, {500, :stride}}
      assert phone(nil, nil, true) == {{10, :stride}, {500, :stride}}
      assert numbers(MobileLimits.resolve(nil, :phone, true)) == {{10, :stride}, {500, :stride}}
    end

    test "a value no higher than Stride's counts without a check" do
      assert phone(4, 60, false) == {{4, :organization}, {60, :organization}}
      assert phone(10, 500, false) == {{10, :organization}, {500, :organization}}
      assert phone(0, 0, false) == {{0, :organization}, {0, :organization}}
    end

    test "a value one above Stride's needs a check" do
      assert phone(11, 501, false) == {{10, :stride}, {500, :stride}}
      assert phone(11, 501, true) == {{11, :organization}, {501, :organization}}
    end

    test "each number is worked out on its own" do
      assert phone(40, 60, false) == {{10, :stride}, {60, :organization}}
      assert phone(4, 900, false) == {{4, :organization}, {500, :stride}}
      assert phone(nil, 900, true) == {{10, :stride}, {900, :organization}}
    end

    test "only true is a check" do
      assert phone(40, 900, nil) == {{10, :stride}, {500, :stride}}
      refute MobileLimits.resolve(nil, :phone, nil).device_checked
      assert MobileLimits.resolve(nil, :phone, true).device_checked
    end

    test "the tablet values say nothing about it" do
      policy = %SecurityPolicy{tablet_max_files: 1, tablet_max_lines: 1}

      assert policy |> MobileLimits.resolve(:phone, true) |> numbers() ==
               {{10, :stride}, {500, :stride}}
    end
  end

  describe "resolve/3 on a tablet and the web" do
    test "a tablet without a value has no limit, and nobody set it" do
      assert tablet(nil, nil, false) == {{nil, nil}, {nil, nil}}
      assert tablet(nil, nil, true) == {{nil, nil}, {nil, nil}}
    end

    test "a tablet value counts without a check, however high" do
      assert tablet(20, 900, false) == {{20, :organization}, {900, :organization}}
      assert tablet(0, nil, false) == {{0, :organization}, {nil, nil}}
      assert tablet(nil, 9_000, true) == {{nil, nil}, {9_000, :organization}}
    end

    test "the web has none, whatever the policy says" do
      policy = %SecurityPolicy{phone_max_files: 0, tablet_max_files: 0}

      assert MobileLimits.resolve(policy, nil, true) == MobileLimits.unlimited()
      assert numbers(MobileLimits.unlimited()) == {{nil, nil}, {nil, nil}}
    end
  end

  describe "for_organization/2" do
    setup do
      scope = Scope.for_user(user_fixture())
      organization = organization_fixture()

      security_policy_fixture(organization, %{
        phone_max_files: 40,
        phone_max_lines: 60,
        tablet_max_files: 20
      })

      %{scope: scope, organization: organization}
    end

    test "an unchecked phone sees Stride's number in place of a raised one", ctx do
      device = device_fixture(ctx.scope, %{device_class: :phone})
      limits = MobileLimits.for_organization(ctx.organization.id, device)

      assert numbers(limits.phone) == {{10, :stride}, {60, :organization}}
      assert numbers(limits.tablet) == {{20, :organization}, {nil, nil}}
    end

    test "a checked phone sees the raised one", ctx do
      device = ctx.scope |> device_fixture(%{device_class: :phone}) |> check_device_fixture()
      limits = MobileLimits.for_organization(ctx.organization.id, device)

      assert numbers(limits.phone) == {{40, :organization}, {60, :organization}}
      assert limits.phone.device_checked
      refute limits.tablet.device_checked
    end

    test "a checked tablet is told nothing of a raised phone limit", ctx do
      device = ctx.scope |> device_fixture(%{device_class: :tablet}) |> check_device_fixture()
      limits = MobileLimits.for_organization(ctx.organization.id, device)

      assert numbers(limits.phone) == {{10, :stride}, {60, :organization}}
      assert limits.tablet.device_checked
    end

    test "a person in no Organization, or one with no policy row, has Stride's", ctx do
      device = device_fixture(ctx.scope, %{device_class: :phone})
      stride = %{phone: {{10, :stride}, {500, :stride}}, tablet: {{nil, nil}, {nil, nil}}}

      none = MobileLimits.for_organization(nil, device)
      no_row = MobileLimits.for_organization(organization_fixture().id, device)

      assert %{phone: numbers(none.phone), tablet: numbers(none.tablet)} == stride
      assert no_row == none
    end
  end
end
