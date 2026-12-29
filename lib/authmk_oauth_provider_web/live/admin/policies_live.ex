defmodule AuthmkOAuthProviderWeb.Admin.PoliciesLive do
  @moduledoc """
  A realm's security and appearance: password policy, brute-force
  protection, email sender (and SMTP server, when the server allows it),
  branding, and languages.
  """

  use AuthmkOAuthProviderWeb, :live_view

  alias AuthmkOAuthProvider.{Config, Realms}

  alias AuthmkOAuthProvider.Realms.{
    Branding,
    BruteForcePolicy,
    EmailSettings,
    LocalizationSettings,
    PasswordPolicy
  }

  alias AuthmkOAuthProviderWeb.Admin.Console

  # form name => {load, update, changeset}
  @forms %{
    "password_policy" =>
      {&Realms.password_policy/1, &Realms.update_password_policy/2, &PasswordPolicy.changeset/2},
    "brute_force_policy" =>
      {&Realms.brute_force_policy/1, &Realms.update_brute_force_policy/2,
       &BruteForcePolicy.changeset/2},
    "branding" => {&Realms.branding/1, &Realms.update_branding/2, &Branding.changeset/2},
    "localization_settings" =>
      {&Realms.localization_settings/1, &Realms.update_localization_settings/2,
       &LocalizationSettings.changeset/2}
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Security and email"))
     |> assign(:realm_servers?, Config.get().email.realm_servers)
     |> load()}
  end

  defp load(socket) do
    realm = socket.assigns.realm

    socket =
      Enum.reduce(@forms, socket, fn {name, {get, _update, changeset}}, socket ->
        assign(socket, String.to_existing_atom(name), to_form(changeset.(get.(realm), %{})))
      end)

    email = Realms.email_settings(realm)
    assign(socket, :email_settings, to_form(EmailSettings.changeset(email, %{}, true)))
  end

  @impl true
  def handle_event("save", %{"email_settings" => params}, socket) do
    params =
      if params["smtp_password"] == "", do: Map.delete(params, "smtp_password"), else: params

    saved(socket, :email_settings, Realms.update_email_settings(socket.assigns.realm, params))
  end

  def handle_event("save", params, socket) do
    case Enum.find(@forms, fn {name, _funs} -> is_map_key(params, name) end) do
      {name, {_get, update, _changeset}} ->
        saved(socket, String.to_existing_atom(name), update.(socket.assigns.realm, params[name]))

      nil ->
        {:noreply, socket}
    end
  end

  defp saved(socket, form, {:ok, _settings}) do
    :ok = Console.audit(socket, "#{form}.updated")
    {:noreply, socket |> put_flash(:info, gettext("Saved.")) |> load()}
  end

  defp saved(socket, form, {:error, %Ecto.Changeset{} = changeset}),
    do: {:noreply, assign(socket, form, to_form(changeset, action: :update))}

  @impl true
  def render(assigns) do
    ~H"""
    <Console.page
      flash={@flash}
      title={gettext("Security and email")}
      realm={@realm}
      current={:policies}
      user={@current_user}
    >
      <div class="grid gap-6 xl:grid-cols-2">
        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Password policy")}</h2>
            <.form for={@password_policy} id="password-policy-form" phx-submit="save">
              <div class="grid grid-cols-2 gap-x-4">
                <.input
                  field={@password_policy[:min_length]}
                  type="number"
                  label={gettext("Minimum length")}
                />
                <.input
                  field={@password_policy[:max_length]}
                  type="number"
                  label={gettext("Maximum length")}
                />
                <.input field={@password_policy[:min_digits]} type="number" label={gettext("Digits")} />
                <.input
                  field={@password_policy[:min_lowercase]}
                  type="number"
                  label={gettext("Lowercase letters")}
                />
                <.input
                  field={@password_policy[:min_uppercase]}
                  type="number"
                  label={gettext("Uppercase letters")}
                />
                <.input
                  field={@password_policy[:min_special]}
                  type="number"
                  label={gettext("Special characters")}
                />
              </div>
              <.input
                field={@password_policy[:history]}
                type="number"
                label={gettext("Can't reuse the last … passwords")}
              />
              <.input
                field={@password_policy[:not_username]}
                type="checkbox"
                label={gettext("Not the username")}
              />
              <.input
                field={@password_policy[:not_email]}
                type="checkbox"
                label={gettext("Not the email address")}
              />
              <.input
                field={@password_policy[:breached]}
                type="checkbox"
                label={gettext("Refuse passwords found in data breaches")}
              />
              <.button variant="primary" type="submit">{gettext("Save")}</.button>
            </.form>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Brute-force protection")}</h2>
            <.form for={@brute_force_policy} id="brute-force-form" phx-submit="save">
              <.input field={@brute_force_policy[:enabled]} type="checkbox" label={gettext("On")} />
              <.input
                field={@brute_force_policy[:max_failures]}
                type="number"
                label={gettext("Failed sign-ins before a wait")}
              />
              <.input
                field={@brute_force_policy[:wait_increment]}
                type="number"
                label={gettext("Wait added each time (seconds)")}
              />
              <.input
                field={@brute_force_policy[:max_wait]}
                type="number"
                label={gettext("Longest wait (seconds)")}
              />
              <.input
                field={@brute_force_policy[:failure_reset]}
                type="number"
                label={gettext("Forget failures after (seconds)")}
              />
              <.input
                field={@brute_force_policy[:permanent_lockout]}
                type="checkbox"
                label={gettext("Lock accounts until an admin unlocks them")}
              />
              <.input
                field={@brute_force_policy[:max_temporary_lockouts]}
                type="number"
                label={gettext("Waits before locking (0: lock at once)")}
              />
              <.button variant="primary" type="submit">{gettext("Save")}</.button>
            </.form>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Email")}</h2>
            <.form for={@email_settings} id="email-settings-form" phx-submit="save">
              <.input
                field={@email_settings[:from_address]}
                type="email"
                label={gettext("From address")}
              />
              <.input field={@email_settings[:from_name]} label={gettext("From name")} />
              <.input
                field={@email_settings[:reply_to]}
                type="email"
                label={gettext("Reply-to address")}
              />
              <%= if @realm_servers? do %>
                <h3 class="mt-4 font-medium">{gettext("SMTP server (empty for the server's)")}</h3>
                <.input field={@email_settings[:smtp_host]} label={gettext("Host")} />
                <.input field={@email_settings[:smtp_port]} type="number" label={gettext("Port")} />
                <.input
                  field={@email_settings[:smtp_security]}
                  type="select"
                  label={gettext("Security")}
                  options={[{"STARTTLS", "starttls"}, {"TLS", "tls"}, {gettext("None"), "none"}]}
                />
                <.input field={@email_settings[:smtp_username]} label={gettext("Username")} />
                <.input
                  field={@email_settings[:smtp_password]}
                  type="password"
                  label={gettext("Password (empty to keep)")}
                  autocomplete="new-password"
                />
              <% end %>
              <.button variant="primary" type="submit">{gettext("Save")}</.button>
            </.form>
          </div>
        </section>

        <section class="card border border-base-300 bg-base-100">
          <div class="card-body">
            <h2 class="card-title text-base">{gettext("Appearance and languages")}</h2>
            <.form for={@branding} id="branding-form" phx-submit="save">
              <.input field={@branding[:logo_url]} label={gettext("Logo URL")} placeholder="https://" />
              <.input
                field={@branding[:primary_color]}
                label={gettext("Primary colour (light theme)")}
                placeholder="#6d28d9"
              />
              <.input
                field={@branding[:primary_color_dark]}
                label={gettext("Primary colour (dark theme)")}
                placeholder="#a78bfa"
              />
              <.button variant="primary" type="submit">{gettext("Save")}</.button>
            </.form>
            <.form for={@localization_settings} id="localization-form" phx-submit="save" class="mt-4">
              <.input
                field={@localization_settings[:default_locale]}
                type="select"
                label={gettext("Default language")}
                options={[{"English", "en"}, {"Türkçe", "tr"}]}
              />
              <.button variant="primary" type="submit">{gettext("Save")}</.button>
            </.form>
          </div>
        </section>
      </div>
    </Console.page>
    """
  end
end
