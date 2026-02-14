defmodule Floe.WorkflowTest do
  use ExUnit.Case, async: true

  describe "step DSL" do
    test "defines steps in order" do
      steps = Floe.Test.SimpleWorkflow.__floe_steps__()

      assert length(steps) == 3
      assert Enum.map(steps, & &1.name) == [:step_a, :step_b, :step_c]
      assert Enum.map(steps, & &1.position) == [0, 1, 2]
    end

    test "resolves step modules" do
      steps = Floe.Test.SimpleWorkflow.__floe_steps__()

      assert Enum.at(steps, 0).module == Floe.Test.Steps.StepA
      assert Enum.at(steps, 1).module == Floe.Test.Steps.StepB
      assert Enum.at(steps, 2).module == Floe.Test.Steps.StepC
    end

    test "auto-detects compensate/2 from step module" do
      steps = Floe.Test.SimpleWorkflow.__floe_steps__()

      # StepA has no compensate/2
      assert Enum.at(steps, 0).compensate_with == nil

      # StepB implements compensate/2
      assert Enum.at(steps, 1).compensate_with == {Floe.Test.Steps.StepB, :compensate}

      # StepC has no compensate/2
      assert Enum.at(steps, 2).compensate_with == nil
    end

    test "stores retry options" do
      steps = Floe.Test.FailingWorkflow.__floe_steps__()

      failing_step = Enum.find(steps, &(&1.name == :failing))
      assert failing_step.retry == [max_attempts: 1]
    end

    test "defaults retry to empty list" do
      steps = Floe.Test.SimpleWorkflow.__floe_steps__()

      assert Enum.at(steps, 0).retry == []
    end

    test "lookup step by name" do
      step = Floe.Test.SimpleWorkflow.__floe_step__(:step_b)

      assert step.name == :step_b
      assert step.module == Floe.Test.Steps.StepB
      assert step.position == 1
    end

    test "returns nil for unknown step name" do
      assert Floe.Test.SimpleWorkflow.__floe_step__(:nonexistent) == nil
    end

    test "reports step count" do
      assert Floe.Test.SimpleWorkflow.__floe_step_count__() == 3
      assert Floe.Test.FailingWorkflow.__floe_step_count__() == 3
      assert Floe.Test.RetryWorkflow.__floe_step_count__() == 1
    end

    test "rejects duplicate step names at compile time" do
      assert_raise CompileError, fn ->
        defmodule DuplicateWorkflow do
          use Floe.Workflow

          step(:same_name, Floe.Test.Steps.StepA)
          step(:same_name, Floe.Test.Steps.StepB)
        end
      end
    end
  end
end
