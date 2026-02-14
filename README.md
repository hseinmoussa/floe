# Floe

[![Hex.pm](https://img.shields.io/hexpm/v/floe.svg)](https://hex.pm/packages/floe)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

Durable workflow orchestration for Elixir, built on [Oban](https://github.com/sorentwo/oban).

Define multi-step workflows with **saga-pattern compensation**, **automatic retries**, and **timeouts**. Each step runs as an Oban job — giving you durability, observability, and fault tolerance out of the box.

Think [Temporal](https://temporal.io/) but idiomatic Elixir, without the separate server.

## Features

- **Declarative DSL** — define workflows as a sequence of steps with a simple macro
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
    {:floe, "~> 0.1.0"}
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

  step :charge, MyApp.Steps.ChargePayment,
    retry: [max_attempts: 5, backoff: :exponential]

  step :reserve, MyApp.Steps.ReserveInventory

  step :notify, MyApp.Steps.SendConfirmation
end
```

### Run it

```elixir
# Start a workflow
{:ok, execution} = Floe.start(MyApp.OrderWorkflow, %{
  amount: 99_99,
  product_id: "SKU-123",
  quantity: 2,
  email: "customer@example.com"
})

# Check status
{:ok, execution} = Floe.get(execution.id)
execution.status  # :pending | :running | :completed | :failed | :compensating | :compensated

# Cancel
{:ok, execution} = Floe.cancel(execution.id)
```

## How it works

```
Floe.start(OrderWorkflow, input)
  │
  ├── Creates execution record (Postgres)
  ├── Creates step records for each step
  └── Enqueues first step as Oban job
        │
        ├── Step 1: charge ──→ {:ok, output} ──→ enqueue step 2
        │                  └─→ {:error, _}  ──→ retry or compensate
        │
        ├── Step 2: reserve ──→ {:ok, output} ──→ enqueue step 3
        │
        └── Step 3: notify ──→ {:ok, output} ──→ workflow complete!
```

**On failure (saga compensation):**

```
Step 3 fails after retries exhausted
  │
  └── Compensator runs in reverse:
        ├── compensate(:reserve) → release inventory
        └── compensate(:charge) → refund payment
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
  compensate_with: {MyApp.Compensations, :custom_refund}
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
| Sequential steps | Predictable, debuggable execution; parallel support planned |
| Compile-time DSL | Catches errors early, provides clear workflow definitions |

## Requires

- Elixir >= 1.14
- Oban >= 2.17
- PostgreSQL

## License

MIT — see [LICENSE](LICENSE) for details.
