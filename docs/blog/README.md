# Blog drafts

This folder is a drafting area for posts about Stride. Nothing here is
published from this repository, rendered by the app, or shipped in a release.

Finished posts are copied into the Hugo blog repository and published on
cheezyworld.ca. Every Stride post carries the Stride tag, so the tag page
lists them all:

- Posts: https://cheezyworld.ca/tags/stride/
- Feed: https://cheezyworld.ca/tags/stride/index.xml

The cheezyworld.ca feeds still exist there. The Stride blog at `/blog` has
its own RSS feed at `/blog/feed.xml` (W2959), described in
[the blog guide](../blog.md#the-feed).

The blog at `/blog` (W2950, W2951) is public: it serves the posts copied into
`priv/blog/posts/` to every visitor, its pages are indexable and listed in
`sitemap.xml`, and the marketing footer's Blog link goes to `/blog`. W3017
removed the feature flag that hid it while it was an experiment. Do not
render the drafts in this folder; a post is published on the blog by copying it
into `priv/blog/posts/`, as [the blog guide](../blog.md) describes.

The folder is listed in `.gitignore`, so drafts stay local until they are
published. This README is the one tracked file here: it was added with
`git add -f`, and git keeps tracking it despite the ignore rule.
