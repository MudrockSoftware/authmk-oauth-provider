defmodule AuthmkOAuthProviderWeb.Admin.UserLive do
  @moduledoc """
  One member of a realm: their membership, sessions, roles, and groups.
  """

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProvider.{Clients, Groups, Roles, Users}
  alias AuthmkOAuthProvider.Realms.{Members, Sessions}
  alias AuthmkOAuthProviderWeb.Admin.Console

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Users.get(socket.assigns.realm, id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That user isn't a member of this realm."))
         |> push_navigate(to: "/admin/realms/#{socket.assigns.realm.name}/users")}

      entry ->
        {:ok, socket |> assign(:page_title, entry.user.email) |> load(entry)}
    end
  end

  defp load(socket, entry) do
    realm = socket.assigns.realm
    user_id = entry.user.id
    groups = Groups.list(realm)
    clients = Map.new(Clients.list(realm), &{&1.id, &1.client_id})

    socket
    |> assign(:entry, entry)
    |> assign(:effective, Roles.effective(realm, user_id))
    |> assign(:direct_roles, Roles.user_roles(realm, user_id))
    |> assign(:all_roles, Roles.list_all(realm))
    |> assign(:clients, clients)
    |> assign(:groups, groups)
    |> assign(:user_groups, Groups.user_groups(realm, user_id))
    |> assign_sessions(Sessions.list(realm, user_id: user_id))
  end

  defp assign_sessions(socket, sessions),
    do: socket |> assign(:sessions, sessions) |> assign(:devices, Sessions.devices(sessions))

  defp reload(socket),
    do: load(socket, Users.get(socket.assigns.realm, socket.assigns.entry.user.id))

  # Admins can't lock themselves out of the console.
  @impl true
  def handle_event(event, _params, %{assigns: %{realm: %{name: "master"}}} = socket)
      when event in ["toggle_enabled", "remove"] and
             socket.assigns.entry.user.id == socket.assigns.current_user.id,
      do:
        {:noreply,
         put_flash(socket, :error, gettext("You can't disable or remove yourself here."))}

  def handle_event("toggle_enabled", _params, socket) do
    %{realm: realm, entry: entry} = socket.assigns
    enabled = not entry.member.enabled
    {:ok, _member} = Members.set_enabled(realm, entry.user.id, enabled)
    if not enabled, do: :ok = Sessions.revoke_user(realm, entry.user.id)

    :ok =
      Console.audit(socket, if(enabled, do: "user.enabled", else: "user.disabled"), %{},
        user_id: entry.user.id
      )

    {:noreply,
     socket
     |> put_flash(
       :info,
       if(enabled, do: gettext("User enabled."), else: gettext("User disabled."))
     )
     |> reload()}
  end

  def handle_event("sign_out", _params, socket) do
    :ok = Sessions.revoke_user(socket.assigns.realm, socket.assigns.entry.user.id)
    :ok = Console.audit(socket, "user.signed_out", %{}, user_id: socket.assigns.entry.user.id)
    {:noreply, socket |> put_flash(:info, gettext("Signed out of this realm.")) |> reload()}
  end

  def handle_event("remove", _params, socket) do
    %{realm: realm, entry: entry} = socket.assigns
    :ok = Sessions.revoke_user(realm, entry.user.id)
    {:ok, _member} = Members.remove(realm, entry.user.id)

    :ok =
      Console.audit(socket, "user.removed", %{email: entry.user.email}, user_id: entry.user.id)

    {:noreply,
     socket
     |> put_flash(:info, gettext("%{email} is no longer a member.", email: entry.user.email))
     |> push_navigate(to: "/admin/realms/#{realm.name}/users")}
  end

  def handle_event("grant_role", %{"role_id" => role_id}, socket) do
    with %{} = role <- Roles.get(socket.assigns.realm, role_id),
         :ok <- Roles.grant(socket.assigns.realm, socket.assigns.entry.user.id, role) do
      user_id = socket.assigns.entry.user.id
      :ok = Console.audit(socket, "user.role_granted", %{role: role.name}, user_id: user_id)
      {:noreply, reload(socket)}
    else
      _invalid -> {:noreply, socket}
    end
  end

  def handle_event("revoke_role", %{"id" => role_id}, socket) do
    with %{} = role <- Roles.get(socket.assigns.realm, role_id),
         do: revoked(socket, role)

    {:noreply, reload(socket)}
  end

  def handle_event("join_group", %{"group_id" => group_id}, socket) do
    with %{} = group <- Groups.get(socket.assigns.realm, group_id),
         do: joined(socket, group)

    {:noreply, reload(socket)}
  end

  def handle_event("leave_group", %{"id" => group_id}, socket) do
    with %{} = group <- Groups.get(socket.assigns.realm, group_id),
         do: left(socket, group)

    {:noreply, reload(socket)}
  end

  def handle_event("revoke_session", %{"id" => id}, socket) do
    :ok = Sessions.revoke(socket.assigns.realm, id)
    :ok = Console.audit(socket, "session.ended", %{}, user_id: socket.assigns.entry.user.id)
    {:noreply, reload(socket)}
  end

  defp revoked(socket, role) do
    user_id = socket.assigns.entry.user.id
    :ok = Roles.revoke(user_id, role)
    Console.audit(socket, "user.role_revoked", %{role: role.name}, user_id: user_id)
  end

  defp joined(socket, group) do
    user_id = socket.assigns.entry.user.id
    :ok = Groups.join(group, user_id)
    Console.audit(socket, "user.group_joined", %{group: group.name}, user_id: user_id)
  end

  defp left(socket, group) do
    user_id = socket.assigns.entry.user.id
    :ok = Groups.leave(group, user_id)
    Console.audit(socket, "user.group_left", %{group: group.name}, user_id: user_id)
  end

  defp role_label(role, clients) do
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
      title={@entry.user.email}
      realm={@realm}
      current={:users}
      user={@current_user}
    >
      <div class="grid gap-6 xl:grid-cols-2">
        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Account")}</h2>
            <.list>
              <:item title={gettext("Email")}>
                {@entry.user.email}
                <span :if={@entry.user.email_verified} class="badge badge-sm badge-success ml-2">
                  {gettext("Verified")}
                </span>
              </:item>
              <:item title={gettext("Name")}>{@entry.user.name}</:item>
              <:item title={gettext("Username")}>{Map.get(@entry.user, :username)}</:item>
              <:item title={gettext("Two-factor authentication")}>
                {if Map.get(@entry.user, :two_factor_enabled), do: gettext("On"), else: gettext("Off")}
              </:item>
              <:item title={gettext("Status")}>
                {if @entry.member.enabled, do: gettext("Enabled"), else: gettext("Disabled")}
              </:item>
            </.list>
            <div class="flex flex-wrap gap-2">
              <.button id="toggle-enabled" variant="outline" phx-click="toggle_enabled">
                {if @entry.member.enabled, do: gettext("Disable"), else: gettext("Enable")}
              </.button>
              <.button id="sign-out-user" variant="outline" phx-click="sign_out">
                {gettext("Sign out everywhere")}
              </.button>
              <.button
                id="remove-user"
                variant="error"
                phx-click="remove"
                data-confirm={gettext("Remove %{email} from this realm?", email: @entry.user.email)}
              >
                {gettext("Remove from realm")}
              </.button>
            </div>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Roles")}</h2>
            <p class="text-sm text-base-content/70">
              {gettext("Held in the end, with groups, default roles, and composites:")}
            </p>
            <div id="effective-roles" class="flex flex-wrap gap-1">
              <span :for={name <- @effective.realm} class="badge badge-outline">{name}</span>
              <%= for {client, names} <- @effective.clients, name <- names do %>
                <span class="badge badge-outline">{client}: {name}</span>
              <% end %>
            </div>
            <h3 class="mt-2 font-medium">{gettext("Given directly")}</h3>
            <ul id="direct-roles" class="space-y-1">
              <li :for={role <- @direct_roles} class="flex items-center justify-between gap-2">
                <span>{role_label(role, @clients)}</span>
                <.button
                  size="sm"
                  variant="ghost"
                  phx-click="revoke_role"
                  phx-value-id={role.id}
                  aria-label={gettext("Take back %{role}", role: role.name)}
                >
                  <.icon name="lucide-x" class="size-4" />
                </.button>
              </li>
            </ul>
            <form id="grant-role-form" phx-submit="grant_role" class="flex gap-2">
              <label for="grant-role-select" class="sr-only">{gettext("Role")}</label>
              <select id="grant-role-select" name="role_id" class="select flex-1">
                <option :for={role <- @all_roles} value={role.id}>
                  {role_label(role, @clients)}
                </option>
              </select>
              <.button type="submit" variant="outline">{gettext("Give role")}</.button>
            </form>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Groups")}</h2>
            <ul id="user-groups" class="space-y-1">
              <li :for={group <- @user_groups} class="flex items-center justify-between gap-2">
                <span>{Groups.path(group, @groups)}</span>
                <.button
                  size="sm"
                  variant="ghost"
                  phx-click="leave_group"
                  phx-value-id={group.id}
                  aria-label={gettext("Leave %{group}", group: group.name)}
                >
                  <.icon name="lucide-x" class="size-4" />
                </.button>
              </li>
            </ul>
            <form id="join-group-form" phx-submit="join_group" class="flex gap-2">
              <label for="join-group-select" class="sr-only">{gettext("Group")}</label>
              <select id="join-group-select" name="group_id" class="select flex-1">
                <option :for={group <- @groups} value={group.id}>
                  {Groups.path(group, @groups)}
                </option>
              </select>
              <.button type="submit" variant="outline">{gettext("Add to group")}</.button>
            </form>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Sessions")}</h2>
            <.table id="user-sessions" rows={@sessions}>
              <:col :let={session} label={gettext("Browser")}>
                {@devices[session.id].browser}
                <span :if={@devices[session.id].ip_address} class="text-base-content/70">
                  · {@devices[session.id].ip_address}
                </span>
              </:col>
              <:col :let={session} label={gettext("Signed in")}>{session.authenticated_at}</:col>
              <:col :let={session} label={gettext("Last seen")}>{session.last_seen_at}</:col>
              <:action :let={session}>
                <.button
                  size="sm"
                  variant="ghost"
                  phx-click="revoke_session"
                  phx-value-id={session.id}
                >
                  {gettext("End")}
                </.button>
              </:action>
            </.table>
            <p :if={@sessions == []} class="text-sm text-base-content/70">
              {gettext("No sessions in this realm.")}
            </p>
          </div>
        </section>
      </div>
    </Console.page>
    """
  end
end
