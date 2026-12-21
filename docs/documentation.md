# Documentation

What 1.0 makes public and promises, the guides on HexDocs, `usage-rules.md`
for the coding agent of a user, and how CI keeps all of it true. It is the
design of feature
[#13](https://github.com/jeanparpaillon/ecto3_mnesia/issues/13), part of the
story [#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 3: 1.0.0 on Hex`. It ends with the tasks of workstream 5.

The code is read at commit `72bc061`, where task 4.1 has removed the old
API. The guides describe the adapter once feature
[#12](https://github.com/jeanparpaillon/ecto3_mnesia/issues/12) (workstream
4, [schema-changes.md](schema-changes.md)) is done, with `alter table` and
unique indexes supported.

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
`guides/migrate_to_03.md` stays as it is until then.

## 2. Today

- **HexDocs** has the README as its main page and `guides/migrate_to_03.md`.
  The moduledoc of `Ecto.Adapters.Mnesia` is one line, "Please find the
  adapter documentation in README". The README installs `~> 0.3`, and
  tells you to clone from GitLab to run the tests.
- **Visible modules**: `Ecto.Adapters.Mnesia`, `.Error`, `.Constraint`,
  `.Constraint.Proto`, `.Query` and `.Query.Qlc`. An application uses only
  the adapter and `Error`; the rest is internal.
  `Ecto.Adapters.Mnesia.next_id/2` is documented, but only `Record` calls
  it. Every `Ecto.Adapter` callback is shown as "Callback implementation
  for…".
- **`mix docs` warns about 6 things** (ExDoc 0.31.2). In 4 of them, the
  type or the moduledoc of `Query` names a hidden type or module
  (`Source.t()`, `MatchSpec` and two of its types). In the other 2, the
  README links to `docs/performance.md` and `examples/blog`, which are not
  on HexDocs. ExDoc checks the relative links of extras to files, but not
  links to GitHub.
- **No `usage-rules.md`**, and no `files:` in the package, so the defaults of
  Hex would leave it out.
- **What users need is spread out.** Some of it is in the README:
  "Migrations", "What works", "Known issues", "Query speed". Some is only in
  the design documents, which are not published: the `:unsupported_ddl` switch
  and the cost of each path are in the README, but the record names, the
  waiting for tables at start, `nodes` and `timeout` are in
  [migrations.md](migrations.md) §4 and in the code (`Config`, `Storage`).
  Nothing says how to test an application: there is no SQL sandbox.

## 3. Prior art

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

## 4. Decisions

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
  - Grouped as "Guides", then "Upgrading" (`migrate_to_03.md`, and the
    guide of #14 later).
- **Testing is in the getting-started guide.** There is no sandbox:
  `Ecto.Adapters.SQL.Sandbox` is SQL's, and Mnesia cannot roll back a test
  without serialising every table. The guide shows what the example does: a
  Mnesia directory for the tests, migrated before `mix test`, and tests that
  clean their own rows, with `async: false` on shared tables.
- **The Elixir code of a published page is quoted from `examples/blog`.**
  This is erlang-dbus's rule. A test of the adapter (`test/docs_test.exs`)
  reads each ```` ```elixir ```` block of the README, the guides and
  `usage-rules.md`, and fails when its lines are not found one after
  another, ignoring indentation, in a file of `examples/blog`. CI already
  compiles, migrates, tests and rolls back the example, so the code of the
  pages runs. Code that must not run, such as a migration that raises, is in
  a block with another language, `text`. A block that is right but cannot be
  in the example, such as the dependency line, which the example writes as
  a path, follows a line `<!-- not in examples/blog: <reason> -->`, hidden on
  HexDocs: the test skips it, and fails on an empty reason. The example grows to cover what
  the guides show.
- **Links.** A published page links to another published page or file with a
  relative link, which ExDoc checks. It links to a file that is not
  published, such as a design of `docs/` or the example, with a GitHub URL on
  `master`. The same test fails when such a URL names a path that does not
  exist in the repository. External sites are not checked. CI runs
  `mix docs --warnings-as-errors`, in `:dev`, where ExDoc is.
- **`usage-rules.md` is one file, of at most 100 lines, without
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
  `CHANGELOG.md`). [#14](https://github.com/jeanparpaillon/ecto3_mnesia/issues/14)
  tests the package that `mix hex.build` makes.
- **`mix usage_rules.sync` is proved in CI**, in the job that makes a
  new project depend on the adapter: the project adds `{:usage_rules, "~>
  1.3", only: :dev}` and `usage_rules: [file: "AGENTS.md", usage_rules:
  [:ecto3_mnesia]]`, syncs, and finds the first heading of our rules in
  `AGENTS.md`.
- **The design documents keep the rationale.** Once the guides hold what
  users need, [migrations.md](migrations.md) loses the sentence that it
  "stays until the guide on migrations holds what users need". The
  sections that a guide repeats link to the guide.

## 5. Design

### 5.1 Public modules and CI

`@moduledoc false` on the internal modules, and `@doc false` on the
callbacks and `next_id/2`. Then `mix docs` gives no warning about types or
modules. The moduledoc of `Ecto.Adapters.Mnesia` is written as §4 says:
options, table options, limitations, compatibility, with links to the
guides that 5.2 and 5.3 write (left out until they exist, so that the build
does not warn). In `mix.exs`, `docs/0` gains `groups_for_extras`, and ExDoc
is required at `~> 0.40`. `--warnings-as-errors` arrived in ExDoc 0.36, and
0.31 accepted the flag and ignored it, so a build there proved nothing. The
lint job of CI runs `MIX_ENV=dev mix docs --warnings-as-errors`.

The docs are built in `:dev`, where `test/benchmark` is compiled for
`mix benchmark` and `mix profile`. `filter_modules` leaves out every module
whose source is there: none of them ships. ExDoc then warns about an inline
`` `mix benchmark` `` in a page, which it links to the filtered task, and
`skip_code_autolink_to` does not cover a Mix task. A page names those tasks
in a block of code, which ExDoc does not link.

The README's broken links are fixed here, by GitHub URLs, so that CI is
green from this task on.

### 5.2 Getting started, and the test of the pages

`guides/getting-started.md` follows `examples/blog`, block by block:

1. `mix.exs`;
2. `config/config.exs`;
3. `Blog.Repo`;
4. `mix ecto.create`;
5. the migrations;
6. `Blog.Post` and `Blog.Comment`;
7. an insert and a query with a preload;
8. the tests.

The example gains what a reader needs and lacks today: a Mnesia directory
per environment, so that the tests never touch the records of `:dev`; a
`test` alias that creates and migrates the directory of `:test` first, as
Phoenix does for SQL; and a `setup` that cleans the rows of its tests.
The alias would migrate again a version lost on its way to the disc, and
hide it. So CI's `example` job checks with `mix ecto.migrations`, in a VM
started after `mix ecto.migrate`, that every migration is up.

The README is cut to its introduction (§4). Its sections go:

- "Installation" to the guide;
- "Migrations", "What works", "Known issues" and "Query speed" to the
  guides of 5.3 (until then, they stay);
- "Tests" (GitLab), replaced by a line on how to run them from GitHub.

The dependency line asks for `~> 1.0`, the version this documentation
describes and #14 publishes.

`test/docs_test.exs` checks the code and the links of the pages (§4). It
runs in `mix test`, like the rest, on both CI jobs.

### 5.3 Migrations and Mnesia

`guides/migrations.md` and `guides/mnesia.md`, as §4 lists them. They take
the README sections that are left, and the moduledoc of the adapter links
to them. The README's "Query speed" table moves into `guides/mnesia.md`,
with its date and its commit. `mix benchmark`, which needs a clone of the
repository, is named with a GitHub URL to
[performance.md](performance.md).

The plan made this task wait for workstream 4, so that the guide would
describe `alter`, unique indexes and `on_delete` once. It was written
before 4.3 to 4.6, at the user's choice: `guides/migrations.md` describes
the code of its day, with unique indexes and with `alter`, constraints and
`:cascade` under "Not supported yet". Each task of workstream 4 updates the
guide with what it adds ([schema-changes.md](schema-changes.md) §4.6), and
4.6 quotes its new migration there.

The migrations guide says that dialyzer may warn in the application about
`options:` given as a keyword list, because ecto_sql types it as a string.
[migrations.md](migrations.md) §4 leaves that to this guide.

### 5.4 `usage-rules.md`

Written last, from the guides. It is a summary for an agent, and adds no new
facts. The package's `files:` lists it. The `dependent` job of CI syncs it
(§4). The CHANGELOG says that the rules exist.

## 6. Model check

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

  If `usage_rules` does not read a path dependency (§8), the sync is proved
  in the release workflow of #14 instead, on the package from Hex.

## 7. Checks

Each task passes what [migrations.md](migrations.md) §7 lists:

- `mix compile --warnings-as-errors` with and without ecto_sql;
- `mix test`, `mix format --check-formatted`, `mix credo --strict` and
  `mix dialyzer`;
- the example, and CI with its lowest job;
- from 5.1 on, `MIX_ENV=dev mix docs --warnings-as-errors` too.

Each task adds its lines to `CHANGELOG.md`. There is no link checker beside
ExDoc and `test/docs_test.exs`, so the links of this page and of the other
pages of `docs/` are checked by hand.

## 8. Open questions

- **Does `usage_rules` read a path dependency?** Its documentation shows
  `deps/<package>/usage-rules.md`, and a path dependency is not copied
  there. Task 5.4 tries it first. §6 says what happens if it does not.
- **The 100 lines of `usage-rules.md`** is a guess from erlang-dbus's 150,
  for a smaller API. Task 5.4 sets the number the test enforces.
- **`main: "readme"`**, or the getting-started guide as the main page.
  Ecto's own main page is its module. This plan keeps the README, which
  GitHub shows too.

## 9. Tasks

Workstream 5, milestone `v1 3: 1.0.0 on Hex`, each one a sub-issue of #13.

| Task | Outcome | Requires |
|---|---|---|
| 5.1 ([#35](https://github.com/jeanparpaillon/ecto3_mnesia/issues/35)) | HexDocs shows the adapter and its error alone, the adapter documents its options and what 1.x keeps, and CI builds the docs without a warning | 4.1 |
| 5.2 ([#36](https://github.com/jeanparpaillon/ecto3_mnesia/issues/36)) | A reader gets a repository running from the getting-started guide, and the code and links of the pages are checked by a test | 5.1 |
| 5.3 ([#37](https://github.com/jeanparpaillon/ecto3_mnesia/issues/37)) | The guides on migrations and on what Mnesia changes hold what the README listed, and the README is an introduction | 5.2, 4.6 |
| 5.4 ([#38](https://github.com/jeanparpaillon/ecto3_mnesia/issues/38)) | `usage-rules.md` is in the package, its code is from the example, and a new project syncs it | 5.3 |

5.1 comes after 4.1, which removed the modules of the old API, so that
none of them is hidden or documented for nothing. 5.2 can run beside the
rest of workstream 4. A skill for the workstream comes with the issues.
