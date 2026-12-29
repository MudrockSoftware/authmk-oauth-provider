defmodule AuthmkOAuthProviderWeb.Admin.MappersLive do
  @moduledoc """
  A realm's claim mappers, for every client. Each client's own are on its
  page.
  """

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProviderWeb.Admin.{Console, MapperSection}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket |> assign(:page_title, gettext("Claim mappers")) |> MapperSection.assign_mappers()}
  end

  @impl true
  def handle_event(event, params, socket), do: MapperSection.handle(event, params, socket)

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page
      flash={@flash}
      title={gettext("Claim mappers")}
      realm={@realm}
      current={:mappers}
      user={@current_user}
    >
      <section class="card border border-base-300 bg-base-100">
        <div class="card-body">
          <p class="text-sm text-base-content/70">
            {gettext(
              "Mappers add claims to the tokens of every client in the realm. A client's own mappers, on its page, win over these."
            )}
          </p>
          <MapperSection.section mappers={@mappers} form={@mapper_form} />
        </div>
      </section>
    </Console.page>
    """
  end
end
