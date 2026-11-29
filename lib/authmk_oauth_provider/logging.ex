defmodule AuthmkOAuthProvider.Logging do
  @moduledoc """
  Configures logging from the `[log]` config section: the level, and the
  format of the default handler (standard output, which systemd and
  container runtimes collect).

    * `text`: `2026-11-29 12:00:00.000 [info] request_id=F... GET /`
    * `json`: one object per line, see `AuthmkOAuthProvider.Logging.JSONFormatter`

  Every line of a request carries its `request_id` (`Plug.RequestId`,
  also sent back in the `x-request-id` response header).

  Logs never hold tokens, passwords, secrets, or personal data. Request
  parameters are filtered (`config :phoenix, :filter_parameters`, a list
  of the parameters that may be shown), the repo does not log queries,
  and config secrets are redacted by `inspect/1`.
  """

  alias AuthmkOAuthProvider.Logging.JSONFormatter

  @metadata [:request_id]

  @doc "Applies `[log]` to Logger and the default handler."
  @spec configure(%{level: Logger.level(), format: :text | :json}) :: :ok
  def configure(%{level: level, format: format}) do
    Logger.configure(level: level)
    # The handler is missing when the VM runs without one (`eval`).
    _ = :logger.update_handler_config(:default, :formatter, formatter(format))
    :ok
  end

  @doc "The `:logger` formatter for `format`."
  @spec formatter(:text | :json) :: {module(), term()}
  def formatter(:text),
    do:
      Logger.Formatter.new(
        format: "$date $time [$level] $metadata$message\n",
        metadata: @metadata
      )

  def formatter(:json), do: {JSONFormatter, %{metadata: @metadata}}
end
