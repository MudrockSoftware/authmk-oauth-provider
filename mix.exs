defmodule AuthmkOAuthProvider.MixProject do
  use Mix.Project

  def project do
    [
      app: :authmk_oauth_provider,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],
      dialyzer: [
        plt_local_path: "priv/plts",
        plt_core_path: "priv/plts",
        plt_add_apps: [:mix, :ex_unit]
      ],
      test_coverage: [summary: [threshold: 85]],
      description: "An OAuth 2.1 and OpenID Connect identity provider built on authmk.",
      package: [licenses: ["AGPL-3.0"]]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {AuthmkOAuthProvider.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test, lint: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:phoenix, "~> 1.8.16"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:ecto_sqlite3, "~> 0.26"},
      # PostgreSQL and MySQL, picked at runtime with [database] adapter.
      {:postgrex, "~> 0.22", optional: true},
      {:myxql, "~> 0.9", optional: true},
      authmk(),
      {:toml, "~> 0.7"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      {:swoosh, "~> 1.16"},
      {:req, "~> 0.5"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.2.0"},
      {:bandit, "~> 1.5"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end

  # The Hex release; AUTHMK_PATH=../authmk builds against a local checkout
  # for framework work.
  defp authmk do
    case System.get_env("AUTHMK_PATH") do
      nil -> {:authmk, "~> 1.2"}
      path -> {:authmk, path: path, override: true}
    end
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "assets.setup", "assets.build"],
      "assets.setup": [fn _args -> bun(~w(install --frozen-lockfile)) end],
      "assets.build": ["compile", fn _args -> build_assets([]) end],
      "assets.deploy": [fn _args -> build_assets(["--minify"]) end, "phx.digest"],
      # TypeScript type check (esbuild and Bun strip types without checking).
      "assets.check": [fn _args -> bun(~w(--bun run check)) end],
      lint: [
        "format --check-formatted",
        "compile --warnings-as-errors --force",
        "credo --strict",
        # Phoenix's router and verified routes always form runtime cycles;
        # compile-time cycles are the ones that cause recompilation.
        "xref graph --format cycles --label compile-connected --fail-above 0",
        "dialyzer",
        "assets.check"
      ],
      precommit: ["compile --warnings-as-errors", "deps.unlock --unused", "format", "test"]
    ]
  end

  defp build_assets(extra) do
    bun(["--bun", "run", "build:css" | extra])
    bun(["--bun", "run", "build:js" | extra])
  end

  # JavaScript tooling runs on Bun, through mise, in assets/. NODE_PATH
  # lets esbuild and Tailwind find phoenix-colocated in the build directory.
  defp bun(args) do
    {_output, status} =
      System.cmd("mise", ["exec", "--", "bun" | args],
        cd: Path.expand("assets", __DIR__),
        env: [{"NODE_PATH", Mix.Project.build_path()}],
        into: IO.stream(),
        stderr_to_stdout: true
      )

    if status != 0, do: Mix.raise("bun #{Enum.join(args, " ")} failed")
  end
end
