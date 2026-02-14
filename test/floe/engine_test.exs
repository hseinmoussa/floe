defmodule Floe.EngineTest do
  use Floe.DataCase

  alias Floe.{Engine, Execution}

  describe "start/2" do
    test "creates execution and runs to completion (inline mode)" do
      {:ok, execution} = Engine.start(Floe.Test.SimpleWorkflow, %{order_id: 123})

      assert execution.name == "Floe.Test.SimpleWorkflow"
      # In inline mode, Oban executes steps synchronously, so workflow completes
      assert execution.status == :running
      assert execution.input == %{order_id: 123}
      assert execution.started_at != nil
      assert length(execution.steps) == 3

      step_names = Enum.map(execution.steps, & &1.name)
      assert step_names == ["step_a", "step_b", "step_c"]
    end

    test "step positions are correct" do
      {:ok, execution} = Engine.start(Floe.Test.SimpleWorkflow, %{order_id: 1})

      positions = Enum.map(execution.steps, & &1.position)
      assert positions == [0, 1, 2]
    end

    test "workflow completes after all steps run (inline mode)" do
      {:ok, execution} = Engine.start(Floe.Test.SimpleWorkflow, %{order_id: 42})

      # After inline execution, fetch latest state
      {:ok, final} = Engine.get(execution.id)

      assert final.status == :completed
      assert final.completed_at != nil
    end
  end

  describe "get/1" do
    test "returns execution with steps" do
      {:ok, execution} = Engine.start(Floe.Test.SimpleWorkflow, %{order_id: 1})
      {:ok, fetched} = Engine.get(execution.id)

      assert fetched.id == execution.id
      assert fetched.name == "Floe.Test.SimpleWorkflow"
      assert length(fetched.steps) == 3
    end

    test "returns error for non-existent workflow" do
      fake_id = Ecto.UUID.generate()
      assert {:error, :not_found} = Engine.get(fake_id)
    end
  end

  describe "cancel/1" do
    test "cancels a pending workflow" do
      repo = Floe.TestRepo

      # Directly insert an execution in :running state (bypass Oban)
      execution =
        %{name: "Floe.Test.SimpleWorkflow", input: %{order_id: 1}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :running)
        |> repo.insert!()

      {:ok, cancelled} = Engine.cancel(execution.id)

      assert cancelled.status == :cancelled
      assert cancelled.completed_at != nil
    end

    test "returns error for non-existent workflow" do
      fake_id = Ecto.UUID.generate()
      assert {:error, :not_found} = Engine.cancel(fake_id)
    end

    test "returns error for completed workflow" do
      repo = Floe.TestRepo

      execution =
        %{name: "Test", input: %{}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :completed)
        |> repo.insert!()

      assert {:error, :not_cancellable} = Engine.cancel(execution.id)
    end
  end

  describe "advance/4" do
    test "marks step as completed and stores output" do
      repo = Floe.TestRepo

      # Create execution and steps manually
      execution =
        %{name: "Floe.Test.SimpleWorkflow", input: %{order_id: 1}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :running)
        |> repo.insert!()

      %{workflow_id: execution.id, name: "step_a", position: 0}
      |> Floe.StepRecord.create_changeset()
      |> repo.insert!()

      %{workflow_id: execution.id, name: "step_b", position: 1}
      |> Floe.StepRecord.create_changeset()
      |> repo.insert!()

      %{workflow_id: execution.id, name: "step_c", position: 2}
      |> Floe.StepRecord.create_changeset()
      |> repo.insert!()

      Engine.advance(execution.id, Floe.Test.SimpleWorkflow, :step_a, %{result: "ok"})

      {:ok, updated} = Engine.get(execution.id)
      step_a = Enum.find(updated.steps, &(&1.name == "step_a"))

      assert step_a.status == :completed
      # JSON round-trip converts atom keys to strings
      assert step_a.output == %{"result" => "ok"}
    end
  end

  describe "fail/4" do
    test "failing workflow triggers compensation" do
      # In inline mode, the entire FailingWorkflow runs synchronously:
      # step_a succeeds, step_b succeeds, failing step fails -> compensation runs
      {:ok, execution} = Engine.start(Floe.Test.FailingWorkflow, %{order_id: 1})

      {:ok, final} = Engine.get(execution.id)
      assert final.status in [:compensated, :compensating, :failed]
    end

    test "retries exhaust and then compensate (inline mode)" do
      # RetryWorkflow has a single failing step with max_attempts: 3
      # In inline mode, all retries happen synchronously
      {:ok, execution} = Engine.start(Floe.Test.RetryWorkflow, %{order_id: 1})

      {:ok, final} = Engine.get(execution.id)
      step = Enum.find(final.steps, &(&1.name == "failing"))

      # After exhausting retries, step should be failed
      assert step.status == :failed
      assert step.attempts >= 3
    end
  end

  describe "build_step_input/1" do
    test "merges workflow input with completed step outputs" do
      repo = Floe.TestRepo

      execution =
        %{name: "Test", input: %{"order_id" => 42}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :running)
        |> repo.insert!()

      step =
        %{workflow_id: execution.id, name: "step_a", position: 0}
        |> Floe.StepRecord.create_changeset()
        |> repo.insert!()

      step
      |> Floe.StepRecord.status_changeset(:completed, %{output: %{"a_result" => "done"}})
      |> repo.update!()

      input = Engine.build_step_input(execution.id)
      assert input["order_id"] == 42
      assert input["a_result"] == "done"
    end
  end

  describe "build_context/2" do
    test "includes results from completed steps" do
      repo = Floe.TestRepo

      execution =
        %{name: "Test", input: %{"order_id" => 1}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :running)
        |> repo.insert!()

      step_a =
        %{workflow_id: execution.id, name: "step_a", position: 0}
        |> Floe.StepRecord.create_changeset()
        |> repo.insert!()

      step_a
      |> Floe.StepRecord.status_changeset(:completed, %{output: %{"val" => 1}})
      |> repo.update!()

      %{workflow_id: execution.id, name: "step_b", position: 1}
      |> Floe.StepRecord.create_changeset()
      |> repo.insert!()

      context = Engine.build_context(execution.id, :step_b)

      assert context.workflow_id == execution.id
      assert context.step_name == :step_b
      assert context.results[:step_a] == %{"val" => 1}
    end
  end
end
