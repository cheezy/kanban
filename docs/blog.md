# Writing Blog Posts

The blog at `/blog` is an experiment behind the `:blog` feature flag. Its posts
are markdown files committed to this repository and compiled into the app, so
anyone who can open a pull request can write one. This page is for a new
blogger: where a post and its author go, what the front matter must say, what
breaks the build, and how to see the post before anyone else does.

## Where posts live

Each post is one markdown file directly in
[`priv/blog/posts/`](../priv/blog/posts/). Only files ending in lower-case
`.md` are read; files in subdirectories, and files ending in `.MD` or
`.markdown`, are skipped without an error.

- Name the file after the post in lower case with hyphens, such as
  `how-much.md`. The file name is not used in the URL; the `slug` key is.
- A post's page is `/blog/<slug>`. Two posts with the same slug fail the
  build, drafts included, so publishing a draft can never take over another
  post's URL.
- The index at `/blog` lists every post that is not a draft, newest `date`
  first, five posts per page. `/blog` is page 1 and `/blog?page=2` the next
  five; Newer and Older links and a "Page N of M" line sit below the cards. A
  `page` that is not a positive whole number, or is past the last page,
  answers 404 rather than redirecting. The paging is
  `KanbanWeb.Blog.paginate/3`, a pure function over any list, so a filtered
  list can be paged the same way.
- Tags filter the index. Above the cards, `/blog` lists every tag with its
  number of posts, and each tag on a card or a post page is a link to
  `/blog?tag=<tag>`, which lists only that tag's posts, five per page, with
  the tag kept in the Newer and Older links (`/blog?tag=AI&page=2`). Tags are
  compared without regard to case, so `?tag=ai` and `?tag=AI` list the same
  posts and the tag shows with the spelling of its newest post. The active
  tag is marked, with a "Showing posts tagged" heading and a "Show all posts"
  link back to `/blog`. A tag that no published post carries answers 404, and
  an empty `?tag=` is the unfiltered index. The list comes from
  `KanbanWeb.Blog.tags/0`, computed at compile time, and a request's tag is
  only ever looked up in it with `KanbanWeb.Blog.fetch_tag/1`.
- A search box above the tags searches the posts. It is a plain GET form, so
  it works without JavaScript: `/blog?q=liveview+hooks` lists the posts that
  contain every word somewhere in the title, description, tags or body text,
  code blocks included, five per page with the query kept in the Newer and
  Older links. Posts with a word in the title come first, then those with one
  in the description or tags, then body-only matches, newest first within
  each. Case and accents are ignored: both sides are decomposed with
  `:unicode` NFD and their combining marks dropped, so `cafe` finds `Café`
  (this also folds Japanese voiced kana, so `か` finds `が`). A query is cut
  to 100 characters and then 10 words rather than rejected, a blank `?q=` is
  the normal index, and a query nothing matches answers 200 with a "No posts
  match" message and a link back to `/blog`. With `?tag=` as well, the search
  runs within that tag (`/blog?tag=AI&q=agents&page=2`), and the form keeps
  the tag in a hidden field. The page title names the query. The search is
  `KanbanWeb.Blog.search/2` over each post's `:text`, the plain text of its
  rendered body that `KanbanWeb.Blog.Loader` stores at compile time and no
  page ever renders. Each word is matched with `String.contains?/2`, never
  compiled into a regular expression, and the query is only ever shown
  through HEEx's escaping.

[`KanbanWeb.Blog`](../lib/kanban_web/blog.ex) reads the directory when the app
compiles, through `KanbanWeb.Blog.Loader`. Nothing is read from disk per
request. Adding or removing a post or an image makes the module recompile, so
the next compile picks the change up.

`docs/blog/` is a different, git-ignored folder for local drafts of posts
published on cheezyworld.ca. Nothing in it is rendered by the app.

## Front matter

A post starts with a front matter block between two `---` lines, then the
markdown body. [`KanbanWeb.Blog.FrontMatter`](../lib/kanban_web/blog/front_matter.ex)
parses it strictly and accepts exactly these seven keys:

| Key | Required | Value |
| --- | --- | --- |
| `title` | Yes | A quoted string, the page title |
| `date` | Yes | A quoted ISO 8601 date and time with an offset or `Z`, such as `'2026-02-05T07:39:01-05:00'`, read with `DateTime.from_iso8601/1` |
| `draft` | No, defaults to `false` | Bare `true` or `false`, not quoted |
| `tags` | No, defaults to `[]` | A list of quoted strings, such as `["AI", "Agile"]`. A tag cannot contain a comma |
| `author` | Yes | The `id` of an author in `KanbanWeb.Blog.Authors`, bare or quoted |
| `slug` | Yes | A quoted string, the last part of the URL. Use lower-case letters, digits and hyphens |
| `description` | Yes | A quoted string of 150 to 160 characters, the page's meta description and the summary on the index |

An example:

```markdown
---
title: 'How Much Should I Spend?'
date: '2026-02-05T07:39:01-05:00'
draft: false
tags: ["AI", "Agile", "Continuous Delivery"]
author: cheezy
slug: 'how-much'
description: "How much money should you spend on AI tools? Prices in Canadian dollars for a developer learning at home, a solo developer seeking throughput, and companies."
---

The body of the post starts here.
```

Each line is `key: value`: a lower-case key, a colon, then at least one space
or tab. A single-quoted string can hold a `'` written twice (`'It''s here'`); a
double-quoted string cannot hold a `"` or a `\`. Blank lines in the block are
allowed. The file must start with the opening `---` line, and the closing
`---` must be followed by a line break. This is a small subset of Hugo front
matter, not YAML, so anything else (comments, multi-line values, other keys)
fails the build.

The parser also checks a little of what the keys say: a blank `title`, `slug`
or `description` fails the build, and so does a `slug` that is not lower-case
letters and digits joined by single hyphens (no spaces, slashes, underscores
or capitals, and no hyphen at either end). The 150 to 160 character
description is checked by the tests, as [Updating the tests](#updating-the-tests)
describes, not by the parser.

A post with `draft: true` is left out everywhere, including for people the
flag is on for. There is no draft preview: to see a post on the site, set
`draft: false` and use the flag, as [Previewing a post](#previewing-a-post)
describes.

## Adding an author

Every post names an author, and the author must be listed in `@entries` in
[`KanbanWeb.Blog.Authors`](../lib/kanban_web/blog/authors.ex). To add one,
append a map with these keys:

- `id`: the value posts put in `author`, lower case, such as `"cheezy"`;
- `name`: the name shown on the index, under the post, in the author card and
  on the author's page;
- `bio`: one line shown in the card at the end of each post, under the name on
  the author's page and as that page's meta description;
- `avatar`: `"/images/blog/authors/<id>.jpg"`, with the image committed as
  `priv/static/images/blog/authors/<id>.jpg`;
- `links`: a list of `%{label: "...", url: "..."}` maps for public profiles,
  such as LinkedIn and GitHub;
- `about` (optional): a longer markdown text for the author's page. It is
  rendered when the app compiles by the same renderer as the posts, so raw
  HTML is escaped and every link and image is checked the same way. It stays
  in English, like the posts.

Only public profile details belong there. Never add an email address.

Each author has a page at `/blog/authors/<id>`, linked from their name on
every index card and post byline. It shows the photo, name, bio, the about
text, the profile links (opening in a new tab, with `rel="me noopener"`) and
the author's posts newest first, five per page like the index. An unknown id
answers 404, and the page follows the `:blog` flag and sends noindex like the
other blog pages. It is not in the sitemap. Its JSON-LD is a schema.org
`Person` with the name, photo, profile links as `sameAs` and the page's URL.

`KanbanWeb.Blog.Authors.Check` checks every entry when the app compiles. The
build fails when an author has a link that is not an absolute `https://` URL
(so no `http:` or `javascript:` link), a blank link label, or an avatar that
is not a file under `/images/blog/authors/` or is missing from
`priv/static/images/blog/authors/`.

## Adding images

1. Put the file directly in `priv/static/images/blog/`. Its name may use
   letters, digits, `-` and `_` only, and it must end in lower-case `.png`,
   `.jpg`, `.jpeg`, `.gif` or `.webp`. An upper-case extension such as
   `.PNG` is refused with the same "not a local /img/ image" error as an
   external URL.
2. Reference it in the post as `/img/<file>`, with alt text that says what
   the image shows:

   ```markdown
   ![Monthly cost of one developer using AI tools](/img/one-developer-cost.png)
   ```

The renderer serves it from `/images/blog/<file>` and lazy-loads it. Write
`/img/`, not `/images/blog/`, in the post: any other source is refused,
including an external URL and a `data:` URI. The blog serves images only from
the site itself, so a post never loads third-party content and the Content
Security Policy, which does not allow images from other hosts, never needs
widening.

## Videos, code fences and links to other posts

Posts copied from Hugo can keep four Hugo constructs, which the renderer
(`KanbanWeb.Blog.Renderer` and `KanbanWeb.Blog.Shortcodes`) turns into this
site's own markup.

**YouTube videos.** Put the Hugo shortcode alone on its own line, outside any
list or quote:

```markdown
{{< youtube dQw4w9WgXcQ >}}
```

It renders a local placeholder: a **Play video** button with a note that the
video loads from YouTube. Nothing is requested from YouTube, not even a
thumbnail, until the reader presses it; then `assets/js/blog_video.js`
replaces the button with an iframe from `https://www.youtube-nocookie.com`.
The id must be 11 characters of letters, digits, `_` or `-`, and the browser
checks it again with the same pattern before building the iframe.

**Self-hosted videos.** Put the video in `priv/static/videos/blog/` and use
the `video` shortcode, alone on its own line, with a double-quoted `/img/`
path:

```markdown
{{< video "/img/demo.mp4" >}}
```

It renders `<video controls preload="metadata">` from `/videos/blog/demo.mp4`,
with a download link for browsers that cannot play it. Only
`[A-Za-z0-9_-]+.mp4` file names are accepted. Convert a raw `<video>` block
in a Hugo post to this shortcode: raw HTML is escaped.

**Code fence attributes.** Hugo attributes after a fence's language, such as
`{linenos=inline hl_lines=[8]}`, are dropped, so the block renders as plain
code of its language.

**Links to other posts.** A link to `/post/<name>` or `/post/<name>/` becomes
`/blog/<slug>`, where the slug is `<name>` with underscores turned into
hyphens. The build fails if no post, drafts included, has that slug. Every
cheezyworld.ca post is copied now, so a post must not link to a post on
cheezyworld.ca: write the link as `/post/<name>/` instead.

Labels in the placeholder and the video fallback are translated per request,
because posts are rendered at compile time with no locale: the rendered HTML
carries markers that `KanbanWeb.BlogHTML.post_body/1` fills.

## The YouTube CSP exception

A blog post page is the only page whose Content Security Policy has a
`frame-src` directive: `KanbanWeb.BlogController.show/2` passes
`frame_src: ["https://www.youtube-nocookie.com"]` to
`KanbanWeb.Plugs.CspNonce.put_policy/2`, giving
`frame-src 'self' https://www.youtube-nocookie.com`. The source comes from
code, never from a post or a request. The blog index and every other page
keep the default policy, which has no `frame-src`.

`img-src` is not widened: the placeholder uses no YouTube thumbnail. Because
the iframe exists only after the reader presses play, YouTube does not see the
reader's IP address or browser until they choose to watch, in keeping with the
decision to self-host fonts.

## What fails the build

Every problem raises `ArgumentError` when the app compiles, so a bad post
never reaches a page. The message names the post's file; for a shared slug it
names the slug and every file that uses it. The build fails when a post:

- has no front matter block, a line that is not `key: value`, or a value in
  the wrong form or type;
- uses a key that is not one of the seven above, or uses a key twice;
- leaves out `title`, `date`, `author`, `slug` or `description`, or leaves
  `title`, `slug` or `description` blank;
- has a `slug` that is not lower-case letters and digits joined by single
  hyphens;
- has a `date` that `DateTime.from_iso8601/1` cannot read, including one
  with no offset;
- names an author who is not in `KanbanWeb.Blog.Authors`, or that module has
  an author with a non-`https` link or a missing avatar (see
  [Adding an author](#adding-an-author));
- shares its slug with another post, draft or not;
- links to anything but an `http`, `https` or `mailto` URL. The one
  exception is `/post/<name>/`, which becomes `/blog/<slug>`;
- links to `/post/<name>/` when no post has the matching slug;
- has a `youtube` shortcode whose id is not 11 characters of letters,
  digits, `_` or `-`;
- has a `video` shortcode whose path is not a double-quoted
  `/img/<file>.mp4`, or whose file is missing from `priv/static/videos/blog/`;
- uses any other `{{< ... >}}` or `{{% ... %}}` shortcode, or a supported one
  that is not alone on its own line. This message names the file and line;
- has an image that is not a local `/img/` image, whose file is missing from
  `priv/static/images/blog/`, or that has no alt text.

Raw HTML in a post is not an error: it is escaped and shows as text.

## Updating the tests

The blog's tests check what must hold for every post rather than an exact
list, so most of a new post is covered without editing a test.
`test/kanban_web/blog_test.exs` checks that every post has a description of
150 to 160 characters, a known author, a `DateTime` date and a unique slug;
that posts are newest first; that every `/blog/` link names a post that exists;
and that every image a post shows exists in `priv/static/images/blog/`. The
controller test loads every post page and checks every card across the
index's pages, which it counts from the number of posts.

Some things are still pinned, so adding a post or an author fails
`mix precommit` until you update them in the same change:

- `@post_count` in `test/kanban_web/blog_test.exs` is the number of published
  posts. Add one for each post you add.
- The pinned sample in `@sample`, in the same file, names the newest post and
  the oldest. If the new post is newer than `why-the-stride-workflow-works` or older
  than `hello-world-again`, update the `hd` and `List.last` assertions in the
  newest-first test, and add the post to `@sample` if it should be pinned.
- The `posts_by_tag/1` test pins the posts tagged `Agile`, `Elixir` and
  `Fly.io`, and expects every post except `upgrade-elixir-and-fly` to be
  tagged `AI`. Update it if the new post changes those lists.
- The `tags/0` test expects `Fly.io` to be on exactly one post, and the tag
  filter tests expect it on `upgrade-elixir-and-fly` alone. Update them if a
  new post is tagged `Fly.io`.
- `@sample_slugs` in `test/kanban_web/controllers/blog_controller_test.exs`
  must stay in index order, so a new post that lands between its entries, or
  a new newest post, means updating it.
- A new author means updating the `Authors.all()` ids assertion in
  `test/kanban_web/blog_test.exs`, which pins them to exactly `["cheezy"]`,
  and the author-page tests in
  `test/kanban_web/controllers/blog_controller_test.exs`, which expect every
  index card to link to `/blog/authors/cheezy`.

## Previewing a post

The blog pages answer 404 unless the `:blog` flag is on for the visitor, so
the way to see a post is to turn the flag on for your own account:

1. Add the post with `draft: false` and run the app locally, or deploy it.
2. Have a site admin open `/admin/feature-flags`, find **Blog (experiment)**,
   and turn it on for your account, as [The admin page](feature-flags.md#the-admin-page)
   in the feature flags guide describes.
3. Sign in and open `/blog` or `/blog/<slug>`, or follow the **Blog** link in
   the footer of any marketing page.

The footer's **Blog** link follows the flag too: for anyone the flag is on
for, it goes to `/blog` in the same tab; for everyone else it still opens the
Stride posts on cheezyworld.ca in a new tab.

Do not turn the flag on for everyone to preview a post: that publishes the
blog to every visitor.

## Why the pages are hidden from search

Every blog page, the author pages included, sends noindex through the
`:put_noindex` pipeline in its own router scope, and none is in
`KanbanWeb.SeoXML.public_paths/0`, so the sitemap does not list them. The posts are copies of posts published on
cheezyworld.ca, and a second indexed copy would be duplicate content while the
experiment runs. [Search and Social Tags](seo.md) covers noindex and the
sitemap, and [the blog drafts README](blog/README.md) lists the steps for
ending the experiment.

## The feed

`/blog/feed.xml` is an RSS 2.0 feed of every published post, newest first,
built by `KanbanWeb.BlogFeedXML` and served by `BlogController.feed/2` as
`application/rss+xml`. Each item has the post's title, its absolute
`/blog/<slug>` URL as `link` and as a permalink `guid`, an RFC 822 `pubDate`
in UTC, the front-matter `description`, one `category` per tag and a
`dc:creator` with the author's name. The post body is never in the feed, so
a reader never receives the click-to-load video markup. Every value is
XML-escaped and every URL is built from the endpoint URL, never from the
request's Host header.

The feed follows the `:blog` flag like the pages and answers 404 while the
flag is off for the visitor. Its route is declared before `/blog/:slug`, in a
scope of its own outside `:browser`, whose `accepts ["html"]` would refuse a
feed reader's `Accept: application/rss+xml`; the scope still fetches the
session and the current scope, so a signed-in previewer sees the feed when
they see the pages. It sends noindex through `:put_noindex`. The index and
every post page advertise it with a `rel="alternate"` link in the head, and
the index shows a translated link to it under the heading.

## Not supported yet

The experiment covers markdown posts, authors and their pages, tags that filter the index,
search, an RSS feed, local images, YouTube and self-hosted videos. Tag
filtering is by query string on the index (`/blog?tag=AI`), not a separate
page per tag, and there is one feed for all posts, not one per tag.
It does not have:

- raw HTML, which is escaped and shows as text;
- redirects from the posts' addresses on cheezyworld.ca.

## See also

- [Feature Flags](feature-flags.md) for how the `:blog` flag is checked and
  toggled.
- [Publishing Guides on the Site](docs-site.md) for the `/docs` guides, the
  other markdown the app compiles in and renders.
- [Documentation Link Contract](doc-link-contract.md) for the rules this
  page's links follow.
