defmodule Episodical.UpdateScheduler do
  @moduledoc """
  Periodically enqueues background update jobs for every Episodic and Artist,
  and check jobs for every Path, that has the auto-check flag enabled
  (`should_auto_check`). Artists are only refreshed once they're linked to a
  provider.

  The interval between sweeps is read from the `episodic_auto_update_interval`
  config row (a number of hours), falling back to 24 hours when the row is
  missing or invalid. Because the interval is re-read on every cycle, changes
  made via the `/config` page take effect from the next sweep onwards without
  a restart.

  Jobs are processed by `Episodical.Workers.EpisodicalUpdate`,
  `Episodical.Workers.ArtistUpdate` and `Episodical.Workers.PathCheck`, which
  each run with a concurrency of one; sweeps are therefore naturally
  throttled against the external providers and the disk no matter how many
  jobs are queued at once.
  """
  use GenServer
  require Logger

  alias Episodical.Local
  alias Episodical.Model
  alias Episodical.Model.Config

  @config_key "episodic_auto_update_interval"
  @default_interval_hours 24

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  The auto-update interval in hours.

  Read from the `episodic_auto_update_interval` config row; falls back to
  24 hours when the row is missing, holds an invalid value, or the database
  cannot be reached.
  """
  @spec interval_hours() :: pos_integer()
  def interval_hours do
    case Model.get_config_by_name(@config_key) do
      %Config{value: value} ->
        case parse_interval(value) do
          {:ok, hours} -> hours
          :error -> warn_and_use_default("invalid value #{inspect(value)}")
        end

      nil ->
        warn_and_use_default("no config row found")
    end
  rescue
    error -> warn_and_use_default("database unavailable: #{inspect(error)}")
  end

  @doc """
  Enqueues a background update job for every Episodic and linked Artist, and
  a check job for every Path, with auto-check enabled.

  Returns the number of jobs enqueued.
  """
  @spec enqueue_pending_updates() :: non_neg_integer()
  def enqueue_pending_updates do
    episodics = Model.list_auto_check_episodics()
    artists = Model.list_auto_check_artists()
    paths = Local.list_auto_check_paths()

    Enum.each(episodics, fn episodic -> Model.enqueue_episodic_update(episodic.id) end)
    Enum.each(artists, fn artist -> Model.enqueue_artist_update(artist.id) end)
    Enum.each(paths, fn path -> Local.enqueue_path_check(path.id) end)

    length(episodics) + length(artists) + length(paths)
  end

  ## GenServer callbacks

  @impl true
  def init(_opts) do
    # The first sweep runs immediately after boot; later sweeps are scheduled
    # from the tick handler so the interval is re-read on every cycle.
    schedule_tick(0)
    {:ok, nil}
  end

  @impl true
  def handle_info(:tick, state) do
    hours = interval_hours()

    case safe_sweep() do
      {:ok, enqueued} ->
        Logger.info("Auto-update sweep enqueued #{enqueued} job(s); next sweep in #{hours}h")

      :error ->
        # safe_sweep/0 has already logged the failure
        :ok
    end

    schedule_tick(hours)
    {:noreply, state}
  end

  defp schedule_tick(hours) do
    Process.send_after(self(), :tick, hours * 3_600_000)
  end

  defp safe_sweep do
    {:ok, enqueue_pending_updates()}
  rescue
    error ->
      Logger.error("Auto-update sweep failed: #{inspect(error)}")
      :error
  end

  defp parse_interval(value) do
    case Integer.parse(value) do
      {hours, ""} when hours > 0 -> {:ok, hours}
      _ -> :error
    end
  end

  defp warn_and_use_default(reason) do
    Logger.warning(
      "Episodic auto-update interval: #{reason}; using #{@default_interval_hours}h default"
    )

    @default_interval_hours
  end
end
