defmodule KanbanWeb.CoreComponents do
  @moduledoc """
  Provides core UI components.

  At first glance, this module may seem daunting, but its goal is to provide
  core building blocks for your application, such as tables, forms, and
  inputs. The components consist mostly of markup and are well-documented
  with doc strings and declarative assigns. You may customize and style
  them in any way you want, based on your application growth and needs.

  The foundation for styling is Tailwind CSS, a utility-first CSS framework,
  augmented with daisyUI, a Tailwind CSS plugin that provides UI components
  and themes. Here are useful references:

    * [daisyUI](https://daisyui.com/docs/intro/) - a good place to get
      started and see the available components.

    * [Tailwind CSS](https://tailwindcss.com) - the foundational framework
      we build on. You will use it for layout, sizing, flexbox, grid, and
      spacing.

    * [Heroicons](https://heroicons.com) - see `icon/1` for usage.

    * [Phoenix.Component](https://hexdocs.pm/phoenix_live_view/Phoenix.Component.html) -
      the component system used by Phoenix. Some components, such as `<.link>`
      and `<.form>`, are defined there.

  """
  use Phoenix.Component
  use Gettext, backend: KanbanWeb.Gettext

  alias Phoenix.LiveView.JS

  @doc """
  Renders flash notices.

  ## Examples

      <.flash kind={:info} flash={@flash} />
      <.flash kind={:info} phx-mounted={show("#flash")}>Welcome Back!</.flash>
  """
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"

  attr :auto_dismiss, :boolean,
    default: true,
    doc: "false keeps an info notice up until hidden, such as the reconnect notice"

  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"

  slot :inner_block, doc: "the optional inner block that renders the flash message"

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div
      :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)}
      id={@id}
      phx-hook={@auto_dismiss && auto_dismiss_hook(@kind)}
      phx-click={
        JS.push("lv:clear-flash", value: %{key: @kind})
        |> hide("##{@id}")
      }
      role="alert"
      class="toast toast-top toast-end z-50"
      {@rest}
    >
      <%!-- Stride-token flash card: a dedicated flash surface (--flash-info-bg /
            --flash-error-bg, distinct enough from the page canvas to read as a
            card — D104) + status-coloured accent (info = --st-ready/blue, error =
            --st-blocked/red) + ink text, so it reads as an on-palette notice in
            BOTH themes — not daisyUI's bright solid alert-info/alert-error. --%>
      <div
        class="w-80 sm:w-96 max-w-80 sm:max-w-96 text-wrap"
        style={
          "display: flex; align-items: flex-start; gap: 10px; padding: 12px 14px; " <>
            "border-radius: 10px; box-shadow: var(--shadow-lg); font-size: 13.5px; " <>
            if(@kind == :info,
              do: "background: var(--flash-info-bg); border: 1px solid var(--st-ready);",
              else: "background: var(--flash-error-bg); border: 1px solid var(--st-blocked);"
            )
        }
      >
        <span
          :if={@kind == :info}
          style="flex-shrink: 0; line-height: 0; color: var(--st-ready);"
        >
          <.icon name="hero-information-circle" class="size-5" />
        </span>
        <span
          :if={@kind == :error}
          style="flex-shrink: 0; line-height: 0; color: var(--st-blocked);"
        >
          <.icon name="hero-exclamation-circle" class="size-5" />
        </span>
        <div style="min-width: 0; flex: 1; color: var(--ink);">
          <p :if={@title} class="font-semibold">{@title}</p>
          <p class="break-words">{msg}</p>
        </div>
        <button
          type="button"
          class="self-start cursor-pointer text-[var(--ink-3)] hover:text-[var(--ink)]"
          aria-label={gettext("close")}
          style="flex-shrink: 0;"
        >
          <.icon name="hero-x-mark" class="size-5" />
        </button>
      </div>
    </div>
    """
  end

  @doc """
  The hook that hides a flash on its own, or `nil` when the flash should stay.

  Only `:info` notices hide themselves. An `:error` flash stays until the user
  dismisses it, so it is never gone before it has been read.
  """
  def auto_dismiss_hook(:info), do: "AutoDismissFlash"
  def auto_dismiss_hook(_kind), do: nil

  @doc """
  Renders a button with navigation support.

  ## Examples

      <.button>Send!</.button>
      <.button phx-click="go" variant="primary">Send!</.button>
      <.button navigate={~p"/"}>Home</.button>
  """
  attr :rest, :global, include: ~w(href navigate patch method download name value disabled type)
  attr :class, :string
  attr :variant, :string, values: ~w(primary)
  slot :inner_block, required: true

  def button(%{rest: rest} = assigns) do
    variants = %{"primary" => "btn-primary", nil => "btn-primary btn-soft"}

    assigns =
      assign_new(assigns, :class, fn ->
        ["btn", Map.fetch!(variants, assigns[:variant])]
      end)

    if rest[:href] || rest[:navigate] || rest[:patch] do
      ~H"""
      <.link class={@class} {@rest}>
        {render_slot(@inner_block)}
      </.link>
      """
    else
      ~H"""
      <button class={@class} {@rest}>
        {render_slot(@inner_block)}
      </button>
      """
    end
  end

  @doc """
  Renders an input with label and error messages.

  A `Phoenix.HTML.FormField` may be passed as argument,
  which is used to retrieve the input name, id, and values.
  Otherwise all attributes may be passed explicitly.

  ## Types

  This function accepts all HTML input types, considering that:

    * You may also set `type="select"` to render a `<select>` tag

    * `type="checkbox"` is used exclusively to render boolean values

    * For live file uploads, see `Phoenix.Component.live_file_input/1`

  See https://developer.mozilla.org/en-US/docs/Web/HTML/Element/input
  for more information. Unsupported types, such as hidden and radio,
  are best written directly in your templates.

  ## Examples

      <.input field={@form[:email]} type="email" />
      <.input name="my-input" errors={["oh no!"]} />
  """
  attr :id, :any, default: nil
  attr :name, :any
  attr :label, :string, default: nil
  attr :value, :any

  attr :type, :string,
    default: "text",
    values: ~w(checkbox color date datetime-local email file month number password
               search select tel text textarea time url week)

  attr :field, Phoenix.HTML.FormField,
    doc: "a form field struct retrieved from the form, for example: @form[:email]"

  attr :errors, :list, default: []
  attr :checked, :boolean, doc: "the checked flag for checkbox inputs"
  attr :prompt, :string, default: nil, doc: "the prompt for select inputs"
  attr :options, :list, doc: "the options to pass to Phoenix.HTML.Form.options_for_select/2"
  attr :multiple, :boolean, default: false, doc: "the multiple flag for select inputs"
  attr :class, :string, default: nil, doc: "the input class to use over defaults"
  attr :error_class, :string, default: nil, doc: "the input error class to use over defaults"

  attr :rest, :global,
    include: ~w(accept autocomplete capture cols disabled form list max maxlength min minlength
                multiple pattern placeholder readonly required rows size step)

  def input(%{field: %Phoenix.HTML.FormField{} = field} = assigns) do
    assigns
    |> assign_form_field(field)
    |> input()
  end

  def input(%{type: "checkbox"} = assigns) do
    assigns =
      assign_new(assigns, :checked, fn ->
        Phoenix.HTML.Form.normalize_value("checkbox", assigns[:value])
      end)

    ~H"""
    <div class="fieldset mb-2">
      <label>
        <input type="hidden" name={@name} value="false" disabled={@rest[:disabled]} />
        <span class="label">
          <input
            type="checkbox"
            id={@id}
            name={@name}
            value="true"
            checked={@checked}
            class={@class || "checkbox checkbox-sm"}
            {@rest}
          />{@label}
        </span>
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "select"} = assigns) do
    ~H"""
    <div class="fieldset mb-2">
      <label>
        <span :if={@label} class="label mb-1">{@label}</span>
        <select
          id={@id}
          name={@name}
          class={[@class || "w-full select", @errors != [] && (@error_class || "select-error")]}
          multiple={@multiple}
          {@rest}
        >
          <option :if={@prompt} value="">{@prompt}</option>
          {Phoenix.HTML.Form.options_for_select(@options, @value)}
        </select>
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "textarea"} = assigns) do
    ~H"""
    <div class="fieldset mb-2">
      <label>
        <span :if={@label} class="label mb-1">{@label}</span>
        <textarea
          id={@id}
          name={@name}
          class={[
            @class || "w-full textarea",
            @errors != [] && (@error_class || "textarea-error")
          ]}
          {@rest}
        >{Phoenix.HTML.Form.normalize_value("textarea", @value)}</textarea>
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  def input(%{type: "password"} = assigns) do
    ~H"""
    <div class="fieldset mb-2">
      <label :if={@label} for={@id} class="label mb-1 block">{@label}</label>
      <div class="relative" phx-hook="PasswordToggle" id={"#{@id}-container"}>
        <input
          type="password"
          name={@name}
          id={@id}
          value={Phoenix.HTML.Form.normalize_value(@type, @value)}
          class={[
            @class || "w-full input pr-10",
            @errors != [] && (@error_class || "input-error")
          ]}
          {@rest}
        />
        <.password_toggle_button />
      </div>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  # All other inputs text, datetime-local, url, etc. are handled here...
  def input(assigns) do
    ~H"""
    <div class="fieldset mb-2">
      <label>
        <span :if={@label} class="label mb-1">{@label}</span>
        <input
          type={@type}
          name={@name}
          id={@id}
          value={Phoenix.HTML.Form.normalize_value(@type, @value)}
          class={[
            @class || "w-full input",
            @errors != [] && (@error_class || "input-error")
          ]}
          {@rest}
        />
      </label>
      <.error :for={msg <- @errors}>{msg}</.error>
    </div>
    """
  end

  defp assign_form_field(assigns, field) do
    errors = form_field_errors(field)
    name_fn = fn -> form_field_name(field, assigns.multiple) end

    assigns
    |> assign(field: nil, id: assigns.id || field.id)
    |> assign(:errors, Enum.map(errors, &translate_error(&1)))
    |> assign_new(:name, name_fn)
    |> assign_new(:value, fn -> field.value end)
  end

  defp form_field_errors(field) do
    if Phoenix.Component.used_input?(field), do: field.errors, else: []
  end

  defp form_field_name(field, true), do: field.name <> "[]"
  defp form_field_name(field, _multiple), do: field.name

  defp password_toggle_button(assigns) do
    ~H"""
    <button
      type="button"
      tabindex="-1"
      data-toggle-password
      aria-label={gettext("Toggle password visibility")}
      class="absolute right-2 top-1/2 -translate-y-1/2 text-base-content opacity-50 hover:opacity-80 focus:outline-none z-10 cursor-pointer"
    >
      <svg
        class="w-5 h-5 eye-open pointer-events-none"
        fill="none"
        stroke="currentColor"
        viewBox="0 0 24 24"
        xmlns="http://www.w3.org/2000/svg"
        aria-hidden="true"
      >
        <path
          stroke-linecap="round"
          stroke-linejoin="round"
          stroke-width="2"
          d="M15 12a3 3 0 11-6 0 3 3 0 016 0z"
        />
        <path
          stroke-linecap="round"
          stroke-linejoin="round"
          stroke-width="2"
          d="M2.458 12C3.732 7.943 7.523 5 12 5c4.478 0 8.268 2.943 9.542 7-1.274 4.057-5.064 7-9.542 7-4.477 0-8.268-2.943-9.542-7z"
        />
      </svg>
      <svg
        class="w-5 h-5 eye-closed hidden pointer-events-none"
        fill="none"
        stroke="currentColor"
        viewBox="0 0 24 24"
        xmlns="http://www.w3.org/2000/svg"
        aria-hidden="true"
      >
        <path
          stroke-linecap="round"
          stroke-linejoin="round"
          stroke-width="2"
          d="M3.98 8.223A10.477 10.477 0 001.934 12C3.226 16.338 7.244 19.5 12 19.5c.993 0 1.953-.138 2.863-.395M6.228 6.228A10.45 10.45 0 0112 4.5c4.756 0 8.773 3.162 10.065 7.498a10.523 10.523 0 01-4.293 5.774M6.228 6.228L3 3m3.228 3.228l3.65 3.65m7.894 7.894L21 21m-3.228-3.228l-3.65-3.65m0 0a3 3 0 10-4.243-4.243m4.242 4.242L9.88 9.88"
        />
      </svg>
    </button>
    """
  end

  @doc """
  Renders an error message.

  ## Examples

      <.error>Error message</.error>
  """
  slot :inner_block, required: true

  def error(assigns) do
    ~H"""
    <p class="mt-1.5 flex gap-2 items-center text-sm text-[var(--color-error-ink)]">
      <.icon name="hero-exclamation-circle" class="size-5" />
      {render_slot(@inner_block)}
    </p>
    """
  end

  @doc """
  Renders a header with title.
  """
  slot :inner_block, required: true
  slot :subtitle
  slot :actions

  def header(assigns) do
    ~H"""
    <header class={[
      @actions != [] && "flex flex-wrap items-center justify-between gap-x-6 gap-y-3",
      "pb-2"
    ]}>
      <div class="min-w-0">
        <h1 class="text-3xl font-bold leading-tight text-base-content tracking-tight">
          {render_slot(@inner_block)}
        </h1>
        <p :if={@subtitle != []} class="text-base mt-2 leading-relaxed" style="color: var(--ink-2);">
          {render_slot(@subtitle)}
        </p>
      </div>
      <div class="flex flex-wrap gap-2">{render_slot(@actions)}</div>
    </header>
    """
  end

  @doc """
  Renders a table with generic styling.

  ## Examples

      <.table id="users" rows={@users}>
        <:col :let={user} label="id">{user.id}</:col>
        <:col :let={user} label="username">{user.username}</:col>
      </.table>
  """
  attr :id, :string, required: true
  attr :rows, :list, required: true
  attr :row_id, :any, default: nil, doc: "the function for generating the row id"
  attr :row_click, :any, default: nil, doc: "the function for handling phx-click on each row"

  attr :row_item, :any,
    default: &Function.identity/1,
    doc: "the function for mapping each row before calling the :col and :action slots"

  slot :col, required: true do
    attr :label, :string
  end

  slot :action, doc: "the slot for showing user actions in the last table column"

  def table(assigns) do
    assigns =
      with %{rows: %Phoenix.LiveView.LiveStream{}} <- assigns do
        assign(assigns, row_id: assigns.row_id || fn {id, _item} -> id end)
      end

    ~H"""
    <table class="table table-zebra">
      <thead>
        <tr>
          <th :for={col <- @col}>{col[:label]}</th>
          <th :if={@action != []}>
            <span class="sr-only">{gettext("Actions")}</span>
          </th>
        </tr>
      </thead>
      <tbody id={@id} phx-update={is_struct(@rows, Phoenix.LiveView.LiveStream) && "stream"}>
        <tr :for={row <- @rows} id={@row_id && @row_id.(row)}>
          <td
            :for={col <- @col}
            phx-click={@row_click && @row_click.(row)}
            class={@row_click && "hover:cursor-pointer"}
          >
            {render_slot(col, @row_item.(row))}
          </td>
          <td :if={@action != []} class="w-0 font-semibold">
            <div class="flex gap-4">
              <%= for action <- @action do %>
                {render_slot(action, @row_item.(row))}
              <% end %>
            </div>
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  @doc """
  Renders a data list.

  ## Examples

      <.list>
        <:item title="Title">{@post.title}</:item>
        <:item title="Views">{@post.views}</:item>
      </.list>
  """
  slot :item, required: true do
    attr :title, :string, required: true
  end

  def list(assigns) do
    ~H"""
    <ul class="list">
      <li :for={item <- @item} class="list-row">
        <div class="list-col-grow">
          <div class="font-bold">{item.title}</div>
          <div>{render_slot(item)}</div>
        </div>
      </li>
    </ul>
    """
  end

  @doc """
  Renders a [Heroicon](https://heroicons.com).

  Heroicons come in three styles – outline, solid, and mini.
  By default, the outline style is used, but solid and mini may
  be applied by using the `-solid` and `-mini` suffix.

  You can customize the size and colors of the icons by setting
  width, height, and background color classes.

  Icons are extracted from the `deps/heroicons` directory and bundled within
  your compiled app.css by the plugin in `assets/vendor/heroicons.js`.

  ## Examples

      <.icon name="hero-x-mark" />
      <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
  """
  attr :name, :string, required: true
  attr :class, :string, default: "size-4"

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} />
    """
  end

  ## JS Commands

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 300,
      transition:
        {"transition-all ease-out duration-300",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95",
         "opacity-100 translate-y-0 sm:scale-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition:
        {"transition-all ease-in duration-200", "opacity-100 translate-y-0 sm:scale-100",
         "opacity-0 translate-y-4 sm:translate-y-0 sm:scale-95"}
    )
  end

  @doc """
  Renders a modal dialog.

  ## Examples

      <.modal id="confirm-modal" label="Confirm">
        This is a modal.
      </.modal>

  JS commands may be passed to the `:on_cancel` to configure
  the closing/cancel event. They must lead to the modal's removal, which
  returns the keyboard focus. For example:

      <.modal id="confirm" label="Confirm" on_cancel={JS.navigate(~p"/posts")}>
        This is another modal.
      </.modal>

  """
  attr :id, :string, required: true

  attr :label, :string,
    required: true,
    doc: "The dialog's accessible name, read out when it opens (usually its visible title)."

  attr :show, :boolean, default: false
  attr :on_cancel, JS, default: %JS{}

  attr :mobile_fullscreen, :boolean,
    default: false,
    doc:
      "When true, renders full-screen below md with no rounding/outer padding and tightened inner padding; reverts to the centered max-w-3xl layout at md+."

  slot :inner_block, required: true

  def modal(assigns) do
    ~H"""
    <div
      id={@id}
      phx-mounted={@show && show_modal(@id)}
      phx-remove={hide_modal(@id)}
      data-cancel={conceal_modal(@on_cancel, @id)}
      class="relative z-50 hidden"
    >
      <div
        id={"#{@id}-bg"}
        class="bg-base-200/90 fixed inset-0 transition-opacity"
        aria-hidden="true"
      />
      <div
        class="fixed inset-0 overflow-y-auto"
        aria-label={@label}
        role="dialog"
        aria-modal="true"
        tabindex="0"
      >
        <div class="flex min-h-full items-center justify-center">
          <div class={[
            "w-full",
            if(@mobile_fullscreen, do: "md:max-w-3xl", else: "max-w-3xl"),
            if(@mobile_fullscreen, do: "p-0 md:p-6 lg:py-8", else: "p-4 sm:p-6 lg:py-8")
          ]}>
            <.focus_wrap
              id={"#{@id}-container"}
              phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
              phx-key="escape"
              phx-click-away={JS.exec("data-cancel", to: "##{@id}")}
              class={
                [
                  # D48: visible raised modal edge in dark (ring-base-300 = sunken,
                  # invisible on the base-100 fill); light unchanged.
                  "shadow-base-300/20 ring-base-300/40 dark:ring-base-content/15 relative hidden bg-base-100 shadow-lg ring-1 transition",
                  if(@mobile_fullscreen,
                    do: "rounded-none md:rounded-2xl min-h-screen md:min-h-0 p-4 md:p-10 lg:p-14",
                    else: "rounded-2xl p-14"
                  )
                ]
              }
            >
              <div class="absolute top-6 right-5">
                <button
                  phx-click={JS.exec("data-cancel", to: "##{@id}")}
                  type="button"
                  class="-m-3 flex-none p-3 text-[var(--ink-3)] hover:text-[var(--ink)]"
                  aria-label={gettext("close")}
                >
                  <.icon name="hero-x-mark-solid" class="h-5 w-5" />
                </button>
              </div>
              <div id={"#{@id}-content"}>
                {render_slot(@inner_block)}
              </div>
            </.focus_wrap>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Builds the JS commands that reveal a modal rendered by `modal/1` or
  `KanbanWeb.DelayedModal.delayed_modal/1` (backdrop fade-in, container
  transition, body scroll lock, and first-element focus).

  The scroll lock is a `data-scroll-lock` attribute on the modal itself, which
  `body:has([data-scroll-lock])` in `assets/css/app.css` turns into
  `overflow: hidden`. It belongs to that modal, so a closing modal's
  `hide_modal/2` cannot unlock the page under a modal that has just opened,
  and no lock outlives the modal's removal (D482).

  It first dispatches `stride:save-focus` on the modal, on which
  `assets/js/return_modal_focus.js` remembers what had the focus, for
  `hide_modal/2` to return it there.
  """
  def show_modal(js \\ %JS{}, id) when is_binary(id) do
    js
    |> JS.dispatch("stride:save-focus", to: "##{id}")
    |> JS.show(to: "##{id}")
    |> JS.show(
      to: "##{id}-bg",
      transition: {"transition-all ease-out duration-300", "opacity-0", "opacity-100"}
    )
    |> show("##{id}-container")
    |> JS.set_attribute({"data-scroll-lock", ""}, to: "##{id}")
    |> JS.focus_first(to: "##{id}-content")
  end

  @doc """
  Builds the JS commands that dismiss a modal revealed by `show_modal/2`: those
  of `conceal_modal/2`, then the return of the focus.

  The focus goes to the element of the last `JS.push_focus/1`, and then to what
  had it when the modal opened, for an opener that pushed none
  (`assets/js/return_modal_focus.js`). Run it once for each closing: a second
  `JS.pop_focus/1` would take the focus one opener too far back (D547).
  """
  def hide_modal(js \\ %JS{}, id) do
    js
    |> conceal_modal(id)
    |> JS.pop_focus()
    |> JS.dispatch("stride:return-focus", to: "##{id}")
  end

  @doc """
  Builds the JS commands that take a modal off the screen (backdrop fade-out,
  container transition and scroll-lock release) and leave the return of the focus
  to `hide_modal/2`, which its removal runs.

  It first dispatches `stride:release-focus` on the modal, which
  `assets/js/release_modal_focus.js` answers by blurring the focused field and
  clearing the selection. Without it, Safari leaves the caret where the removed
  field was, at the end of the page, and scrolls down to it.
  """
  def conceal_modal(js \\ %JS{}, id) do
    js
    |> JS.dispatch("stride:release-focus", to: "##{id}")
    |> JS.hide(
      to: "##{id}-bg",
      transition: {"transition-all ease-in duration-200", "opacity-100", "opacity-0"}
    )
    |> hide("##{id}-container")
    |> JS.hide(to: "##{id}", transition: {"block", "block", "hidden"})
    |> JS.remove_attribute("data-scroll-lock", to: "##{id}")
  end

  @doc """
  Translates an error message using gettext.
  """
  def translate_error({msg, opts}) do
    # When using gettext, we typically pass the strings we want
    # to translate as a static argument:
    #
    #     # Translate the number of files with plural rules
    #     dngettext("errors", "1 file", "%{count} files", count)
    #
    # However the error messages in our forms and APIs are generated
    # dynamically, so we need to translate them by calling Gettext
    # with our gettext backend as first argument. Translations are
    # available in the errors.po file (as we use the "errors" domain).
    if count = opts[:count] do
      Gettext.dngettext(KanbanWeb.Gettext, "errors", msg, msg, count, opts)
    else
      Gettext.dgettext(KanbanWeb.Gettext, "errors", msg, opts)
    end
  end

  @doc """
  Translates the errors for a field from a keyword list of errors.
  """
  def translate_errors(errors, field) when is_list(errors) do
    for {^field, {msg, opts}} <- errors, do: translate_error({msg, opts})
  end
end
