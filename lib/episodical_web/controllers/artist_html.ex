defmodule EpisodicalWeb.ArtistHTML do
  use EpisodicalWeb, :html

  embed_templates "artist_html/*"

  @doc """
  Renders a artist form.
  """
  attr :changeset, Ecto.Changeset, required: true
  attr :action, :string, required: true
  attr :paths, :list, required: true, doc: "the Paths to choose from, as {name, id} options"
  attr :providers, :list, default: [], doc: "provider options; only shown when creating"
  attr :provider_id, :string, default: nil
  attr :autofocus, :boolean, default: false, doc: "focus the first field when the page loads"

  def artist_form(assigns)

  @doc """
  Formats a song's length in seconds as minutes and seconds, such as "4:05".
  """
  @spec song_length(non_neg_integer()) :: String.t()
  def song_length(seconds) do
    "#{div(seconds, 60)}:#{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  @doc """
  Whether an album is one included by default: a studio album or EP. Others
  were included by choice, and can be removed again.
  """
  @spec default_album?(Episodical.Model.Artist.Album.t()) :: boolean()
  def default_album?(album), do: album.album_type in ["Album", "EP"]

  @doc """
  Describes an album by its type (unless it's a plain album), year, and
  number of songs, such as "EP · 1996 · 4 songs".
  """
  @spec album_summary(Episodical.Model.Artist.Album.t()) :: String.t()
  def album_summary(album) do
    year = if album.released_at, do: album.released_at.year, else: "Unknown year"

    [album.album_type != "Album" && album.album_type, year, "#{album.song_count || 0} songs"]
    |> Enum.reject(&(&1 in [nil, false]))
    |> Enum.join(" · ")
  end
end
