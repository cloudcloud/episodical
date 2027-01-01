defmodule Episodical.Model.Artist do
  use Ecto.Schema
  use Flop.Schema
  import Ecto.Changeset
  import Ecto.Query, only: [from: 2]

  alias Episodical.Local.Path
  alias Episodical.Repo

  @type t :: %__MODULE__{
          id: binary(),
          name: String.t(),
          formed_year: Integer.t(),
          base_location: String.t(),
          last_checked_at: DateTime.t(),
          should_auto_check: bool(),
          external_id: String.t(),
          song_count: non_neg_integer() | nil,
          file_count: non_neg_integer() | nil,
          file_progress: integer() | nil,
          provider: Episodical.External.Provider.t(),
          path: Path.t() | nil,
          albums: [Episodical.Model.Artist.Album.t()],
          files: [Episodical.Local.File.t()],
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @sortable_fields [
    :name,
    :formed_year,
    :base_location,
    :last_checked_at,
    :song_count,
    :file_count,
    :file_progress,
    :should_auto_check
  ]

  @flop_options [
    filterable: [],
    sortable: @sortable_fields,
    default_order: %{order_by: [:name], order_directions: [:asc]},
    default_limit: false,
    max_limit: false,
    adapter_opts: [alias_fields: [:song_count, :file_count, :file_progress]]
  ]

  @doc """
  The fields the Artists index can be sorted by.
  """
  @spec sortable_fields() :: [atom]
  def sortable_fields, do: @sortable_fields

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "artists" do
    field :name, :string
    field :formed_year, :integer
    field :base_location, :string
    field :last_checked_at, :utc_datetime_usec
    field :should_auto_check, :boolean, default: false
    field :external_id, :string, default: ""

    # Populated by Episodical.Model.list_artists_sorted/1
    field :song_count, :integer, virtual: true
    field :file_count, :integer, virtual: true
    field :file_progress, :integer, virtual: true

    belongs_to :provider, Episodical.External.Provider
    belongs_to :path, Path
    has_many :albums, Episodical.Model.Artist.Album
    has_many :files, Episodical.Local.File

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(artist, attrs) do
    artist
    |> cast(attrs, [
      :name,
      :formed_year,
      :base_location,
      :last_checked_at,
      :should_auto_check,
      :external_id,
      :provider_id,
      :path_id
    ])
    |> validate_required([
      :name,
      :formed_year,
      :base_location,
      :should_auto_check
    ])
    |> validate_path_exists()
  end

  defp validate_path_exists(changeset) do
    case get_change(changeset, :path_id) do
      nil ->
        changeset

      path_id ->
        if Repo.exists?(from p in Path, where: p.id == ^path_id) do
          changeset
        else
          add_error(changeset, :path_id, "does not exist")
        end
    end
  end
end
