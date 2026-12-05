# Localized Action and Node documentation

## Ownership

System and each App own their localized documentation in Resources string catalogs. English and Simplified Chinese share a catalog and stable keys. Swift declarations supply Node paths, local member names, parameter types, result types and State schemas. Instructions.md teaches workflows at its declared scope.

## Discovery and rendering

Every published Node supplies a summary for the parent directory. A loaded Node may add detailed prose. Member descriptions, parameter documentation and return explanations can be omitted independently. Readers preserve schema and type information when a translation is absent. Locale selection falls back to English. The request owner obtains the localized view from Actions contracts and keeps typed media handling separate.

## Packaging and validation

The build plugin packages Xcode catalogs into language-specific Foundation tables. Validate table names, bilingual values and parameter keys. A missing table or required Node summary is a configuration error. Test child discovery before loading, optional documentation, request-language fallback and stable canonical addresses. See the [package design](Action-App-Packages.md) and [authoring guide](../../../MobileHarness/Actions/AGENTS.md).
