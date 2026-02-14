# Start the test repo
{:ok, _} = Floe.TestRepo.start_link()

# Run migrations (drop and recreate to handle schema changes)
Ecto.Migrator.down(Floe.TestRepo, 0, Floe.TestMigration, log: false)
Ecto.Migrator.up(Floe.TestRepo, 0, Floe.TestMigration)

# Start Oban in inline mode for synchronous job execution
{:ok, _} =
  Oban.start_link(
    name: Floe.TestOban,
    repo: Floe.TestRepo,
    engine: Oban.Engines.Inline,
    queues: [floe_workflows: 10],
    testing: :inline
  )

Ecto.Adapters.SQL.Sandbox.mode(Floe.TestRepo, :manual)

ExUnit.start()
