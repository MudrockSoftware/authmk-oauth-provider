defmodule AuthmkOAuthProviderWeb.Admin.EventsLive do
  @moduledoc """
  A realm's audit log, newest first: admins' changes in the console
  (`admin.*`) and what authmk records, like sign-ins and failed ones.
  """

  use AuthmkOAuthProviderWeb, :live_view

  import Ecto.Query

  alias AuthmkOAuthProvider.{AdminEvents, Realms, Repo}
  alias AuthmkOAuthProviderWeb.Admin.Console

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(:page_title, gettext("Events")) |> assign(:filter, "") |> load()}
  end

  defp load(socket) do
    filter = String.trim(socket.assigns.filter)
    filters = if filter == "", do: [limit: 100], else: [limit: 100, event: filter]
    %{events: events, total: total} = AdminEvents.list(socket.assigns.realm, filters)

    ids =
      events
      |> Enum.flat_map(&[&1.user_id, &1.actor_id])
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.flat_map(&uuid/1)

    users = Authmk.Store.module(Realms.ctx(), :user)
    emails = Repo.all(from(u in users, where: u.id in ^ids, select: {u.id, u.email})) |> Map.new()

    socket |> assign(:events, events) |> assign(:total, total) |> assign(:emails, emails)
  end

  defp uuid(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> [id]
      :error -> []
    end
  end

  @impl true
  def handle_event("filter", %{"event" => filter}, socket),
    do: {:noreply, socket |> assign(:filter, filter) |> load()}

  defp details(metadata) when map_size(metadata) == 0, do: ""

  defp details(metadata),
    do: Enum.map_join(metadata, ", ", fn {key, value} -> "#{key}: #{format(value)}" end)

  defp format(value) when is_list(value), do: Enum.join(value, " ")

  defp format(value) when is_binary(value) or is_number(value) or is_boolean(value),
    do: to_string(value)

  defp format(value), do: inspect(value)

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page
      flash={@flash}
      title={gettext("Events")}
      realm={@realm}
      current={:events}
      user={@current_user}
    >
      <section class="card border border-base-300 bg-base-100">
        <div class="card-body">
          <form id="event-filter" phx-change="filter" phx-submit="filter" class="flex gap-2">
            <label for="event-filter-input" class="sr-only">{gettext("Event name")}</label>
            <input
              id="event-filter-input"
              type="search"
              name="event"
              value={@filter}
              phx-debounce="300"
              placeholder={gettext("Exact event name, like admin.user.disabled")}
              class="input w-full"
            />
          </form>
          <p class="text-sm text-base-content/70">
            {gettext("Showing %{shown} of %{total}. Events are kept for 90 days.",
              shown: length(@events),
              total: @total
            )}
          </p>
          <.table id="events" rows={@events} row_id={&"event-#{&1.id}"}>
            <:col :let={event} label={gettext("When")}>
              {Calendar.strftime(event.created_at, "%Y-%m-%d %H:%M:%S")}
            </:col>
            <:col :let={event} label={gettext("Event")}>
              <code class="text-sm">{event.event}</code>
            </:col>
            <:col :let={event} label={gettext("By")}>
              {@emails[event.actor_id] || event.actor_id}
            </:col>
            <:col :let={event} label={gettext("User")}>
              {@emails[event.user_id] || event.user_id}
            </:col>
            <:col :let={event} label={gettext("Details")}>
              <span class="text-sm">{details(event.metadata)}</span>
            </:col>
          </.table>
          <p :if={@events == []} class="py-6 text-center text-sm text-base-content/70">
            {gettext("No events.")}
          </p>
        </div>
      </section>
    </Console.page>
    """
  end
end
