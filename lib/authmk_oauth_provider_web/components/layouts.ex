defmodule AuthmkOAuthProviderWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use AuthmkOAuthProviderWeb, :html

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
