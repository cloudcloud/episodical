defmodule Episodical.Model.Episodic do
  use Ecto.Schema
  use Flop.Schema
  import Ecto.Changeset
  import Ecto.Query

  alias Episodical.Repo
  alias Episodical.External.Genre
  alias Episodical.Model.Episodic.Episode
  alias Episodical.Local.Path

  @type t :: %__MODULE__{
          id: binary,
          status: String.t(),
          title: String.t(),
          release_year: Integer.t(),
          last_checked_at: DateTime.t(),
          should_auto_check: Boolean.t(),
          external_id: String.t(),
          image: String.t(),
          overview: String.t(),
          original_language: String.t(),
          next_airing: DateTime.t(),
          imdb_id: String.t(),
          episode_count: non_neg_integer() | nil,
          file_count: non_neg_integer() | nil,
          file_progress: integer() | nil,
          watched_count: non_neg_integer() | nil,
          provider: Provider.t(),
          episodes: [Episode.t()],
          genres: [Genre.t()],
          inserted_at: DateTime.t(),
          updated_at: DateTime.t()
        }

  @sortable_fields [
    :title,
    :release_year,
    :status,
    :last_checked_at,
    :episode_count,
    :file_count,
    :file_progress,
    :watched_count,
    :should_auto_check
  ]

  @flop_options [
    filterable: [],
    sortable: @sortable_fields,
    default_order: %{order_by: [:title], order_directions: [:asc]},
    default_limit: false,
    max_limit: false,
    adapter_opts: [alias_fields: [:episode_count, :file_count, :file_progress, :watched_count]]
  ]

  @doc """
  The fields the Episodics index can be sorted by.
  """
  @spec sortable_fields() :: [atom]
  def sortable_fields, do: @sortable_fields

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "episodics" do
    field :status, :string
    field :title, :string
    field :release_year, :integer
    field :last_checked_at, :utc_datetime_usec
    field :should_auto_check, :boolean, default: false

    field :external_id, :string, default: ""
    field :image, :string
    field :overview, :string
    field :original_language, :string
    field :next_airing, :utc_datetime
    field :imdb_id, :string

    # Populated by Episodical.Model.list_episodics_sorted/1
    field :episode_count, :integer, virtual: true
    field :file_count, :integer, virtual: true
    field :file_progress, :integer, virtual: true
    field :watched_count, :integer, virtual: true

    belongs_to :provider, Episodical.External.Provider
    has_many :episodes, Episodical.Model.Episodic.Episode

    many_to_many :genres, Episodical.External.Genre,
      join_through: Episodical.External.EpisodicGenre,
      on_replace: :delete

    belongs_to :path, Episodical.Local.Path
    has_many :files, Episodical.Local.File

    timestamps(type: :utc_datetime_usec)
  end

  @doc false
  def changeset(episodic, attrs) do
    episodic
    |> cast(attrs, [
      :title,
      :release_year,
      :status,
      :last_checked_at,
      :should_auto_check,
      :provider_id,
      :path_id,
      :external_id,
      :image,
      :overview,
      :original_language,
      :next_airing,
      :imdb_id
    ])
    |> validate_required([:title, :release_year, :should_auto_check])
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

  def full_changeset(episodic, attrs) do
    episodic = Repo.preload(episodic, [:genres, :episodes])

    episodic
    |> cast(attrs, [
      :release_year,
      :status,
      :last_checked_at,
      :external_id,
      :image,
      :overview,
      :original_language,
      :next_airing,
      :imdb_id
    ])
    |> put_assoc(:genres, insert_and_get_all_genres(attrs[:genres]))
    |> put_assoc(:episodes, merge_episodes(episodic, attrs[:episodes]))
  end

  # The provider's episodes, plus any the Episodic already has that the provider
  # no longer lists. Those are kept rather than deleted, so their watched state
  # and matched files survive an episode being removed or renumbered upstream.
  defp merge_episodes(episodic, episodes) do
    current = insert_and_get_all_episodes(episodes)
    ids = MapSet.new(current, & &1.id)

    current ++ Enum.reject(episodic.episodes, &MapSet.member?(ids, &1.id))
  end

  defp insert_and_get_all_genres([]), do: []

  defp insert_and_get_all_genres(genres) do
    genre_list = Enum.map(genres, fn g -> g[:external_id] end)

    timestamp = DateTime.now!("Etc/UTC")
    placeholders = %{timestamp: timestamp}

    maps =
      Enum.map(genres, fn g ->
        g
        |> Map.put_new(:inserted_at, {:placeholder, :timestamp})
        |> Map.put_new(:updated_at, {:placeholder, :timestamp})
      end)

    Repo.insert_all(
      Genre,
      maps,
      placeholders: placeholders,
      on_conflict: :nothing
    )

    Repo.all(from g in Genre, where: g.external_id in ^genre_list)
  end

  defp insert_and_get_all_episodes([]), do: []

  defp insert_and_get_all_episodes(episodes) do
    episode_list = Enum.map(episodes, fn e -> e[:external_id] end)

    timestamp = DateTime.now!("Etc/UTC")
    placeholders = %{timestamp: timestamp}

    maps =
      Enum.map(episodes, fn e ->
        e
        |> Map.put_new(:inserted_at, {:placeholder, :timestamp})
        |> Map.put_new(:updated_at, {:placeholder, :timestamp})
      end)

    # Refresh the fields that come from the provider (so changes such as a new
    # metadata language reach existing episodes), but keep the watched state.
    Repo.insert_all(
      Episode,
      maps,
      placeholders: placeholders,
      on_conflict: {:replace, [:title, :overview, :season, :index, :released_at, :updated_at]},
      conflict_target: [:external_id]
    )

    Repo.all(from t in Episode, where: t.external_id in ^episode_list)
  end
end
