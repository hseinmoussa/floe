import Config

config :floe, ecto_repos: [Floe.TestRepo]
config :floe, repo: Floe.TestRepo

config :floe, Floe.TestRepo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "floe_test",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10

config :floe,
  oban_name: Floe.TestOban

config :logger, level: :warning
