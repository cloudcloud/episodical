defmodule Episodical.UpdateSchedulerTest do
  use Episodical.DataCase

  import Episodical.ModelFixtures

  alias Episodical.UpdateScheduler

  @moduletag :capture_log

  setup :clear_config

  describe "interval_hours/0" do
    test "defaults to 24 hours when no config row exists" do
      assert UpdateScheduler.interval_hours() == 24
    end

    test "uses the configured interval" do
      config_fixture(:episodic_auto_update_interval, %{"value" => "12"})

      assert UpdateScheduler.interval_hours() == 12
    end

    test "falls back to the default when the configured value is invalid" do
      config_fixture(:episodic_auto_update_interval, %{"value" => "not-a-number"})

      assert UpdateScheduler.interval_hours() == 24
    end

    test "falls back to the default when the configured value is not positive" do
      config_fixture(:episodic_auto_update_interval, %{"value" => "0"})

      assert UpdateScheduler.interval_hours() == 24
    end
  end

  # The test database is seeded with default config rows; these tests start from
  # a clean slate. The sandbox rolls the deletion back after each test, so the
  # seeds remain available to subsequent runs.
  defp clear_config(_) do
    Episodical.Repo.delete_all(Episodical.Model.Config)
    :ok
  end
end
