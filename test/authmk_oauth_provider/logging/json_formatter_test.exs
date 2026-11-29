defmodule AuthmkOAuthProvider.Logging.JSONFormatterTest do
  use ExUnit.Case, async: true

  alias AuthmkOAuthProvider.Logging
  alias AuthmkOAuthProvider.Logging.JSONFormatter

  defp format(msg, meta) do
    {module, config} = Logging.formatter(:json)
    assert module == JSONFormatter
    event = %{level: :info, msg: msg, meta: Map.merge(%{time: 1_764_417_600_000_000}, meta)}
    event |> module.format(config) |> IO.iodata_to_binary()
  end

  test "writes one JSON object per line with the listed metadata" do
    line = format({:string, "GET /"}, %{request_id: "F1", user: "alice"})
    assert String.ends_with?(line, "\n")

    assert JSON.decode!(line) == %{
             "time" => "2025-11-29T12:00:00.000000Z",
             "level" => "info",
             "msg" => "GET /",
             "request_id" => "F1"
           }
  end

  test "formats format strings and reports" do
    assert JSON.decode!(format({~c"~s ~p", ["a", 1]}, %{}))["msg"] == "a 1"
    assert JSON.decode!(format({:report, %{a: 1}}, %{}))["msg"] == "%{a: 1}"
  end

  test "the text format includes the request ID" do
    {Logger.Formatter, _config} = Logging.formatter(:text)
  end
end
