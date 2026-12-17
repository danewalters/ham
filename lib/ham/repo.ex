defmodule Ham.Repo do
  use Ecto.Repo,
    otp_app: :ham,
    adapter: Ecto.Adapters.SQLite3
end
