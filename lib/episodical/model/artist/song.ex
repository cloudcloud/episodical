defmodule Episodical.Model.Artist.Song do
  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{
          id: binary(),
          title: String.t(),
          length_seconds: Integer.t() | nil,
          track_index: Integer.t(),
          external_id: String.t() | nil,
          album: Episodical.Model.Artist.Album.t(),
          files: [Episodical.Local.File.t()],
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "artist_songs" do
    field :title, :string
    field :length_seconds, :integer
    field :track_index, :integer
    field :external_id, :string

    belongs_to :album, Episodical.Model.Artist.Album, foreign_key: :artist_album_id
    has_many :files, Episodical.Local.File

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(song, attrs) do
    song
    |> cast(attrs, [:title, :length_seconds, :track_index, :external_id, :artist_album_id])
    |> validate_required([:title, :track_index])
  end
end
