# Floe

[![Hex.pm](https://img.shields.io/hexpm/v/floe.svg)](https://hex.pm/packages/floe)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

Durable workflow orchestration for Elixir, built on [Oban](https://github.com/sorentwo/oban).

Define multi-step workflows with **parallel execution**, **conditional branching**, **external signals**, **saga-pattern compensation**, and **automatic retries**. Each step runs as an Oban job — giving you durability, observability, and fault tolerance out of the box.

Think [Temporal](https://temporal.io/) but idiomatic Elixir, without the separate server.

## Features

- **Declarative DSL** — define workflows with a simple macro
- **Parallel steps** — run steps concurrently with `parallel do...end`
- **Conditional branching** — skip steps at runtime with `when:` conditions
- **External signals** — pause workflows with `wait_for` and resume with `Floe.signal/3`
- **Delayed start** — schedule workflows with `delay:` or `scheduled_at:` options
- **Durable execution** — each step persists in Postgres via Oban, survives crashes and restarts
- **Saga compensation** — on failure, previously completed steps are compensated in reverse order
- **Automatic retries** — configurable retry count and backoff per step
- **Step timeouts** — enforce time limits on individual step execution
- **Zero infrastructure** — runs inside your existing Phoenix/Elixir app, no separate server needed

## Installation

Add `floe` to your `mix.exs`:

```elixir
def deps do
  [
    {:floe, "~> 0.2.0"}
  ]
end
```

## Setup

### 1. Configure your repo

```elixir
# config/config.exs
config :floe, repo: MyApp.Repo
```

### 2. Run the migration

```bash
mix ecto.gen.migration add_floe_tables
```

```elixir
defmodule MyApp.Repo.Migrations.AddFloeTables do
  use Ecto.Migration

  def up, do: Floe.Migration.up()
  def down, do: Floe.Migration.down()
end
```

```bash
mix ecto.migrate
```

### 3. Add the Oban queue

```elixir
# config/config.exs
config :my_app, Oban,
  repo: MyApp.Repo,
  queues: [
    default: 10,
    floe_workflows: 5  # <-- add this
  ]
```

## Quick start

### Define steps

Each step is a module that implements `execute/2`. Optionally implement `compensate/2` for saga rollback.

```elixir
defmodule MyApp.Steps.ValidateOrder do
  @behaviour Floe.Step

  @impl true
  def execute(%{"order_id" => id}, _context) do
    {:ok, %{validated: true, order_id: id}}
  end
end

defmodule MyApp.Steps.ChargePayment do
  @behaviour Floe.Step

  @impl true
  def execute(%{"amount" => amount}, _context) do
    case Billing.charge(amount) do
      {:ok, charge} -> {:ok, %{charge_id: charge.id}}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def compensate(_input, %{results: %{charge: %{"charge_id" => id}}}) do
    Billing.refund(id)
    :ok
  end
end

defmodule MyApp.Steps.ReserveInventory do
  @behaviour Floe.Step

  @impl true
  def execute(%{"product_id" => pid, "quantity" => qty}, _context) do
    case Inventory.reserve(pid, qty) do
      :ok -> {:ok, %{reserved: true}}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def compensate(%{"product_id" => pid, "quantity" => qty}, _context) do
    Inventory.release(pid, qty)
    :ok
  end
end

defmodule MyApp.Steps.SendConfirmation do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    Mailer.send_order_confirmation(input["email"])
    {:ok, %{notified: true}}
  end
end
```

### Define a workflow

```elixir
defmodule MyApp.OrderWorkflow do
  use Floe.Workflow

  step :validate, MyApp.Steps.ValidateOrder

  parallel do
    step :charge, MyApp.Steps.ChargePayment,
      retry: [max_attempts: 5, backoff: :exponential]

    step :reserve, MyApp.Steps.ReserveInventory
  end

  step :notify, MyApp.Steps.SendConfirmation
end
```

### Run it

```elixir
# Start a workflow
{:ok, execution} = Floe.start(MyApp.OrderWorkflow, %{
  order_id: 1,
  amount: 99_99,
  product_id: "SKU-123",
  quantity: 2,
  email: "customer@example.com"
})

# Check status
{:ok, execution} = Floe.get(execution.id)
execution.status
# :running | :completed | :failed | :waiting | :cancelled | :compensated

# Cancel
{:ok, execution} = Floe.cancel(execution.id)
```

## How it works

```
Floe.start(OrderWorkflow, input)
  |
  +-- Creates execution record (Postgres)
  +-- Creates step records for each step
  +-- Enqueues first group as Oban jobs
        |
        +-- Group 0: validate --> {:ok, output} --> enqueue group 1
        |
        +-- Group 1: [charge | reserve] --> both {:ok, output} --> enqueue group 2
        |            (parallel, concurrent)
        +-- Group 2: notify --> {:ok, output} --> workflow complete!
```

**On failure (saga compensation):**

```
Step fails after retries exhausted
  |
  +-- Compensator runs in reverse:
        +-- compensate(:reserve) -> release inventory
        +-- compensate(:charge) -> refund payment
```

## Parallel steps

Steps inside a `parallel` block run concurrently. The workflow waits for all parallel steps to complete before advancing to the next group.

```elixir
defmodule MyApp.OrderWorkflow do
  use Floe.Workflow

  step :validate, MyApp.Steps.ValidateOrder

  parallel do
    step :charge, MyApp.Steps.ChargePayment
    step :reserve, MyApp.Steps.ReserveInventory
  end

  step :notify, MyApp.Steps.SendConfirmation
end
```

## Conditional branching

Use the `when:` option to conditionally execute a step. The function receives `(input, context)` and should return a boolean. When the condition returns `false`, the step is skipped.

```elixir
defmodule MyApp.OrderWorkflow do
  use Floe.Workflow

  step :validate, MyApp.Steps.ValidateOrder

  step :premium_notify, MyApp.Steps.PremiumNotify,
    when: fn input, _ctx -> input["tier"] == "premium" end

  step :notify, MyApp.Steps.SendConfirmation
end
```

## External signals (pause/resume)

Use `wait_for` to pause a workflow until an external event arrives. Resume it with `Floe.signal/3`. The signal data is merged into the workflow input for subsequent steps.

```elixir
defmodule MyApp.ApprovalWorkflow do
  use Floe.Workflow

  step :validate, MyApp.Steps.ValidateOrder
  wait_for :approval
  step :process, MyApp.Steps.ProcessOrder
end
```

```elixir
# Start the workflow -- it pauses at wait_for
{:ok, exec} = Floe.start(MyApp.ApprovalWorkflow, %{order_id: 42})

# Later, when approval arrives:
{:ok, resumed} = Floe.signal(exec.id, :approval, %{approved_by: "admin"})
# Workflow resumes and runs :process step
```

## Delayed start

Schedule workflows to start after a delay or at a specific time.

```elixir
# Start after 30 seconds
{:ok, exec} = Floe.start(MyApp.OrderWorkflow, input, delay: 30)

# Start at a specific time
future = DateTime.add(DateTime.utc_now(), 3600, :second)
{:ok, exec} = Floe.start(MyApp.OrderWorkflow, input, scheduled_at: future)
```

## Step options

```elixir
step :name, StepModule,
  # Retry configuration
  retry: [
    max_attempts: 5,         # default: 3
    backoff: :exponential     # :exponential or :linear
  ],

  # Step timeout in milliseconds
  timeout: :timer.minutes(2),

  # Explicit compensation function (overrides module's compensate/2)
  compensate_with: {MyApp.Compensations, :custom_refund},

  # Conditional execution
  when: fn input, _ctx -> input["should_run"] == true end
```

## Step context

Every step receives a context map as the second argument:

```elixir
def execute(input, context) do
  context.workflow_id  # UUID of the current execution
  context.step_name    # atom name of this step
  context.results      # %{step_name => output} of all completed steps
  context.attempt      # current attempt number (0-indexed)
end
```

## Design decisions

| Decision | Rationale |
|----------|-----------|
| Built on Oban | Battle-tested job processing, no new infrastructure needed |
| Steps as Oban jobs | Durable, retryable, observable via Oban telemetry |
| Postgres for state | Your app already has it, no Redis/external store required |
| Saga over 2PC | Practical for distributed services, explicit compensation |
| Group-based execution | Steps advance by group; parallel steps share a group, sequential steps get their own |
| Row-level locking | `SELECT FOR UPDATE` ensures safe concurrent parallel step completion |
| Compile-time DSL | Catches errors early, provides clear workflow definitions |

## Testing

Run the test suite:

```bash
mix test
```

For verbose output:

```bash
mix test --trace
```

Run the interactive features demo (requires a local Postgres):

```bash
mix run examples/features_demo.exs
```

## Requires

- Elixir >= 1.14
- Oban >= 2.17
- PostgreSQL

## License

MIT — see [LICENSE](LICENSE) for details.
