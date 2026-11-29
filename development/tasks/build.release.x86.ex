defmodule Mix.Tasks.Build.Release.X86 do
  @shortdoc "Builds the single binary and .deb/.rpm packages for x86_64"

  @moduledoc """
  Builds the server as a single executable for Linux on x86_64, and its
  `.deb` and `.rpm` packages, into `./release`, with the version in
  `mix.exs`:

      mix build.release.x86
      mix build.release.x86 --engine docker --no-cache

  The build runs in a container (`packaging/Containerfile.release`), with
  podman, or docker with buildx (`--engine` picks one), so it needs
  neither Rust, a C cross compiler, Bun, nor nfpm on this machine. The
  build container is x86_64: on aarch64 hosts it runs emulated
  (qemu-user). See `mix build.release.aarch64` and
  `AuthmkOAuthProvider.Standalone`.

  Output:

    * `authmk_oauth_provider-VERSION-linux-x86_64`: the executable. Run it
      as it is; it unpacks itself on its first run.
    * `authmk-oauth-provider_VERSION_amd64.deb` and
      `authmk-oauth-provider-VERSION-1.x86_64.rpm`.
    * `authmk_oauth_provider-VERSION-linux-x86_64.sha256`: their SHA-256 sums.
  """

  use Mix.Task

  @impl Mix.Task
  def run(args), do: AuthmkOAuthProvider.Dev.ReleaseBuild.run("x86_64", args)
end
