defmodule AuthmkOAuthProviderWeb.Admin.ClientsLive do
  @moduledoc "A realm's OAuth clients, and a form for a new one."

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProvider.Clients
  alias AuthmkOAuthProviderWeb.Admin.{ClientLive, Console}

  @blank %{"client_id" => "", "name" => "", "kind" => "confidential", "redirect_uris" => ""}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Clients"))
     |> assign(:clients, Clients.list(socket.assigns.realm))
     |> assign(:form, to_form(@blank, as: :client))}
  end

  @impl true
  def handle_event("create", %{"client" => params}, socket) do
    realm = socket.assigns.realm
    attrs = Map.update(params, "redirect_uris", [], &ClientLive.lines/1)

    case Clients.create(realm, attrs) do
      {:ok, client} ->
        :ok = Console.audit(socket, "client.created", %{client_id: client.client_id})

        socket =
          if client.secret,
            do: put_flash(socket, :secret, client.secret),
            else: put_flash(socket, :info, gettext("Client %{id} created.", id: client.client_id))

        {:noreply,
         push_navigate(socket, to: "/admin/realms/#{realm.name}/clients/#{client.client_id}")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, Console.error_text(changeset))
         |> assign(:form, to_form(params, as: :client))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page
      flash={@flash}
      title={gettext("Clients")}
      realm={@realm}
      current={:clients}
      user={@current_user}
    >
      <div class="grid gap-6 lg:grid-cols-[2fr_1fr]">
        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <.table id="clients" rows={@clients} row_id={&"client-#{&1.client_id}"}>
              <:col :let={client} label={gettext("Client ID")}>
                <.link
                  class="link"
                  navigate={"/admin/realms/#{@realm.name}/clients/#{client.client_id}"}
                >
                  {client.client_id}
                </.link>
              </:col>
              <:col :let={client} label={gettext("Name")}>{client.name}</:col>
              <:col :let={client} label={gettext("Type")}>{ClientLive.kind_label(client.kind)}</:col>
              <:col :let={client} label={gettext("Status")}>
                <span class={[
                  "badge badge-sm",
                  if(client.enabled, do: "badge-success", else: "badge-ghost")
                ]}>
                  {if client.enabled, do: gettext("Enabled"), else: gettext("Disabled")}
                </span>
              </:col>
            </.table>
            <p :if={@clients == []} class="py-6 text-center text-sm text-base-content/70">
              {gettext("No clients yet.")}
            </p>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("New client")}</h2>
            <.form for={@form} id="client-form" phx-submit="create">
              <.input
                field={@form[:client_id]}
                label={gettext("Client ID")}
                placeholder={gettext("8 or more characters; random when empty")}
              />
              <.input field={@form[:name]} label={gettext("Name")} />
              <.input
                field={@form[:kind]}
                type="select"
                label={gettext("Type")}
                options={ClientLive.kind_options()}
              />
              <.input
                field={@form[:redirect_uris]}
                type="textarea"
                label={gettext("Redirect URIs, one per line")}
              />
              <.button variant="primary" type="submit" wide>{gettext("Create client")}</.button>
            </.form>
          </div>
        </section>
      </div>
    </Console.page>
    """
  end
end
