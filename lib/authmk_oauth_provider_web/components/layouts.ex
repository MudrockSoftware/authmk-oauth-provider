defmodule AuthmkOAuthProviderWeb.Layouts do
  @moduledoc """
  Page shells: `app/1` (the server's own pages), `auth/1` (a realm's
  sign-in pages), and `console/1` (the admin and account consoles), with
  the flash group and theme switch they share.
  """
  use AuthmkOAuthProviderWeb, :html

  alias AuthmkOAuthProvider.Realms.Branding

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <header class="navbar border-b border-base-300 bg-base-100 px-4 sm:px-6 lg:px-8">
      <div class="flex-1">
        <a href="/" class="flex w-fit items-center gap-2 rounded-field font-semibold">
          <.icon name="lucide-key-round" class="size-5 text-primary" />
          <span>{gettext("Identity provider")}</span>
        </a>
      </div>
      <div class="flex-none">
        <.theme_toggle />
      </div>
    </header>

    <main class="px-4 py-16 sm:px-6 lg:px-8">
      <div class="mx-auto max-w-2xl space-y-4">
        {render_slot(@inner_block)}
      </div>
    </main>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  The shell of a realm's sign-in pages (sign-in, consent, sign-out): the
  realm's name, one centred card, and the theme switch. Works without
  JavaScript.

  ## Examples

      <Layouts.auth flash={@flash} realm_name="Acme">
        <h1>Sign in</h1>
      </Layouts.auth>
  """
  attr :flash, :map, required: true
  attr :realm_name, :string, required: true, doc: "the realm's display name"

  attr :locale_links, :list,
    default: [],
    doc: "`{code, name, href, current?}` for the language picker"

  attr :branding, Branding,
    default: nil,
    doc: "the realm's logo and colours"

  slot :inner_block, required: true

  def auth(assigns) do
    assigns =
      assign(assigns,
        brand_style: Branding.css_variables(assigns.branding),
        logo_url: assigns.branding && assigns.branding.logo_url
      )

    ~H"""
    <div
      class="flex min-h-screen flex-col bg-base-200"
      data-brand={@brand_style && "true"}
      style={@brand_style}
    >
      <.skip_link />
      <header class="flex items-center justify-between gap-4 px-4 py-4 sm:px-6">
        <p class="flex items-center gap-2 font-semibold">
          <img
            :if={@logo_url}
            id="realm-logo"
            src={@logo_url}
            alt=""
            referrerpolicy="no-referrer"
            class="h-8 w-auto max-w-32 object-contain"
          />
          <.icon :if={!@logo_url} name="lucide-shield-check" class="size-5 text-primary" />
          <span id="realm-name">{@realm_name}</span>
        </p>
        <.theme_toggle />
      </header>

      <main id="main-content" class="flex flex-1 justify-center px-4 py-8 sm:py-16">
        <div class="card h-fit w-full max-w-sm border border-base-300 bg-base-100">
          <div class="card-body gap-6 p-6 sm:p-8">
            {render_slot(@inner_block)}
          </div>
        </div>
      </main>

      <footer :if={@locale_links != []} class="px-4 pb-8">
        <nav aria-label={gettext("Language")} id="locale-picker">
          <ul class="flex flex-wrap justify-center gap-4 text-sm">
            <li :for={{code, name, href, current?} <- @locale_links}>
              <a
                id={"locale-#{code}"}
                href={href}
                lang={code}
                hreflang={code}
                aria-current={current? && "true"}
                class={["link", if(current?, do: "font-semibold no-underline", else: "link-hover")]}
              >
                {name}
              </a>
            </li>
          </ul>
        </nav>
      </footer>

      <.flash_group flash={@flash} />
    </div>
    """
  end

  @doc """
  The consoles' shell (the design guide's SaaS shell): a sidebar that
  collapses into a drawer on small screens, a top bar with the page title
  and account menu, and the content. `density="compact"` tightens controls
  for heavy data work. The drawer works without JavaScript.

  ## Examples

      <Layouts.console flash={@flash} title="Clients" nav={[{"Clients", ~p"/admin", "lucide-boxes", true}]}>
        <:account>Ada Lovelace</:account>
        ...
      </Layouts.console>
  """
  attr :flash, :map, required: true
  attr :title, :string, required: true
  attr :product, :string, default: nil, doc: "the name above the navigation"

  attr :nav, :list,
    default: [],
    doc: "`{label, path, icon, current?}` entries for the sidebar"

  attr :density, :string, values: ~w(comfortable compact), default: "comfortable"
  slot :account, doc: "the account menu's items"
  slot :actions, doc: "buttons in the top bar"
  slot :inner_block, required: true

  def console(assigns) do
    ~H"""
    <div class="drawer lg:drawer-open" data-density={@density}>
      <input id="console-drawer" type="checkbox" class="drawer-toggle" />
      <div class="drawer-content flex min-h-screen flex-col">
        <.skip_link />
        <header class="navbar sticky top-0 z-10 gap-2 border-b border-base-300 bg-base-100 px-4">
          <label
            for="console-drawer"
            class="btn btn-ghost btn-square lg:hidden"
            aria-label={gettext("Open navigation")}
          >
            <.icon name="lucide-menu" class="size-5" />
          </label>
          <h1 class="flex-1 truncate text-xl font-semibold">{@title}</h1>
          <div :if={@actions != []} class="flex items-center gap-2">{render_slot(@actions)}</div>
          <.theme_toggle />
          <details :if={@account != []} id="account-menu" class="dropdown dropdown-end">
            <summary class="btn btn-ghost btn-square" aria-label={gettext("Account")}>
              <.icon name="lucide-circle-user" class="size-5" />
            </summary>
            <div class="dropdown-content z-20 mt-2 w-56 rounded-box border border-base-300 bg-base-100 p-2 shadow-lg">
              {render_slot(@account)}
            </div>
          </details>
        </header>
        <main id="main-content" class="flex-1 p-4 sm:p-6 lg:p-8">
          {render_slot(@inner_block)}
        </main>
      </div>
      <div class="drawer-side z-20">
        <label
          for="console-drawer"
          class="drawer-overlay"
          aria-label={gettext("Close navigation")}
        />
        <nav
          aria-label={gettext("Main")}
          class="flex min-h-full w-64 flex-col gap-2 border-r border-base-300 bg-base-200 p-4"
        >
          <p :if={@product} class="flex items-center gap-2 px-2 py-1 font-semibold">
            <.icon name="lucide-shield-check" class="size-5 text-primary" />
            {@product}
          </p>
          <ul class="menu w-full p-0">
            <li :for={{label, path, icon, current?} <- @nav}>
              <.link
                navigate={path}
                class={[current? && "menu-active"]}
                aria-current={current? && "page"}
              >
                <.icon name={icon} class="size-4" />
                {label}
              </.link>
            </li>
          </ul>
        </nav>
      </div>
      <.flash_group flash={@flash} />
    </div>
    """
  end

  # WCAG 2.4.1: keyboard users jump past the header.
  defp skip_link(assigns) do
    ~H"""
    <a
      href="#main-content"
      class="sr-only z-50 rounded-field bg-base-100 px-4 py-2 focus:not-sr-only focus:absolute focus:left-4 focus:top-4"
    >
      {gettext("Skip to content")}
    </a>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="lucide-refresh-cw" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="lucide-refresh-cw" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  The theme switch: system, light (`mudrock`), or dark (`mudrock-dark`).

  "System" removes `data-theme`, so daisyUI's `prefersdark` theme follows
  the operating system. See <head> in root.html.heex, which applies a
  saved choice before the page is drawn.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div
      id="theme-toggle"
      role="group"
      aria-label={gettext("Theme")}
      class="relative flex flex-row items-center rounded-full border border-base-300 bg-base-200"
    >
      <div class="absolute left-0 h-full w-1/3 rounded-full border border-base-300 bg-base-100 transition-[left] duration-200 ease-out-brand [[data-theme=mudrock]_&]:left-1/3 [[data-theme=mudrock-dark]_&]:left-2/3" />

      <button
        :for={
          {theme, icon, label} <- [
            {"system", "lucide-monitor", gettext("System theme")},
            {"mudrock", "lucide-sun", gettext("Light theme")},
            {"mudrock-dark", "lucide-moon", gettext("Dark theme")}
          ]
        }
        type="button"
        class="relative flex w-1/3 cursor-pointer p-2 opacity-75 hover:opacity-100"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme={theme}
        aria-label={label}
        title={label}
      >
        <.icon name={icon} class="size-4" />
      </button>
    </div>
    """
  end
end
