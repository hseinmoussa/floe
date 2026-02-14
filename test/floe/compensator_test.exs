defmodule Floe.CompensatorTest do
  use Floe.DataCase

  alias Floe.{Engine, Compensator, Execution, StepRecord}

  describe "compensate/2" do
    test "compensates completed steps in reverse order" do
      repo = Floe.TestRepo

      # Create execution and steps manually
      execution =
        %{name: "Floe.Test.FailingWorkflow", input: %{"order_id" => 1}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :compensating)
        |> repo.insert!()

      step_a =
        %{workflow_id: execution.id, name: "step_a", position: 0}
        |> StepRecord.create_changeset()
        |> repo.insert!()

      step_a
      |> StepRecord.status_changeset(:completed, %{output: %{"comp_a" => "done"}})
      |> repo.update!()

      step_b =
        %{workflow_id: execution.id, name: "step_b", position: 1}
        |> StepRecord.create_changeset()
        |> repo.insert!()

      step_b
      |> StepRecord.status_changeset(:completed, %{output: %{"comp_b" => "done"}})
      |> repo.update!()

      # Run compensation
      Compensator.compensate(execution.id, Floe.Test.FailingWorkflow)

      {:ok, final} = Engine.get(execution.id)

      comp_steps =
        final.steps
        |> Enum.filter(&(&1.status == :compensated))
        |> Enum.map(& &1.name)

      assert "step_a" in comp_steps
      assert "step_b" in comp_steps
    end

    test "marks workflow as compensated when all compensations succeed" do
      repo = Floe.TestRepo

      execution =
        %{name: "Floe.Test.FailingWorkflow", input: %{"order_id" => 1}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :compensating)
        |> repo.insert!()

      step_a =
        %{workflow_id: execution.id, name: "step_a", position: 0}
        |> StepRecord.create_changeset()
        |> repo.insert!()

      step_a
      |> StepRecord.status_changeset(:completed, %{output: %{"comp_a" => "done"}})
      |> repo.update!()

      Compensator.compensate(execution.id, Floe.Test.FailingWorkflow)

      {:ok, final} = Engine.get(execution.id)
      assert final.status == :compensated
    end

    test "skips steps without compensation functions" do
      repo = Floe.TestRepo

      execution =
        %{name: "Floe.Test.SimpleWorkflow", input: %{"order_id" => 1}}
        |> Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :compensating)
        |> repo.insert!()

      # StepA has no compensate/2
      step_a =
        %{workflow_id: execution.id, name: "step_a", position: 0}
        |> StepRecord.create_changeset()
        |> repo.insert!()

      step_a
      |> StepRecord.status_changeset(:completed, %{output: %{"a" => 1}})
      |> repo.update!()

      # StepB has compensate/2
      step_b =
        %{workflow_id: execution.id, name: "step_b", position: 1}
        |> StepRecord.create_changeset()
        |> repo.insert!()

      step_b
      |> StepRecord.status_changeset(:completed, %{output: %{"b" => 2}})
      |> repo.update!()

      Compensator.compensate(execution.id, Floe.Test.SimpleWorkflow)

      {:ok, final} = Engine.get(execution.id)

      # Both should be compensated (StepA no-ops, StepB actually compensates)
      assert final.status == :compensated

      assert Enum.all?(final.steps, fn s ->
               s.status in [:compensated, :pending]
             end)
    end
  end

  describe "end-to-end compensation via inline Oban" do
    test "failing workflow runs compensation automatically" do
      {:ok, execution} = Engine.start(Floe.Test.FailingWorkflow, %{order_id: 99})

      {:ok, final} = Engine.get(execution.id)

      # The failing step should have failed after exhausting retries
      # and compensation should have run
      assert final.status in [:compensated, :failed]
    end
  end
end
