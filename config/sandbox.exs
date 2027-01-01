import Config

# A separate config env just for manual things
config :episodical, Episodical.Repo,
  database: System.get_env("DATA_FILE"),
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 5

config :episodical, EpisodicalWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: System.get_env("SECRET_KEY_BASE"),
  server: false

config :episodical, Episodical.Mailer, adapter: Swoosh.Adapters.Test
config :swoosh, api_client: false
config :logger, level: :warning
config :phoenix, :plug_init_mode, :runtime

config :buildkite_test_collector,
  api_key: System.get_env("BUILDKITE_ANALYTICS_TOKEN"),
  activate_debug: false

config :episodical, http_adapter: RequestStub

config :episodical, Episodical.Encryption,
  keys:
    System.get_env("ENCRYPTION_KEYS")
    |> String.replace("'", "")
    |> String.split(",")
    |> Enum.map(fn key -> :base64.decode(key) end)
