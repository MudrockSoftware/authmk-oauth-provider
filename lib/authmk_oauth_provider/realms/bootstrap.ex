defmodule AuthmkOAuthProvider.Realms.Bootstrap do
  @moduledoc """
  Creates the master realm when the server starts on a new database. Runs
  in the supervision tree after the repo and authmk, before the endpoint;
  startup fails if it can't.
  """

  alias AuthmkOAuthProvider.Realms

  @doc false
  def child_spec(_arg), do: %{id: __MODULE__, start: {__MODULE__, :start_link, []}}

  @doc false
  @spec start_link() :: :ignore | {:error, term()}
  def start_link do
    case Realms.ensure_master() do
      {:ok, _realm} -> :ignore
      {:error, changeset} -> {:error, {:master_realm, changeset.errors}}
    end
  end
end
