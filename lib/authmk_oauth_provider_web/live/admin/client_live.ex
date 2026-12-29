defmodule AuthmkOAuthProviderWeb.Admin.ClientLive do
  @moduledoc "One OAuth client: its settings, scopes, secret, roles, and claim mappers."

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProvider.{Clients, Roles, Scopes}
  alias AuthmkOAuthProviderWeb.Admin.{Console, MapperSection}

  @list_fields ~w(redirect_uris post_logout_redirect_uris web_origins)
  @flags ~w(enabled consent_required standard_flow service_accounts require_pkce)a

  @doc "Non-empty, trimmed lines of a textarea."
  @spec lines(term()) :: [String.t()]
  def lines(text) when is_binary(text),
    do: text |> String.split(~r/\R/) |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

  def lines(_text), do: []

  @doc "The client types, for a select."
  @spec kind_options() :: [{String.t(), String.t()}]
  def kind_options do
    [
      {gettext("Confidential (server-side app with a secret)"), "confidential"},
      {gettext("Public (browser or mobile app)"), "public"},
      {gettext("Bearer-only (API that checks tokens)"), "bearer_only"}
    ]
  end

  @doc "A client type's name."
  @spec kind_label(atom()) :: String.t()
  def kind_label(:confidential), do: gettext("Confidential")
  def kind_label(:public), do: gettext("Public")
  def kind_label(:bearer_only), do: gettext("Bearer-only")

  @impl true
  def mount(%{"client_id" => client_id}, _session, socket) do
    case Clients.get(socket.assigns.realm, client_id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That client doesn't exist."))
         |> push_navigate(to: "/admin/realms/#{socket.assigns.realm.name}/clients")}

      client ->
        {:ok,
         socket
         |> assign(:page_title, client.client_id)
         |> assign(:secret, Phoenix.Flash.get(socket.assigns.flash, :secret))
         |> load(client)}
    end
  end

  defp load(socket, client) do
    socket
    |> assign(:client, client)
    |> assign(:form, to_form(form_params(client), as: :client))
    |> assign(:roles, Roles.list(socket.assigns.realm, client))
    |> assign(:role_form, to_form(%{"name" => "", "description" => ""}, as: :role))
    |> MapperSection.assign_mappers(client)
  end

  defp form_params(client) do
    settings = client.settings

    Map.merge(
      Map.new(
        @list_fields,
        &{&1, Enum.join(Map.fetch!(client, String.to_existing_atom(&1)), "\n")}
      ),
      Map.new(@flags, &{Atom.to_string(&1), Map.fetch!(client, &1)})
    )
    |> Map.merge(%{
      "name" => client.name,
      "client_uri" => client.client_uri,
      "access_token_lifespan" => settings && settings.access_token_lifespan,
      "refresh_token_lifespan" => settings && settings.refresh_token_lifespan
    })
  end

  @impl true
  def handle_event("mapper_" <> _rest = event, params, socket),
    do: MapperSection.handle(event, params, socket, socket.assigns.client)

  def handle_event("save", %{"client" => params}, socket) do
    attrs =
      @list_fields
      |> Enum.reduce(params, &Map.update(&2, &1, [], fn text -> lines(text) end))
      # No scope chosen: the client may ask for any.
      |> Map.update("scopes", [], &Enum.filter(&1, fn scope -> scope in Scopes.all() end))

    case Clients.update(socket.assigns.client, attrs) do
      {:ok, client} ->
        :ok = Console.audit(socket, "client.updated", %{client_id: client.client_id})
        {:noreply, socket |> put_flash(:info, gettext("Client saved.")) |> load(client)}

      {:error, changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, Console.error_text(changeset))
         |> assign(:form, to_form(params, as: :client))}
    end
  end

  def handle_event("rotate_secret", _params, socket) do
    case Clients.rotate_secret(socket.assigns.client) do
      {:ok, client} ->
        :ok = Console.audit(socket, "client.secret_rotated", %{client_id: client.client_id})
        {:noreply, socket |> assign(:secret, client.secret) |> load(client)}

      {:error, :no_secret} ->
        {:noreply, put_flash(socket, :error, gettext("This client has no secret."))}
    end
  end

  def handle_event("delete", _params, socket) do
    :ok = Clients.delete(socket.assigns.client)
    :ok = Console.audit(socket, "client.deleted", %{client_id: socket.assigns.client.client_id})

    {:noreply,
     socket
     |> put_flash(:info, gettext("Client deleted."))
     |> push_navigate(to: "/admin/realms/#{socket.assigns.realm.name}/clients")}
  end

  def handle_event("create_role", %{"role" => params}, socket) do
    case Roles.create(socket.assigns.realm, params, socket.assigns.client) do
      {:ok, role} ->
        client_id = socket.assigns.client.client_id
        :ok = Console.audit(socket, "role.created", %{role: role.name, client_id: client_id})
        {:noreply, load(socket, socket.assigns.client)}

      {:error, changeset} ->
        {:noreply, put_flash(socket, :error, Console.error_text(changeset))}
    end
  end

  def handle_event("delete_role", %{"id" => id}, socket) do
    with %{} = role <- Roles.get(socket.assigns.realm, id) do
      {:ok, _role} = Roles.delete(role)
      :ok = Console.audit(socket, "role.deleted", %{role: role.name})
    end

    {:noreply, load(socket, socket.assigns.client)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page
      flash={Map.delete(@flash, "secret")}
      title={@client.client_id}
      realm={@realm}
      current={:clients}
      user={@current_user}
    >
      <.alert :if={@secret} id="client-secret" kind={:warning} title={gettext("Client secret")}>
        <p>{gettext("Copy it now: it won't be shown again.")}</p>
        <code class="mt-2 block break-all rounded bg-base-200 p-2 font-mono text-sm">{@secret}</code>
      </.alert>

      <div class="grid gap-6 xl:grid-cols-2">
        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Settings")}</h2>
            <p class="text-sm text-base-content/70">
              {kind_label(@client.kind)}
            </p>
            <.form for={@form} id="client-settings-form" phx-submit="save">
              <.input field={@form[:name]} label={gettext("Name")} />
              <.input field={@form[:client_uri]} label={gettext("Home page")} />
              <.input
                field={@form[:redirect_uris]}
                type="textarea"
                label={gettext("Redirect URIs, one per line")}
              />
              <.input
                field={@form[:post_logout_redirect_uris]}
                type="textarea"
                label={gettext("Sign-out redirect URIs, one per line")}
              />
              <.input
                field={@form[:web_origins]}
                type="textarea"
                label={gettext("Web origins, one per line (+ for the redirect URIs' origins)")}
              />
              <.input field={@form[:enabled]} type="checkbox" label={gettext("Enabled")} />
              <.input
                field={@form[:consent_required]}
                type="checkbox"
                label={gettext("Ask users for consent")}
              />
              <.input
                field={@form[:standard_flow]}
                type="checkbox"
                label={gettext("Authorization code flow")}
              />
              <.input
                :if={@client.kind == :confidential}
                field={@form[:service_accounts]}
                type="checkbox"
                label={gettext("Client credentials (service account)")}
              />
              <.input
                :if={@client.kind == :confidential}
                field={@form[:require_pkce]}
                type="checkbox"
                label={gettext("Require PKCE")}
              />
              <fieldset class="fieldset mb-2">
                <legend class="fieldset-legend">{gettext("Scopes it may ask for")}</legend>
                <input type="hidden" name="client[scopes][]" value="" />
                <div id="client-scopes" class="flex flex-wrap gap-x-4 gap-y-1">
                  <label :for={scope <- Scopes.all()} class="label gap-2 text-sm">
                    <input
                      type="checkbox"
                      class="checkbox checkbox-sm"
                      name="client[scopes][]"
                      value={scope}
                      checked={scope in @client.scopes}
                    />
                    <span class="font-mono">{scope}</span>
                  </label>
                </div>
                <p class="label text-xs">{gettext("None chosen: any scope.")}</p>
              </fieldset>
              <.input
                field={@form[:access_token_lifespan]}
                type="number"
                label={gettext("Access token lifespan (seconds, empty for the realm's)")}
              />
              <.input
                field={@form[:refresh_token_lifespan]}
                type="number"
                label={gettext("Refresh token lifespan (seconds, empty for the realm's)")}
              />
              <.button variant="primary" type="submit">{gettext("Save")}</.button>
            </.form>
          </div>
        </section>

        <div class="space-y-6">
          <section class="card border border-base-300 bg-base-100">
            <div class="card-body">
              <h2 class="card-title text-base">{gettext("Roles")}</h2>
              <ul id="client-roles" class="space-y-1">
                <li :for={role <- @roles} class="flex items-center justify-between gap-2">
                  <span>{role.name}</span>
                  <.button
                    size="sm"
                    variant="ghost"
                    phx-click="delete_role"
                    phx-value-id={role.id}
                    data-confirm={gettext("Delete the role %{name}?", name: role.name)}
                    aria-label={gettext("Delete %{name}", name: role.name)}
                  >
                    <.icon name="lucide-trash-2" class="size-4" />
                  </.button>
                </li>
              </ul>
              <.form
                for={@role_form}
                id="client-role-form"
                phx-submit="create_role"
                class="flex items-end gap-2"
              >
                <div class="flex-1">
                  <.input field={@role_form[:name]} label={gettext("New role")} required />
                </div>
                <.button type="submit" variant="outline">{gettext("Add")}</.button>
              </.form>
            </div>
          </section>

          <section class="card border border-base-300 bg-base-100">
            <div class="card-body">
              <h2 class="card-title text-base">{gettext("Credentials")}</h2>
              <p class="text-sm text-base-content/70">
                {gettext("A new secret replaces the old one at once.")}
              </p>
              <div class="flex flex-wrap gap-2">
                <.button
                  :if={@client.kind == :confidential}
                  id="rotate-secret"
                  variant="outline"
                  phx-click="rotate_secret"
                  data-confirm={gettext("Make a new secret? The old one stops working.")}
                >
                  {gettext("New secret")}
                </.button>
                <.button
                  id="delete-client"
                  variant="error"
                  phx-click="delete"
                  data-confirm={gettext("Delete the client %{id}?", id: @client.client_id)}
                >
                  {gettext("Delete client")}
                </.button>
              </div>
            </div>
          </section>
        </div>
      </div>

      <section class="card mt-6 border border-base-300 bg-base-100">
        <div class="card-body">
          <h2 class="card-title text-base">{gettext("Claim mappers")}</h2>
          <p class="text-sm text-base-content/70">
            {gettext("Claims for this client's tokens only. They win over the realm's mappers.")}
          </p>
          <MapperSection.section mappers={@mappers} form={@mapper_form} />
        </div>
      </section>
    </Console.page>
    """
  end
end
