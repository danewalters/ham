import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :ham, Ham.Repo,
  database: Path.expand("../ham_test.db", __DIR__),
  pool_size: 5,
  pool: Ecto.Adapters.SQL.Sandbox

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :ham, HamWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "vzxU+yb6/Hpn76WHYsBDu5G2B26ccZYa5Qgzs4eZDukQkLz4m7lQFaRavQuhiFmF",
  server: false

# In test we don't send emails
config :ham, Ham.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Outbound HTTP goes through Req.Test stubs; the response cache is off so
# every test sees its own stub.
config :ham,
  radio_cache: false,
  radio_warmup: false,
  radio_browser_hedge_ms: 50,
  radio_browser_mirrors: ["https://mirror-a.test", "https://mirror-b.test"],
  radio_browser_req: [plug: {Req.Test, Ham.Radio.Directory}, retry: false],
  icy_req: [plug: {Req.Test, Ham.Radio.Icy}, retry: false]
