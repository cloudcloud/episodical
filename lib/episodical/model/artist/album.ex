defmodule Episodical.Model.Artist.Album do
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
    id: binary(),
    title: String.t(),
    released_at: DateTime.t() | nil,
    song_count: Integer.t(),
    external_id: String.t() | nil,
    artist: Episodical.Model.Artist.t(),
    songs: [Episodical.Model.Artist.Song.t()],
    inserted_at: DateTime.t(),
    updated_at: DateTime.t()
  }

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "artist_albums" do
    field :title, :string
    field :released_at, :utc_datetime
    field :song_count, :integer
    field :external_id, :string

    belongs_to :artist, Episodical.Model.Artist
    has_many :songs, Episodical.Model.Artist.Song, foreign_key: :artist_album_id

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(album, attrs) do
    album
    |> cast(attrs, [:title, :released_at, :song_count, :external_id, :artist_id])
    |> validate_required([:title, :song_count])
  end
end
