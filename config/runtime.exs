import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/kanban start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :kanban, KanbanWeb.Endpoint, server: true
end

# GitHub integration for issue submission
# Set GITHUB_TOKEN to a personal access token with repo/issues write permission
# Set GITHUB_REPO to the owner/repo format (e.g., "username/kanban")
if github_token = System.get_env("GITHUB_TOKEN") do
  config :kanban, :github,
    token: github_token,
    repo: System.get_env("GITHUB_REPO")
end

# Strict /complete validation (explorer_result / reviewer_result) is ON by
# default in production — the grace-period soak is complete (recommendation 1,
# W242). The env var is an explicit override in either direction:
#
#   STRIDE_STRICT_COMPLETION_VALIDATION=false  → emergency rollback to grace
#                                                 mode without a redeploy
#   STRIDE_STRICT_COMPLETION_VALIDATION=true   → force strict in any env
#
# When the var is unset, prod defaults to strict and all other envs default to
# grace (matching the `config/config.exs` default), so dev and test are
# unaffected.
#
# W1070 — IMPORTANT: this flag now gates ONLY legacy *shape* nits (a malformed
# issue entry, a bad schema_version format, a missing legacy summary field). The
# fully-populated + consistent *review contract* — a dispatched review must carry
# every required structured section, with project_checks present as a list of
# any length ([] is valid: the project has no CODE-REVIEW.md; null is rejected),
# and be consistent with the task's own inputs (docs/completion-contract.md) — is
# enforced UNCONDITIONALLY by `KanbanWeb.API.CompletionResultGate`, in every env
# and regardless of this flag. Deliberate, accepted consequence: any client that
# submits a thin or task-inconsistent dispatched review cannot complete the task,
# even in grace mode. Flipping this var to `false` does NOT relax the contract; it
# only returns the legacy shape checks to warn-and-pass.
#
# SCOPE CARVE-OUT: the unconditional contract applies to a PRESENT, dispatched
# review only. An ENTIRELY ABSENT `reviewer_result` still follows this flag — the
# grace rollout for not-yet-updated clients — and is enforced by strict mode
# (prod default) plus the plugin-side fix (G222) that guarantees a review is
# always sent. So in grace mode a thin *present* review rejects, but an *omitted*
# one still warns-and-passes until the flag flips.
strict_completion_validation =
  case System.get_env("STRIDE_STRICT_COMPLETION_VALIDATION") do
    "true" -> true
    "false" -> false
    _ -> config_env() == :prod
  end

config :kanban, :strict_completion_validation, strict_completion_validation

# Paid-plan enforcement (Kanban.Plans, docs/plans/PAYING-ORGANIZATIONS-DESIGN.md
# section 5.4). Unlike strict completion validation above, this has NO prod
# default: it stays false in every environment, prod included, until launch day
# sets STRIDE_PLANS_ENFORCED=true and restarts. Only the exact string "true"
# turns it on; "TRUE", "1", an empty string or an unset variable leave it off.
# Rollback is unsetting the variable and restarting. A value that is set but
# is neither "true" nor "false" is almost always a typo for one of them, so it
# prints a warning (without the value); Kanban.Plans.BootReport then logs
# whether enforcement is on.
plans_enforced_value = System.get_env("STRIDE_PLANS_ENFORCED")
config :kanban, :plans_enforced, plans_enforced_value == "true"

if plans_enforced_value not in [nil, "", "true", "false"] do
  IO.warn(
    "STRIDE_PLANS_ENFORCED is set but is not exactly true or false, so paid-plan " <>
      "enforcement is off. Only the exact string true turns it on " <>
      "(see docs/organizations-launch-runbook.md).",
    []
  )
end

# The minimum mobile app version per platform, and the store link the app's
# update screen opens (Kanban.Devices.AppPolicy,
# docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.2). An app below its
# platform's minimum gets 426 app_update_required on every /api/me request.
# Each value is set only when its variable is; anything left unset, and a
# version that is not MAJOR.MINOR.PATCH, keeps the default in AppPolicy.
mobile_min_versions =
  for {platform, prefix} <- [ios: "STRIDE_IOS", android: "STRIDE_ANDROID"],
      override =
        [min_version: "#{prefix}_MIN_VERSION", store_url: "#{prefix}_STORE_URL"]
        |> Enum.flat_map(fn {key, variable} ->
          case System.get_env(variable) do
            value when value in [nil, ""] -> []
            value -> [{key, value}]
          end
        end)
        |> Map.new(),
      map_size(override) > 0,
      into: %{},
      do: {platform, override}

config :kanban, :mobile_min_versions, mobile_min_versions

# The first app version per platform that shows what an agent does by itself. An older one
# gets it as text in front of the task's title (Kanban.Devices.AppPolicy.agent_text?/1).
# Unset, or not MAJOR.MINOR.PATCH, keeps the default in AppPolicy.
config :kanban,
       :mobile_live_agents_versions,
       for(
         {platform, variable} <- [
           ios: "STRIDE_IOS_LIVE_AGENTS_VERSION",
           android: "STRIDE_ANDROID_LIVE_AGENTS_VERSION"
         ],
         value = System.get_env(variable),
         value != "",
         into: %{},
         do: {platform, value}
       )

# App links (W2764): the ids KanbanWeb.AppLinksController lists in
# /.well-known/apple-app-site-association and /.well-known/assetlinks.json,
# documented in docs/universal-links.md. Kanban.Devices.AppAttest checks an
# iPhone or iPad against the same two iOS ids (W3449), and
# Kanban.Devices.PlayIntegrity an Android device against the same package and
# certificates (W3450). Every value is public (no key or secret belongs here):
#
#   STRIDE_IOS_TEAM_ID                the 10-character Apple team id
#   STRIDE_IOS_BUNDLE_ID              the iOS app's bundle id
#   STRIDE_ANDROID_PACKAGE            the Android app's package name
#   STRIDE_ANDROID_CERT_FINGERPRINTS  comma-separated SHA-256 fingerprints of
#                                     the app's signing certificates, as
#                                     AA:BB:...; case does not matter
#
# This runs in every environment and sets only the keys whose variable is
# set, so config/test.exs keeps its values; with none set both files list no
# apps. Each value is trimmed, and a blank one counts as unset. A value that
# does not have its shape, or one platform's ids set without the other,
# stops the boot. Errors name the variable and never print its value.
app_link_value = fn name ->
  case System.get_env(name) do
    nil -> nil
    value -> if String.trim(value) == "", do: nil, else: String.trim(value)
  end
end

app_link_check! = fn name, value, pattern ->
  if value && !Regex.match?(pattern, value) do
    raise "#{name} is not in the expected format (see docs/universal-links.md). " <>
            "Its value is not shown here."
  end

  value
end

app_link_pair! = fn {first, first_value}, {second, second_value} ->
  if is_nil(first_value) != is_nil(second_value) do
    {set, unset} = if first_value, do: {first, second}, else: {second, first}
    raise "#{set} is set but #{unset} is not; set both or neither (see docs/universal-links.md)."
  end
end

app_link_fingerprints =
  case app_link_value.("STRIDE_ANDROID_CERT_FINGERPRINTS") do
    nil ->
      nil

    value ->
      value
      |> String.split(",")
      |> Enum.map(&(&1 |> String.trim() |> String.upcase()))
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(
        &app_link_check!.(
          "STRIDE_ANDROID_CERT_FINGERPRINTS",
          &1,
          ~r/\A[0-9A-F]{2}(:[0-9A-F]{2}){31}\z/
        )
      )
      |> case do
        [] -> nil
        fingerprints -> fingerprints
      end
  end

app_links =
  [
    ios_team_id:
      app_link_check!.(
        "STRIDE_IOS_TEAM_ID",
        app_link_value.("STRIDE_IOS_TEAM_ID"),
        ~r/\A[A-Z0-9]{10}\z/
      ),
    ios_bundle_id:
      app_link_check!.(
        "STRIDE_IOS_BUNDLE_ID",
        app_link_value.("STRIDE_IOS_BUNDLE_ID"),
        ~r/\A[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+\z/
      ),
    android_package:
      app_link_check!.(
        "STRIDE_ANDROID_PACKAGE",
        app_link_value.("STRIDE_ANDROID_PACKAGE"),
        ~r/\A[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+\z/
      ),
    android_cert_fingerprints: app_link_fingerprints
  ]

app_link_pair!.(
  {"STRIDE_IOS_TEAM_ID", app_links[:ios_team_id]},
  {"STRIDE_IOS_BUNDLE_ID", app_links[:ios_bundle_id]}
)

app_link_pair!.(
  {"STRIDE_ANDROID_PACKAGE", app_links[:android_package]},
  {"STRIDE_ANDROID_CERT_FINGERPRINTS", app_links[:android_cert_fingerprints]}
)

case Enum.reject(app_links, fn {_key, value} -> is_nil(value) end) do
  [] -> :ok
  set -> config :kanban, :app_links, set
end

# End of the app links block (test/kanban_web/app_links_runtime_config_test.exs
# cuts out and runs everything from its first comment line to this one)

# Google's Play Integrity (W3450), documented in docs/android-release.md: how
# Kanban.Devices.PlayIntegrity has Google decode what an Android device proves
# itself with. Read only in production, so dev and test never ask Google,
# whatever the shell exports. Unset, the check is off and nothing else changes.
#
#   PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON  the JSON key file of a service account
#                                        that does nothing else, in the Google
#                                        Cloud project linked in Play Console
#
# It needs the Android app links variables above, because the check compares
# the app's package and certificates with theirs. Without them, or with a value
# that is not a service account's key, the boot stops with an error that names
# the variable and never prints its value.
if config_env() == :prod do
  if play_integrity_json = app_link_value.("PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON") do
    app_links[:android_package] ||
      raise "PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON is set but STRIDE_ANDROID_PACKAGE and " <>
              "STRIDE_ANDROID_CERT_FINGERPRINTS are not; set all three (see docs/android-release.md)."

    # pem_decode/1 raises for a key cut off before its END line, with the key's
    # lines in the stack frame, so its error never reaches the boot output.
    private_key? = fn key ->
      try do
        match?([{:PrivateKeyInfo, _der, :not_encrypted}], :public_key.pem_decode(key))
      rescue
        _error -> false
      end
    end

    with {:ok,
          %{"type" => "service_account", "client_email" => email, "private_key" => key} = account}
         when is_binary(email) and is_binary(key) <- JSON.decode(play_integrity_json),
         true <- private_key?.(key) do
      config :kanban, Kanban.Devices.PlayIntegrity, service_account: account
    else
      _not_a_service_account ->
        raise "PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON must be the JSON key file of a Google " <>
                "service account. Its value is not shown here."
    end
  end
end

# End of the Play Integrity block (test/kanban/devices/play_integrity_runtime_config_test.exs
# cuts out and runs everything from the app links block to this line)

# Umami analytics (W2897): KanbanWeb.Analytics renders the Umami tracker on
# the pages that opt in, and KanbanWeb.Plugs.CspNonce allows its two origins,
# only when all three variables are set. docs/analytics.md has the details.
# Every value is public (the website id is printed in the HTML of every page
# that loads the tracker):
#
#   UMAMI_SCRIPT_URL  the tracker script, https only
#                     (Umami Cloud: https://cloud.umami.is/script.js)
#   UMAMI_WEBSITE_ID  the website's UUID from the Umami dashboard
#   UMAMI_HOST_URL    where the tracker sends events, https only
#                     (Umami Cloud: https://gateway.umami.is)
#
# This runs in every environment. With none set analytics is off. Each value
# is trimmed, and a blank one counts as unset. A value that does not have its
# shape, or a partial set, stops the boot. Errors name the variable and never
# print its value.
umami_value = fn name ->
  case System.get_env(name) do
    nil -> nil
    value -> if String.trim(value) == "", do: nil, else: String.trim(value)
  end
end

umami_https! = fn name, value ->
  uri = URI.parse(value)

  # The host goes into the CSP, so it must be a plain DNS name: a '*', ';' or
  # quote would widen the policy or end the directive.
  plain_host? =
    is_binary(uri.host) and
      Regex.match?(
        ~r/\A[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\z/i,
        uri.host
      )

  if uri.scheme != "https" or not plain_host? or not is_nil(uri.userinfo) do
    raise "#{name} must be an https URL with a plain host name and no user info " <>
            "(see docs/analytics.md). " <>
            "Its value is not shown here."
  end

  value
end

umami_settings = [
  script_url: umami_value.("UMAMI_SCRIPT_URL"),
  website_id: umami_value.("UMAMI_WEBSITE_ID"),
  host_url: umami_value.("UMAMI_HOST_URL")
]

umami_names = %{
  script_url: "UMAMI_SCRIPT_URL",
  website_id: "UMAMI_WEBSITE_ID",
  host_url: "UMAMI_HOST_URL"
}

case Enum.filter(umami_settings, fn {_key, value} -> is_nil(value) end) do
  [_, _, _] ->
    :ok

  [] ->
    umami_https!.("UMAMI_SCRIPT_URL", umami_settings[:script_url])
    umami_https!.("UMAMI_HOST_URL", umami_settings[:host_url])

    unless Regex.match?(
             ~r/\A[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i,
             umami_settings[:website_id]
           ) do
      raise "UMAMI_WEBSITE_ID must be a UUID (see docs/analytics.md). Its value is not shown here."
    end

    config :kanban, :umami, umami_settings

  missing ->
    names = Enum.map_join(missing, ", ", fn {key, _value} -> umami_names[key] end)
    raise "#{names} not set; set all three UMAMI_ variables or none (see docs/analytics.md)."
end

# End of the Umami block (test/kanban_web/analytics_runtime_config_test.exs
# cuts out and runs everything from its first comment line to this one)

# Google Ads conversion (W2944): KanbanWeb.GoogleAds reads these, and the
# tag is on only when both variables are set AND the :google_ads_conversion
# feature flag is on. Nothing renders the tag yet. Both values are public
# (they are printed in the HTML of the pages that load the tag):
#
#   GOOGLE_ADS_TAG_ID                   the Google Ads tag id, AW- and 6 to
#                                       12 digits (not a GTM- container id)
#   GOOGLE_ADS_SIGNUP_CONVERSION_LABEL  the sign-up conversion's label,
#                                       1 to 64 of A-Z, a-z, 0-9, _ and -
#
# This runs in every environment. With neither set Google Ads is off. Each
# value is trimmed, and a blank one counts as unset. A value that does not
# have its shape, or only one of the two, stops the boot. Errors name the
# variable and never print its value.
google_ads_value = fn name ->
  case System.get_env(name) do
    nil -> nil
    value -> if String.trim(value) == "", do: nil, else: String.trim(value)
  end
end

google_ads_settings = [
  tag_id: google_ads_value.("GOOGLE_ADS_TAG_ID"),
  signup_conversion_label: google_ads_value.("GOOGLE_ADS_SIGNUP_CONVERSION_LABEL")
]

google_ads_names = %{
  tag_id: "GOOGLE_ADS_TAG_ID",
  signup_conversion_label: "GOOGLE_ADS_SIGNUP_CONVERSION_LABEL"
}

case Enum.filter(google_ads_settings, fn {_key, value} -> is_nil(value) end) do
  [_, _] ->
    :ok

  [] ->
    # Both values are spliced into HTML and a gtag call, so no quote, angle
    # bracket or script text may pass.
    unless Regex.match?(~r/\AAW-[0-9]{6,12}\z/, google_ads_settings[:tag_id]) do
      raise "GOOGLE_ADS_TAG_ID must be AW- followed by 6 to 12 digits. " <>
              "Its value is not shown here."
    end

    unless Regex.match?(
             ~r/\A[A-Za-z0-9_-]{1,64}\z/,
             google_ads_settings[:signup_conversion_label]
           ) do
      raise "GOOGLE_ADS_SIGNUP_CONVERSION_LABEL must be 1 to 64 of A-Z, a-z, 0-9, _ and -. " <>
              "Its value is not shown here."
    end

    config :kanban, :google_ads, google_ads_settings

  missing ->
    names = Enum.map_join(missing, ", ", fn {key, _value} -> google_ads_names[key] end)
    raise "#{names} not set; set both GOOGLE_ADS_ variables or none."
end

# End of the Google Ads block (test/kanban_web/google_ads_runtime_config_test.exs
# cuts out and runs everything from its first comment line to this one)

# Meta Pixel conversion (W3020): KanbanWeb.MetaPixel reads this, and the
# pixel is on only when META_PIXEL_ID is set AND the :meta_pixel_conversion
# feature flag is on. The id is public (it is printed in the HTML of the
# pages that load the pixel):
#
#   META_PIXEL_ID  the Meta Pixel id, 10 to 20 digits
#
# The sign-up conversion is Meta's standard CompleteRegistration event, so
# there is no label to set, and no server-side Meta setting is read here.
#
# This runs in every environment. Unset, the Meta Pixel is off. The value is
# trimmed, and a blank one counts as unset. A value that is not 10 to 20
# digits stops the boot. The error names the variable and never prints its
# value.
case "META_PIXEL_ID" |> System.get_env("") |> String.trim() do
  "" ->
    :ok

  meta_pixel_id ->
    # The id is spliced into a data attribute and a script URL, so only
    # digits may pass: no quote, angle bracket, whitespace or script text.
    if !Regex.match?(~r/\A[0-9]{10,20}\z/, meta_pixel_id) do
      raise "META_PIXEL_ID must be 10 to 20 digits. Its value is not shown here."
    end

    config :kanban, :meta_pixel, pixel_id: meta_pixel_id
end

# End of the Meta Pixel block (test/kanban_web/meta_pixel_runtime_config_test.exs
# cuts out and runs everything from its first comment line to this one)

# Slack community (W2973): the shareable invite link for the Stride
# community's Slack workspace. KanbanWeb.SlackCommunity reads it, and the
# confirmation page shows it whenever it is an https slack.com link. It
# defaults to the workspace's current link; STRIDE_SLACK_INVITE_URL replaces
# it, so a regenerated link can go live without a code change
# (docs/slack-community.md). The variable is trimmed and a blank one counts
# as unset. A malformed value never stops the boot: it only hides the link.
default_slack_invite_url =
  "https://join.slack.com/t/letstangoca/shared_invite/zt-4ir87jf0m-Dh2Nw9XIHasXwJ6tUb7JjQ"

slack_invite_url =
  case System.get_env("STRIDE_SLACK_INVITE_URL") do
    nil -> default_slack_invite_url
    value -> if String.trim(value) == "", do: default_slack_invite_url, else: String.trim(value)
  end

config :kanban, :slack_community, invite_url: slack_invite_url

# End of the Slack community block (test/kanban_web/slack_community_runtime_config_test.exs
# cuts out and runs everything from its first comment line to this one)

# Where workspace export archives are written (W2222). Set only when
# EXPORT_DIR is, so config/test.exs keeps its own directory. Without it,
# Kanban.Workspaces.Export.export_dir/0 uses the system temp directory.
# Archives live on the disk of the machine that wrote them: with more than one
# app machine, point EXPORT_DIR at storage they all share. On a host with no
# persistent volume the archives disappear on redeploy; their download then
# answers 404 until the export expires.
# EXPORT_DIR must belong to this deployment alone: the hourly cleanup deletes
# every archive directory whose workspace this database does not know, so a
# directory shared with another deployment (staging and production, say)
# would lose the other deployment's archives.
case System.get_env("EXPORT_DIR") do
  dir when is_binary(dir) and dir != "" -> config :kanban, :export_dir, dir
  _unset -> :ok
end

# Attachment storage and limits (W2505), documented in docs/attachments.md.
# Every setting is applied only when its variable is set, so config/test.exs
# keeps its own values and an unset variable leaves the default in place.
# This block runs in every environment, not only prod, so a missing S3
# variable fails the boot wherever ATTACHMENTS_STORAGE=s3 is set. Errors name
# the variable and never print its value. Every value is trimmed, and one that
# is empty or only whitespace counts as unset (G488 exploratory campaign: a
# blank value used to shadow a working fallback).
attachments_value = fn name ->
  case System.get_env(name) do
    value when is_binary(value) ->
      case String.trim(value) do
        "" -> nil
        trimmed -> trimmed
      end

    nil ->
      nil
  end
end

# A directory the app can use: it exists and is writable, or its nearest
# existing parent is a writable directory it can be created in.
attachments_dir_usable? = fn dir ->
  nearest = dir |> Stream.iterate(&Path.dirname/1) |> Enum.find(&File.exists?/1)

  match?(
    {:ok, %File.Stat{type: :directory, access: access}} when access in [:read_write, :write],
    File.stat(nearest)
  )
end

attachments_dir = attachments_value.("ATTACHMENTS_DIR")

attachments_storage =
  "ATTACHMENTS_STORAGE" |> attachments_value.() |> then(&(&1 && String.downcase(&1)))

if attachments_dir do
  if Path.type(attachments_dir) != :absolute do
    raise "ATTACHMENTS_DIR must be an absolute path. See docs/attachments.md."
  end

  if not attachments_dir_usable?.(attachments_dir) do
    raise "ATTACHMENTS_DIR must be a writable directory, or a path that can be created in one. " <>
            "See docs/attachments.md."
  end

  config :kanban, Kanban.Attachments.Storage.Local, root: attachments_dir
end

# A production app with local storage and no ATTACHMENTS_DIR keeps its files
# under the system temp directory, which many hosts clear on reboot and a Fly
# machine without a volume loses on every deploy. Warn loudly rather than
# fail, so an instance that does not offer attachments yet still boots.
if config_env() == :prod and attachments_storage in [nil, "local"] and is_nil(attachments_dir) do
  IO.warn(
    "Attachments use local storage under the system temp directory, which does not survive " <>
      "a reboot or a redeploy. Set ATTACHMENTS_STORAGE=s3 (see docs/attachments-fly-setup.md) " <>
      "or ATTACHMENTS_DIR to a persistent directory (see docs/attachments.md).",
    []
  )
end

# An endpoint is an http or https URL whose host is a name or an IPv4
# address, with a valid port if any, and nothing else: no user name or
# password, no query and no fragment. An IPv6 address is refused, because
# the request signer drops its brackets.
attachments_endpoint_valid? = fn endpoint ->
  case URI.new(endpoint) do
    {:ok, %URI{scheme: scheme, host: host, port: port, userinfo: nil, query: nil, fragment: nil}}
    when scheme in ["http", "https"] and is_binary(host) and port in 1..65_535 ->
      host =~ ~r/\A[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?\z/

    _invalid ->
      false
  end
end

case attachments_storage do
  nil ->
    :ok

  "local" ->
    config :kanban, Kanban.Attachments.Storage, adapter: Kanban.Attachments.Storage.Local

  "s3" ->
    # Where and as whom the app stores files come from one family of names:
    # the ATTACHMENTS_S3_* names as soon as any of them is set, otherwise the
    # names Fly's Tigris integration (fly storage create) sets as app
    # secrets. Taking each setting from whichever family had it mixed two
    # providers in one deploy, such as AWS keys with a Tigris endpoint left
    # behind by an earlier setup (G488 exploratory campaign, 2026-11-02).
    s3_identity = [
      bucket: {"ATTACHMENTS_S3_BUCKET", "BUCKET_NAME"},
      access_key_id: {"ATTACHMENTS_S3_ACCESS_KEY_ID", "AWS_ACCESS_KEY_ID"},
      secret_access_key: {"ATTACHMENTS_S3_SECRET_ACCESS_KEY", "AWS_SECRET_ACCESS_KEY"},
      endpoint: {"ATTACHMENTS_S3_ENDPOINT", "AWS_ENDPOINT_URL_S3"}
    ]

    own_names? = Enum.any?(s3_identity, fn {_key, {own, _fly}} -> attachments_value.(own) end)
    name_for = fn {own, fly} -> if own_names?, do: own, else: fly end

    # ATTACHMENTS_S3_REGION applies to either family; AWS_REGION only to the
    # Fly names it came with.
    region =
      attachments_value.("ATTACHMENTS_S3_REGION") ||
        if(own_names?, do: nil, else: attachments_value.("AWS_REGION"))

    s3 =
      for {key, names} <- s3_identity, do: {key, names |> name_for.() |> attachments_value.()}

    missing =
      for key <- [:bucket, :access_key_id, :secret_access_key], is_nil(s3[key]) do
        {own, fly} = s3_identity[key]
        if own_names?, do: own, else: "#{own} (or #{fly})"
      end

    if missing != [] do
      raise """
      ATTACHMENTS_STORAGE is s3 but these environment variables are missing:
      #{Enum.join(missing, "\n")}
      Once any ATTACHMENTS_S3_* name for the bucket, keys or endpoint is set, they are all read
      from the ATTACHMENTS_S3_* names. See docs/attachments.md.
      """
    end

    if s3[:endpoint] && not attachments_endpoint_valid?.(s3[:endpoint]) do
      raise "ATTACHMENTS_S3_ENDPOINT (or AWS_ENDPOINT_URL_S3) must be an http:// or https:// URL " <>
              "whose host is a name or an IPv4 address (IPv6 is not supported), with a port from " <>
              "1 to 65535 if any, and no user name or password, query or fragment. " <>
              "See docs/attachments.md."
    end

    # The region is part of the default AWS host name, so it must be a plain
    # region name: a value such as "x.example?" sent signed requests to
    # another host. "auto" is Tigris's region and has no AWS host.
    if region && not (region =~ ~r/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/) do
      raise "ATTACHMENTS_S3_REGION (or AWS_REGION) must be a region name such as us-east-1 or " <>
              "auto. See docs/attachments.md."
    end

    if region == "auto" and is_nil(s3[:endpoint]) do
      raise "ATTACHMENTS_S3_REGION (or AWS_REGION) is auto, which needs an endpoint: set " <>
              "ATTACHMENTS_S3_ENDPOINT (or AWS_ENDPOINT_URL_S3), such as " <>
              "https://fly.storage.tigris.dev. See docs/attachments.md."
    end

    path_style =
      case System.get_env("ATTACHMENTS_S3_PATH_STYLE", "")
           |> String.trim()
           |> String.downcase() do
        value when value in ["true", "1"] ->
          true

        value when value in ["false", "0", ""] ->
          false

        _other ->
          raise "ATTACHMENTS_S3_PATH_STYLE must be true or false. See docs/attachments.md."
      end

    config :kanban, Kanban.Attachments.Storage, adapter: Kanban.Attachments.Storage.S3

    config :kanban,
           Kanban.Attachments.Storage.S3,
           Enum.reject(s3 ++ [region: region], fn {_key, value} -> is_nil(value) end) ++
             [path_style: path_style]

  _other ->
    raise "ATTACHMENTS_STORAGE must be local or s3. See docs/attachments.md."
end

# Megabytes and gigabytes here are binary (MiB, GiB): 25 means 26_214_400 bytes.
# Each limit is a whole number of at most its ceiling: a file can be at most
# 5 GiB, the largest single upload S3 accepts.
attachment_limits = [
  max_file_bytes: {"ATTACHMENTS_MAX_FILE_MB", 1024 * 1024, 5_120},
  max_files_per_task: {"ATTACHMENTS_MAX_FILES_PER_TASK", 1, 1_000},
  organization_quota_bytes: {"ATTACHMENTS_ORG_QUOTA_GB", 1024 * 1024 * 1024, 1_048_576}
]

attachment_limits =
  Enum.flat_map(attachment_limits, fn {key, {name, unit, ceiling}} ->
    with value when is_binary(value) <- attachments_value.(name),
         true <- value =~ ~r/\A[0-9]+\z/,
         count when count in 1..ceiling//1 <- String.to_integer(value) do
      [{key, count * unit}]
    else
      nil ->
        []

      _invalid ->
        raise "#{name} must be a whole number from 1 to #{ceiling}. See docs/attachments.md."
    end
  end)

if attachment_limits != [] do
  config :kanban, Kanban.Attachments.Limits, attachment_limits
end

# Audit log streaming (W2704, design §5, D2): AUDIT_STREAM_MAX_DESTINATIONS is
# the most destinations one Organization may have, a whole number from 1 to
# 50. Unset (or blank, as attachments_value treats it) leaves
# Kanban.AuditStream.Destination.max_destinations/0 at its default of 3. Any
# other value stops the boot. The message names the variable and never prints
# its value. Runs in every environment.
case attachments_value.("AUDIT_STREAM_MAX_DESTINATIONS") do
  nil ->
    :ok

  value ->
    with true <- value =~ ~r/\A[0-9]+\z/,
         count when count in 1..50//1 <- String.to_integer(value) do
      config :kanban, Kanban.AuditStream, max_destinations: count
    else
      _invalid -> raise "AUDIT_STREAM_MAX_DESTINATIONS must be a whole number from 1 to 50."
    end
end

# Audit signing keys (W2696): the instance's Ed25519 key for signed audit
# exports and signed streamed batches, used by Kanban.AuditLog.Signing.
#
#   AUDIT_SIGNING_KEY            the private key: the PKCS#8 PEM written by
#                                `openssl genpkey -algorithm ed25519`, or
#                                base64 of its 32-byte seed
#   AUDIT_SIGNING_KEYS_PREVIOUS  retired public keys that stay published:
#                                comma-separated, each base64url of the 32
#                                raw public-key bytes
#   AUDIT_SIGNING_KEYS_REVOKED   leaked public keys, in the same format, each
#                                optionally followed by a colon and the date
#                                it was revoked, such as 2026-11-11
#
# Like the attachments block, this runs in every environment and sets only the
# keys whose variable is set, so the development key file and the per-run test
# key (config/dev.exs, config/test.exs) stay in place. A value that is set but
# does not parse stops the boot. Errors name the variable and never print its
# value. Nothing here calls a Kanban module: each value is decoded into raw
# bytes, and Kanban.AuditLog.Signing works on those.
audit_signing_value = attachments_value

# Entries of a comma-separated variable, trimmed, with empty ones dropped.
audit_signing_entries = fn name ->
  case audit_signing_value.(name) do
    nil -> nil
    value -> value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
  end
end

# base64url of exactly 32 bytes; padding is accepted and not required.
audit_signing_public_key = fn entry ->
  case Base.url_decode64(entry, padding: false) do
    {:ok, <<_::binary-size(32)>> = public_key} -> public_key
    _other -> nil
  end
end

# Only an Ed25519 PKCS#8 private key is read from a PEM: its DER is this
# fixed 16-byte header followed by the 32-byte seed. An RSA or P-256 key, an
# encrypted key or a public key has another header or another label, and is
# refused rather than guessed at. A PEM pasted onto one line may carry the two
# characters \n in place of each line break; they are turned back into line
# breaks before the value is trimmed, so a trailing one does not hide the end
# of the PEM.
audit_signing_seed =
  with value when is_binary(value) <- audit_signing_value.("AUDIT_SIGNING_KEY") do
    header = Base.decode16!("302E020100300506032B657004220420")
    pem = value |> String.replace(["\\r\\n", "\\n"], "\n") |> String.trim()

    with [_pem, body] <-
           Regex.run(~r/\A-----BEGIN PRIVATE KEY-----(.+)-----END PRIVATE KEY-----\z/s, pem),
         {:ok, <<^header::binary-size(16), seed::binary-size(32)>>} <-
           Base.decode64(body, ignore: :whitespace, padding: false) do
      seed
    else
      nil ->
        case Base.decode64(value, padding: false) do
          {:ok, <<_::binary-size(32)>> = seed} -> seed
          _other -> nil
        end

      _not_an_ed25519_key ->
        nil
    end ||
      raise "AUDIT_SIGNING_KEY must be an Ed25519 private key: the PEM written by " <>
              "`openssl genpkey -algorithm ed25519`, or base64 of its 32-byte seed. " <>
              "Its value is not shown here."
  end

audit_signing_previous =
  with entries when is_list(entries) <- audit_signing_entries.("AUDIT_SIGNING_KEYS_PREVIOUS") do
    entries
    |> Enum.map(fn entry ->
      audit_signing_public_key.(entry) ||
        raise "AUDIT_SIGNING_KEYS_PREVIOUS must be a comma-separated list of public keys, " <>
                "each base64url of exactly 32 bytes. Its value is not shown here."
    end)
    |> Enum.uniq()
  end

audit_signing_revoked =
  with entries when is_list(entries) <- audit_signing_entries.("AUDIT_SIGNING_KEYS_REVOKED") do
    entries
    |> Enum.map(fn entry ->
      {key, revoked_on} =
        case String.split(entry, ":", parts: 2) do
          [key] -> {key, {:ok, nil}}
          [key, date] -> {String.trim(key), date |> String.trim() |> Date.from_iso8601()}
        end

      with <<_::binary-size(32)>> = public_key <- audit_signing_public_key.(key),
           {:ok, revoked_on} <- revoked_on do
        {public_key, revoked_on}
      else
        _malformed ->
          raise "AUDIT_SIGNING_KEYS_REVOKED must be a comma-separated list of public keys, " <>
                  "each base64url of exactly 32 bytes and optionally followed by a colon " <>
                  "and the date it was revoked, such as 2026-11-11. Its value is not shown here."
      end
    end)
    |> Enum.uniq()
  end

# A revoked key has leaked. It must never stay published as a previous key
# and must never keep signing.
audit_signing_revoked_keys = Enum.map(audit_signing_revoked || [], &elem(&1, 0))

if Enum.any?(audit_signing_previous || [], &(&1 in audit_signing_revoked_keys)) do
  raise "A key is listed in both AUDIT_SIGNING_KEYS_PREVIOUS and AUDIT_SIGNING_KEYS_REVOKED. " <>
          "A revoked key is no longer published: remove it from AUDIT_SIGNING_KEYS_PREVIOUS."
end

# AUDIT_SIGNING_KEY must be the private key. The same 32 bytes in either
# list are a public key: anyone who reads the published keys could sign with
# them, and a private key pasted into a list would be published.
if audit_signing_seed &&
     (audit_signing_seed in (audit_signing_previous || []) or
        audit_signing_seed in audit_signing_revoked_keys) do
  raise "AUDIT_SIGNING_KEY holds the same 32 bytes as a key listed in " <>
          "AUDIT_SIGNING_KEYS_PREVIOUS or AUDIT_SIGNING_KEYS_REVOKED. Those lists hold " <>
          "public keys: set AUDIT_SIGNING_KEY to the private key, and list only public " <>
          "keys. No value is shown here."
end

if audit_signing_seed && audit_signing_revoked_keys != [] do
  # A :crypto error is raised again as a fixed message, so the failed call's
  # stack frames, and the seed they may carry, never reach the boot output.
  audit_signing_current =
    try do
      {public_key, _private_key} = :crypto.generate_key(:eddsa, :ed25519, audit_signing_seed)
      public_key
    rescue
      _error ->
        raise "AUDIT_SIGNING_KEY could not be checked against AUDIT_SIGNING_KEYS_REVOKED: " <>
                "this Erlang or OpenSSL build could not derive its Ed25519 public key. " <>
                "Its value is not shown here."
    end

  if audit_signing_current in audit_signing_revoked_keys do
    raise "AUDIT_SIGNING_KEY is a key that AUDIT_SIGNING_KEYS_REVOKED lists as revoked. " <>
            "A revoked key must never sign: set AUDIT_SIGNING_KEY to a new key."
  end
end

audit_signing_config =
  Enum.reject(
    [
      private_key: audit_signing_seed,
      previous: audit_signing_previous,
      revoked: audit_signing_revoked
    ],
    fn {_key, value} -> is_nil(value) end
  )

if audit_signing_config != [] do
  config :kanban, Kanban.AuditLog.Signing, audit_signing_config
end

# A production app without a signing key still boots, with signing off:
# Kanban.AuditLog.Signing.enabled?/0 is false. Warn rather than fail, as the
# attachments block does for local storage.
if config_env() == :prod and is_nil(audit_signing_seed) do
  IO.warn(
    "AUDIT_SIGNING_KEY is not set, so this server cannot sign audit exports or streamed " <>
      "audit batches. Generate a key with `openssl genpkey -algorithm ed25519` and set " <>
      "AUDIT_SIGNING_KEY to turn signing on.",
    []
  )
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  # W394 + post-deploy fixes: Postgres TLS is environment-driven, defaulting
  # to OFF for Fly's internal 6PN network.
  #
  #   DATABASE_SSL=disable  (default)
  #       No TLS. Appropriate for Fly.io internal Postgres because:
  #         (1) the 6PN network is an isolated, per-tenant WireGuard private
  #             network — the wire is not on a shared medium an attacker can
  #             sniff, so TLS is belt-and-suspenders rather than a primary
  #             control; this matches Fly's own documented setup.
  #         (2) Fly's internal Postgres certificate contains a Distinguished
  #             Name attribute that Erlang/OTP's PKIX ASN.1 decoder cannot
  #             parse (`:asn1, :bad_range` from
  #             `dec_OTPRelativeDistinguishedName_SingleAttribute`). The
  #             decoder runs BEFORE the verify check, so `verify_none` does
  #             not help — the cert must not be presented at all.
  #
  #   DATABASE_SSL=verify_none
  #       TLS encryption but no chain validation. Use this for self-managed
  #       Postgres on a public IP where you don't have a CA bundle but still
  #       want encryption in transit.
  #
  #   DATABASE_SSL=verify_peer
  #       Full TLS with peer certificate validation against
  #       DATABASE_SSL_CACERTFILE (or `CAStore.file_path/0` if unset). REQUIRED
  #       when the DB is reached over the public internet (Neon, Supabase,
  #       RDS public IP, …).
  #
  # If you move Postgres to a public-internet provider, set DATABASE_SSL
  # explicitly — defaulting to `disable` is correct for Fly but unsafe over
  # an untrusted network.
  ssl_setting =
    case System.get_env("DATABASE_SSL", "disable") do
      "disable" ->
        false

      "verify_none" ->
        [verify: :verify_none, server_name_indication: :disable]

      "verify_peer" ->
        cacertfile = System.get_env("DATABASE_SSL_CACERTFILE") || CAStore.file_path()
        [verify: :verify_peer, cacertfile: cacertfile, server_name_indication: :disable]

      other ->
        raise """
        Invalid DATABASE_SSL value: #{inspect(other)}.
        Expected "disable", "verify_none", or "verify_peer".
        """
    end

  # D116: env-drift guard. `disable` (no TLS) is correct for Fly's internal 6PN
  # network but unsafe over the public internet. If TLS is off AND the DB host is
  # not a Fly internal address, refuse to boot rather than silently send
  # credentials and query data in cleartext to a public database. Set
  # DATABASE_ALLOW_INSECURE=true to explicitly opt out (e.g. another genuinely
  # private network whose host is not *.internal / *.flycast).
  database_uri = URI.parse(database_url)

  # A reserved character (/, # or ?) left unencoded in the user name or
  # password ends the URL's host part early, so the user name was taken for
  # the host and named in the TLS error below. Only the shape is reported.
  if is_nil(database_uri.userinfo) and String.contains?(database_url, "@") do
    raise """
    DATABASE_URL could not be parsed: percent-encode any /, # or ? in its user name or
    password (for example / as %2F).
    """
  end

  db_host = database_uri.host || ""

  # Fly-network database hosts reached over the private 6PN network: `.internal`
  # and `.flycast` (Fly apps/Postgres) and `.flympg.net` (Fly Managed Postgres,
  # e.g. pgbouncer.<id>.flympg.net). `disable` (no TLS) is the documented,
  # intentional setting for these — see the DATABASE_SSL notes above.
  fly_internal_host? =
    String.ends_with?(db_host, ".internal") or
      String.ends_with?(db_host, ".flycast") or
      String.ends_with?(db_host, ".flympg.net")

  allow_insecure_db? = System.get_env("DATABASE_ALLOW_INSECURE") == "true"

  if ssl_setting == false and not fly_internal_host? and not allow_insecure_db? do
    raise """
    DATABASE_SSL is "disable" (no TLS) but the DATABASE_URL host #{inspect(db_host)}
    is not a Fly internal (6PN) address. Refusing to connect to a public database
    without TLS. Set DATABASE_SSL=verify_peer (with DATABASE_SSL_CACERTFILE or
    CAStore) for a public DB, or DATABASE_ALLOW_INSECURE=true to opt out for a
    genuinely private network.
    """
  end

  config :kanban, Kanban.Repo,
    ssl: ssl_setting,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6,
    disconnect_on_error_codes: [:fatal_postmaster, :closed]

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  # The key Kanban.Encryption uses for values encrypted at rest (TOTP
  # secrets): 32 random bytes, base64-encoded. Each environment needs its own,
  # and it must be kept: losing or replacing it makes every stored TOTP secret
  # unreadable, so every enrolled user has to enroll again.
  encryption_key =
    case Base.decode64(String.trim(System.get_env("ENCRYPTION_KEY") || "")) do
      {:ok, <<_::binary-size(32)>> = key} ->
        key

      _missing_or_invalid ->
        raise """
        environment variable ENCRYPTION_KEY is missing or is not 32 base64-encoded bytes.
        You can generate one by calling: openssl rand -base64 32
        """
    end

  config :kanban, Kanban.Encryption, key: encryption_key

  host = System.get_env("PHX_HOST") || "www.stridelikeaboss.com"
  port = String.to_integer(System.get_env("PORT") || "4000")

  config :kanban, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  # Trust the Fly-Client-IP header only on a real Fly deploy, where the edge
  # proxy sets it and strips any client-supplied value. Off everywhere else so
  # an off-edge request cannot spoof the IP that keys the rate limiter and
  # audit log (D157).
  config :kanban, KanbanWeb.Plugs.RemoteClientIp,
    trust_fly_client_ip: System.get_env("FLY_APP_NAME") != nil

  # Only the real site may be crawled (W2891). fly.production.toml sets
  # SEO_INDEXABLE; the review app does not, so its robots.txt disallows
  # everything even though PHX_HOST makes it its own endpoint host.
  config :kanban, KanbanWeb.SeoController, indexable: System.get_env("SEO_INDEXABLE") == "true"

  config :kanban, KanbanWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://hexdocs.pm/bandit/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0},
      port: port,
      # HTTP/2 is off. Fly's proxy talks HTTP/1.1 to the app (fly.*.toml set
      # no h2_backend), so nothing legitimate uses it, and Bandit 1.4.0
      # through 1.12.5 let a peer pin HTTP/2 stream processes indefinitely
      # (EEF-CVE-2026-105659, GHSA-69m6-wcv4-rwcf, fixed in 1.13.0). HTTP/2
      # can stay off.
      http_2_options: [enabled: false]
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :kanban, KanbanWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://hexdocs.pm/plug/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :kanban, KanbanWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer
  #
  # In production you need to configure the mailer to use a different adapter.
  # Here is an example configuration for Mailgun:
  #
  #     config :kanban, Kanban.Mailer,
  #       adapter: Swoosh.Adapters.Mailgun,
  #       api_key: System.get_env("MAILGUN_API_KEY"),
  #       domain: System.get_env("MAILGUN_DOMAIN")
  #
  # Most non-SMTP adapters require an API client. Swoosh supports Req, Hackney,
  # and Finch out-of-the-box. This configuration is typically done at
  # compile-time in your config/prod.exs:
  #
  #     config :swoosh, :api_client, Swoosh.ApiClient.Req
  #
  # See https://hexdocs.pm/swoosh/Swoosh.html#module-installation for details.
  smtp_relay = System.get_env("SMTP_RELAY") || "smtp.gmail.com"

  config :kanban, Kanban.Mailer,
    adapter: Swoosh.Adapters.SMTP,
    username: System.get_env("SMTP_USERNAME"),
    password: System.get_env("SMTP_PASSWORD"),
    relay: smtp_relay,
    ssl: true,
    auth: :always,
    port: 465,
    retries: 1,
    # Verify the relay's certificate chain against the system CA store. This is
    # implicit TLS (ssl: true on port 465), so the verification options go in
    # :sockopts (passed to :ssl.connect) — NOT :tls_options, which only applies
    # to a STARTTLS upgrade. Without an explicit verify option gen_smtp's
    # handshake behaviour is version-dependent and was failing against Gmail; a
    # previously-present verification-disabling override used to mask that, and
    # when W388 correctly removed it (verification-disabling is a MITM risk and
    # is flagged by sobelow) delivery broke because no explicit verification was
    # configured in its place. We configure real peer verification here (D148),
    # which is both secure and works against Gmail's valid certificate.
    #
    # server_name_indication is REQUIRED: gen_smtp resolves the relay to an IP
    # and dials that IP, so without an explicit SNI the TLS layer verifies the
    # cert against the IP and fails hostname verification (the cert is issued for
    # smtp.gmail.com, not the IP). Pinning SNI to the relay hostname makes the
    # hostname check compare against smtp.gmail.com, matching the certificate.
    sockopts: [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      depth: 99,
      server_name_indication: String.to_charlist(smtp_relay),
      customize_hostname_check: [
        match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
      ]
    ]
end

# Native push credentials (W2770, design §15.2), documented in
# docs/push-notifications.md. Read only in production: dev and test never set
# them, whatever the shell exports, so Kanban.Push.Supervisor starts no
# dispatcher there and nothing reaches Apple or Google. Each platform is off
# until its variables are set, and then needs all of them: a partial set
# stops the boot, as does a value that does not parse. Errors name the
# variable and never print its value. Nothing here is hard-coded: the team
# id, key id, bundle id and Firebase project come only from the environment.
#
#   APNS_KEY                  the contents of the APNs .p8 auth key file (a
#                             one-line value may carry \n for line breaks)
#   APNS_KEY_ID               its 10-character key id
#   APNS_TEAM_ID              the 10-character Apple team id
#   APNS_TOPIC                the iOS app's bundle id
#   FCM_PROJECT_ID            the Firebase project id
#   FCM_SERVICE_ACCOUNT_JSON  the service account's JSON key file
if config_env() == :prod do
  # The values of one platform's variables, nil when none is set.
  push_credentials = fn platform, names ->
    values = for {key, name} <- names, do: {key, attachments_value.(name)}

    case for({key, nil} <- values, do: Keyword.fetch!(names, key)) do
      [] ->
        values

      missing when length(missing) == length(names) ->
        nil

      missing ->
        raise "Native push to #{platform} needs every one of #{Enum.map_join(names, ", ", &elem(&1, 1))} " <>
                "once any is set; #{Enum.join(missing, ", ")} is not set. See docs/push-notifications.md."
    end
  end

  apns_credentials =
    push_credentials.("iOS",
      key: "APNS_KEY",
      key_identifier: "APNS_KEY_ID",
      team_id: "APNS_TEAM_ID",
      topic: "APNS_TOPIC"
    )

  if apns_credentials do
    key = String.replace(apns_credentials[:key], ["\\r\\n", "\\n"], "\n")

    # pem_decode/1 raises for a key cut off before its END line, with the key's
    # lines in the stack frame, so its error never reaches the boot output.
    private_key? =
      try do
        match?([{:PrivateKeyInfo, _der, :not_encrypted}], :public_key.pem_decode(key))
      rescue
        _error -> false
      end

    private_key? ||
      raise "APNS_KEY must be the contents of an APNs .p8 auth key file. " <>
              "Its value is not shown here."

    for {key, name} <- [key_identifier: "APNS_KEY_ID", team_id: "APNS_TEAM_ID"],
        not (apns_credentials[key] =~ ~r/\A[A-Z0-9]{10}\z/) do
      raise "#{name} must be 10 capital letters and digits. Its value is not shown here."
    end

    config :kanban, Kanban.Push.APNs, Keyword.put(apns_credentials, :key, key)
  end

  fcm_credentials =
    push_credentials.("Android",
      project_id: "FCM_PROJECT_ID",
      service_account: "FCM_SERVICE_ACCOUNT_JSON"
    )

  if fcm_credentials do
    fcm_credentials[:project_id] =~ ~r/\A[a-z][a-z0-9-]{4,28}[a-z0-9]\z/ ||
      raise "FCM_PROJECT_ID must be a Firebase project id: 6 to 30 lowercase letters, " <>
              "digits and hyphens. Its value is not shown here."

    service_account =
      case JSON.decode(fcm_credentials[:service_account]) do
        {:ok, %{"type" => "service_account", "private_key" => pk, "client_email" => email} = sa}
        when is_binary(pk) and is_binary(email) ->
          sa

        _not_a_service_account ->
          raise "FCM_SERVICE_ACCOUNT_JSON must be the JSON key file of a Google service " <>
                  "account. Its value is not shown here."
      end

    config :kanban, Kanban.Push.FCM,
      project_id: fcm_credentials[:project_id],
      service_account: service_account
  end
end

# End of the native push credentials block (test/kanban/push/runtime_config_test.exs
# reads the block up to this line).
