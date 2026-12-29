defmodule AuthmkOAuthProviderWeb.Admin.RolesLive do
  @moduledoc """
  A realm's realm roles: default roles, composites, and new ones. Client
  roles are on each client's page.
  """

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProvider.{Clients, Roles}
  alias AuthmkOAuthProviderWeb.Admin.Console

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(:page_title, gettext("Roles")) |> load()}
  end

  defp load(socket) do
    realm = socket.assigns.realm
    roles = Roles.list(realm)

    socket
    |> assign(:roles, roles)
    |> assign(:all_roles, Roles.list_all(realm))
    |> assign(:clients, Map.new(Clients.list(realm), &{&1.id, &1.client_id}))
    |> assign(:composites, Map.new(roles, &{&1.id, Roles.composites(&1)}))
    |> assign(:form, to_form(%{"name" => "", "description" => ""}, as: :role))
  end

  @impl true
  def handle_event("create", %{"role" => params}, socket) do
    case Roles.create(socket.assigns.realm, params) do
      {:ok, role} ->
        :ok = Console.audit(socket, "role.created", %{role: role.name})
        message = gettext("Role %{name} created.", name: role.name)
        {:noreply, socket |> put_flash(:info, message) |> load()}

      {:error, changeset} ->
        {:noreply, put_flash(socket, :error, Console.error_text(changeset))}
    end
  end

  def handle_event("toggle_default", %{"id" => id}, socket) do
    with %{} = role <- role(socket, id) do
      {:ok, _role} = Roles.update(role, %{default: not role.default})
      :ok = Console.audit(socket, "role.updated", %{role: role.name, default: not role.default})
    end

    {:noreply, load(socket)}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    with %{} = role <- role(socket, id) do
      {:ok, _role} = Roles.delete(role)
      :ok = Console.audit(socket, "role.deleted", %{role: role.name})
    end

    {:noreply, load(socket)}
  end

  def handle_event("add_composite", %{"role" => id, "child_id" => child_id}, socket) do
    with %{} = role <- role(socket, id),
         %{} = child <- role(socket, child_id),
         :ok <- Roles.add_composite(role, child) do
      :ok = Console.audit(socket, "role.composite_added", %{role: role.name, child: child.name})
    end

    {:noreply, load(socket)}
  end

  def handle_event("remove_composite", %{"id" => id, "child" => child_id}, socket) do
    with %{} = role <- role(socket, id),
         %{} = child <- role(socket, child_id) do
      :ok = Roles.remove_composite(role, child)
      :ok = Console.audit(socket, "role.composite_removed", %{role: role.name, child: child.name})
    end

    {:noreply, load(socket)}
  end

  defp role(socket, id), do: Roles.get(socket.assigns.realm, id)

  defp label(role, clients) do
    case role.oauth_client_id do
      nil -> role.name
      client -> "#{clients[client]}: #{role.name}"
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page
      flash={@flash}
      title={gettext("Roles")}
      realm={@realm}
      current={:roles}
      user={@current_user}
    >
      <div class="grid gap-6 lg:grid-cols-[2fr_1fr]">
        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <p class="text-sm text-base-content/70">
              {gettext(
                "Every member holds the default roles. A composite role also gives the roles it contains. Client roles are on each client's page."
              )}
            </p>
            <ul id="roles" class="divide-y divide-base-300">
              <li :for={role <- @roles} id={"role-#{role.id}"} class="space-y-2 py-3">
                <div class="flex items-center justify-between gap-2">
                  <div>
                    <span class="font-medium">{role.name}</span>
                    <span :if={role.default} class="badge badge-sm badge-primary ml-2">
                      {gettext("Default")}
                    </span>
                    <p :if={role.description} class="text-sm text-base-content/70">
                      {role.description}
                    </p>
                  </div>
                  <div class="flex gap-1">
                    <.button
                      size="sm"
                      variant="ghost"
                      phx-click="toggle_default"
                      phx-value-id={role.id}
                    >
                      {if role.default, do: gettext("Not default"), else: gettext("Make default")}
                    </.button>
                    <.button
                      size="sm"
                      variant="ghost"
                      phx-click="delete"
                      phx-value-id={role.id}
                      data-confirm={gettext("Delete the role %{name}?", name: role.name)}
                      aria-label={gettext("Delete %{name}", name: role.name)}
                    >
                      <.icon name="lucide-trash-2" class="size-4" />
                    </.button>
                  </div>
                </div>
                <div class="flex flex-wrap items-center gap-1">
                  <span
                    :for={child <- @composites[role.id]}
                    class="badge badge-outline gap-1"
                  >
                    {label(child, @clients)}
                    <button
                      type="button"
                      phx-click="remove_composite"
                      phx-value-id={role.id}
                      phx-value-child={child.id}
                      aria-label={gettext("Remove %{name}", name: child.name)}
                    >
                      <.icon name="lucide-x" class="size-3" />
                    </button>
                  </span>
                  <form id={"composite-form-#{role.id}"} phx-submit="add_composite" class="flex gap-1">
                    <input type="hidden" name="role" value={role.id} />
                    <label for={"composite-select-#{role.id}"} class="sr-only">
                      {gettext("Contained role")}
                    </label>
                    <select
                      id={"composite-select-#{role.id}"}
                      name="child_id"
                      class="select select-sm"
                    >
                      <option :for={other <- @all_roles} :if={other.id != role.id} value={other.id}>
                        {label(other, @clients)}
                      </option>
                    </select>
                    <.button size="sm" variant="outline" type="submit">{gettext("Contain")}</.button>
                  </form>
                </div>
              </li>
            </ul>
            <p :if={@roles == []} class="py-6 text-center text-sm text-base-content/70">
              {gettext("No roles yet.")}
            </p>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("New role")}</h2>
            <.form for={@form} id="role-form" phx-submit="create">
              <.input field={@form[:name]} label={gettext("Name")} required />
              <.input field={@form[:description]} label={gettext("Description")} />
              <.button variant="primary" type="submit" wide>{gettext("Create role")}</.button>
            </.form>
          </div>
        </section>
      </div>
    </Console.page>
    """
  end
end
