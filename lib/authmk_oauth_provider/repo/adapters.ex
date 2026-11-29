defmodule AuthmkOAuthProvider.Repo.SQLite do
  @moduledoc false
  use Ecto.Repo, otp_app: :authmk_oauth_provider, adapter: Ecto.Adapters.SQLite3
end

# The PostgreSQL and MySQL drivers are optional dependencies: a build
# without them supports SQLite only.
if Code.ensure_loaded?(Postgrex) do
  defmodule AuthmkOAuthProvider.Repo.Postgres do
    @moduledoc false
    use Ecto.Repo, otp_app: :authmk_oauth_provider, adapter: Ecto.Adapters.Postgres
  end
end

if Code.ensure_loaded?(MyXQL) do
  defmodule AuthmkOAuthProvider.Repo.MySQL do
    @moduledoc false
    use Ecto.Repo, otp_app: :authmk_oauth_provider, adapter: Ecto.Adapters.MyXQL
  end
end
