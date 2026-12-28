defmodule Episodical.External.Provider.MusicBrainz.RateLimiter do
  @moduledoc """
  Spaces requests to MusicBrainz at least `:musicbrainz_request_interval_ms`
  apart (1000 by default), the rate MusicBrainz allows each client. Callers
  queue in turn, so concurrent requests are spread out rather than refused.
  """

  use GenServer

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Blocks until another request may be sent.
  """
  @spec wait() :: :ok
  def wait, do: GenServer.call(__MODULE__, :wait, :infinity)

  @impl true
  def init(nil), do: {:ok, nil}

  @impl true
  def handle_call(:wait, _from, last_sent) do
    interval = Application.get_env(:episodical, :musicbrainz_request_interval_ms, 1000)

    if last_sent do
      remaining = last_sent + interval - System.monotonic_time(:millisecond)
      if remaining > 0, do: Process.sleep(remaining)
    end

    {:reply, :ok, System.monotonic_time(:millisecond)}
  end
end
