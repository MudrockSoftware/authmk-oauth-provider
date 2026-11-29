defmodule AuthmkOAuthProviderWeb.Telemetry do
  @moduledoc """
  Metrics built from telemetry events.

  `prometheus_metrics/0` are served at `/metrics` on the management
  listener (`AuthmkOAuthProviderWeb.Management`). `metrics/0` feed
  LiveDashboard in development. The server's own events are described
  in `AuthmkOAuthProvider.Telemetry`.

  Every label has a small, bounded set of values: route patterns (not
  paths), realm names, client IDs, and enums. Never add a label holding
  user data or anything taken from a request as is.
  """

  use Supervisor
  import Telemetry.Metrics

  @reporter :authmk_oauth_provider_prometheus

  @latency_buckets [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10]

  def start_link(arg) do
    Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
  end

  @impl true
  def init(_arg) do
    # The VM measurements (vm.memory, ...) come from the poller that the
    # :telemetry_poller application starts.
    children = [
      {TelemetryMetricsPrometheus.Core, metrics: prometheus_metrics(), name: @reporter}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  @doc "The metrics in Prometheus' text format."
  @spec scrape() :: String.t()
  def scrape, do: TelemetryMetricsPrometheus.Core.scrape(@reporter)

  @doc "The metrics served at `/metrics`."
  def prometheus_metrics do
    [
      distribution("authmk_oauth_provider.http.request.duration.seconds",
        event_name: [:phoenix, :router_dispatch, :stop],
        measurement: :duration,
        unit: {:native, :second},
        tags: [:route, :method, :status],
        tag_values: &http_tags/1,
        description: "Time to handle a request, by route pattern",
        reporter_options: [buckets: @latency_buckets]
      ),
      counter("authmk_oauth_provider.logins.total",
        event_name: [:authmk_oauth_provider, :login, :stop],
        measurement: :count,
        tags: [:realm, :client_id, :method, :result],
        description: "Sign-in attempts"
      ),
      counter("authmk_oauth_provider.tokens.issued.total",
        event_name: [:authmk_oauth_provider, :token, :issued],
        measurement: :count,
        tags: [:realm, :client_id, :grant_type, :token_type],
        description: "Tokens issued"
      ),
      counter("authmk_oauth_provider.admin.changes.total",
        event_name: [:authmk_oauth_provider, :admin, :change],
        measurement: :count,
        tags: [:realm, :resource_type, :operation],
        description: "Changes made by administrators"
      ),
      counter("authmk_oauth_provider.tls.reloads.total",
        event_name: [:authmk_oauth_provider, :tls, :reload],
        measurement: :count,
        tags: [:result],
        description: "HTTPS certificate reloads"
      ),
      distribution("authmk_oauth_provider.repo.query.duration.seconds",
        event_name: [:authmk_oauth_provider, :repo, :query],
        measurement: :total_time,
        unit: {:native, :second},
        description: "Database query time, including the wait for a connection",
        reporter_options: [buckets: @latency_buckets]
      ),
      last_value("vm.memory.total.bytes",
        event_name: [:vm, :memory],
        measurement: :total,
        unit: :byte
      ),
      last_value("vm.run_queue.total",
        event_name: [:vm, :total_run_queue_lengths],
        measurement: :total
      ),
      last_value("vm.system_counts.process_count",
        event_name: [:vm, :system_counts],
        measurement: :process_count
      )
    ]
  end

  defp http_tags(%{route: route, conn: conn}),
    do: %{route: route, method: conn.method, status: conn.status}

  @doc "The metrics LiveDashboard shows in development."
  def metrics do
    [
      summary("phoenix.endpoint.stop.duration", unit: {:native, :millisecond}),
      summary("phoenix.router_dispatch.stop.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.exception.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.socket_connected.duration", unit: {:native, :millisecond}),
      summary("authmk_oauth_provider.repo.query.total_time", unit: {:native, :millisecond}),
      summary("authmk_oauth_provider.repo.query.queue_time", unit: {:native, :millisecond}),
      counter("authmk_oauth_provider.login.stop.count", tags: [:realm, :result]),
      counter("authmk_oauth_provider.token.issued.count", tags: [:realm, :grant_type]),
      summary("vm.memory.total", unit: {:byte, :kilobyte}),
      summary("vm.total_run_queue_lengths.total")
    ]
  end
end
