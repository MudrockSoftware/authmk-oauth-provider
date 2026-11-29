defmodule AuthmkOAuthProvider.Telemetry do
  @moduledoc """
  The server's own `:telemetry` events, emitted through the functions in
  this module so their names and metadata stay the same everywhere.

  | Event | Measurements | Metadata |
  |---|---|---|
  | `[:authmk_oauth_provider, :login, :stop]` | `count` | `realm`, `client_id`, `method`, `result` (`:success` or `:failure`), `reason` |
  | `[:authmk_oauth_provider, :token, :issued]` | `count` | `realm`, `client_id`, `grant_type`, `token_type` |
  | `[:authmk_oauth_provider, :admin, :change]` | `count` | `realm`, `resource_type`, `operation` (`:create`, `:update`, `:delete`, `:action`) |
  | `[:authmk_oauth_provider, :tls, :reload]` | `count` | `result` (`:ok` or `:error`) |
  | `[:authmk_oauth_provider, :repo, :query]` | Ecto's | Ecto's (emitted by the repo) |

  Metadata never holds tokens, passwords, secrets, or personal data
  (user IDs, usernames, email addresses, IP addresses): only the keys
  above are kept, every one of them (`nil` when not given), and only
  atoms and short strings as values.
  The metrics built from these events are in
  `AuthmkOAuthProviderWeb.Telemetry`.
  """

  @prefix :authmk_oauth_provider

  @doc "The event names, for attaching handlers and tests."
  @spec events() :: [[atom()]]
  def events do
    [
      [@prefix, :login, :stop],
      [@prefix, :token, :issued],
      [@prefix, :admin, :change],
      [@prefix, :tls, :reload]
    ]
  end

  @doc "A sign-in attempt finished."
  @spec login(:success | :failure, map()) :: :ok
  def login(result, metadata) when result in [:success, :failure] do
    emit([:login, :stop], Map.put(metadata, :result, result), [
      :realm,
      :client_id,
      :method,
      :result,
      :reason
    ])
  end

  @doc "A token was issued."
  @spec token_issued(map()) :: :ok
  def token_issued(metadata),
    do: emit([:token, :issued], metadata, [:realm, :client_id, :grant_type, :token_type])

  @doc "An administrator changed something."
  @spec admin_change(map()) :: :ok
  def admin_change(metadata),
    do: emit([:admin, :change], metadata, [:realm, :resource_type, :operation])

  @doc "The HTTPS certificate was reloaded, or a reload failed."
  @spec tls_reload(:ok | :error) :: :ok
  def tls_reload(result) when result in [:ok, :error],
    do: emit([:tls, :reload], %{result: result}, [:result])

  defp emit(name, metadata, keys) do
    # Every key is present (nil when not given): metrics drop events that
    # lack one of their tags.
    metadata = Map.new(keys, &{&1, safe(Map.get(metadata, &1))})
    :telemetry.execute([@prefix | name], %{count: 1}, metadata)
  end

  # Atoms and short strings (identifiers such as realm names and client
  # IDs); anything else is dropped to nil rather than risk leaking it.
  defp safe(value) when is_atom(value), do: value
  defp safe(value) when is_binary(value) and byte_size(value) <= 255, do: value
  defp safe(_value), do: nil
end
