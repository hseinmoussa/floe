defmodule Floe.EngineTest do
  use Floe.DataCase

  alias Floe.{Engine, Execution}

  describe "start/2" do
    test "creates execution and runs to completion (inline mode)" do
      {:ok, execution} = Engine.start(Floe.Test.SimpleWorkflow, %{order_id: 123})

      assert execution.name == "Floe.Test.SimpleWorkflow"
      assert execution.input == %{"order_id" => 123}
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
    test "cancels a running workflow" do
      repo = Floe.TestRepo

      execution =
        %{name: "Floe.Test.SimpleWorkflow", input: %{order_id: 1}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :running)
        |> repo.insert!()

      {:ok, cancelled} = Engine.cancel(execution.id)

      assert cancelled.status == :cancelled
      assert cancelled.completed_at != nil
    end

    test "cancels a waiting workflow" do
      repo = Floe.TestRepo

      execution =
        %{name: "Test", input: %{}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :waiting)
        |> repo.insert!()

      {:ok, cancelled} = Engine.cancel(execution.id)
      assert cancelled.status == :cancelled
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
      assert step_a.output == %{"result" => "ok"}
    end
  end

  describe "fail/4" do
    test "failing workflow triggers compensation" do
      {:ok, execution} = Engine.start(Floe.Test.FailingWorkflow, %{order_id: 1})

      {:ok, final} = Engine.get(execution.id)
      assert final.status in [:compensated, :compensating, :failed]
    end

    test "retries exhaust and then compensate (inline mode)" do
      {:ok, execution} = Engine.start(Floe.Test.RetryWorkflow, %{order_id: 1})

      {:ok, final} = Engine.get(execution.id)
      step = Enum.find(final.steps, &(&1.name == "failing"))

      assert step.status == :failed
      assert step.attempts >= 3
    end
  end

  describe "parallel execution" do
    test "parallel workflow completes all steps" do
      {:ok, execution} = Engine.start(Floe.Test.ParallelWorkflow, %{order_id: 1})

      {:ok, final} = Engine.get(execution.id)

      assert final.status == :completed

      step_statuses =
        final.steps
        |> Enum.map(&{&1.name, &1.status})
        |> Map.new()

      assert step_statuses["validate"] == :completed
      assert step_statuses["charge"] == :completed
      assert step_statuses["reserve"] == :completed
      assert step_statuses["notify"] == :completed
    end

    test "parallel steps produce correct outputs" do
      {:ok, execution} = Engine.start(Floe.Test.ParallelWorkflow, %{order_id: 1})
      {:ok, final} = Engine.get(execution.id)

      charge = Enum.find(final.steps, &(&1.name == "charge"))
      reserve = Enum.find(final.steps, &(&1.name == "reserve"))

      assert charge.output == %{"parallel_a" => "done"}
      assert reserve.output == %{"parallel_b" => "done"}
    end

    test "parallel workflow has correct group assignments in DB" do
      {:ok, execution} = Engine.start(Floe.Test.ParallelWorkflow, %{order_id: 1})
      {:ok, final} = Engine.get(execution.id)

      charge = Enum.find(final.steps, &(&1.name == "charge"))
      reserve = Enum.find(final.steps, &(&1.name == "reserve"))

      # Parallel steps share the same group in DB
      assert charge.group == reserve.group
    end
  end

  describe "conditional execution" do
    test "skips step when condition is false" do
      {:ok, execution} =
        Engine.start(Floe.Test.ConditionalWorkflow, %{order_id: 1, tier: "basic"})

      {:ok, final} = Engine.get(execution.id)

      assert final.status == :completed

      premium = Enum.find(final.steps, &(&1.name == "premium_notify"))
      assert premium.status == :skipped
    end

    test "runs step when condition is true" do
      {:ok, execution} =
        Engine.start(Floe.Test.ConditionalWorkflow, %{order_id: 1, tier: "premium"})

      {:ok, final} = Engine.get(execution.id)

      assert final.status == :completed

      premium = Enum.find(final.steps, &(&1.name == "premium_notify"))
      assert premium.status == :completed
      assert premium.output == %{"premium" => "notified"}
    end

    test "workflow completes with all steps skipped in a group" do
      {:ok, execution} =
        Engine.start(Floe.Test.AllSkippedWorkflow, %{order_id: 1})

      {:ok, final} = Engine.get(execution.id)

      assert final.status == :completed

      skipped = Enum.find(final.steps, &(&1.name == "skip_me"))
      assert skipped.status == :skipped

      # Steps before and after the skipped one still complete
      validate = Enum.find(final.steps, &(&1.name == "validate"))
      notify = Enum.find(final.steps, &(&1.name == "notify"))
      assert validate.status == :completed
      assert notify.status == :completed
    end
  end

  describe "signal/wait_for" do
    test "workflow pauses at wait_for step" do
      {:ok, execution} = Engine.start(Floe.Test.SignalWorkflow, %{order_id: 1})

      {:ok, paused} = Engine.get(execution.id)

      assert paused.status == :waiting

      approval = Enum.find(paused.steps, &(&1.name == "approval"))
      assert approval.status == :waiting

      # validate completed, process still pending
      validate = Enum.find(paused.steps, &(&1.name == "validate"))
      assert validate.status == :completed

      process = Enum.find(paused.steps, &(&1.name == "process"))
      assert process.status == :pending
    end

    test "signal resumes workflow to completion" do
      {:ok, execution} = Engine.start(Floe.Test.SignalWorkflow, %{order_id: 1})

      {:ok, paused} = Engine.get(execution.id)
      assert paused.status == :waiting

      # Send signal
      {:ok, resumed} = Engine.signal(execution.id, :approval, %{approved_by: "admin"})

      assert resumed.status == :completed

      approval = Enum.find(resumed.steps, &(&1.name == "approval"))
      assert approval.status == :completed
      assert approval.output == %{"approved_by" => "admin"}

      process = Enum.find(resumed.steps, &(&1.name == "process"))
      assert process.status == :completed
    end

    test "signal returns error for non-waiting step" do
      {:ok, execution} = Engine.start(Floe.Test.SimpleWorkflow, %{order_id: 1})

      assert {:error, :signal_not_found} = Engine.signal(execution.id, :nonexistent)
    end
  end

  describe "delay" do
    test "delayed workflow starts and completes (inline mode)" do
      {:ok, execution} = Engine.start(Floe.Test.SimpleWorkflow, %{order_id: 1}, delay: 0)

      {:ok, final} = Engine.get(execution.id)

      # In inline mode, even delayed workflows execute immediately
      assert final.status == :completed
    end

    test "scheduled_at option is accepted" do
      future = DateTime.add(DateTime.utc_now(), 60, :second)

      {:ok, execution} =
        Engine.start(Floe.Test.SimpleWorkflow, %{order_id: 1}, scheduled_at: future)

      {:ok, final} = Engine.get(execution.id)
      # Inline mode runs immediately regardless of schedule
      assert final.status == :completed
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
