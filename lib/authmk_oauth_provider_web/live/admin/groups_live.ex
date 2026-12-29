defmodule AuthmkOAuthProviderWeb.Admin.GroupsLive do
  @moduledoc "A realm's groups: the tree, each group's roles, and new groups."

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProvider.{Clients, Groups, Roles}
  alias AuthmkOAuthProviderWeb.Admin.Console

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(:page_title, gettext("Groups")) |> load()}
  end

  defp load(socket) do
    realm = socket.assigns.realm
    groups = Groups.list(realm)

    socket
    |> assign(:groups, Enum.sort_by(groups, &Groups.path(&1, groups)))
    |> assign(:all_groups, groups)
    |> assign(:roles, Roles.list_all(realm))
    |> assign(:clients, Map.new(Clients.list(realm), &{&1.id, &1.client_id}))
    |> assign(:group_roles, Map.new(groups, &{&1.id, Groups.roles(&1)}))
    |> assign(:counts, Map.new(groups, &{&1.id, length(Groups.member_ids(&1))}))
    |> assign(:form, to_form(%{"name" => "", "parent_id" => ""}, as: :group))
  end

  @impl true
  def handle_event("create", %{"group" => params}, socket) do
    realm = socket.assigns.realm
    parent = if params["parent_id"] not in [nil, ""], do: Groups.get(realm, params["parent_id"])

    case Groups.create(realm, Map.take(params, ["name", "default"]), parent) do
      {:ok, group} ->
        :ok = Console.audit(socket, "group.created", %{group: group.name})
        message = gettext("Group %{name} created.", name: group.name)
        {:noreply, socket |> put_flash(:info, message) |> load()}

      {:error, changeset} ->
        {:noreply, put_flash(socket, :error, Console.error_text(changeset))}
    end
  end

  def handle_event("toggle_default", %{"id" => id}, socket) do
    with %{} = group <- group(socket, id) do
      {:ok, _group} = Groups.update(group, %{default: not group.default})

      :ok =
        Console.audit(socket, "group.updated", %{group: group.name, default: not group.default})
    end

    {:noreply, load(socket)}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    with %{} = group <- group(socket, id) do
      {:ok, _group} = Groups.delete(group)
      :ok = Console.audit(socket, "group.deleted", %{group: group.name})
    end

    {:noreply, load(socket)}
  end

  def handle_event("grant", %{"group" => id, "role_id" => role_id}, socket) do
    with %{} = group <- group(socket, id),
         %{} = role <- Roles.get(socket.assigns.realm, role_id),
         :ok <- Groups.grant(group, role) do
      :ok = Console.audit(socket, "group.role_granted", %{group: group.name, role: role.name})
    end

    {:noreply, load(socket)}
  end

  def handle_event("revoke", %{"id" => id, "role" => role_id}, socket) do
    with %{} = group <- group(socket, id),
         %{} = role <- Roles.get(socket.assigns.realm, role_id) do
      :ok = Groups.revoke(group, role)
      :ok = Console.audit(socket, "group.role_revoked", %{group: group.name, role: role.name})
    end

    {:noreply, load(socket)}
  end

  defp group(socket, id), do: Groups.get(socket.assigns.realm, id)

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
      title={gettext("Groups")}
      realm={@realm}
      current={:groups}
      user={@current_user}
    >
      <div class="grid gap-6 lg:grid-cols-[2fr_1fr]">
        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <p class="text-sm text-base-content/70">
              {gettext(
                "Members of a group hold its roles and the roles of the groups it's in. New members join the default groups."
              )}
            </p>
            <ul id="groups" class="divide-y divide-base-300">
              <li :for={group <- @groups} id={"group-#{group.id}"} class="space-y-2 py-3">
                <div class="flex items-center justify-between gap-2">
                  <div>
                    <span class="font-medium">{Groups.path(group, @all_groups)}</span>
                    <span class="ml-2 text-sm text-base-content/70">
                      {ngettext("1 member", "%{count} members", @counts[group.id])}
                    </span>
                    <span :if={group.default} class="badge badge-sm badge-primary ml-2">
                      {gettext("Default")}
                    </span>
                  </div>
                  <div class="flex gap-1">
                    <.button
                      size="sm"
                      variant="ghost"
                      phx-click="toggle_default"
                      phx-value-id={group.id}
                    >
                      {if group.default, do: gettext("Not default"), else: gettext("Make default")}
                    </.button>
                    <.button
                      size="sm"
                      variant="ghost"
                      phx-click="delete"
                      phx-value-id={group.id}
                      data-confirm={
                        gettext("Delete %{name} and the groups inside it?", name: group.name)
                      }
                      aria-label={gettext("Delete %{name}", name: group.name)}
                    >
                      <.icon name="lucide-trash-2" class="size-4" />
                    </.button>
                  </div>
                </div>
                <div class="flex flex-wrap items-center gap-1">
                  <span :for={role <- @group_roles[group.id]} class="badge badge-outline gap-1">
                    {label(role, @clients)}
                    <button
                      type="button"
                      phx-click="revoke"
                      phx-value-id={group.id}
                      phx-value-role={role.id}
                      aria-label={gettext("Remove %{name}", name: role.name)}
                    >
                      <.icon name="lucide-x" class="size-3" />
                    </button>
                  </span>
                  <form id={"group-role-form-#{group.id}"} phx-submit="grant" class="flex gap-1">
                    <input type="hidden" name="group" value={group.id} />
                    <label for={"group-role-select-#{group.id}"} class="sr-only">{gettext("Role")}</label>
                    <select
                      id={"group-role-select-#{group.id}"}
                      name="role_id"
                      class="select select-sm"
                    >
                      <option :for={role <- @roles} value={role.id}>{label(role, @clients)}</option>
                    </select>
                    <.button size="sm" variant="outline" type="submit">{gettext("Give role")}</.button>
                  </form>
                </div>
              </li>
            </ul>
            <p :if={@groups == []} class="py-6 text-center text-sm text-base-content/70">
              {gettext("No groups yet.")}
            </p>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("New group")}</h2>
            <.form for={@form} id="group-form" phx-submit="create">
              <.input field={@form[:name]} label={gettext("Name")} required />
              <.input
                field={@form[:parent_id]}
                type="select"
                label={gettext("Inside")}
                prompt={gettext("(top level)")}
                options={Enum.map(@groups, &{Groups.path(&1, @all_groups), &1.id})}
              />
              <.input field={@form[:default]} type="checkbox" label={gettext("Default group")} />
              <.button variant="primary" type="submit" wide>{gettext("Create group")}</.button>
            </.form>
          </div>
        </section>
      </div>
    </Console.page>
    """
  end
end
