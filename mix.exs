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
        plt_add_apps: [:mix, :ex_unit],
        ignore_warnings: ".dialyzer_ignore.exs"
      ],
      test_coverage: [summary: [threshold: 85]],
      releases: releases(),
      description: "An OAuth 2.1 and OpenID Connect identity provider built on authmk.",
      package: [licenses: ["AGPL-3.0"]]
    ]
  end

  # `MIX_ENV=prod mix release` (after `mix assets.deploy`): the release in
  # _build/prod/rel/authmk_oauth_provider and a tarball next to it, for
  # scripts/package.sh and the Containerfile.
  #
  # With BURRITO_NG_TARGET set (by `mix build.release.x86` and
  # `build.release.aarch64`): a single executable for that target, in
  # burrito_ng_out/ (see AuthmkOAuthProvider.Standalone).
  defp releases do
    [
      authmk_oauth_provider: [
        include_executables_for: [:unix],
        steps: release_steps(),
        burrito_ng: [
          targets: [
            linux_x86_64: [os: :linux, cpu: :x86_64],
            linux_aarch64: [os: :linux, cpu: :aarch64]
          ]
        ]
      ]
    ]
  end

  defp release_steps do
    if System.get_env("BURRITO_NG_TARGET"),
      do: [:assemble, &BurritoNg.wrap/1],
      else: [:assemble, &copy_example_config/1, :tar]
  end

  defp copy_example_config(release) do
    dir = Path.join(release.path, "etc")
    File.mkdir_p!(dir)
    File.cp!("config.example.toml", Path.join(dir, "config.toml.example"))
    release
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
      preferred_envs: [lint: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  # `mix build.release.x86` and `build.release.aarch64`, kept out of releases.
  defp elixirc_paths(:dev), do: ["lib", "development/tasks"]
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
      {:authmk, "~> 1.3.0"},
      # Passkeys (authmk's Passkey plugin).
      {:wax_, "~> 0.7"},
      {:toml, "~> 0.7"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_live_dashboard, "~> 0.9.1"},
      {:swoosh, "~> 1.16"},
      # Swoosh's SMTP adapter ([email] delivery = "smtp").
      {:gen_smtp, "~> 1.3"},
      {:req, "~> 0.5"},
      # The QR code for authenticator apps, as SVG (pages work without JavaScript).
      {:eqrcode, "~> 0.3.0"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      # /metrics on the management listener.
      {:telemetry_metrics_prometheus_core, "~> 1.2"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.3.1"},
      {:bandit, "~> 1.5"},
      # The single binary (mix build.release.x86, build.release.aarch64).
      {:burrito_ng, "~> 1.0", runtime: false, optional: true},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      # Also turns on the git pre-commit hook (.githooks/pre-commit).
      setup: ["deps.get", &git_hooks/1, "assets.setup", "assets.build"],
      # The admin CLI in development: `mix ctl admin create you@example.com`.
      ctl: &ctl/1,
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
      ]
    ]
  end

  defp git_hooks(_args) do
    if File.dir?(".git") do
      {_output, 0} = System.cmd("git", ~w(config core.hooksPath .githooks))
      Mix.shell().info("git hooks: .githooks")
    end
  end

  defp build_assets(extra) do
    bun(["--bun", "run", "build:css" | extra])
    bun(["--bun", "run", "build:js" | extra])
  end

  # JavaScript tooling runs on Bun, through mise, in assets/. NODE_PATH
  # lets esbuild and Tailwind find phoenix-colocated in the build directory.
  # Container builds have Bun but no mise.
  defp bun(args) do
    {command, args} =
      if System.find_executable("mise"),
        do: {"mise", ["exec", "--", "bun" | args]},
        else: {"bun", args}

    {_output, status} =
      System.cmd(command, args,
        cd: Path.expand("assets", __DIR__),
        env: [{"NODE_PATH", Mix.Project.build_path()}],
        into: IO.stream(),
        stderr_to_stdout: true
      )

    if status != 0, do: Mix.raise("bun #{Enum.join(args, " ")} failed")
  end

  # AuthmkOAuthProvider.CLI without starting the server, as in a release.
  defp ctl(args) do
    Mix.Task.run("compile")
    Mix.Task.run("app.config")

    case apply(AuthmkOAuthProvider.CLI, :run, [args]) do
      0 -> :ok
      status -> exit({:shutdown, status})
    end
  end
end
