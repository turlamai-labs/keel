#lang scribble/manual

@(require (for-label racket/base keel keel/check keel/cli keel/json keel/operation keel/semver keel/update-contract keel/update-manifest keel/update-manifest-codec keel/update-signature))

@title[#:tag "keel"]{Keel: Neutral Contracts for Racket Desktop Runtimes}

@defmodule[keel]

Keel defines a transport-neutral value codec, structured error shape,
schema vocabulary, and lifecycle vocabulary. It deliberately does not define
a renderer or protocol frame.

@section{Values}

@defthing[app-null void?]{The canonical Null value.}
@defproc[(app-null? [value any/c]) boolean?]{Recognizes Null.}
@defproc[(app-value? [value any/c]) boolean?]{Recognizes values encodable by v1.}
@defproc[(encode-app-value [value app-value?]) bytes?]{Encodes one canonical value.}
@defproc[(decode-app-value [encoded bytes?]) app-value?]{Decodes exactly one canonical value and rejects trailing bytes.}

@defthing[max-encoded-value-size exact-positive-integer?]{The 64 MiB byte budget.}
@defthing[max-value-depth exact-positive-integer?]{The maximum container nesting depth.}
@defthing[max-value-nodes exact-positive-integer?]{The aggregate value-node budget.}

@section{Structured errors}

@defproc[(app-error? [value any/c]) boolean?]{Recognizes a transport-neutral structured error.}
@defproc[(make-app-error [code app-error-code?]
                         [message string?]
                         [data app-value? app-null])
         app-error?]{Constructs a transport-neutral error value.}
@defproc[(app-error-code? [value any/c]) boolean?]{Recognizes portable kebab-case error tokens.}
@defproc[(app-error-code [error app-error?]) string?]{Returns the error code.}
@defproc[(app-error-message [error app-error?]) string?]{Returns the human-safe message.}
@defproc[(app-error-data [error app-error?]) app-value?]{Returns the structured data value.}

@section{Schemas}

A schema describes application messages without selecting their transport.
Rivet can map a command to an RVT1 RPC while Glaze maps it to a GLZ1 invoke.

@defstruct*[scalar-type ([name symbol?])]
@defstruct*[list-type ([element schema-type?])]
@defstruct*[map-type ([value schema-type?])]
@defstruct*[optional-type ([element schema-type?])]
@defstruct*[reference-type ([name string?])]

@defthing[Null scalar-type?]
@defthing[Bool scalar-type?]
@defthing[Int64 scalar-type?]
@defthing[Float64 scalar-type?]
@defthing[String scalar-type?]
@defthing[Bytes scalar-type?]
@defthing[Value scalar-type?]
@defthing[Error scalar-type?]
@defthing[Unit scalar-type?]

@defstruct*[schema-field ([name string?] [type schema-type?])]
@defstruct*[schema-record ([name string?] [fields (listof schema-field?)])]
@defstruct*[schema-enum ([name string?] [cases (listof string?)])]
@defstruct*[schema-parameter ([name string?] [type schema-type?])]
@defstruct*[schema-command ([name string?]
                            [parameters (listof schema-parameter?)]
                            [result schema-type?]
                            [error-codes (listof app-error-code?)])]
@defstruct*[schema-event ([name string?] [type schema-type?])]
@defstruct*[schema-state ([name string?] [type schema-type?])]

@defproc[(make-app-schema [id string?]
                          [revision exact-nonnegative-integer?]
                          [#:records records list? null]
                          [#:enums enums list? null]
                          [#:commands commands list? null]
                          [#:events events list? null]
                          [#:states states list? null])
         app-schema?]{Validates references, uniqueness, type placement, and names, then returns a canonical schema.}
@defproc[(app-schema? [value any/c]) boolean?]{Recognizes a validated application schema.}
@defproc[(app-schema-id [schema app-schema?]) string?]{Returns the schema identity.}
@defproc[(app-schema-revision [schema app-schema?]) exact-nonnegative-integer?]{Returns the schema revision.}
@defproc[(app-schema-records [schema app-schema?]) (listof schema-record?)]{Returns the records in canonical declaration order.}
@defproc[(app-schema-enums [schema app-schema?]) (listof schema-enum?)]{Returns the enums in canonical declaration order.}
@defproc[(app-schema-commands [schema app-schema?]) (listof schema-command?)]{Returns the commands in canonical declaration order.}
@defproc[(app-schema-events [schema app-schema?]) (listof schema-event?)]{Returns the events in canonical declaration order.}
@defproc[(app-schema-states [schema app-schema?]) (listof schema-state?)]{Returns the states in canonical declaration order.}
@defproc[(schema-type? [value any/c]) boolean?]{Recognizes scalar, list, map, optional, and named-reference type descriptors.}
@defproc[(schema-name? [value any/c]) boolean?]{Recognizes a non-empty schema identity of at most 255 UTF-8 bytes, excluding control, format, and surrogate code points. Names preserve Racket punctuation and Unicode; consumers map them to collision-checked local identifiers.}
@defproc[(schema-type->app-value [type schema-type?]) app-value?]{Returns the normative introspection value for one type descriptor.}
@defproc[(app-schema->app-value [schema app-schema?]) app-value?]{Returns the normative introspection value for schema contract 1.}
@defproc[(encode-app-schema [schema app-schema?]) bytes?]{Canonically encodes the introspection value.}

The scalar descriptors are @racket[Null], @racket[Bool], @racket[Int64],
@racket[Float64], @racket[String], @racket[Bytes], @racket[Value],
@racket[Error], and @racket[Unit]. Compound descriptors use
@racket[list-type], @racket[map-type], @racket[optional-type], and
@racket[reference-type]. Definitions use @racket[schema-field],
@racket[schema-record], @racket[schema-enum], @racket[schema-parameter],
@racket[schema-command], @racket[schema-event], and @racket[schema-state].

@section[#:tag "keel-check"]{Checking values against types}

@defmodule[keel/check]

A schema type names a shape; checking decides whether a value fits it.
Records are closed: a map with a key the record does not declare does not
match. References resolve against the records and enums of one
@racket[app-schema?].

@defproc[(app-value-matches-type? [type schema-type?] [value app-value?] [schema app-schema?]) boolean?]{Reports whether @racket[value] fits @racket[type].}
@defproc[(check-app-value [type schema-type?] [value app-value?] [schema app-schema?] [who symbol? 'check-app-value]) app-value?]{Returns @racket[value] when it fits; otherwise raises @racket[exn:fail?] naming the path and expected type of the first mismatch.}
@defproc[(type-mismatch [type schema-type?] [value app-value?] [schema app-schema?] [path (listof string?) '()]) (or/c #f mismatch?)]{Returns @racket[#f] or the first mismatch.}
@defstruct*[mismatch ([path (listof string?)] [expected string?])]{One failed check.}
@defproc[(type->string [type schema-type?]) string?]{A short diagnostic name such as @racket["(Listof String)"].}

@section[#:tag "keel-json"]{JSON text}

@defmodule[keel/json]

@defproc[(write-app-json [value app-value?] [out output-port? (current-output-port)]) void?]{Writes one line of JSON with map keys in UTF-8 byte order, so the same value always produces the same text. Byte strings have no JSON form and are rejected; structured errors are written as objects with @racket["code"], @racket["message"] and @racket["data"].}
@defproc[(app-value->json-string [value app-value?]) string?]{The same text as a string.}
@defproc[(read-app-json [in input-port? (current-input-port)]) app-value?]{Reads exactly one JSON value and rejects trailing content. JSON @litchar{null} becomes @racket[app-null], arrays become lists and objects become canonical maps with string keys. Integers stay exact and decimals stay inexact.}
@defproc[(json-string->app-value [text string?]) app-value?]{Reads one JSON value from a string.}

@section[#:tag "keel-operation"]{Operations}

@defmodule[keel/operation]

An operation is one use case an application exposes to agents and scripts:
a @racket[schema-command?] plus a description, a permission level and a
handler. Command line and MCP adapters are thin layers over the same
table. Permissions are data for the application's own authorization policy;
this module records them and never enforces them.

@defstruct*[operation ([command schema-command?] [description string?] [permission permission?] [handler procedure?])]{One operation. The handler receives a canonical map of the supplied arguments and returns an app-value, or an @racket[app-error?] for a business failure.}
@defstruct*[operation-table ([schema app-schema?] [operations hash?])]{Operations keyed by name, paired with the schema their references resolve against. Build it with @racket[make-operation-table].}
@defstruct*[call-result ([ok? boolean?] [value app-value?])]{The outcome of one call: a result when @racket[ok?] is true, otherwise an @racket[app-error?].}
@defthing[permissions (listof symbol?)]{The permission levels: @racket['read], @racket['write] and @racket['sensitive].}
@defproc[(permission? [value any/c]) boolean?]{Recognizes a permission level.}
@defproc[(make-operation [name schema-name?] [parameters (listof schema-parameter?)] [result schema-type?] [error-codes (listof app-error-code?) '()] [#:description string? ""] [#:permission permission? 'read] [#:handler handler procedure?]) operation?]{Builds the command descriptor and the operation together.}
@defproc[(make-operation-table [operations (listof operation?)] [schema app-schema? (make-app-schema "operations" 0)]) operation-table?]{Rejects duplicate names. Pass the application's schema when parameters or results reference its records or enums.}
@defproc[(operation-table-names [table operation-table?]) (listof string?)]{Sorted operation names.}
@defproc[(lookup-operation [table operation-table?] [name string?]) (or/c operation? #f)]{Finds one operation.}
@defproc[(call-operation [table operation-table?] [name string?] [input app-value?]) call-result?]{Validates @racket[input] against the parameters, calls the handler, and checks the result against the declared result type. Argument problems are reported as @racket{invalid-args}; an unknown name as @racket{unknown-operation}; a result of the wrong type as @racket{internal-error}. A @racket[Unit] result normalizes to @racket[app-null].}
@defproc[(operation->app-value [operation operation?]) app-value?]{The introspection value: name, description, permission, parameters with types and optionality, result type and declared error codes.}
@defproc[(operation-table->app-value [table operation-table?]) (listof app-value?)]{Introspection values sorted by name.}

@section[#:tag "keel-cli"]{Command line}

@defmodule[keel/cli]

@defproc[(operations-cli [table operation-table?] [argv (or/c vector? list?)] [#:program program string?] [#:version version string? ""] [#:out out output-port? (current-output-port)]) exact-nonnegative-integer?]{Runs one command line against the table, writes JSON to @racket[out] and returns the exit code; the caller decides whether to exit. With no arguments or @litchar{--help} it lists the operations. With an operation name and @litchar{--help} it describes that operation. Otherwise it calls the operation with @litchar{key=value} arguments and an optional @litchar{--in file} holding a JSON object (@litchar{-} reads stdin); later arguments override the file.}

Arguments typed as @racket[Int64], @racket[Float64] and @racket[Bool] parse from their literal text, @racket[String] arguments are taken literally, enum references read as bare words, and every other type is read as JSON text. Output is always JSON: the result on success, or @litchar{{"error":{"code","message","data"}}} on failure.

@defthing[exit-ok exact-nonnegative-integer?]{0: the operation succeeded.}
@defthing[exit-operation-error exact-nonnegative-integer?]{1: the operation failed or rejected its arguments.}
@defthing[exit-usage-error exact-nonnegative-integer?]{2: the command line itself was wrong.}

@section{Schema compatibility}

Two schema revisions are comparable without a transport. A change is
@racket['breaking] when an existing peer can observe a different value, name,
type, or closed case set, and @racket['compatible] otherwise. Revision numbers
are not interpreted: callers decide whether a revision replaces, supersedes, or
accompanies the old one.

@defstruct*[schema-change ([severity (or/c 'breaking 'compatible)]
                           [path string?]
                           [detail string?])]{
One reviewable difference. @racket[path] is a stable dotted location such as
@racket["records.Order.fields.total"], and @racket[detail] explains the rule
that fired.}

@defproc[(app-schema-changes [old app-schema?] [new app-schema?])
         (listof schema-change?)]{
Returns every difference from @racket[old] to @racket[new], sorted by
@racket[path]. Breaking rules include removing a record, field, enum, command,
parameter, event, or state; adding a required record field, a command parameter,
or a closed enum case; changing any type or command result; adding or removing
a declared command error code; and changing the schema identity. Compatible
rules include adding a record, enum, command, event, or state, and adding an
optional record field.}

@defproc[(schema-compatible? [old app-schema?] [new app-schema?]) boolean?]{
Returns @racket[#t] when @racket[app-schema-changes] reports no
@racket['breaking] change, meaning peers built against @racket[old] can keep
operating against @racket[new] under the documented wire rules.}

@section{Lifecycle}

@defthing[lifecycle-states (listof symbol?)]{The lifecycle vocabulary, in order: @racket['starting], @racket['ready], @racket['running], @racket['stopping], and @racket['stopped].}
@defthing[lifecycle-initial-state symbol?]{The state every shared runtime starts in: @racket['starting].}
@defproc[(lifecycle-state? [value any/c]) boolean?]{Recognizes @racket['starting], @racket['ready], @racket['running], @racket['stopping], and @racket['stopped].}
@defproc[(lifecycle-terminal-state? [value any/c]) boolean?]{Recognizes the terminal lifecycle state, @racket['stopped].}
@defproc[(lifecycle-transition? [from lifecycle-state?] [to lifecycle-state?]) boolean?]{Reports whether the transition is part of the shared lifecycle contract.}
@defthing[request-terminal-outcomes (listof symbol?)]{The mutually exclusive request outcomes: @racket['succeeded], @racket['failed], @racket['cancelled], and @racket['timed-out].}
@defproc[(request-terminal-outcome? [value any/c]) boolean?]{Recognizes the mutually exclusive request outcomes.}

@section[#:tag "keel-further-reading"]{Further reading}

The normative wire contract, including the tag table and the compatibility
discipline, is
@hyperlink["https://github.com/turlamai-labs/keel/blob/main/docs/contract-v1.md"]{docs/contract-v1.md}
in the repository. @hyperlink["https://github.com/turlamai-labs/keel"]{github.com/turlamai-labs/keel}
hosts the source, the golden corpus, and the issue tracker;
@hyperlink["https://keel.jrtx.site/"]{keel.jrtx.site} is the contract homepage.
Rivet and Glaze embed this contract behind their own transport envelopes.

@section{Semantic versions}

@defmodule[keel/semver]

Strict SemVer 2.0 syntax and precedence. Build metadata is validated but
ignored for ordering. Numeric prerelease identifiers contain only ASCII
digits; all other identifiers compare lexically. Update channel policy
and signed manifest formats remain outside this module.

@defproc[(semver? [value any/c]) boolean?]{Recognizes a valid SemVer 2.0 string.}
@defproc[(semver-compare [left string?] [right string?]) (or/c -1 0 1)]{Returns relative precedence; malformed versions raise a contract exception.}
@defproc[(semver<? [left string?] [right string?]) boolean?]{Tests lower precedence.}
@defproc[(semver<=? [left string?] [right string?]) boolean?]{Tests lower or equal precedence.}
@defproc[(semver=? [left string?] [right string?]) boolean?]{Tests equal precedence, ignoring build metadata.}
@defproc[(semver>=? [left string?] [right string?]) boolean?]{Tests higher or equal precedence.}
@defproc[(semver>? [left string?] [right string?]) boolean?]{Tests higher precedence.}

@section{Shared update validation}

@defmodule[keel/update-contract]

Pure predicates for future common update manifests: @racket[update-version-range?],
@racket[update-artifact-sha256?], @racket[update-artifact-size?],
@racket[update-artifact-identity?], and @racket[unique-update-artifact-identities?].
See @hyperlink["https://github.com/turlamai-labs/keel/blob/main/docs/update-contract.md"]{the validation contract}
for argument shapes and legacy compatibility constraints. These predicates do
not authenticate updates or change either consumer's existing manifest format.

@section{Normalized update model}

@defmodule[keel/update-manifest]

@defstruct*[update-artifact ([platform string?] [architecture string?] [url string?] [sha256 string?] [size exact-positive-integer?] [installer string?] [arguments (listof string?)] [component (or/c #f string?)] [signature (or/c #f string?)])]{Guarded normalized artifact; signature is opaque metadata, not verification evidence.}
@defstruct*[update-manifest ([application-id string?] [version string?] [build exact-positive-integer?] [channel string?] [published-at string?] [minimum-version string?] [previous-version (or/c #f string?)] [rollback-allowed? boolean?] [rollout exact-integer?] [artifacts (listof update-artifact?)])]{Guarded normalized manifest; no wire encoding or trust decision.}
@defproc[(update-artifact-identity [artifact update-artifact?]) list?]{Returns the four-part component-aware identity.}

@section{Canonical update payload}

@defmodule[keel/update-manifest-codec]

@defproc[(encode-update-manifest [manifest update-manifest?]) bytes?]{Encodes the normalized manifest using the Keel value codec and the versioned payload schema.}
@defproc[(decode-update-manifest [payload bytes?]) update-manifest?]{Rejects unknown formats, missing or extra fields and noncanonical bytes. Decoding is not authentication.}

@section{Update signature envelope}

@defmodule[keel/update-signature]

@defstruct*[update-signature-envelope ([key-id string?] [payload bytes?] [signature bytes?])]{An unverified envelope with immutable snapshots.}
@defproc[(update-signature-input [key-id string?] [payload bytes?]) bytes?]{Produces domain-separated signing bytes.}
@defproc[(encode-update-signature-envelope [envelope update-signature-envelope?]) bytes?]{Encodes the closed envelope.}
@defproc[(decode-update-signature-envelope [raw bytes?]) update-signature-envelope?]{Decodes an unverified envelope.}
@defproc[(verify-update-signature-envelope [envelope update-signature-envelope?] [verifier procedure?]) update-manifest?]{Calls the trusted external verifier with key ID, signing input and signature; only exact true permits payload decoding. Consumer trust and installation policy remain separate.}
