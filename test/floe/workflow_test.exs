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

      assert Enum.at(steps, 0).compensate_with == nil
      assert Enum.at(steps, 1).compensate_with == {Floe.Test.Steps.StepB, :compensate}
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

    test "sequential steps get unique groups" do
      steps = Floe.Test.SimpleWorkflow.__floe_steps__()

      groups = Enum.map(steps, & &1.group)
      assert groups == [0, 1, 2]
    end

    test "all steps default to type :step" do
      steps = Floe.Test.SimpleWorkflow.__floe_steps__()

      assert Enum.all?(steps, &(&1.type == :step))
    end
  end

  describe "parallel DSL" do
    test "parallel steps share the same group" do
      steps = Floe.Test.ParallelWorkflow.__floe_steps__()

      validate = Enum.find(steps, &(&1.name == :validate))
      charge = Enum.find(steps, &(&1.name == :charge))
      reserve = Enum.find(steps, &(&1.name == :reserve))
      notify = Enum.find(steps, &(&1.name == :notify))

      assert validate.group != charge.group
      assert notify.group != charge.group
      assert charge.group == reserve.group
    end

    test "parallel step positions are sequential" do
      steps = Floe.Test.ParallelWorkflow.__floe_steps__()

      positions = Enum.map(steps, & &1.position)
      assert positions == [0, 1, 2, 3]
    end

    test "parallel step count is correct" do
      assert Floe.Test.ParallelWorkflow.__floe_step_count__() == 4
    end

    test "__floe_groups__ returns steps grouped correctly" do
      groups = Floe.Test.ParallelWorkflow.__floe_groups__()

      assert length(groups) == 3
      assert length(Enum.at(groups, 0)) == 1
      assert length(Enum.at(groups, 1)) == 2
      assert length(Enum.at(groups, 2)) == 1
    end
  end

  describe "conditional DSL" do
    test "marks step as having a when: condition" do
      step = Floe.Test.ConditionalWorkflow.__floe_step__(:premium_notify)
      assert step.when == true

      validate = Floe.Test.ConditionalWorkflow.__floe_step__(:validate)
      assert validate.when == false
    end

    test "when: condition evaluates correctly via __floe_when__" do
      assert Floe.Test.ConditionalWorkflow.__floe_when__(
               :premium_notify,
               %{"tier" => "premium"},
               %{}
             ) == true

      assert Floe.Test.ConditionalWorkflow.__floe_when__(
               :premium_notify,
               %{"tier" => "basic"},
               %{}
             ) == false
    end

    test "catch-all returns true for steps without conditions" do
      assert Floe.Test.ConditionalWorkflow.__floe_when__(:validate, %{}, %{}) == true
    end
  end

  describe "wait_for DSL" do
    test "creates signal-type step" do
      steps = Floe.Test.SignalWorkflow.__floe_steps__()

      approval = Enum.find(steps, &(&1.name == :approval))
      assert approval.type == :signal
      assert approval.module == nil
    end

    test "signal step has correct position and group" do
      steps = Floe.Test.SignalWorkflow.__floe_steps__()

      assert Enum.map(steps, & &1.name) == [:validate, :approval, :process]
      assert Enum.map(steps, & &1.position) == [0, 1, 2]

      groups = Enum.map(steps, & &1.group)
      assert length(Enum.uniq(groups)) == 3
    end

    test "signal step count includes wait_for" do
      assert Floe.Test.SignalWorkflow.__floe_step_count__() == 3
    end
  end
end
