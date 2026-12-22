# Shared app files

Both native apps read the files in this folder. The web app stays the source of
truth: generators copy its tokens and strings here, and a test fails when a copy
is out of date. Section 14 of
[docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md](../../docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)
has the full table of sources, generators and checks. Where that section
names a single `mobile/shared/tokens.json`, the generated tokens live in the
`tokens/` folder instead.

| Folder | What it holds | Made from | Made by |
|---|---|---|---|
| [tokens/](tokens/README.md) | colour and type tokens | the `.stride-screen` tokens in `assets/css/app.css` and the text styles in `lib/kanban/mobile/type_scale.ex` | `mix mobile.tokens` (generated) |
| [strings/](strings/README.md) | app strings in seven locales | `priv/gettext/*/LC_MESSAGES/mobile.po` | `mix mobile.strings` (generated) |
| [fixtures/](fixtures/README.md) | example API responses | `priv/openapi/stride-api.json` | written by hand, checked against the contract |
| [openapi.json](openapi.json) | the API contract, from which each app's own generator document is derived | `priv/openapi/stride-api.json` | `mix mobile.api` (checked, then copied byte for byte) |

`mix mobile.tokens`, `mix mobile.strings` and `mix mobile.api` exist, and
`tokens/tokens.json`, the seven `strings/<locale>.json` files and
`openapi.json` are generated. `fixtures/` holds one
hand-written example response per `/api/me` and `/oauth` operation whose
success response has a JSON body, and
`test/kanban_web/controllers/api/mobile_fixtures_test.exs` checks each against
the contract.

`mix mobile.strings` also writes a file outside this folder, the iOS app's string
catalog `mobile/ios/Stride/Resources/Localizable.xcstrings`. It is built by
`Kanban.Mobile.StringCatalog`, and `test/kanban/mobile/string_catalog_test.exs`
fails when it is stale. It also writes the Android app's string resources,
`mobile/android/core/designsystem/src/main/res/values*/strings.xml`, built by
`Kanban.Mobile.AndroidStrings` without the strings only the iOS app shows,
and its per-app language list,
`mobile/android/app/src/main/res/xml/locales_config.xml`;
`test/kanban/mobile/android_strings_test.exs` fails when they are stale.

`mix mobile.tokens` likewise writes the iOS app's colour asset catalog,
`mobile/ios/Stride/DesignSystem/Colors.xcassets`, and its other tokens as Swift
constants in `mobile/ios/Stride/DesignSystem/DesignTokens.swift`. They are built
by `Kanban.Mobile.IosDesignSystem`, and
`test/kanban/mobile/ios_design_system_test.exs` fails when they are stale. The
section on the iOS files in [tokens/README.md](tokens/README.md) describes them.
It also writes the Android app's Compose theme,
`mobile/android/core/designsystem/src/main/kotlin/com/stridelikeaboss/core/designsystem/DesignTokens.kt`,
built by `Kanban.Mobile.AndroidDesignSystem`;
`test/kanban/mobile/android_design_system_test.exs` fails when it is stale, and
the section on the Android file in [tokens/README.md](tokens/README.md)
describes it. For the widget's initial layout and the notifications it writes
four colours as resources, `values/colors.xml` and `values-night/colors.xml` in the same
module's `src/main/res/`, built by `Kanban.Mobile.AndroidColorResources` and
held by `test/kanban/mobile/android_color_resources_test.exs`.

`mix mobile.api` checks `priv/openapi/stride-api.json` before it copies it:
the contract must parse, every operation needs a unique `operationId`, and
every `/api/me` operation must require `deviceAuth` and give a response schema
for each 2xx response that has a body. It writes nothing when a rule fails.
`test/kanban/mobile/api_contract_test.exs` fails when `openapi.json` is stale;
refresh it with `MIX_ENV=test mix mobile.api`. Each app's own build generates
its client, so no client generator runs in the Elixir build.

The iOS build reads a second document that the same task writes,
`mobile/ios/StrideKit/Sources/StrideKit/openapi.json`. It is derived from the
contract by `Kanban.Mobile.SwiftContract`, which loosens only what the Swift
OpenAPI Generator would drop or refuse: for example, it opens the enums the app
reads, so a value the API adds later still decodes. Its module documentation
lists every change. `test/kanban/mobile/swift_contract_test.exs` fails when that
document is stale.

The Android build reads a third, `mobile/android/core/network/openapi.json`
(W2826). `Kanban.Mobile.KotlinContract` derives it: it keeps only the `Mobile`
and `OAuth` operations and the components they reach, and loosens the two
shapes the Kotlin generator cannot compile. core:network's
`stride.android.openapi` convention plugin generates the Kotlin client from it
into the build directory, so no generated source is committed.
`test/kanban/mobile/kotlin_contract_test.exs` fails when that document is
stale. Debug builds of core:network also carry `fixtures/` as Java resources
for `FixtureStrideApi`, and its `FixtureDecodingTest` decodes every fixture
with the generated types.

Never edit a generated file by hand: change its source and run the
generator.
