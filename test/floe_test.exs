defmodule FloeTest do
  use Floe.DataCase

  describe "public API" do
    test "start/2 creates and returns an execution" do
      {:ok, execution} = Floe.start(Floe.Test.SimpleWorkflow, %{order_id: 1})

      assert execution.id != nil
      assert execution.name == "Floe.Test.SimpleWorkflow"
    end

    test "get/1 retrieves an execution" do
      {:ok, execution} = Floe.start(Floe.Test.SimpleWorkflow, %{order_id: 1})
      {:ok, fetched} = Floe.get(execution.id)

      assert fetched.id == execution.id
    end

    test "cancel/1 cancels a running workflow" do
      repo = Floe.TestRepo

      execution =
        %{name: "Test", input: %{order_id: 1}}
        |> Floe.Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :running)
        |> repo.insert!()

      {:ok, cancelled} = Floe.cancel(execution.id)

      assert cancelled.status == :cancelled
    end
  end

  describe "start/3 with options" do
    test "accepts delay option" do
      {:ok, execution} = Floe.start(Floe.Test.SimpleWorkflow, %{order_id: 1}, delay: 0)

      {:ok, final} = Floe.get(execution.id)
      assert final.status == :completed
    end

    test "accepts scheduled_at option" do
      future = DateTime.add(DateTime.utc_now(), 60, :second)

      {:ok, execution} =
        Floe.start(Floe.Test.SimpleWorkflow, %{order_id: 1}, scheduled_at: future)

      {:ok, final} = Floe.get(execution.id)
      assert final.status == :completed
    end
  end

  describe "signal/3" do
    test "delivers signal to waiting workflow" do
      {:ok, execution} = Floe.start(Floe.Test.SignalWorkflow, %{order_id: 1})

      {:ok, waiting} = Floe.get(execution.id)
      assert waiting.status == :waiting

      {:ok, resumed} = Floe.signal(execution.id, :approval, %{approved: true})

      assert resumed.status == :completed

      approval = Enum.find(resumed.steps, &(&1.name == "approval"))
      assert approval.status == :completed
      assert approval.output == %{"approved" => true}
    end

    test "returns error for invalid signal" do
      {:ok, execution} = Floe.start(Floe.Test.SimpleWorkflow, %{order_id: 1})

      assert {:error, :signal_not_found} = Floe.signal(execution.id, :nonexistent)
    end
  end
end
