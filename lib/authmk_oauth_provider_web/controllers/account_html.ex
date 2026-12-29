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

  @doc """
  One of the realm's profile attributes on the account page: shown, or a
  field when the member may change it (a list when the realm gives the
  values, a text area, one per line, when it takes several).
  """
  attr :attribute, :map, required: true
  attr :values, :list, required: true
  attr :errors, :list, default: []

  def profile_field(%{attribute: %{account: :read_only}} = assigns) do
    ~H"""
    <div id={"profile-#{@attribute.name}"} class="mb-2">
      <p class="text-sm font-medium">{label(@attribute)}</p>
      <p class="text-sm text-base-content/70">
        {if @values == [], do: gettext("Not set"), else: Enum.join(@values, ", ")}
      </p>
    </div>
    """
  end

  def profile_field(assigns) do
    assigns =
      assign(assigns,
        id: "profile-#{assigns.attribute.name}",
        name: "attributes[#{assigns.attribute.name}]",
        label: label(assigns.attribute),
        required: assigns.attribute.account == :required,
        options: Enum.map(assigns.attribute.options, & &1.value)
      )

    ~H"""
    <%= cond do %>
      <% @attribute.multivalued -> %>
        <.input
          id={@id}
          name={@name}
          type="textarea"
          value={Enum.join(@values, "\n")}
          label={gettext("%{label}, one per line", label: @label)}
          errors={@errors}
          required={@required}
        />
      <% @options != [] -> %>
        <.input
          id={@id}
          name={@name}
          type="select"
          value={List.first(@values)}
          options={@options}
          prompt={if @required, do: nil, else: gettext("Not set")}
          label={@label}
          errors={@errors}
          required={@required}
        />
      <% true -> %>
        <.input
          id={@id}
          name={@name}
          type={AuthmkOAuthProviderWeb.LoginHTML.input_type(@attribute)}
          value={List.first(@values)}
          label={@label}
          errors={@errors}
          required={@required}
        />
    <% end %>
    """
  end

  defp label(attribute) do
    label = attribute.display_name || attribute.name

    if attribute.account == :optional,
      do: gettext("%{label} (optional)", label: label),
      else: label
  end
end
