# Documentation

What 1.0 makes public and promises, the guides on HexDocs, `usage-rules.md`
for the coding agent of a user, and how CI keeps all of it true. It is the
design of feature
[#13](https://github.com/jeanparpaillon/ecto3_mnesia/issues/13), part of the
story [#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 3: 1.0.0 on Hex`, done in workstream 5 (tasks 5.1 to 5.4).

What the pages say of the code changes with it: a change that users see
changes its guide in the same commit, and the tests of §3 fail when a page
quotes code the example lacks. Feature
[#12](https://github.com/jeanparpaillon/ecto3_mnesia/issues/12) (workstream
4, [schema-changes.md](schema-changes.md)) added to `guides/migrations.md`
as each of its tasks landed.

## 1. Goal

An Elixir developer who has never seen the project reads HexDocs and gets a
repository running on Mnesia: dependencies, configuration, `mix ecto.create`,
a first migration, a schema, inserts and queries, tests. They learn there
what Mnesia changes compared with an SQL adapter: the record names, the copies
of a table on nodes, the transactions that Mnesia restarts, what is
not supported. Their coding agent gets the same rules from `usage-rules.md`,
which `mix usage_rules.sync` copies into the project's agent instructions.

**Done when**, from #13: `mix docs` builds without a warning, and a reader
reaches a working repository from the guide alone; in a new project,
`mix usage_rules.sync` picks up the rules of ecto3_mnesia.

Out of scope: the guide to upgrade from 0.3 to 1.0, the package's links and
the publishing of HexDocs, all in
[#14](https://github.com/jeanparpaillon/ecto3_mnesia/issues/14).
`guides/migrate_to_03.md` stays as it is until then; #14 added
`guides/upgrading.md` ([releasing.md](releasing.md) §3.3).

## 2. Prior art

- **ecto_sql's `Ecto.Adapters.Postgres`**: the moduledoc is the reference
  of the adapter. It has "Features", then "Options" grouped by kind
  ("Migration options", "Connection options", "Storage options"), each one a
  bullet `:option` with its default. The functions Ecto calls are not shown:
  only `extensions/0`.
- **ecto_sqlite3's `Ecto.Adapters.SQLite3`**: the same "Options", then
  "Limitations and caveats", with a subsection for each, all in the
  moduledoc.
- **[`usage_rules`](https://hex.pm/packages/usage_rules) 1.3**: a package
  puts `usage-rules.md` at its root, and lists it in `files:`. Sub-rules are
  `usage-rules/<topic>.md`, named `package:topic`. The user configures
  `usage_rules:` in their `mix.exs` and runs `mix usage_rules.sync`, with no
  arguments. No length is required: "perhaps for your package only a few
  lines are necessary".
- **erlang-dbus**, by the same maintainer, has solved the same problem:
  each block of code in its README and its guides is quoted from its example,
  which its tests run (`tools/check-guide.escript`). Its `usage-rules.md` has at
  most 150 lines, and its code is compiled and run by a suite
  ([CLAUDE.md](https://github.com/jeanparpaillon/erlang-dbus/blob/master/CLAUDE.md),
  "Conventions").

## 3. Decisions

- **Public in 1.0: `Ecto.Adapters.Mnesia` and `Ecto.Adapters.Mnesia.Error`.**
  Every other module has `@moduledoc false`: `Constraint`, `Constraint.Proto`,
  `Query`, `Query.Qlc`. After 4.1, no Mix task of the adapter is left.
  `next_id/2` and the `Ecto.Adapter` callbacks get `@doc false`: Ecto calls
  them, an application never does, as on the page of
  `Ecto.Adapters.Postgres`. The reasoning of the design pages, such as what
  the moduledoc of `Query` says about `MatchSpec` and `Qlc`, moves to a code
  comment or to [performance.md](performance.md). It stays out of HexDocs.
- **The moduledoc of the adapter is its reference; the guides are how to
  use it.** As on ecto_sql and ecto_sqlite3, the moduledoc has the
  repository options (`:nodes`, `:timeout`, `:unsupported_ddl`, and the
  directory from `:mnesia, :dir`, with their defaults), the `options:` of
  `table/2` in a migration, and "Limitations". It links to the guides for
  the rest. Each fact is in one place, and the others link to it.
- **What 1.x promises** is a section of that moduledoc, "Compatibility":
  - the names of the two public modules, and the `reason` field of `Error`;
  - the repository options and the `options:` of `table/2`, with their
    meaning;
  - the constraint errors given to a changeset (`unique_constraint/3`,
    `foreign_key_constraint/3`, `no_assoc_constraint/3`);
  - the data on disc: every 1.x reads the tables, the table property
    `:ecto3_mnesia` (every version) and the rows of `mnesia_constraints` and
    `mnesia_id_seq` written by an earlier 1.x, and by 0.3.

  Nothing else is promised. Internal modules may change in a minor release.
- **Three guides, and a short README.** The extras of HexDocs, in this order:
  - `README.md`: what the adapter is, for whom, the requirements, the
    dependency line, and links to the guides. It is the main page.
  - `guides/getting-started.md`: from `mix new` to a repository that
    migrates, inserts, queries with a preload, and is tested.
  - `guides/migrations.md`: what ecto_sql's DDL does on Mnesia, what is
    passed over (`:unsupported_ddl`), what always raises and why, and what
    each command costs (`alter` rewrites every record, writes with a unique
    index are serialised, a foreign key needs an index). It takes over from
    the README section "Migrations" and from the paragraph of #12 that it
    hands to this feature ([schema-changes.md](schema-changes.md) §4.6).
  - `guides/mnesia.md`, "What Mnesia changes": the record names, and tables
    made by 0.3 or by hand; values stored as terms (no column types, dates
    as integers); copies of a table on `nodes`; the start waits for every
    table; transactions that Mnesia restarts, so no side effect inside them;
    which `where` reads by key or by index, and the measured speed table now
    in the README; what is not supported (fragments, aggregates,
    `many_to_many`, `left_join`, `insert_all` placeholders).
  - Grouped as "Guides", then "Upgrading": `upgrading.md`, from 0.3 to
    1.0, which took over the README's section "From the old API"
    ([releasing.md](releasing.md) §3.3), then `migrate_to_03.md`. The
    README's "Upgrading" links to both.
- **Testing is in the getting-started guide.** There is no sandbox:
  `Ecto.Adapters.SQL.Sandbox` is SQL's, and Mnesia cannot roll back a test
  without serialising every table. The guide shows what the example does: a
  Mnesia directory for the tests, migrated before `mix test`, and tests that
  clean their own rows, with `async: false` on shared tables.
- **The Elixir code of a published page is quoted from the examples.**
  This is erlang-dbus's rule. A test of the adapter (`test/docs_test.exs`)
  reads each ```` ```elixir ```` block of the README, the guides and
  `usage-rules.md`, and fails when its lines are not found one after
  another, ignoring indentation, in a file of `examples/blog`, or of
  `examples/upgrade`, which the guide from 0.3 quotes
  ([releasing.md](releasing.md) §3.3). CI already compiles, migrates, tests
  and rolls back the blog, and runs the upgrade, so the code of the pages
  runs. Code that must not run, such as a migration that raises, is in
  a block with another language, `text`. A block that is right but cannot be
  in the example, such as the dependency line, which the example writes as
  a path, follows a line `<!-- not in the examples: <reason> -->`, hidden on
  HexDocs: the test skips it, and fails on an empty reason. The example grows to cover what
  the guides show.
- **Links.** A published page links to another published page or file with a
  relative link, which ExDoc checks. It links to a file that is not
  published, such as a design of `docs/` or the example, with a GitHub URL on
  `master`. The same test fails when such a URL names a path that does not
  exist in the repository. External sites are not checked. CI runs
  `mix docs --warnings-as-errors`, in `:dev`, where ExDoc is.
- **`usage-rules.md` is one file, of at most 110 lines, without
  sub-rules.** The adapter has one topic. It says what an agent gets wrong
  when it assumes an SQL adapter:
  - no SQL, `fragment` or sandbox;
  - no DDL in a transaction;
  - tables only through migrations, with Mnesia's `options:`;
  - `:unsupported_ddl`;
  - aggregates and `left_join`;
  - no side effect in a transaction;
  - index what you filter on;
  - the two public modules.

  It links to HexDocs for the rest. The test checks its length and its code
  as for the guides. It is in `files:` of the package, with what Hex would
  take by default (`lib`, `mix.exs`, `README.md`, `LICENSE.md`,
  `CHANGELOG.md`). CI tries the package that `mix hex.build` makes
  ([releasing.md](releasing.md) §3.2), so a file left out of it is found by
  the commit that leaves it out.
- **`mix usage_rules.sync` is proved in CI**, in the job that makes a
  new project depend on the adapter: the project adds `{:usage_rules, "~>
  1.3", only: :dev}` and `usage_rules: [file: "AGENTS.md", usage_rules:
  [:ecto3_mnesia]]`, syncs, and finds the first heading of our rules in
  `AGENTS.md`.
- **`main: "readme"`.** Ecto's own main page is its module; this one
  keeps the README, which GitHub shows too.
- **The design documents keep the rationale.** Once the guides hold what
  users need, [migrations.md](migrations.md) loses the sentence that it
  "stays until the guide on migrations holds what users need". The
  sections that a guide repeats link to the guide.

## 4. Design

### Public modules and CI

The internal modules have `@moduledoc false`, the callbacks and
`next_id/2` `@doc false`, so that `mix docs` gives no warning about types or
modules. The moduledoc of `Ecto.Adapters.Mnesia` is written as §3 says:
options, table options, limitations, compatibility, with links to the
guides. ExDoc is required at `~> 0.40`: `--warnings-as-errors` arrived in
ExDoc 0.36, and 0.31 accepted the flag and ignored it, so a build there
proved nothing. The lint job of CI runs
`MIX_ENV=dev mix docs --warnings-as-errors`.

The docs are built in `:dev`, where `test/benchmark` is compiled for
`mix benchmark` and `mix profile`. `filter_modules` leaves out every module
whose source is there: none of them ships. ExDoc then warns about an inline
`` `mix benchmark` `` in a page, which it links to the filtered task, and
`skip_code_autolink_to` does not cover a Mix task. A page names those tasks
in a block of code, which ExDoc does not link.

### Getting started, and the test of the pages

`guides/getting-started.md` follows `examples/blog`, block by block:
`mix.exs`, `config/config.exs`, `Blog.Repo`, `mix ecto.create`, the
migrations, `Blog.Post` and `Blog.Comment`, an insert and a query with a
preload, the tests.

For that, the example has a Mnesia directory per environment, so that the
tests never touch the records of `:dev`; a `test` alias that creates and
migrates the directory of `:test` first, as Phoenix does for SQL; and a
`setup` that cleans the rows of its tests. The alias would migrate again a
version lost on its way to the disc, and hide it. So CI's `example` job
checks with `mix ecto.migrations`, in a VM started after `mix ecto.migrate`,
that every migration is up.

The README's dependency line asks for `~> 1.0`, the version this
documentation describes and #14 publishes. `test/docs_test.exs` checks the
code and the links of the pages (§3), in `mix test`, on both CI jobs.

### Migrations and Mnesia

`guides/migrations.md` and `guides/mnesia.md` hold what the README listed:
"Migrations", "What works", "Known issues" and "Query speed". The speed
table keeps its date and its commit. `mix benchmark`, which needs a clone of
the repository, is named with a GitHub URL to
[performance.md](performance.md). The migrations guide says that dialyzer
may warn in the application about `options:` given as a keyword list,
because ecto_sql types it as a string; [migrations.md](migrations.md) §4
leaves that to the guide.

The migrations guide was written before workstream 4 was done, by the
maintainer's choice, and not once at its end. It describes the code of its
day: each task of workstream 4 updated it with what it added, and 4.5
removed its "Not supported yet", once nothing was left in it
([schema-changes.md](schema-changes.md) §4.6).

### `usage-rules.md`

A summary of the guides for an agent, with no fact of its own. The
package's `files:` lists it, with what Hex takes by default but `priv`,
which holds nothing of the package and would ship the PLTs of a local
`mix dialyzer`, and `.formatter.exs`, which exports nothing. Its limit is
110 lines, not the 100 first guessed: under 100, a rule or a block of the
example goes, and each one is a mistake that an agent makes on Mnesia.

The `dependent` job of CI syncs it (§3). `usage_rules` 1.3 reads a path
dependency as it reads one from Hex, so the job proves the sync on the
package unpacked ([releasing.md](releasing.md) §3.2), not after a release. Without a terminal, `mix usage_rules.sync`
asks for confirmation and crashes: the job gives it `--yes`, and the README
says so. The README shows the two lines of `mix.exs`, exempted from the
example, which has no coding agent.

## 5. Model check

- **Ecto.** No callback changes. The doc attributes on `@impl` functions
  change nothing that Ecto reads. The pages link to Ecto's and ecto_sql's
  HexDocs, which ExDoc resolves from the dependencies.
- **Mnesia.** No access path changes. The guide states the paths that
  [performance.md](performance.md) §5 decided: a `where` with `==` or `in` on
  the key or an indexed field reads by key or by index, anything else scans.
- **Data in place.** Nothing is written. The "Compatibility" section makes a
  promise about the data on disc, and the conversions of 4.1 already keep it.
- **Cost.** None: `mix benchmark` is not run. The speed table is moved, not
  measured again.
- **Failure.** In CI:
  - a warning of ExDoc fails the build;
  - a block of a page that is not in the example fails `mix test`;
  - so does a GitHub URL to a missing path, or `usage-rules.md` over its
    length;
  - the `dependent` job fails when `AGENTS.md` lacks the rules.

