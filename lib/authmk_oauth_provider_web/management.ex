defmodule AuthmkOAuthProviderWeb.Management do
  @moduledoc """
  The management listener (`[management]`): health checks and metrics,
  apart from the public endpoint so they are never exposed with it.

    * `GET /health/live`: 200 while the VM is up.
    * `GET /health/ready`: 200 when the database answers and the public
      endpoint is running, otherwise 503. The body lists each check.
    * `GET /metrics`: Prometheus metrics (`AuthmkOAuthProviderWeb.Telemetry`).

  There is no authentication: bind it to a private address.
  """

  use Plug.Router

  alias AuthmkOAuthProvider.Repo

  plug :match
  plug :dispatch

  get "/health/live" do
    json(conn, 200, %{status: "up"})
  end

  get "/health/ready" do
    checks = %{database: database(), endpoint: endpoint()}
    up? = Enum.all?(checks, fn {_name, status} -> status == "up" end)

    json(conn, if(up?, do: 200, else: 503), %{
      status: if(up?, do: "up", else: "down"),
      checks: checks
    })
  end

  get "/metrics" do
    conn
    |> put_resp_content_type("text/plain; version=0.0.4")
    |> send_resp(200, AuthmkOAuthProviderWeb.Telemetry.scrape())
  end

  match _ do
    send_resp(conn, 404, "")
  end

  defp json(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, JSON.encode!(body))
  end

  @doc false
  def database do
    case Repo.current().query("SELECT 1", [], timeout: 2_000, log: false) do
      {:ok, _result} -> "up"
      {:error, _reason} -> "down"
    end
  catch
    # No repo running.
    :exit, _reason -> "down"
  end

  defp endpoint do
    if Process.whereis(AuthmkOAuthProviderWeb.Endpoint), do: "up", else: "down"
  end

  @doc "The child spec for the listener in `[management]`."
  @spec child_spec(map()) :: Supervisor.child_spec()
  def child_spec(%{ip: ip, port: port}) do
    Supervisor.child_spec(
      {Bandit, plug: __MODULE__, scheme: :http, ip: ip, port: port, startup_log: false},
      id: __MODULE__
    )
  end
end
