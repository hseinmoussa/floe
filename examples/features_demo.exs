# Features Demo — run with: mix run examples/features_demo.exs
Logger.configure(level: :warning)

defmodule DemoMigration do
  use Ecto.Migration
  def up, do: Floe.Migration.up()
  def down, do: Floe.Migration.down()
end

defmodule DemoRepo do
  use Ecto.Repo, otp_app: :floe, adapter: Ecto.Adapters.Postgres
end

# --- Step modules ---

defmodule Steps.Validate do
  @behaviour Floe.Step
  def execute(input, _ctx) do
    IO.puts("  [validate] Validating order ##{input["order_id"]}")
    {:ok, %{validated: true}}
  end
end

defmodule Steps.Charge do
  @behaviour Floe.Step
  def execute(input, _ctx) do
    IO.puts("  [charge] Charging payment for order ##{input["order_id"]}")
    Process.sleep(100)
    {:ok, %{charge_id: "ch_#{:rand.uniform(9999)}"}}
  end
  def compensate(_input, %{results: %{charge: %{"charge_id" => id}}}) do
    IO.puts("  [charge] COMPENSATING — refunding #{id}")
    :ok
  end
end

defmodule Steps.Reserve do
  @behaviour Floe.Step
  def execute(input, _ctx) do
    IO.puts("  [reserve] Reserving inventory for order ##{input["order_id"]}")
    Process.sleep(100)
    {:ok, %{reserved: true, warehouse: "US-EAST"}}
  end
  def compensate(_input, _ctx) do
    IO.puts("  [reserve] COMPENSATING — releasing inventory")
    :ok
  end
end

defmodule Steps.PremiumNotify do
  @behaviour Floe.Step
  def execute(_input, _ctx) do
    IO.puts("  [premium] Sending VIP notification")
    {:ok, %{vip_notified: true}}
  end
end

defmodule Steps.Notify do
  @behaviour Floe.Step
  def execute(_input, _ctx) do
    IO.puts("  [notify] Sending confirmation email")
    {:ok, %{notified: true}}
  end
end

defmodule Steps.Process do
  @behaviour Floe.Step
  def execute(input, _ctx) do
    approved_by = input["approved_by"] || "unknown"
    IO.puts("  [process] Processing approved order (by #{approved_by})")
    {:ok, %{processed: true}}
  end
end

# --- Workflows ---

defmodule Demo.ParallelWorkflow do
  use Floe.Workflow

  step :validate, Steps.Validate

  parallel do
    step :charge, Steps.Charge
    step :reserve, Steps.Reserve
  end

  step :notify, Steps.Notify
end

defmodule Demo.ConditionalWorkflow do
  use Floe.Workflow

  step :validate, Steps.Validate

  step :premium_notify, Steps.PremiumNotify,
    when: fn input, _ctx -> input["tier"] == "premium" end

  step :notify, Steps.Notify
end

defmodule Demo.SignalWorkflow do
  use Floe.Workflow

  step :validate, Steps.Validate
  wait_for :approval
  step :process, Steps.Process
end

defmodule Demo.DelayWorkflow do
  use Floe.Workflow

  step :validate, Steps.Validate
  step :notify, Steps.Notify
end

# --- Setup ---

Application.put_env(:floe, DemoRepo,
  database: "floe_features_demo",
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  pool_size: 5
)
Application.put_env(:floe, :repo, DemoRepo)
Application.put_env(:floe, :oban_name, DemoOban)

DemoRepo.__adapter__().storage_up(DemoRepo.config())
{:ok, _} = DemoRepo.start_link()
Ecto.Migrator.run(DemoRepo, [{0, DemoMigration}], :down, all: true, log: false)
Ecto.Migrator.run(DemoRepo, [{0, DemoMigration}], :up, all: true, log: false)

{:ok, _} = Oban.start_link(
  name: DemoOban,
  repo: DemoRepo,
  engine: Oban.Engines.Inline,
  queues: [floe_workflows: 10],
  testing: :inline
)

IO.puts("\n" <> String.duplicate("=", 60))
IO.puts("  FLOE FEATURES DEMO")
IO.puts(String.duplicate("=", 60))

# ============================================================
# 1. PARALLEL STEPS
# ============================================================
IO.puts("\n--- 1. PARALLEL STEPS ---")
IO.puts("Workflow: validate -> [charge | reserve] -> notify\n")

{:ok, exec} = Floe.start(Demo.ParallelWorkflow, %{"order_id" => 42})
{:ok, result} = Floe.get(exec.id)

IO.puts("\n  Status: #{result.status}")
for step <- result.steps do
  IO.puts("  Step #{step.name} (group #{step.group}): #{step.status}")
end

charge = Enum.find(result.steps, &(&1.name == "charge"))
reserve = Enum.find(result.steps, &(&1.name == "reserve"))
IO.puts("\n  charge and reserve share group? #{charge.group == reserve.group}")
IO.puts("  Result: #{if result.status == :completed, do: "PASS", else: "FAIL"}")

# ============================================================
# 2. CONDITIONAL BRANCHING
# ============================================================
IO.puts("\n--- 2. CONDITIONAL BRANCHING ---")

IO.puts("\n  Test A: tier=basic (should SKIP premium step)")
{:ok, exec_basic} = Floe.start(Demo.ConditionalWorkflow, %{"order_id" => 1, "tier" => "basic"})
{:ok, basic} = Floe.get(exec_basic.id)
premium_step = Enum.find(basic.steps, &(&1.name == "premium_notify"))
IO.puts("  premium_notify status: #{premium_step.status}")
IO.puts("  Result: #{if premium_step.status == :skipped, do: "PASS", else: "FAIL"}")

IO.puts("\n  Test B: tier=premium (should RUN premium step)")
{:ok, exec_prem} = Floe.start(Demo.ConditionalWorkflow, %{"order_id" => 2, "tier" => "premium"})
{:ok, prem} = Floe.get(exec_prem.id)
premium_step2 = Enum.find(prem.steps, &(&1.name == "premium_notify"))
IO.puts("  premium_notify status: #{premium_step2.status}")
IO.puts("  Result: #{if premium_step2.status == :completed, do: "PASS", else: "FAIL"}")

# ============================================================
# 3. PAUSE/RESUME WITH SIGNALS
# ============================================================
IO.puts("\n--- 3. PAUSE/RESUME WITH SIGNALS ---")
IO.puts("Workflow: validate -> wait_for(:approval) -> process\n")

{:ok, exec_sig} = Floe.start(Demo.SignalWorkflow, %{"order_id" => 99})
{:ok, paused} = Floe.get(exec_sig.id)

IO.puts("  After start:")
IO.puts("    Execution status: #{paused.status}")
for step <- paused.steps do
  IO.puts("    Step #{step.name}: #{step.status}")
end

is_waiting = paused.status == :waiting
IO.puts("  Workflow paused? #{if is_waiting, do: "PASS", else: "FAIL"}")

IO.puts("\n  Sending signal: Floe.signal(id, :approval, %{approved_by: \"admin\"})")
{:ok, resumed} = Floe.signal(exec_sig.id, :approval, %{"approved_by" => "admin"})

IO.puts("\n  After signal:")
IO.puts("    Execution status: #{resumed.status}")
for step <- resumed.steps do
  output = if step.output, do: " -> #{inspect(step.output)}", else: ""
  IO.puts("    Step #{step.name}: #{step.status}#{output}")
end
IO.puts("  Result: #{if resumed.status == :completed, do: "PASS", else: "FAIL"}")

# ============================================================
# 4. DELAYED START
# ============================================================
IO.puts("\n--- 4. DELAYED START ---")
IO.puts("Starting workflow with delay: 0 (immediate in inline mode)\n")

{:ok, exec_delay} = Floe.start(Demo.DelayWorkflow, %{"order_id" => 77}, delay: 0)
{:ok, delayed} = Floe.get(exec_delay.id)

IO.puts("  Status: #{delayed.status}")
IO.puts("  Result: #{if delayed.status == :completed, do: "PASS", else: "FAIL"}")

IO.puts("\nStarting workflow with scheduled_at (future time, runs immediately in inline mode)\n")
future = DateTime.add(DateTime.utc_now(), 3600, :second)
{:ok, exec_sched} = Floe.start(Demo.DelayWorkflow, %{"order_id" => 78}, scheduled_at: future)
{:ok, sched} = Floe.get(exec_sched.id)

IO.puts("  Status: #{sched.status}")
IO.puts("  Result: #{if sched.status == :completed, do: "PASS", else: "FAIL"}")

# ============================================================
# SUMMARY
# ============================================================
IO.puts("\n" <> String.duplicate("=", 60))

results = [
  {"Parallel steps", result.status == :completed},
  {"Conditional skip", premium_step.status == :skipped},
  {"Conditional run", premium_step2.status == :completed},
  {"Signal pause", is_waiting},
  {"Signal resume", resumed.status == :completed},
  {"Delay start", delayed.status == :completed},
  {"Scheduled start", sched.status == :completed}
]

all_pass = Enum.all?(results, &elem(&1, 1))

for {name, pass} <- results do
  icon = if pass, do: "[PASS]", else: "[FAIL]"
  IO.puts("  #{icon} #{name}")
end

IO.puts(String.duplicate("=", 60))
IO.puts(if all_pass, do: "  ALL 7 CHECKS PASSED", else: "  SOME CHECKS FAILED")
IO.puts(String.duplicate("=", 60) <> "\n")
