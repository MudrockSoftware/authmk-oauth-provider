defmodule AuthmkOAuthProvider.TLS.Reloader do
  @moduledoc """
  Watches the HTTPS certificate and key files and makes new connections
  use them after they change, without a restart.

  Every `[https] reload_interval` it compares the files' modification
  times with the last ones seen. When they changed and the new pair is
  valid (`AuthmkOAuthProvider.TLS.check/2`), it clears OTP's PEM cache, so
  the next handshake reads the files again. An invalid pair is logged and
  checked again on the next interval; renewal tools often write the
  certificate and the key one after the other.

  Emits `[:authmk_oauth_provider, :tls, :reload]` with `result: :ok` or
  `:error`.
  """

  use GenServer

  require Logger

  alias AuthmkOAuthProvider.{Telemetry, TLS}

  @doc false
  def start_link(config), do: GenServer.start_link(__MODULE__, config, name: __MODULE__)

  @doc "Checks the files now instead of at the next interval."
  @spec check_now(GenServer.server()) :: :ok
  def check_now(server \\ __MODULE__), do: GenServer.call(server, :check)

  @impl true
  def init(config) do
    files = [config.certificate_file, config.key_file]
    state = %{files: files, interval: config.reload_interval, mtime: TLS.mtime(files)}
    schedule(state)
    {:ok, state}
  end

  @impl true
  def handle_call(:check, _from, state), do: {:reply, :ok, check(state)}

  @impl true
  def handle_info(:check, state) do
    schedule(state)
    {:noreply, check(state)}
  end

  defp check(%{files: [cert_file, key_file] = files} = state) do
    case TLS.mtime(files) do
      mtime when mtime == state.mtime or mtime == nil ->
        state

      mtime ->
        case TLS.check(cert_file, key_file) do
          :ok ->
            :ssl.clear_pem_cache()
            Logger.info("HTTPS certificate reloaded from #{cert_file}")
            Telemetry.tls_reload(:ok)
            %{state | mtime: mtime}

          {:error, reason} ->
            Logger.error("HTTPS certificate not reloaded: #{reason}")
            Telemetry.tls_reload(:error)
            state
        end
    end
  end

  defp schedule(state), do: Process.send_after(self(), :check, state.interval)
end
