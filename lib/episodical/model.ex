defmodule Episodical.Model do
  @moduledoc """
  The Model context. This context wraps the base Models across Episodical, giving
  nice ways of interacting with them from the outside.
  """

  require Logger
  import Ecto.Query, warn: false

  alias Episodical.Repo
  alias Episodical.Model.Episodic
  alias Episodical.Model.Artist
  alias Episodical.Model.Document
  alias Episodical.Model.Episodic.Episode
  alias Episodical.Model.Artist.Album
  alias Episodical.Model.Artist.Song
  alias Episodical.Model.Config
  alias Episodical.Local

  @doc """
  Returns the list of episodics.
  """
  @spec list_episodics() :: [Episodic.t()]
  def list_episodics() do
    Episodic
    |> Repo.all()
    |> Repo.preload([:episodes, :genres])
  end

  @doc """
  Returns totals across every Episodic: the number of Episodics, of Episodes,
  and of files matched to an Episode, and when the last successful Episodic
  file scan finished (nil when no scan has succeeded yet). The counts follow the same
  rules as the totals in `list_episodics_sorted/1`, so they add up to them:
  specials (season 0) and unaired episodes only count once a file is linked.
  """
  @spec episodic_summary() :: %{
          episodics: non_neg_integer(),
          episodes: non_neg_integer(),
          files: non_neg_integer(),
          last_scan_at: DateTime.t() | nil
        }
  def episodic_summary do
    last_scan_at =
      from(l in Episodical.Audit.Log,
        where: l.action_taken == "scan_files" and l.entity_type == "episodic" and l.was_success,
        select: max(l.inserted_at)
      )
      |> Repo.one()

    now = DateTime.utc_now()

    episodes =
      from(ep in Episode,
        left_join: f in Local.File,
        on: f.episode_id == ep.id,
        where: (ep.season != 0 and ep.released_at <= ^now) or not is_nil(f.id),
        select: count(ep.id, :distinct)
      )
      |> Repo.one()

    %{
      episodics: Repo.aggregate(Episodic, :count),
      episodes: episodes,
      files: Repo.aggregate(from(f in Local.File, where: not is_nil(f.episodic_id)), :count),
      last_scan_at: last_scan_at
    }
  end

  @doc """
  Returns episodics sorted by the given Flop params (`order_by` and
  `order_directions`), with `episode_count`, `file_count`, and `watched_count`
  populated. Specials (season 0) and episodes that haven't aired yet only count
  towards `episode_count` once a file is linked to them, and `watched_count`
  counts the watched episodes among those. `file_progress` is the sort
  value behind the Files column: below zero (minus the missing episodes) for
  incomplete episodics, otherwise their number of file/episode links.

  Unknown or unsortable fields are ignored, falling back to the default order
  (by title). Returns the episodics and the Flop describing the applied order.
  """
  @spec list_episodics_sorted(map) :: {[Episodic.t()], Flop.t()}
  def list_episodics_sorted(params) do
    # Each count is worked out per episodic in its own subquery, rather than by
    # joining episodes and files directly, which multiplies their rows.
    #
    # Specials (season 0) and episodes that haven't aired yet only count once
    # a file is linked to them: shows tend to list many specials that aren't
    # expected to be collected, and unaired episodes can't be collected yet.
    now = DateTime.utc_now()

    episode_counts =
      from ep in Episode,
        left_join: f in Local.File,
        on: f.episode_id == ep.id,
        where: (ep.season != 0 and ep.released_at <= ^now) or not is_nil(f.id),
        group_by: ep.episodic_id,
        select: %{
          episodic_id: ep.episodic_id,
          count: count(ep.id, :distinct),
          # Counted episodes with no file linked
          missing: fragment("COUNT(DISTINCT CASE WHEN ? IS NULL THEN ? END)", f.id, ep.id),
          # Counted episodes marked watched
          watched: fragment("COUNT(DISTINCT CASE WHEN ? THEN ? END)", ep.is_watched, ep.id)
        }

    file_counts =
      from f in Local.File,
        where: not is_nil(f.episodic_id),
        group_by: f.episodic_id,
        select: %{episodic_id: f.episodic_id, count: count(f.id)}

    query =
      Episodic
      |> join(:left, [e], ec in subquery(episode_counts),
        on: ec.episodic_id == e.id,
        as: :episode_counts
      )
      |> join(:left, [e], fc in subquery(file_counts),
        on: fc.episodic_id == e.id,
        as: :file_counts
      )
      |> select_merge([episode_counts: ec, file_counts: fc], %{
        episode_count: selected_as(coalesce(ec.count, 0), :episode_count),
        file_count: selected_as(coalesce(fc.count, 0), :file_count),
        watched_count: selected_as(coalesce(ec.watched, 0), :watched_count),
        # Orders the Files column: in ascending order incomplete episodics come
        # first, most missing episodes first (as minus the missing count), then
        # complete ones by their number of file/episode links (zero or more).
        file_progress:
          selected_as(
            type(
              fragment(
                "CASE WHEN COALESCE(?, 0) > 0 THEN -COALESCE(?, 0) ELSE COALESCE(?, 0) END",
                ec.missing,
                ec.missing,
                fc.count
              ),
              :integer
            ),
            :file_progress
          )
      })

    {:ok, {episodics, meta}} =
      Flop.validate_and_run(query, params, for: Episodic, replace_invalid_params: true)

    {episodics, meta.flop}
  end

  @doc """
  Returns a map of episodic id to title for the given ids. Ids that are not
  valid UUIDs, or that don't match an existing episodic, are left out.
  """
  @spec episodic_titles([binary]) :: %{binary => String.t()}
  def episodic_titles(ids) do
    case Enum.filter(ids, &match?({:ok, _}, Ecto.UUID.cast(&1))) do
      [] ->
        %{}

      valid_ids ->
        Episodic
        |> where([e], e.id in ^valid_ids)
        |> select([e], {e.id, e.title})
        |> Repo.all()
        |> Map.new()
    end
  end

  @doc """
  Returns a map of artist id to name for the given ids. Ids that are not
  valid UUIDs, or that don't match an existing artist, are left out.
  """
  @spec artist_names([binary]) :: %{binary => String.t()}
  def artist_names(ids) do
    case Enum.filter(ids, &match?({:ok, _}, Ecto.UUID.cast(&1))) do
      [] ->
        %{}

      valid_ids ->
        Artist
        |> where([a], a.id in ^valid_ids)
        |> select([a], {a.id, a.name})
        |> Repo.all()
        |> Map.new()
    end
  end

  @doc """
  Returns the list of episodics that have the auto-check flag enabled.
  """
  @spec list_auto_check_episodics() :: [Episodic.t()]
  def list_auto_check_episodics do
    Repo.all(from e in Episodic, where: e.should_auto_check == true)
  end

  @doc """
  Gets a single episodic.

  Raises `Ecto.NoResultsError` if the Episodic does not exist.
  """
  @spec get_episodic!(String.t()) :: Episodic.t()
  def get_episodic!(id), do: Repo.get!(Episodic, id)

  @doc """
  Creates a episodic.

  The Path association is set through `path_id`.
  """
  @spec create_episodic(map) :: {:ok, Episodic.t()} | {:error, Ecto.Changeset.t()}
  def create_episodic(attrs \\ %{}) do
    %Episodic{}
    |> Episodic.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a episodic.

  The Path association is set through `path_id`: when the key is absent the
  existing association is left untouched, an empty value detaches it, and a path
  id associates that Path.
  """
  @spec update_episodic(Episodic.t(), map) :: {:ok, Episodic.t()} | {:error, Ecto.Changeset.t()}
  def update_episodic(%Episodic{} = episodic, attrs) do
    episodic
    |> Episodic.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a episodic. Any files matched to it are unlinked first.
  """
  @spec delete_episodic(Episodic.t()) :: {:ok, Episodic.t()} | {:error, Ecto.Changeset.t()}
  def delete_episodic(%Episodic{} = episodic) do
    Repo.transaction(fn ->
      # Files reference episodics and episodes without a cascade, so unlink
      # them first; the files themselves belong to their Path.
      from(f in Local.File, where: f.episodic_id == ^episodic.id)
      |> Repo.update_all(set: [episodic_id: nil, episode_id: nil])

      case Repo.delete(episodic) do
        {:ok, episodic} -> episodic
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking episodic changes.
  """
  @spec change_episodic(Episodic.t(), map) :: Ecto.Changeset.t()
  def change_episodic(%Episodic{} = episodic, attrs \\ %{}) do
    Episodic.changeset(episodic, attrs)
  end

  @doc """
  Enqueues a background job to refresh a single Episodic from its external
  provider. The job is processed by `Episodical.Workers.EpisodicalUpdate`.
  """
  @spec enqueue_episodic_update(binary()) :: {:ok, Que.Job.t()}
  def enqueue_episodic_update(episodic_id) do
    Que.add(Episodical.Workers.EpisodicalUpdate, %{"id" => episodic_id})
  end

  @doc """
  Links an Episodic to a series on a Provider (by the provider's series id) and
  starts loading its metadata in the background.
  """
  @spec associate_provider(Episodic.t(), Episodical.External.Provider.t(), term()) ::
          {:ok, Episodic.t()} | {:error, Ecto.Changeset.t()}
  def associate_provider(%Episodic{} = episodic, provider, external_id) do
    with {:ok, episodic} <-
           update_episodic(episodic, %{
             "external_id" => to_string(external_id),
             "provider_id" => provider.id
           }) do
      enqueue_episodic_update(episodic.id)
      {:ok, episodic}
    end
  end

  @doc """
  Returns the list of artists.
  """
  @spec list_artists() :: [Artist.t()]
  def list_artists do
    Repo.all(Artist)
  end

  @doc """
  Returns artists sorted by the given Flop params (`order_by` and
  `order_directions`), with `song_count` and `file_count` populated: the songs
  on the artist's included albums, and how many of those have a file matched.
  `file_progress` is the sort value behind the Files column, as in
  `list_episodics_sorted/1`: below zero (minus the songs without a file) for
  incomplete artists, otherwise their number of songs with a file.

  Unknown or unsortable fields are ignored, falling back to the default order
  (by name). Returns the artists and the Flop describing the applied order.
  """
  @spec list_artists_sorted(map) :: {[Artist.t()], Flop.t()}
  def list_artists_sorted(params) do
    # Counted per artist in a subquery, so joining songs to their files (a song
    # can have several) doesn't multiply the artist's rows.
    song_counts =
      from s in Song,
        join: a in Album,
        on: a.id == s.artist_album_id,
        left_join: f in Local.File,
        on: f.song_id == s.id,
        where: a.is_included,
        group_by: a.artist_id,
        select: %{
          artist_id: a.artist_id,
          count: count(s.id, :distinct),
          matched: fragment("COUNT(DISTINCT CASE WHEN ? IS NOT NULL THEN ? END)", f.id, s.id)
        }

    query =
      Artist
      |> join(:left, [a], sc in subquery(song_counts), on: sc.artist_id == a.id, as: :song_counts)
      |> select_merge([song_counts: sc], %{
        song_count: selected_as(coalesce(sc.count, 0), :song_count),
        file_count: selected_as(coalesce(sc.matched, 0), :file_count),
        # Orders the Files column like the Episodics one: in ascending order
        # incomplete artists come first, most songs missing first, then
        # complete ones by their number of songs with a file.
        file_progress:
          selected_as(
            type(
              fragment(
                "CASE WHEN ? > ? THEN ? - ? ELSE COALESCE(?, 0) END",
                sc.count,
                sc.matched,
                sc.matched,
                sc.count,
                sc.matched
              ),
              :integer
            ),
            :file_progress
          )
      })

    {:ok, {artists, meta}} =
      Flop.validate_and_run(query, params, for: Artist, replace_invalid_params: true)

    {artists, meta.flop}
  end

  @doc """
  Returns the artists that have the auto-check flag enabled and are linked to
  a provider to check.
  """
  @spec list_auto_check_artists() :: [Artist.t()]
  def list_auto_check_artists do
    Repo.all(
      from a in Artist,
        where: a.should_auto_check == true and not is_nil(a.provider_id) and a.external_id != ""
    )
  end

  @doc """
  Gets a single artist.

  Raises `Ecto.NoResultsError` if the Artist does not exist.
  """
  @spec get_artist!(String.t()) :: Artist.t()
  def get_artist!(id), do: Repo.get!(Artist, id)

  @doc """
  Creates a artist.
  """
  @spec create_artist(map) :: {:ok, Artist.t()} | {:error, Ecto.Changeset.t()}
  def create_artist(attrs \\ %{}) do
    %Artist{}
    |> Artist.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a artist.
  """
  @spec update_artist(Artist.t(), map) :: {:ok, Artist.t()} | {:error, Ecto.Changeset.t()}
  def update_artist(%Artist{} = artist, attrs) do
    artist
    |> Artist.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a artist, with its albums and songs. Any files matched to it are
  unlinked first.
  """
  @spec delete_artist(Artist.t()) :: {:ok, Artist.t()} | {:error, Ecto.Changeset.t()}
  def delete_artist(%Artist{} = artist) do
    Repo.transaction(fn ->
      # Files reference artists and songs without a cascade, so unlink them
      # first; the files themselves belong to their Path.
      from(f in Local.File, where: f.artist_id == ^artist.id)
      |> Repo.update_all(set: [artist_id: nil, song_id: nil])

      case Repo.delete(artist) do
        {:ok, artist} -> artist
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking artist changes.
  """
  @spec change_artist(Artist.t(), map) :: Ecto.Changeset.t()
  def change_artist(%Artist{} = artist, attrs \\ %{}) do
    Artist.changeset(artist, attrs)
  end

  @doc """
  Links an Artist to an artist on a Provider, by the provider's artist id.
  """
  @spec associate_artist_provider(Artist.t(), Episodical.External.Provider.t(), term()) ::
          {:ok, Artist.t()} | {:error, Ecto.Changeset.t()}
  def associate_artist_provider(%Artist{} = artist, provider, external_id) do
    with {:ok, artist} <-
           update_artist(artist, %{
             "external_id" => to_string(external_id),
             "provider_id" => provider.id
           }) do
      enqueue_artist_update(artist.id)
      {:ok, artist}
    end
  end

  @doc """
  Enqueues a background job to refresh a single Artist from its external
  provider. The job is processed by `Episodical.Workers.ArtistUpdate`.
  """
  @spec enqueue_artist_update(binary()) :: {:ok, Que.Job.t()}
  def enqueue_artist_update(artist_id) do
    Que.add(Episodical.Workers.ArtistUpdate, %{"id" => artist_id})
  end

  @doc """
  Stores an Artist's discography, as loaded by
  `Episodical.External.Provider.MusicBrainz.get_artist/2`, and marks the
  Artist checked. An album's songs are stored when it has a `"songs"` list;
  without one, the songs (and song count) already stored are kept.

  Albums and songs are matched to the ones already stored by their provider
  ids and updated in place. Any the provider no longer lists are kept rather
  than deleted, as Episodes are, so anything linked to them survives. A new
  album is included when it's `"default_included"`; an album already stored
  keeps whether it's included.
  """
  @spec store_artist_discography(Artist.t(), map()) :: {:ok, Artist.t()} | {:error, term()}
  def store_artist_discography(%Artist{} = artist, %{"albums" => albums}) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      for album <- Enum.uniq_by(albums, & &1["id"]) do
        songs = album["songs"] && Enum.uniq_by(album["songs"], & &1["id"])
        album_id = upsert_album(artist, album, songs, now)
        upsert_songs(album_id, songs || [], now)
      end

      case update_artist(artist, %{"last_checked_at" => DateTime.utc_now()}) do
        {:ok, artist} -> artist
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc """
  Whether each of an Artist's stored albums is included, by the album's
  provider id.
  """
  @spec artist_album_inclusion(Artist.t()) :: %{String.t() => boolean()}
  def artist_album_inclusion(%Artist{} = artist) do
    from(a in Album, where: a.artist_id == ^artist.id, select: {a.external_id, a.is_included})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Gets one of an Artist's albums.

  Raises `Ecto.NoResultsError` if the Artist has no such Album.
  """
  @spec get_artist_album!(String.t(), String.t()) :: Album.t()
  def get_artist_album!(artist_id, id), do: Repo.get_by!(Album, id: id, artist_id: artist_id)

  @doc """
  Includes an album in its Artist's discography, or leaves it out. Included
  albums have their songs loaded and their files found on the next refresh.
  """
  @spec set_album_included(Album.t(), boolean()) ::
          {:ok, Album.t()} | {:error, Ecto.Changeset.t()}
  def set_album_included(%Album{} = album, included?) do
    update_album(album, %{is_included: included?})
  end

  defp upsert_album(artist, album, songs, now) do
    released_at =
      case album["released_at"] do
        %Date{} = date -> DateTime.new!(date, ~T[00:00:00])
        _ -> nil
      end

    # Without songs, the stored song count is still right, so it's kept
    replace =
      [:title, :released_at, :album_type, :updated_at] ++ if(songs, do: [:song_count], else: [])

    {1, [%{id: id}]} =
      Repo.insert_all(
        Album,
        [
          %{
            id: Ecto.UUID.generate(),
            artist_id: artist.id,
            external_id: album["id"],
            title: album["title"],
            released_at: released_at,
            album_type: album["album_type"] || "Album",
            is_included: Map.get(album, "default_included", true),
            song_count: songs && length(songs),
            inserted_at: now,
            updated_at: now
          }
        ],
        on_conflict: {:replace, replace},
        conflict_target: [:artist_id, :external_id],
        returning: [:id]
      )

    id
  end

  defp upsert_songs(_album_id, [], _now), do: :ok

  defp upsert_songs(album_id, songs, now) do
    rows =
      Enum.map(songs, fn song ->
        %{
          id: Ecto.UUID.generate(),
          artist_album_id: album_id,
          external_id: song["id"],
          title: song["title"],
          track_index: song["track_index"],
          length_seconds: song["length_seconds"],
          inserted_at: now,
          updated_at: now
        }
      end)

    Repo.insert_all(Song, rows,
      on_conflict: {:replace, [:title, :track_index, :length_seconds, :updated_at]},
      conflict_target: [:artist_album_id, :external_id]
    )

    :ok
  end

  @doc """
  Returns the list of documents.
  """
  @spec list_documents() :: [Document.t()]
  def list_documents do
    Repo.all(Document)
  end

  @doc """
  Gets a single document.

  Raises `Ecto.NoResultsError` if the Document does not exist.
  """
  @spec get_document!(String.t()) :: Document.t()
  def get_document!(id), do: Repo.get!(Document, id)

  @doc """
  Creates a document.
  """
  @spec create_document(map) :: {:ok, Document.t()} | {:error, Ecto.Changeset.t()}
  def create_document(attrs \\ %{}) do
    %Document{}
    |> Document.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a document.
  """
  @spec update_document(Document.t(), map) :: {:ok, Document.t()} | {:error, Ecto.Changeset.t()}
  def update_document(%Document{} = document, attrs) do
    document
    |> Document.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a document.
  """
  @spec delete_document(Document.t()) :: {:ok, Document.t()} | {:error, Ecto.Changeset.t()}
  def delete_document(%Document{} = document) do
    Repo.delete(document)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking document changes.
  """
  @spec change_document(Document.t(), map) :: Ecto.Changeset.t()
  def change_document(%Document{} = document, attrs \\ %{}) do
    Document.changeset(document, attrs)
  end

  @doc """
  Returns the list of episodic_episodes.
  """
  @spec list_episodic_episodes() :: [Episode.t()]
  def list_episodic_episodes do
    Repo.all(Episode)
  end

  @doc """
  Returns the next upcoming episode for each episodic, ordered by release date.

  Only episodes released from today onwards are considered, Season 0 episodes
  (usually specials) are skipped, and at most one episode per episodic is
  returned. The list is capped at `limit` entries.
  """
  @spec list_upcoming_episodes(pos_integer()) :: [Episode.t()]
  def list_upcoming_episodes(limit \\ 10) do
    today = DateTime.new!(Date.utc_today(), ~T[00:00:00])
    upcoming = from ep in Episode, where: ep.released_at >= ^today and ep.season != 0

    earliest =
      from ep in upcoming,
        group_by: ep.episodic_id,
        select: %{episodic_id: ep.episodic_id, released_at: min(ep.released_at)}

    from(ep in upcoming,
      join: first in subquery(earliest),
      on: first.episodic_id == ep.episodic_id and first.released_at == ep.released_at,
      order_by: [asc: ep.released_at, asc: ep.season, asc: ep.index],
      preload: [:episodic]
    )
    |> Repo.all()
    |> Enum.uniq_by(& &1.episodic_id)
    |> Enum.take(limit)
  end

  @doc """
  Gets a single episode.
  """
  @spec get_episode!(String.t()) :: Episode.t()
  def get_episode!(id), do: Repo.get!(Episode, id)

  @doc """
  Creates a episode.
  """
  @spec create_episode(map) :: {:ok, Episode.t()} | {:error, Ecto.Changeset.t()}
  def create_episode(attrs \\ %{}) do
    %Episode{}
    |> Episode.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a episode.
  """
  @spec update_episode(Episode.t(), map) :: {:ok, Episode.t()} | {:error, Ecto.Changeset.t()}
  def update_episode(%Episode{} = episode, attrs) do
    episode
    |> Episode.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Marks every episode in one season of an Episodic watched, or unwatched.
  Episodes already in that state are left alone, so an episode watched
  earlier keeps its watched_at. Returns the number of episodes changed.
  """
  @spec set_season_watched(String.t(), integer(), boolean()) :: non_neg_integer()
  def set_season_watched(episodic_id, season, watched?) do
    watched_at = if watched?, do: DateTime.utc_now()

    {count, _} =
      from(e in Episode,
        where: e.episodic_id == ^episodic_id and e.season == ^season and e.is_watched != ^watched?
      )
      |> Repo.update_all(
        set: [is_watched: watched?, watched_at: watched_at, updated_at: DateTime.utc_now()]
      )

    count
  end

  @doc """
  Flips an episode between watched and unwatched.
  """
  @spec toggle_episode_watched(Episode.t()) :: {:ok, Episode.t()} | {:error, Ecto.Changeset.t()}
  def toggle_episode_watched(%Episode{} = episode) do
    episode
    |> Episode.watched_changeset()
    |> Repo.update()
  end

  @doc """
  Deletes a episode.
  """
  @spec delete_episode(Episode.t()) :: {:ok, Episode.t()} | {:error, Ecto.Changeset.t()}
  def delete_episode(%Episode{} = episode) do
    Repo.delete(episode)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking episode changes.
  """
  @spec change_episode(Episode.t(), map) :: {:ok, Ecto.Changeset.t()}
  def change_episode(%Episode{} = episode, attrs \\ %{}) do
    Episode.changeset(episode, attrs)
  end

  @doc """
  Returns the list of artist_albums.
  """
  @spec list_artist_albums() :: [Album.t()]
  def list_artist_albums do
    Repo.all(Album)
  end

  @doc """
  Gets a single album.

  Raises `Ecto.NoResultsError` if the Album does not exist.
  """
  @spec get_album!(String.t()) :: Album.t()
  def get_album!(id), do: Repo.get!(Album, id)

  @doc """
  Creates a album.
  """
  @spec create_album(map) :: {:ok, Album.t()} | {:error, Ecto.Changeset.t()}
  def create_album(attrs \\ %{}) do
    %Album{}
    |> Album.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a album.
  """
  @spec update_album(Album.t(), map) :: {:ok, Album.t()} | {:error, Ecto.Changeset.t()}
  def update_album(%Album{} = album, attrs) do
    album
    |> Album.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a album.
  """
  @spec delete_album(Album.t()) :: {:ok, Album.t()} | {:error, Ecto.Changeset.t()}
  def delete_album(%Album{} = album) do
    Repo.delete(album)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking album changes.
  """
  @spec change_album(Album.t(), map) :: Ecto.Changeset.t()
  def change_album(%Album{} = album, attrs \\ %{}) do
    Album.changeset(album, attrs)
  end

  @doc """
  Returns the list of artist_songs.
  """
  @spec list_artist_songs() :: [Song.t()]
  def list_artist_songs do
    Repo.all(Song)
  end

  @doc """
  Gets a single song.

  Raises `Ecto.NoResultsError` if the Song does not exist.
  """
  @spec get_song!(String.t()) :: Song.t()
  def get_song!(id), do: Repo.get!(Song, id)

  @doc """
  Creates a song.
  """
  @spec create_song(map) :: {:ok, Song.t()} | {:error, Ecto.Changeset.t()}
  def create_song(attrs \\ %{}) do
    %Song{}
    |> Song.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a song.
  """
  @spec update_song(Song.t(), map) :: {:ok, Song.t()} | {:error, Ecto.Changeset.t()}
  def update_song(%Song{} = song, attrs) do
    song
    |> Song.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a song.
  """
  @spec delete_song(Song.t()) :: {:ok, Song.t()} | {:error, Ecto.Changeset.t()}
  def delete_song(%Song{} = song) do
    Repo.delete(song)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking song changes.
  """
  @spec change_song(Song.t(), map) :: Ecto.Changeset.t()
  def change_song(%Song{} = song, attrs \\ %{}) do
    Song.changeset(song, attrs)
  end

  @doc """
  List all of the config options.
  """
  @spec list_config() :: [Config.t()]
  def list_config, do: Repo.all(Config)

  @doc """
  Retrieve a single Config based on the ID.
  """
  @spec get_config!(String.t()) :: Config.t()
  def get_config!(id), do: Repo.get!(Config, id)

  @doc """
  Retrieve a single Config based on the visible name.
  """
  @spec get_config_by_name!(String.t()) :: Config.t()
  def get_config_by_name!(name), do: Repo.get_by!(Config, name: name)

  @doc """
  The TheTVDB language code that Episodic metadata should be loaded in, from
  the `episodical_language` config. Returns `nil` when that config is missing
  or inactive, meaning each series keeps its original language.
  """
  @spec metadata_language() :: String.t() | nil
  def metadata_language do
    config =
      from(c in Config,
        where: c.name == "episodical_language",
        order_by: [desc: c.updated_at],
        limit: 1
      )
      |> Repo.one()

    case config do
      %Config{is_active: true, value: value} when is_binary(value) ->
        case value |> String.trim() |> String.downcase() do
          "" -> nil
          language -> language
        end

      _ ->
        nil
    end
  end

  @doc """
  Retrieve a single Config based on the visible name, or `nil` when absent.
  """
  @spec get_config_by_name(String.t()) :: Config.t() | nil
  def get_config_by_name(name), do: Repo.get_by(Config, name: name)

  @doc """
  Update a single Config entry.
  """
  @spec update_config(Config.t(), map) :: {:ok, Config.t()} | {:error, Ecto.Changeset.t()}
  def update_config(%Config{} = config, attrs) do
    config
    |> Config.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Generate the Changeset for a single Config.
  """
  @spec change_config(Config.t(), map) :: Ecto.Changeset.t()
  def change_config(%Config{} = config, attrs \\ %{}), do: Config.changeset(config, attrs)

  @doc """
  Given a list of found files that match the particular Episodic pattern, look for a known
  episode that matches the specific pattern.

  The `episode` capture may hold several episode numbers, such as `E02E03E04`
  for a file covering three episodes; the file is saved against each episode
  that exists.

  Returns `true` when the file is saved against its episode(s), `false` when no
  episode matches, and `{:error, reason}` when a matching file can't be saved.

  The filename pattern is expected to provide named capture groups `season` and
  `episode` (for example `.+\\.S(?<season>\\d+)E(?<episode>\\d+)\\.([a-z0-9]+)`).
  Files whose matches lack either group — or whose groups do not parse as
  integers — simply never match, rather than raising.
  """
  @spec file_find_matching_episode(Episodic.t(), map() | nil, String.t()) ::
          boolean() | {:error, String.t()}
  def file_find_matching_episode(episodic, matches, filename) do
    with {:ok, season} <- parse_capture(matches, "season"),
         [_ | _] = numbers <- episode_numbers(matches) do
      # A file covering several episodes (S01E02E03) is saved against each one
      # that's known. Unknown numbers are skipped.
      results =
        for number <- numbers,
            {:ok, id} <- [file_matching_episode(episodic.episodes, season, number)],
            do: save_matched_file(episodic, id, filename)

      cond do
        results == [] -> false
        error = Enum.find(results, &match?({:error, _}, &1)) -> error
        true -> true
      end
    else
      _ ->
        false
    end
  end

  # Every episode number in the `episode` capture, in order and without
  # repeats: "02" gives [2], and "E02E03E04" gives [2, 3, 4].
  defp episode_numbers(%{"episode" => value}) when is_binary(value) do
    ~r/\d+/
    |> Regex.scan(value)
    |> Enum.map(fn [digits] -> String.to_integer(digits) end)
    |> Enum.uniq()
  end

  defp episode_numbers(_matches), do: []

  # Returns true once saved, or the reason the file couldn't be saved.
  defp save_matched_file(episodic, episode_id, filename) do
    episode = Episodical.Model.get_episode!(episode_id)

    result =
      Local.get_or_insert_file(%{
        "name" => filename,
        "episodic" => episodic,
        "episode" => episode,
        "path" => episodic.path,
        "last_checked_at" => DateTime.now!("Etc/UTC")
      })

    case result do
      {:ok, _file} ->
        true

      {:error, %Ecto.Changeset{} = changeset} ->
        errors = Ecto.Changeset.traverse_errors(changeset, &elem(&1, 0))
        {:error, "invalid file: #{inspect(errors)}"}
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp parse_capture(matches, name) do
    case matches do
      %{^name => value} when is_binary(value) ->
        case Integer.parse(value) do
          {number, ""} -> {:ok, number}
          _ -> :error
        end

      _ ->
        :error
    end
  end

  @spec file_matching_episode(Episodic.t(), Integer.t(), Integer.t()) :: bool()
  defp file_matching_episode([], _, _), do: false

  defp file_matching_episode([episode | episodes], season, index) do
    if episode.season == season && episode.index == index do
      {:ok, episode.id}
    else
      file_matching_episode(episodes, season, index)
    end
  end
end
