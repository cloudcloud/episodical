defmodule Episodical.Workers.PathCheck do
  use Que.Worker

  require Logger

  alias Episodical.Audit
  alias Episodical.Local

  @doc """
  The PathCheck worker checks a Path for folders not loaded yet, recording
  them on the Path (see Local.check_path/1), and records the outcome in the
  audit log.
  """
  @spec perform(map) :: {:ok, non_neg_integer()} | {:error, String.t()}
  def perform(%{"id" => id}) do
    path = Local.get_path!(id)

    case Local.check_path(path) do
      {:ok, count} ->
        folders = if count == 1, do: "1 folder", else: "#{count} folders"
        record(id, true, "#{folders} not loaded yet in #{path.name}.")
        {:ok, count}

      {:error, reason} ->
        Logger.warning("Checking path #{id} failed: #{reason}")
        record(id, false, reason)
        {:error, reason}
    end
  end

  @doc false
  def on_failure(arguments, error) do
    Logger.error("Path check job failed (#{inspect(arguments)}): #{inspect(error)}")

    with %{"id" => id} <- arguments do
      record(id, false, inspect(error))
    end
  end

  defp record(path_id, success?, debug) do
    Audit.create_log(%{
      action_taken: "check_path",
      entity_id: path_id,
      entity_type: "path",
      was_success: success?,
      debug: debug
    })
  rescue
    record_error ->
      Logger.error("Could not record check_path audit log: #{inspect(record_error)}")
  end
end
