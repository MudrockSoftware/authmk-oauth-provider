defmodule AuthmkOAuthProvider.Repo do
  use Ecto.Repo,
    otp_app: :authmk_oauth_provider,
    adapter: Ecto.Adapters.SQLite3
end
