defmodule KanbanWeb.Blog.Shortcodes do
  @moduledoc """
  The two Hugo shortcodes a blog post may use (W2953), for
  `KanbanWeb.Blog.Renderer`:

    * `{{< youtube ID >}}` renders a local click-to-load placeholder. Nothing
      is fetched from YouTube until the reader presses play, when
      `assets/js/blog_video.js` swaps in a `youtube-nocookie.com` iframe. `ID`
      must be 11 characters of `A-Z`, `a-z`, `0-9`, `_` or `-`, the
      same pattern the browser checks again before building the embed URL.
    * `{{< video "/img/<file>.mp4" >}}` renders a `<video controls>` served
      from `/videos/blog/<file>.mp4`; the file must exist under
      `priv/static/videos/blog/`.

  Each must stand alone on its own line, outside any list or quote. Any
  other `{{< ... >}}` or `{{% ... %}}` raises in the renderer, naming the
  file and line.

  Posts are rendered at compile time, in no locale, so the snippets carry
  label markers (`<stride-t:KEY>`, see `label_keys/0`) that
  `KanbanWeb.BlogHTML.post_body/1` fills with translated text per request.
  Raw HTML in a post is escaped, so a post cannot write a marker itself.
  """

  @youtube_id ~r/\A[A-Za-z0-9_-]{11}\z/
  @video_path ~r{\A"/img/([A-Za-z0-9_-]+\.mp4)"\z}
  @shortcode ~r/\A\{\{<\s*(youtube|video)\s+(.+?)\s*>\}\}\z/
  @label_keys ~w(locale play-video youtube-note youtube-title video-fallback)

  @doc """
  The label marker keys a rendered snippet may contain.
  """
  @spec label_keys() :: [String.t()]
  def label_keys, do: @label_keys

  @doc """
  The pattern a YouTube id must match.
  """
  @spec youtube_id_pattern() :: Regex.t()
  def youtube_id_pattern, do: @youtube_id

  @doc """
  Parses `line`, one raw source line, as a supported shortcode.

  Returns `{:youtube, id}` or `{:video, file}` for a supported shortcode,
  `:none` for any other line, and raises `ArgumentError` naming `location`
  (`"path:line"`) for a supported shortcode whose argument is invalid.
  """
  @spec parse!(String.t(), String.t()) :: {:youtube, String.t()} | {:video, String.t()} | :none
  def parse!(line, location) do
    case Regex.run(@shortcode, String.trim(line), capture: :all_but_first) do
      ["youtube", id] -> {:youtube, youtube_id!(id, location)}
      ["video", arg] -> {:video, video_file!(arg, location)}
      nil -> :none
    end
  end

  defp youtube_id!(id, location) do
    if Regex.match?(@youtube_id, id) do
      id
    else
      raise ArgumentError,
            "#{location}: youtube id #{inspect(id)} is not an 11-character YouTube id"
    end
  end

  defp video_file!(arg, location) do
    case Regex.run(@video_path, arg, capture: :all_but_first) do
      [file] ->
        file

      nil ->
        raise ArgumentError,
              "#{location}: video #{arg} is not a double-quoted local \"/img/<file>.mp4\" path"
    end
  end

  @doc """
  The HTML for a parsed shortcode. Every value in it was validated by
  `parse!/2`, so it is interpolated without further escaping.
  """
  @spec snippet({:youtube, String.t()} | {:video, String.t()}) :: String.t()
  def snippet({:youtube, id}) do
    ~s(<div class="stride-blog-youtube" data-blog-youtube="#{id}" ) <>
      ~s(data-blog-youtube-title="<stride-t:youtube-title>">) <>
      ~s(<button type="button" class="stride-blog-youtube-play" data-blog-youtube-play ) <>
      ~s(lang="<stride-t:locale>">) <>
      ~s(<span class="stride-blog-youtube-icon" aria-hidden="true">) <>
      ~s(<span class="hero-play-solid stride-blog-youtube-glyph"></span></span>) <>
      ~s(<span class="stride-blog-youtube-label"><stride-t:play-video></span>) <>
      ~s(<span class="stride-blog-youtube-note"><stride-t:youtube-note></span>) <>
      ~s(</button></div>)
  end

  def snippet({:video, file}) do
    src = "/videos/blog/" <> file

    ~s(<video class="stride-blog-video" controls preload="metadata" src="#{src}">) <>
      ~s(<a href="#{src}" lang="<stride-t:locale>"><stride-t:video-fallback></a></video>)
  end
end
