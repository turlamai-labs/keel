# Contributing

Keel is intentionally small. Changes should make independent Racket
desktop runtimes more interoperable without coupling their UI or transport
architectures.

Before opening a pull request:

1. Run `raco test -p keel` from a linked package installation.
2. Run `raco setup --doc-index --check-pkg-deps --pkgs keel`.
3. Update documentation and rejection tests with behavior changes.
4. Never edit an existing golden vector silently. Explain compatibility impact,
   add cross-runtime evidence, and state whether negotiation or a new contract
   version is required.

The `app-schema->app-value` shape is a compatibility surface too. Renaming a
key, changing declaration-order semantics, or reinterpreting an existing type
descriptor requires the same written version decision as changing value bytes.

Tests live in the private `keel-test/` collection. Never put test modules in a
top-level `tests/` directory: that collection name is shared by every installed
package, and two packages claiming the same module path cannot coexist (the
`tests/documentation` collision with rivet v0.11.0 broke every downstream
install — see [REPOSITORY-LAYOUT-STANDARD](https://github.com/turlamai-labs/turlamai.github.io/blob/master/docs/REPOSITORY-LAYOUT-STANDARD.md)).
Keel keeps the `keel-` module prefix as defense in depth;
`keel-test/keel-collection-names.rkt` enforces it.

Pull requests should be narrow, include an executable regression test, and
avoid transport-, renderer-, or product-specific policy. Generated files and
unrelated formatting changes do not belong in the same commit.

## Family operating model

The canonical five-repository dependency graph, ownership table, change
routing, release order, and trust boundaries live in
[`docs/family-architecture.md`](docs/family-architecture.md). Read it before a
change that crosses Keel, Rivet, Glaze, Permit, Commerce, or a product boundary.

Keel's role in a coordinated change is deliberately narrow: specify and
release the transport-neutral contract first, then validate the released
package in Rivet and Glaze. Do not put framework, product, or commercial policy
in Keel to reduce the number of downstream edits.

## Releasing

The official package record was corrected on 2026-10-29; the package
page links the current Racket 9.3 build/test transcript. Treat that
transcript as authoritative instead of a test count copied into docs.
See [the catalog release gate](docs/package-catalog-release.md) for
fresh by-name install checks. [Issue #8](https://github.com/turlamai-labs/keel/issues/8)
tracks rerunning previously blocked Rivet/Glaze consumer suites.
Do not vendor or bypass published Keel dependencies.

1. Bump the package version in `info.rkt` and add the matching
   `CHANGELOG.md` section in the same change.
2. Tag the release with an annotated tag.
3. Manually run the `Package catalog release gate` GitHub Actions workflow.
   Confirm it resolves the official catalog to the renamed owner and installs
   `keel` by **package name** on a clean Racket runner. A failed or queued
   gate is NOT release approval.
4. Trigger the downstream compatibility suites the same day so contract
   changes are validated against consumers immediately instead of at their
   next update:

       gh workflow run family-compat.yml -R turlamai-labs/rivet
       gh workflow run family-compat.yml -R turlamai-labs/glaze

5. Watch both runs; a red downstream run outranks new work. Record the catalog
   gate run and the two downstream
   workflow run URLs, tested Keel commit and consumer commit SHAs in the
   release handoff. An untriggered or queued compatibility job is not green.

By participating, contributors agree to be respectful, technically specific,
and welcoming. Maintainers may moderate conduct that makes collaboration unsafe
or hostile.

## Documentation languages

Use English for default public docs and preserve complete Chinese README and onboarding paths. Keep examples, supported-platform limits, troubleshooting and privacy/security promises consistent in the same change. Preserve identifiers and copyable commands; technical protocols have one normative English source, not separate language implementations. See the [family documentation language policy](https://github.com/turlamai-labs/turlamai.github.io/blob/master/docs/DOCUMENTATION-LANGUAGES.md) for scope and review checks.
