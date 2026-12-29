defmodule AuthmkOAuthProviderWeb.Admin.SessionsLive do
  @moduledoc "A realm's sign-in sessions, newest first, and ending them."

  use AuthmkOAuthProviderWeb, :live_view

  import Ecto.Query

  alias AuthmkOAuthProvider.{Realms, Repo}
  alias AuthmkOAuthProvider.Realms.Sessions
  alias AuthmkOAuthProviderWeb.Admin.Console

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(:page_title, gettext("Sessions")) |> load()}
  end

  defp load(socket) do
    sessions = Sessions.list(socket.assigns.realm)
    ids = sessions |> Enum.map(& &1.user_id) |> Enum.uniq()
    users = Authmk.Store.module(Realms.ctx(), :user)
    emails = Repo.all(from(u in users, where: u.id in ^ids, select: {u.id, u.email})) |> Map.new()

    socket
    |> assign(:sessions, sessions)
    |> assign(:devices, Sessions.devices(sessions))
    |> assign(:emails, emails)
  end

  @impl true
  def handle_event("revoke", %{"id" => id}, socket) do
    :ok = Sessions.revoke(socket.assigns.realm, id)
    :ok = Console.audit(socket, "session.ended")
    {:noreply, socket |> put_flash(:info, gettext("Session ended.")) |> load()}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page
      flash={@flash}
      title={gettext("Sessions")}
      realm={@realm}
      current={:sessions}
      user={@current_user}
    >
      <section class="card border border-base-300 bg-base-100">
        <div class="card-body">
          <.table id="sessions" rows={@sessions} row_id={&"session-#{&1.id}"}>
            <:col :let={session} label={gettext("User")}>
              <.link class="link" navigate={"/admin/realms/#{@realm.name}/users/#{session.user_id}"}>
                {@emails[session.user_id]}
              </.link>
            </:col>
            <:col :let={session} label={gettext("Browser")}>
              {@devices[session.id].browser}
              <span :if={@devices[session.id].ip_address} class="text-base-content/70">
                · {@devices[session.id].ip_address}
              </span>
            </:col>
            <:col :let={session} label={gettext("Signed in")}>{session.authenticated_at}</:col>
            <:col :let={session} label={gettext("Last seen")}>{session.last_seen_at}</:col>
            <:col :let={session} label={gettext("Remember me")}>
              {if session.remember_me, do: gettext("Yes"), else: gettext("No")}
            </:col>
            <:action :let={session}>
              <.button size="sm" variant="ghost" phx-click="revoke" phx-value-id={session.id}>
                {gettext("End")}
              </.button>
            </:action>
          </.table>
          <p :if={@sessions == []} class="py-6 text-center text-sm text-base-content/70">
            {gettext("No one is signed in to this realm.")}
          </p>
        </div>
      </section>
    </Console.page>
    """
  end
end
