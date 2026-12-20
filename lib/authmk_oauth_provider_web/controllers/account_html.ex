defmodule AuthmkOAuthProviderWeb.AccountHTML do
  @moduledoc "A realm member's own account pages (`AuthmkOAuthProviderWeb.AccountController`)."
  use AuthmkOAuthProviderWeb, :html

  embed_templates "account_html/*"

  @doc "Backup codes, each once, to write down or save."
  attr :codes, :list, required: true
  attr :id, :string, required: true

  def backup_code_list(assigns) do
    ~H"""
    <ul
      id={@id}
      class="grid grid-cols-2 gap-2 rounded-box border border-base-300 bg-base-200 p-4 font-mono text-sm"
      aria-label={gettext("Backup codes")}
    >
      <li :for={code <- @codes} class="text-center">{code}</li>
    </ul>
    """
  end

  @doc "A password field confirming a change to the account."
  attr :id, :string, required: true

  def password_field(assigns) do
    ~H"""
    <.input
      id={@id}
      name="password"
      type="password"
      value=""
      label={gettext("Password")}
      autocomplete="current-password"
      required
    />
    """
  end
end
