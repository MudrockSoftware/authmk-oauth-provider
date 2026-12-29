defmodule AuthmkOAuthProviderWeb.Admin.Console do
  @moduledoc """
  What the admin console's pages share: the realm from the path (an
  `on_mount` hook), the sidebar, and the shell around each page.
  """

  use AuthmkOAuthProviderWeb, :html

  alias AuthmkOAuthProvider.Realms

  @doc false
  # Pages under /admin/realms/:realm get the realm, or go back to the list.
  def on_mount(:realm, %{"realm" => name}, _session, socket) do
    case Realms.get_by_name(name) do
      nil ->
        {:halt,
         socket
         |> Phoenix.LiveView.put_flash(:error, gettext("That realm doesn't exist."))
         |> Phoenix.LiveView.redirect(to: ~p"/admin")}

      realm ->
        {:cont, Phoenix.Component.assign(socket, :realm, realm)}
    end
  end

  def on_mount(:realm, _params, _session, socket),
    do: {:cont, Phoenix.Component.assign(socket, :realm, nil)}

  attr :flash, :map, required: true
  attr :title, :string, required: true
  attr :realm, :any, default: nil
  attr :current, :atom, required: true
  attr :user, :map, required: true
  slot :actions
  slot :inner_block, required: true

  @doc "A console page: the shell, with the realm's sections in the sidebar."
  def page(assigns) do
    ~H"""
    <Layouts.console
      flash={@flash}
      title={@title}
      product={gettext("Admin console")}
      nav={nav(@realm, @current)}
    >
      <:actions>{render_slot(@actions)}</:actions>
      <:account>
        <li class="menu-title">{@user.email}</li>
        <li>
          <form method="post" action="/realms/master/auth/sign-out">
            <input type="hidden" name="authmk_redirect" value="/realms/master/login" />
            <button type="submit" id="admin-sign-out" class="w-full text-left">
              {gettext("Sign out")}
            </button>
          </form>
        </li>
      </:account>
      {render_slot(@inner_block)}
    </Layouts.console>
    """
  end

  defp nav(nil, current),
    do: [{gettext("Realms"), ~p"/admin", "lucide-layers", current == :realms}]

  defp nav(realm, current) do
    base = "/admin/realms/#{realm.name}"

    [
      {gettext("Realms"), ~p"/admin", "lucide-layers", false},
      {gettext("Realm settings"), base, "lucide-settings", current == :realm},
      {gettext("Security and email"), base <> "/security", "lucide-shield", current == :policies},
      {gettext("Users"), base <> "/users", "lucide-users", current == :users},
      {gettext("Groups"), base <> "/groups", "lucide-folder-tree", current == :groups},
      {gettext("Roles"), base <> "/roles", "lucide-badge-check", current == :roles},
      {gettext("Clients"), base <> "/clients", "lucide-boxes", current == :clients},
      {gettext("Claim mappers"), base <> "/mappers", "lucide-tags", current == :mappers},
      {gettext("Sessions"), base <> "/sessions", "lucide-monitor-smartphone",
       current == :sessions},
      {gettext("Events"), base <> "/events", "lucide-scroll-text", current == :events}
    ]
  end

  @doc "Records what the signed-in admin did to the page's realm (`AuthmkOAuthProvider.AdminEvents`)."
  @spec audit(Phoenix.LiveView.Socket.t(), String.t(), map(), keyword()) :: :ok
  def audit(socket, action, metadata \\ %{}, opts \\ []) do
    AuthmkOAuthProvider.AdminEvents.record(
      socket.assigns.realm,
      socket.assigns.current_user,
      action,
      metadata,
      opts
    )
  end

  @doc "A changeset's or error's message, for a flash."
  @spec error_text(term()) :: String.t()
  def error_text(%Ecto.Changeset{} = changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(&translate_error/1)
    |> Enum.map_join("; ", fn {field, messages} -> "#{field} #{Enum.join(messages, ", ")}" end)
  end

  def error_text(%Authmk.Error{message: message}), do: message
  def error_text(_error), do: gettext("Something went wrong.")
end
