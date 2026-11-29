defmodule Mix.Tasks.Build.Release.Aarch64 do
  @shortdoc "Builds the single binary and .deb/.rpm packages for aarch64"

  @moduledoc """
  Builds the server as a single executable for Linux on aarch64 (ARM64),
  and its `.deb` and `.rpm` packages, into `./release`, with the version
  in `mix.exs`:

      mix build.release.aarch64
      mix build.release.aarch64 --engine docker --no-cache

  Builds on x86_64 hosts too: Burrito NG cross-builds it. See
  `mix build.release.x86` for the details.

  Output: `authmk_oauth_provider-VERSION-linux-aarch64`,
  `authmk-oauth-provider_VERSION_arm64.deb`,
  `authmk-oauth-provider-VERSION-1.aarch64.rpm`, and
  `authmk_oauth_provider-VERSION-linux-aarch64.sha256`.
  """

  use Mix.Task

  @impl Mix.Task
  def run(args), do: AuthmkOAuthProvider.Dev.ReleaseBuild.run("aarch64", args)
end
