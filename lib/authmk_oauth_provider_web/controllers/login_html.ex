defmodule AuthmkOAuthProviderWeb.LoginHTML do
  @moduledoc "A realm's sign-in pages (`AuthmkOAuthProviderWeb.LoginController`)."
  use AuthmkOAuthProviderWeb, :html

  embed_templates "login_html/*"

  @doc "`?` and the query for the params that are set, or nothing."
  @spec query(keyword()) :: String.t()
  def query(params) do
    case Enum.reject(params, fn {_key, value} -> is_nil(value) end) do
      [] -> ""
      params -> "?" <> URI.encode_query(params)
    end
  end

  @doc "The input type for a profile attribute's kind."
  @spec input_type(AuthmkOAuthProvider.Realms.UserAttribute.t()) :: String.t()
  def input_type(%{kind: :email}), do: "email"
  def input_type(%{kind: :url}), do: "url"
  def input_type(%{kind: :integer}), do: "number"
  def input_type(%{kind: :date}), do: "date"
  def input_type(_attribute), do: "text"

  @doc "A profile attribute's label, marked when optional."
  @spec attribute_label(AuthmkOAuthProvider.Realms.UserAttribute.t()) :: String.t()
  def attribute_label(attribute) do
    label = attribute.display_name || attribute.name

    if attribute.registration == :optional,
      do: gettext("%{label} (optional)", label: label),
      else: label
  end

  @doc "The client a page is about: its logo and name."
  attr :client, :map, default: nil

  def client_badge(assigns) do
    ~H"""
    <div :if={@client} id="client" class="flex items-center gap-3">
      <img
        :if={@client[:logo_uri]}
        src={@client[:logo_uri]}
        alt=""
        class="size-10 rounded-field border border-base-300 object-contain"
        referrerpolicy="no-referrer"
      />
      <div
        :if={!@client[:logo_uri]}
        class="flex size-10 items-center justify-center rounded-field bg-base-200"
      >
        <.icon name="lucide-app-window" class="size-5 text-base-content/70" />
      </div>
      <p class="font-medium">{@client[:client_name] || @client[:client_id]}</p>
    </div>
    """
  end
end
