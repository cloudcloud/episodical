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
end
