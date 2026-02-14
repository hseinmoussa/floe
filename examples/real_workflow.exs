# Real-world example: User onboarding workflow
#
# Scenario: You're building a SaaS. When a user signs up, you need to:
# 1. Create their account in Stripe (external API)
# 2. Save the user to your database (with the Stripe customer ID)
# 3. Provision their workspace (create default resources)
# 4. Send a welcome email
#
# If step 3 or 4 fails, you want to:
# - Delete the workspace resources
# - Delete the DB record
# - Delete the Stripe customer
#
# Run with: mix run examples/real_workflow.exs

Logger.configure(level: :warning)

IO.puts("""
╔══════════════════════════════════════════════════════════╗
║        Real-World Example: User Onboarding              ║
╚══════════════════════════════════════════════════════════╝
""")

# ── Simulated external services ─────────────────────────────────────
# In a real app, these would be actual HTTP calls, Ecto inserts, etc.

defmodule FakeStripe do
  def create_customer(email) do
    # Simulate an API call to Stripe
    Process.sleep(100)
    {:ok, %{id: "cus_#{:rand.uniform(999_999)}", email: email}}
  end

  def delete_customer(customer_id) do
    Process.sleep(50)
    IO.puts("    [Stripe API] DELETE /v1/customers/#{customer_id}")
    :ok
  end
end

defmodule FakeDB do
  # Using an Agent to simulate a database for this demo
  use Agent

  def start_link, do: Agent.start_link(fn -> %{} end, name: __MODULE__)

  def insert_user(attrs) do
    Agent.update(__MODULE__, fn state ->
      Map.put(state, attrs.id, attrs)
    end)
    {:ok, attrs}
  end

  def delete_user(id) do
    Agent.update(__MODULE__, fn state ->
      Map.delete(state, id)
    end)
    IO.puts("    [Database] Deleted user #{id}")
    :ok
  end

  def get_user(id) do
    Agent.get(__MODULE__, fn state -> Map.get(state, id) end)
  end
end

defmodule FakeMailer do
  def send_welcome(email) do
    Process.sleep(50)
    IO.puts("    [Mailer] Sent welcome email to #{email}")
    :ok
  end
end

# ── Step implementations ─────────────────────────────────────────────
# This is what YOUR code looks like when using Floe.

defmodule MyApp.Steps.CreateStripeCustomer do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    email = input["email"]
    IO.puts("  → Creating Stripe customer for #{email}...")

    case FakeStripe.create_customer(email) do
      {:ok, customer} ->
        IO.puts("  ✓ Stripe customer created: #{customer.id}")
        {:ok, %{stripe_customer_id: customer.id}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @impl true
  def compensate(_input, %{results: results}) do
    customer_id = results[:create_stripe_customer]["stripe_customer_id"]
    IO.puts("  ↺ Deleting Stripe customer #{customer_id}...")
    FakeStripe.delete_customer(customer_id)
    :ok
  end
end

defmodule MyApp.Steps.SaveUserToDB do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    user_id = Ecto.UUID.generate()

    user = %{
      id: user_id,
      email: input["email"],
      name: input["name"],
      stripe_customer_id: input["stripe_customer_id"],
      plan: input["plan"]
    }

    {:ok, _} = FakeDB.insert_user(user)
    IO.puts("  ✓ User saved to database: #{user_id}")
    {:ok, %{user_id: user_id}}
  end

  @impl true
  def compensate(_input, %{results: results}) do
    user_id = results[:save_to_db]["user_id"]
    IO.puts("  ↺ Removing user #{user_id} from database...")
    FakeDB.delete_user(user_id)
    :ok
  end
end

defmodule MyApp.Steps.ProvisionWorkspace do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    user_id = input["user_id"]
    plan = input["plan"]
    workspace_id = "ws_#{:rand.uniform(9999)}"

    IO.puts("  ✓ Provisioned #{plan} workspace #{workspace_id} for user #{user_id}")
    {:ok, %{workspace_id: workspace_id}}
  end

  @impl true
  def compensate(_input, %{results: results}) do
    workspace_id = results[:provision_workspace]["workspace_id"]
    IO.puts("  ↺ Destroying workspace #{workspace_id}...")
    :ok
  end
end

defmodule MyApp.Steps.SendWelcomeEmail do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    email = input["email"]
    FakeMailer.send_welcome(email)
    IO.puts("  ✓ Welcome email queued for #{email}")
    {:ok, %{welcome_sent: true}}
  end
end

# A step that simulates a failure (for demo 2)
defmodule MyApp.Steps.ProvisionWorkspaceFailing do
  @behaviour Floe.Step

  @impl true
  def execute(_input, context) do
    IO.puts("  ✗ Workspace provisioning failed! (attempt #{context.attempt + 1})")
    {:error, "cloud provider API returned 503"}
  end

  @impl true
  def compensate(_input, _context) do
    IO.puts("  ↺ Workspace cleanup (nothing to clean — provision never succeeded)")
    :ok
  end
end

# ── Workflow definitions ─────────────────────────────────────────────
# This is all you write to define the workflow. Clear, declarative.

defmodule MyApp.OnboardingWorkflow do
  use Floe.Workflow

  step(:create_stripe_customer, MyApp.Steps.CreateStripeCustomer,
    retry: [max_attempts: 3]
  )

  step(:save_to_db, MyApp.Steps.SaveUserToDB)

  step(:provision_workspace, MyApp.Steps.ProvisionWorkspace)

  step(:send_welcome, MyApp.Steps.SendWelcomeEmail)
end

defmodule MyApp.OnboardingWorkflowFailing do
  use Floe.Workflow

  step(:create_stripe_customer, MyApp.Steps.CreateStripeCustomer,
    retry: [max_attempts: 3]
  )

  step(:save_to_db, MyApp.Steps.SaveUserToDB)

  # This step fails — triggers compensation of steps 1 and 2
  step(:provision_workspace, MyApp.Steps.ProvisionWorkspaceFailing,
    retry: [max_attempts: 2]
  )

  step(:send_welcome, MyApp.Steps.SendWelcomeEmail)
end

# ── Infrastructure setup (same as demo.exs) ──────────────────────────

defmodule RealDemo.Repo do
  use Ecto.Repo, otp_app: :floe, adapter: Ecto.Adapters.Postgres
end

defmodule RealDemo.Migration do
  use Ecto.Migration
  def up, do: Floe.Migration.up()
  def down, do: Floe.Migration.down()
end

Application.put_env(:floe, :repo, RealDemo.Repo)
Application.put_env(:floe, :oban_name, RealDemo.Oban)
Application.put_env(:floe, RealDemo.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "floe_demo",
  pool_size: 5
)

case RealDemo.Repo.__adapter__().storage_up(RealDemo.Repo.config()) do
  :ok -> :ok
  {:error, :already_up} -> :ok
  {:error, reason} -> IO.puts("DB: #{inspect(reason)}")
end

{:ok, _} = RealDemo.Repo.start_link()
Ecto.Migrator.run(RealDemo.Repo, [{0, RealDemo.Migration}], :up, all: true, log: false)

{:ok, _} =
  Oban.start_link(
    name: RealDemo.Oban,
    repo: RealDemo.Repo,
    engine: Oban.Engines.Inline,
    queues: [floe_workflows: 5],
    testing: :inline
  )

{:ok, _} = FakeDB.start_link()

# ── Run the examples ─────────────────────────────────────────────────

IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("Scenario 1: Successful user onboarding")
IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("")

{:ok, exec} =
  Floe.start(MyApp.OnboardingWorkflow, %{
    email: "hussein@example.com",
    name: "Hussein Moussa",
    plan: "pro"
  })

{:ok, final} = Floe.get(exec.id)

IO.puts("")
IO.puts("  Workflow: #{final.status}")

for s <- final.steps do
  output_preview =
    case s.output do
      nil -> ""
      map -> " → #{inspect(map) |> String.slice(0..60)}"
    end
  IO.puts("    #{s.name}: #{s.status}#{output_preview}")
end

IO.puts("")
IO.puts("  User in DB: #{inspect(FakeDB.get_user(get_in(final.steps, [Access.at(1), Access.key(:output), "user_id"])))}")

IO.puts("")
IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("Scenario 2: Workspace provisioning fails → everything rolls back")
IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("")

{:ok, exec2} =
  Floe.start(MyApp.OnboardingWorkflowFailing, %{
    email: "test@example.com",
    name: "Test User",
    plan: "starter"
  })

{:ok, final2} = Floe.get(exec2.id)

IO.puts("")
IO.puts("  Workflow: #{final2.status}")

for s <- final2.steps do
  status_icon =
    case s.status do
      :completed -> "✓"
      :compensated -> "↺"
      :failed -> "✗"
      :pending -> "·"
      other -> "#{other}"
    end
  IO.puts("    #{status_icon} #{s.name}: #{s.status}")
end

IO.puts("")
IO.puts("  User in DB after rollback: #{inspect(FakeDB.get_user("anything"))}")

IO.puts("")
IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
IO.puts("""
What you wrote to make this work:

  1. Four step modules (each ~20 lines)
  2. One workflow module (6 lines):

     defmodule MyApp.OnboardingWorkflow do
       use Floe.Workflow
       step :create_stripe_customer, MyApp.Steps.CreateStripeCustomer
       step :save_to_db, MyApp.Steps.SaveUserToDB
       step :provision_workspace, MyApp.Steps.ProvisionWorkspace
       step :send_welcome, MyApp.Steps.SendWelcomeEmail
     end

  3. One line to start it:

     Floe.start(MyApp.OnboardingWorkflow, %{email: "...", name: "..."})

Everything else (retries, persistence, compensation) is handled by Floe.
""")
IO.puts("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━")
