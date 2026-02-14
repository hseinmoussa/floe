# Floe Demo — Run with: mix run examples/demo.exs
#
# Demonstrates a complete order processing workflow with saga compensation.
# Requires a running Postgres instance on localhost.

Logger.configure(level: :warning)

IO.puts("""
╔══════════════════════════════════════════════════════════╗
║              Floe Workflow Engine Demo                   ║
╠══════════════════════════════════════════════════════════╣
║  Durable workflow orchestration with saga compensation   ║
╚══════════════════════════════════════════════════════════╝
""")

# ── Step Definitions ─────────────────────────────────────────────────

defmodule Demo.Steps.ValidateOrder do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    order_id = input["order_id"]
    amount = input["amount"]
    formatted = :erlang.float_to_binary(amount / 100, decimals: 2)

    IO.puts("  ✓ [validate] Order ##{order_id} — $#{formatted} validated")
    Process.sleep(100)
    {:ok, %{validated: true, order_id: order_id}}
  end
end

defmodule Demo.Steps.ChargePayment do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    amount = input["amount"]
    charge_id = "ch_#{:rand.uniform(999_999)}"
    formatted = :erlang.float_to_binary(amount / 100, decimals: 2)

    IO.puts("  ✓ [charge]   Charged $#{formatted} → #{charge_id}")
    Process.sleep(200)
    {:ok, %{charge_id: charge_id, charged_amount: amount}}
  end

  @impl true
  def compensate(_input, %{results: results}) do
    charge_id = get_in(results, [:charge, "charge_id"]) || "unknown"
    IO.puts("  ↺ [charge]   Refunded charge #{charge_id}")
    :ok
  end
end

defmodule Demo.Steps.ReserveInventory do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    order_id = input["order_id"]
    IO.puts("  ✓ [reserve]  Inventory reserved for order ##{order_id}")
    Process.sleep(150)
    {:ok, %{reserved: true}}
  end

  @impl true
  def compensate(input, _context) do
    order_id = input["order_id"]
    IO.puts("  ↺ [reserve]  Released inventory for order ##{order_id}")
    :ok
  end
end

defmodule Demo.Steps.SendConfirmation do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    email = input["email"]
    IO.puts("  ✓ [notify]   Confirmation sent to #{email}")
    {:ok, %{notified: true}}
  end
end

defmodule Demo.Steps.AlwaysFails do
  @behaviour Floe.Step

  @impl true
  def execute(_input, context) do
    IO.puts("  ✗ [failing]  Step failed! (attempt #{context.attempt + 1})")
    {:error, "simulated payment gateway timeout"}
  end
end

# ── Workflow Definitions ─────────────────────────────────────────────

defmodule Demo.OrderWorkflow do
  use Floe.Workflow

  step(:validate, Demo.Steps.ValidateOrder)
  step(:charge, Demo.Steps.ChargePayment)
  step(:reserve, Demo.Steps.ReserveInventory)
  step(:notify, Demo.Steps.SendConfirmation)
end

defmodule Demo.FailingOrderWorkflow do
  use Floe.Workflow

  step(:validate, Demo.Steps.ValidateOrder)
  step(:charge, Demo.Steps.ChargePayment)
  step(:reserve, Demo.Steps.ReserveInventory)
  step(:failing, Demo.Steps.AlwaysFails, retry: [max_attempts: 2])
end

# ── Database Setup ───────────────────────────────────────────────────

defmodule Demo.Repo do
  use Ecto.Repo,
    otp_app: :floe,
    adapter: Ecto.Adapters.Postgres
end

defmodule Demo.Migration do
  use Ecto.Migration
  def up, do: Floe.Migration.up()
  def down, do: Floe.Migration.down()
end

# Configure
Application.put_env(:floe, :repo, Demo.Repo)
Application.put_env(:floe, :oban_name, Demo.Oban)

db_config = [
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "floe_demo",
  pool_size: 5
]

Application.put_env(:floe, Demo.Repo, db_config)

# Create DB before starting repo
case Demo.Repo.__adapter__().storage_up(Demo.Repo.config()) do
  :ok -> IO.puts("Created database floe_demo")
  {:error, :already_up} -> :ok
  {:error, reason} -> IO.puts("DB warning: #{inspect(reason)}")
end

# Start the repo
{:ok, _} = Demo.Repo.start_link()

# Run migration (idempotent)
Ecto.Migrator.run(Demo.Repo, [{0, Demo.Migration}], :up, all: true, log: false)

# Start Oban in inline mode (synchronous for demo)
{:ok, _} =
  Oban.start_link(
    name: Demo.Oban,
    repo: Demo.Repo,
    engine: Oban.Engines.Inline,
    queues: [floe_workflows: 5],
    testing: :inline
  )

# ── Demo 1: Successful Workflow ──────────────────────────────────────

IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("Demo 1: Successful Order Workflow")
IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("")

{:ok, execution} =
  Floe.start(Demo.OrderWorkflow, %{
    order_id: 12345,
    amount: 99_99,
    email: "customer@example.com"
  })

{:ok, final} = Floe.get(execution.id)

IO.puts("")
IO.puts("  Result: #{final.status}")
IO.puts("  Steps:")

for step <- final.steps do
  icon = if step.status == :completed, do: "✓", else: "?"
  IO.puts("    #{icon} #{step.name}: #{step.status}")
end

IO.puts("")

# ── Demo 2: Failed Workflow with Compensation ────────────────────────

IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("Demo 2: Failed Workflow → Saga Compensation")
IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("")

{:ok, execution2} =
  Floe.start(Demo.FailingOrderWorkflow, %{
    order_id: 99999,
    amount: 49_99,
    email: "customer@example.com"
  })

{:ok, final2} = Floe.get(execution2.id)

IO.puts("")
IO.puts("  Result: #{final2.status}")
IO.puts("  Steps:")

for step <- final2.steps do
  icon =
    case step.status do
      :completed -> "✓"
      :compensated -> "↺"
      :failed -> "✗"
      other -> "#{other}"
    end

  IO.puts("    #{icon} #{step.name}: #{step.status}")
end

IO.puts("")
IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("Done! Workflows persisted in Postgres (floe_demo database).")
IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
