defmodule AuthmkOAuthProviderWeb.Admin.RealmLive do
  @moduledoc "A realm's settings: general, sessions, and sign-in options."

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProvider.Realms
  alias AuthmkOAuthProvider.Realms.{LoginSettings, Realm}
  alias AuthmkOAuthProviderWeb.Admin.Console

  @impl true
  def mount(_params, _session, socket) do
    realm = socket.assigns.realm

    {:ok,
     socket
     |> assign(:page_title, realm.name)
     |> assign_forms(realm, Realms.login_settings(realm))}
  end

  defp assign_forms(socket, realm, settings) do
    socket
    |> assign(:realm, realm)
    |> assign(:login_settings, settings)
    |> assign(:realm_form, to_form(Realm.changeset(realm, %{})))
    |> assign(:login_form, to_form(LoginSettings.changeset(settings, %{})))
  end

  @impl true
  def handle_event("save_realm", %{"realm" => params}, socket) do
    params = Map.drop(params, ["name"])

    case Realms.update(socket.assigns.realm, params) do
      {:ok, realm} ->
        :ok = Console.audit(socket, "realm.updated", %{fields: Map.keys(params)})

        {:noreply,
         socket
         |> put_flash(:info, gettext("Realm settings saved."))
         |> assign_forms(realm, socket.assigns.login_settings)}

      {:error, changeset} ->
        {:noreply, assign(socket, :realm_form, to_form(changeset, action: :update))}
    end
  end

  def handle_event("save_login", %{"login_settings" => params}, socket) do
    case Realms.update_login_settings(socket.assigns.realm, params) do
      {:ok, settings} ->
        :ok = Console.audit(socket, "login_settings.updated", params)

        {:noreply,
         socket
         |> put_flash(:info, gettext("Sign-in settings saved."))
         |> assign_forms(socket.assigns.realm, settings)}

      {:error, changeset} ->
        {:noreply, assign(socket, :login_form, to_form(changeset, action: :update))}
    end
  end

  def handle_event("delete", _params, socket) do
    case Realms.delete(socket.assigns.realm) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Realm deleted."))
         |> push_navigate(to: ~p"/admin")}

      {:error, :master_realm} ->
        {:noreply, put_flash(socket, :error, gettext("The master realm can't be deleted."))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page
      flash={@flash}
      title={gettext("Realm settings")}
      realm={@realm}
      current={:realm}
      user={@current_user}
    >
      <:actions>
        <a
          class="btn btn-sm btn-outline"
          href={"/realms/#{@realm.name}/login"}
          target="_blank"
          rel="noopener"
        >
          <.icon name="lucide-external-link" class="size-4" />
          {gettext("Sign-in page")}
        </a>
      </:actions>

      <div class="grid gap-6 xl:grid-cols-2">
        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("General")}</h2>
            <.form for={@realm_form} id="realm-settings-form" phx-submit="save_realm">
              <.input field={@realm_form[:name]} label={gettext("Name")} disabled />
              <.input field={@realm_form[:display_name]} label={gettext("Display name")} />
              <.input
                field={@realm_form[:frontend_url]}
                label={gettext("Frontend URL")}
                placeholder="https://id.example.com"
              />
              <.input field={@realm_form[:enabled]} type="checkbox" label={gettext("Enabled")} />
              <h3 class="mt-4 font-medium">{gettext("Sessions")}</h3>
              <.input
                field={@realm_form[:session_idle_timeout]}
                type="number"
                label={gettext("Idle timeout (seconds)")}
              />
              <.input
                field={@realm_form[:session_max_lifespan]}
                type="number"
                label={gettext("Maximum lifespan (seconds)")}
              />
              <.input
                field={@realm_form[:remember_me]}
                type="checkbox"
                label={gettext("Remember me")}
              />
              <.input
                field={@realm_form[:remember_me_idle_timeout]}
                type="number"
                label={gettext("Remember me idle timeout (seconds)")}
              />
              <.input
                field={@realm_form[:remember_me_max_lifespan]}
                type="number"
                label={gettext("Remember me maximum lifespan (seconds)")}
              />
              <.button variant="primary" type="submit">{gettext("Save")}</.button>
            </.form>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Sign-in")}</h2>
            <.form for={@login_form} id="login-settings-form" phx-submit="save_login">
              <.input
                field={@login_form[:registration_allowed]}
                type="checkbox"
                label={gettext("Users can register")}
              />
              <.input
                field={@login_form[:reset_password_allowed]}
                type="checkbox"
                label={gettext("Users can reset their password")}
              />
              <.input
                field={@login_form[:verify_email]}
                type="checkbox"
                label={gettext("Require a verified email address")}
              />
              <.input
                field={@login_form[:magic_link]}
                type="checkbox"
                label={gettext("Sign in with an emailed link")}
              />
              <.input
                field={@login_form[:email_code]}
                type="checkbox"
                label={gettext("Sign in with an emailed code")}
              />
              <.input field={@login_form[:passkeys]} type="checkbox" label={gettext("Passkeys")} />
              <.input
                field={@login_form[:login_alerts]}
                type="checkbox"
                label={gettext("Email users about sign-ins from new browsers")}
              />
              <.button variant="primary" type="submit">{gettext("Save")}</.button>
            </.form>
          </div>
        </section>

        <section
          :if={@realm.name != Realms.master()}
          class="card border border-error/40 bg-base-100 xl:col-span-2"
        >
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Delete realm")}</h2>
            <p class="text-sm text-base-content/70">
              {gettext(
                "Deletes the realm with its clients, roles, groups, and sessions. Users stay, but lose their membership."
              )}
            </p>
            <div>
              <.button
                id="delete-realm"
                variant="error"
                phx-click="delete"
                data-confirm={
                  gettext("Delete the realm %{name}? This can't be undone.", name: @realm.name)
                }
              >
                {gettext("Delete realm")}
              </.button>
            </div>
          </div>
        </section>
      </div>
    </Console.page>
    """
  end
end
