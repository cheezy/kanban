# Stride iOS: generated files

Which files are generated, by which generator, and the traps in the generated client and the widget build.

## Generated files

- The widget extension builds the files it shares with the app from their own
  places: `project.yml` lists `Stride/Widget` and each design-system file the
  widget draws with (text styles, `ColorToken`, `DecisionKind`, `ElapsedTime`,
  `DecisionIdentifier`, `L10n.swift`) and the string, colour and image catalogs
  in `StrideWidgets`' sources. A file the widget starts to use that is not
  listed fails only the extension's build, so add it there in the same change;
  `WidgetProviderTests.bundleResources` checks the catalogs reach the
  extension (W2815).

- An API field the contract writes as `anyOf` a known enum and any string
  generates a type with `.value1` (the known case) and `.value2` (the raw
  string); there is no `KnownOrString` helper. Read it as
  `field.value1?.rawValue ?? field.value2`, so an unknown value still reaches
  the view model, which maps it to nil or a fallback (W2803).
- A `static let` holding `[[String: Any]]` in StrideKit fails Swift 6 with
  "not concurrency-safe"; make it a computed `static var`, as
  `FixtureAPI.boardCards` is (W2803).
- Never edit these by hand or in Xcode: `Stride.xcodeproj` (from `project.yml`,
  ignored, never committed), `Stride/Resources/Localizable.xcstrings`,
  `Stride/Resources/InfoPlist.xcstrings` and `Stride/DesignSystem/L10n.swift`
  (`mix mobile.strings`),
  `Stride/DesignSystem/Colors.xcassets` and `DesignTokens.swift`
  (`mix mobile.tokens`), `StrideKit/Sources/StrideKit/openapi.json`
  (`mix mobile.api`).
- The generators are Elixir modules in `lib/kanban/mobile/` (`StringCatalog`,
  `StringAccessors`, `InfoPlistCatalog`, `IosDesignSystem`, `TypeScale`,
  `SwiftContract`), on
  purpose: a generated copy has an ExUnit staleness test. Write a new generator
  the same way rather than as a Swift script, even when a task names a script.
- A mix task test that calls a generator must pass a `root:` in a tmp dir, or it
  writes into the repository (W2787). When a mix task gains an output, every
  test that calls its `generate/1` with explicit paths needs the new path too,
  or that test writes the real file (W2798's `:info_plist`).
- The app's text sizes live in `lib/kanban/mobile/type_scale.ex` and reach
  Swift through `tokens.json`; never write a type size as a Swift literal.
- In the generated client a schema property named `class` is `_class` (a
  diff span's `span._class`), and an `anyOf` of an enum and a string reads as
  `x.value1?.rawValue ?? x.value2`. DerivedData's `Types.swift` can be stale
  after a contract change; read the schema in `openapi.json` instead (W2797).
