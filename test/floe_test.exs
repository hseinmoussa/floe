defmodule FloeTest do
  use Floe.DataCase

  describe "public API" do
    test "start/2 creates and returns an execution" do
      {:ok, execution} = Floe.start(Floe.Test.SimpleWorkflow, %{order_id: 1})

      assert execution.id != nil
      # In inline mode, workflow starts running immediately
      assert execution.status == :running
      assert execution.name == "Floe.Test.SimpleWorkflow"
    end

    test "get/1 retrieves an execution" do
      {:ok, execution} = Floe.start(Floe.Test.SimpleWorkflow, %{order_id: 1})
      {:ok, fetched} = Floe.get(execution.id)

      assert fetched.id == execution.id
    end

    test "cancel/1 cancels a running workflow" do
      repo = Floe.TestRepo

      # Create directly to avoid inline execution completing it
      execution =
        %{name: "Test", input: %{order_id: 1}}
        |> Floe.Execution.create_changeset()
        |> Ecto.Changeset.put_change(:status, :running)
        |> repo.insert!()

      {:ok, cancelled} = Floe.cancel(execution.id)

      assert cancelled.status == :cancelled
    end
  end
end
