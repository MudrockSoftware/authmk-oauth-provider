defmodule AuthmkOAuthProviderWeb.Admin.RealmsLive do
  @moduledoc "The admin console's start page: the realms, and a form for a new one."

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProvider.Realms
  alias AuthmkOAuthProvider.Realms.Realm
  alias AuthmkOAuthProviderWeb.Admin.Console

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Realms"))
     |> assign(:realms, Realms.list())
     |> assign(:form, to_form(Realm.changeset(%Realm{}, %{})))}
  end

  @impl true
  def handle_event("validate", %{"realm" => params}, socket) do
    changeset = Realm.changeset(%Realm{}, params)
    {:noreply, assign(socket, :form, to_form(changeset, action: :validate))}
  end

  def handle_event("create", %{"realm" => params}, socket) do
    case Realms.create(Map.take(params, ["name", "display_name"])) do
      {:ok, realm} ->
        :ok =
          AuthmkOAuthProvider.AdminEvents.record(
            realm,
            socket.assigns.current_user,
            "realm.created",
            %{
              name: realm.name
            }
          )

        {:noreply,
         socket
         |> put_flash(:info, gettext("Realm %{name} created.", name: realm.name))
         |> push_navigate(to: ~p"/admin/realms/#{realm.name}")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, action: :insert))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page flash={@flash} title={gettext("Realms")} current={:realms} user={@current_user}>
      <div class="grid gap-6 lg:grid-cols-[2fr_1fr]">
        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Realms")}</h2>
            <.table id="realms" rows={@realms} row_id={&"realm-#{&1.name}"}>
              <:col :let={realm} label={gettext("Name")}>
                <.link class="link" navigate={~p"/admin/realms/#{realm.name}"}>{realm.name}</.link>
              </:col>
              <:col :let={realm} label={gettext("Display name")}>{realm.display_name}</:col>
              <:col :let={realm} label={gettext("Status")}>
                <span class={[
                  "badge badge-sm",
                  if(realm.enabled, do: "badge-success", else: "badge-ghost")
                ]}>
                  {if realm.enabled, do: gettext("Enabled"), else: gettext("Disabled")}
                </span>
              </:col>
            </.table>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("New realm")}</h2>
            <.form for={@form} id="realm-form" phx-change="validate" phx-submit="create">
              <.input field={@form[:name]} label={gettext("Name")} required />
              <.input field={@form[:display_name]} label={gettext("Display name")} />
              <.button variant="primary" type="submit" wide>{gettext("Create realm")}</.button>
            </.form>
          </div>
        </section>
      </div>
    </Console.page>
    """
  end
end
