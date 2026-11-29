defmodule AuthmkOAuthProvider.Logging.JSONFormatter do
  @moduledoc """
  A `:logger` formatter that writes one JSON object per line:

      {"time":"2026-11-29T12:00:00.000000Z","level":"info","msg":"GET /","request_id":"F..."}

  Config: `%{metadata: [atom]}`, the metadata keys to include.
  """

  @doc false
  def check_config(%{metadata: keys}) when is_list(keys), do: :ok
  def check_config(config), do: {:error, {:invalid_formatter_config, config}}

  @doc false
  def format(%{level: level, msg: msg, meta: meta}, %{metadata: keys}) do
    fields =
      meta
      |> Map.take(keys)
      |> Map.new(fn {key, value} -> {Atom.to_string(key), json_value(value)} end)
      |> Map.merge(%{
        "time" => time(meta),
        "level" => Atom.to_string(level),
        "msg" => message(msg, meta)
      })

    [JSON.encode!(fields), ?\n]
  rescue
    # A crashing formatter would remove the handler: write a plain line.
    error -> ["log formatting failed: ", Exception.message(error), ?\n]
  end

  defp time(%{time: time}),
    do:
      time
      |> :calendar.system_time_to_rfc3339(unit: :microsecond, offset: ~c"Z")
      |> List.to_string()

  defp time(_meta), do: nil

  defp message({:string, chardata}, _meta), do: utf8(chardata)

  defp message({:report, report}, %{report_cb: callback}) when is_function(callback, 1) do
    {format, args} = callback.(report)
    format |> :io_lib.format(args) |> utf8()
  end

  defp message({:report, report}, %{report_cb: callback}) when is_function(callback, 2),
    do:
      report
      |> callback.(%{depth: :unlimited, chars_limit: :unlimited, single_line: true})
      |> utf8()

  defp message({:report, report}, _meta), do: inspect(report)
  defp message({format, args}, _meta), do: format |> :io_lib.format(args) |> utf8()

  defp utf8(chardata) do
    case :unicode.characters_to_binary(chardata) do
      binary when is_binary(binary) -> binary
      _invalid -> inspect(chardata)
    end
  end

  defp json_value(value) when is_binary(value),
    do: if(String.valid?(value), do: value, else: inspect(value))

  defp json_value(value) when is_number(value) or is_boolean(value) or is_nil(value), do: value
  defp json_value(value) when is_atom(value), do: Atom.to_string(value)
  defp json_value(value), do: inspect(value)
end
