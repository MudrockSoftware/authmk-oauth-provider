defmodule AuthmkOAuthProviderWeb.Admin.UsersLive do
  @moduledoc "A realm's users: search, and adding someone."

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProvider.Users
  alias AuthmkOAuthProviderWeb.Admin.Console

  @blank %{"email" => "", "name" => "", "password" => "", "email_verified" => "false"}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Users"))
     |> assign(:search, "")
     |> assign(:form, to_form(@blank, as: :user))
     |> load()}
  end

  defp load(socket),
    do: assign(socket, :users, Users.list(socket.assigns.realm, socket.assigns.search))

  @impl true
  def handle_event("search", %{"search" => search}, socket),
    do: {:noreply, socket |> assign(:search, search) |> load()}

  def handle_event("add", %{"user" => params}, socket) do
    realm = socket.assigns.realm

    case Users.add(realm, params) do
      {:ok, user, how} ->
        :ok = Console.audit(socket, "user.#{how}", %{email: user.email}, user_id: user.id)

        message =
          if how == :created,
            do: gettext("User %{email} created.", email: user.email),
            else:
              gettext("%{email} already had an account and is now a member.", email: user.email)

        {:noreply,
         socket
         |> put_flash(:info, message)
         |> push_navigate(to: "/admin/realms/#{realm.name}/users/#{user.id}")}

      {:error, :already_member} ->
        {:noreply, put_flash(socket, :error, gettext("That user is already a member."))}

      {:error, error} ->
        {:noreply,
         socket
         |> put_flash(:error, Console.error_text(error))
         |> assign(:form, to_form(Map.put(params, "password", ""), as: :user))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page
      flash={@flash}
      title={gettext("Users")}
      realm={@realm}
      current={:users}
      user={@current_user}
    >
      <div class="grid gap-6 lg:grid-cols-[2fr_1fr]">
        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <form id="user-search" phx-change="search" phx-submit="search" role="search">
              <label for="user-search-input" class="sr-only">{gettext("Search users")}</label>
              <input
                id="user-search-input"
                type="search"
                name="search"
                value={@search}
                phx-debounce="300"
                placeholder={gettext("Search by email, name, or username")}
                class="input w-full"
              />
            </form>
            <.table id="users" rows={@users} row_id={&"user-#{&1.user.id}"}>
              <:col :let={entry} label={gettext("Email")}>
                <.link class="link" navigate={"/admin/realms/#{@realm.name}/users/#{entry.user.id}"}>
                  {entry.user.email}
                </.link>
              </:col>
              <:col :let={entry} label={gettext("Name")}>{entry.user.name}</:col>
              <:col :let={entry} label={gettext("Status")}>
                <span class={[
                  "badge badge-sm",
                  if(entry.member.enabled, do: "badge-success", else: "badge-ghost")
                ]}>
                  {if entry.member.enabled, do: gettext("Enabled"), else: gettext("Disabled")}
                </span>
              </:col>
            </.table>
            <p :if={@users == []} class="py-6 text-center text-sm text-base-content/70">
              {gettext("No users found.")}
            </p>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Add a user")}</h2>
            <p class="text-sm text-base-content/70">
              {gettext(
                "Without a password, the user signs in another way, or resets their password if the realm allows it."
              )}
            </p>
            <.form for={@form} id="user-form" phx-submit="add">
              <.input field={@form[:email]} type="email" label={gettext("Email")} required />
              <.input field={@form[:name]} label={gettext("Name")} />
              <.input
                field={@form[:password]}
                type="password"
                label={gettext("Password")}
                autocomplete="new-password"
              />
              <.input
                field={@form[:email_verified]}
                type="checkbox"
                label={gettext("Email address is verified")}
              />
              <.button variant="primary" type="submit" wide>{gettext("Add user")}</.button>
            </.form>
          </div>
        </section>
      </div>
    </Console.page>
    """
  end
end
