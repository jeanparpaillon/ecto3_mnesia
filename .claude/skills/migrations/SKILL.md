---
name: migrations
description: Use when working on a workstream 2 task (Migrations) in ecto3_mnesia - mix ecto.migrate and mix ecto.rollback on Mnesia, the behaviour Ecto.Adapter.Migration of ecto_sql (execute_ddl/3, lock_for_migrations/3, supports_ddl_transaction?/0), Ecto.Adapters.Mnesia.DDL, schema_migrations, the layout of a record read from :mnesia.table_info (record_name, attributes) rather than the schema, Source.new/2, queries without a schema, type/2 in queries, the table property {:ecto3_mnesia, %{version, primary_key, indexes}}, create/drop of tables and indexes, table(…, options: [...]) for Mnesia options, the repository option :unsupported_ddl, references and foreign keys by name, waiting for every table at start, and examples/blog. Tasks 2.1 to 2.5, feature #11.
---

# Workstream 2 — Migrations

`mix ecto.migrate` and `mix ecto.rollback` of ecto_sql create and drop the
tables of an application on Mnesia. Feature
[#11](https://github.com/jeanparpaillon/ecto3_mnesia/issues/11) of the story
[#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9), milestone
`v1 1: MVP`.

## Read first

| What | Where |
|---|---|
| The task | `gh issue view <n> -R jeanparpaillon/ecto3_mnesia`; before it is filed, `docs/issues/2_*.md` |
| The design | `docs/migrations.md`: what ecto_sql asks (§2), what stands in the way (§3), decisions (§5), design (§6), tests (§7) |
| What comes before | `docs/ecto-versions.md` (workstream 1): Ecto 3.11+, failures raise |
| ecto_sql | `deps/ecto_sql/lib/ecto/adapter/migration.ex`, `migrator.ex`, `migration/runner.ex`, `migration/schema_migration.ex` |

Tasks: 2.1 (#22), 2.2 (#4, whose commit closes #5 too), 2.3 (#6), 2.4
(#23), 2.5 (#24). Whether one is
open or done, ask `gh`; this file never says. **The code wins over the plan**
once a task is merged.

## Decided, not to reopen

- The table gives the layout (record name, attributes), the schema gives the
  fields, mapped by name. Tables of 0.3 and of the old API keep working.
- What Mnesia does not keep (primary key order, Ecto indexes) is the table
  property `{:ecto3_mnesia, %{version: 1, …}}`: persisted, so versioned.
- `supports_ddl_transaction?/0` is `false` (`nested_transaction`), whatever
  #5 said. `lock_for_migrations/3` is `:global.trans/3`.
- What Mnesia can never do is passed over under `:unsupported_ddl` (`:warn`
  default, `:ignore`, `:raise`), as log entries returned by `execute_ddl/3`.
  What 1.0 will do (`alter`, unique indexes, constraints, `:cascade`) raises
  until #12. A raw SQL string always raises.
- Mnesia options in `table(…, options: [...])`; default `disc_copies` on the
  repository's nodes, `type: :ordered_set`; `:bag` raises. A table needs a
  primary key.
- Foreign keys from `references` hold names, not `%Source{}`; `on_delete` and
  `on_update` warn until #12.
- ecto_sql is optional, `~> 3.11`.
- Out: writes without a schema, `mix ecto.dump`/`load`, caching sources
  (#7), the removal of the old API (#12).

## Easy to break

- **Test through `Ecto.Migrator.run/4`**, with migration modules, not by
  calling `execute_ddl/3`: what ecto_sql sends (the primary key column it
  adds, `schema_migrations`'s commands) is what must work.
- **DDL never runs in a transaction**, `Repo.transaction/2` included: Mnesia
  aborts it with `nested_transaction`.
- **`%Source{}` is persisted** inside the foreign keys of the old API: add
  fields, never rename or remove one.
- **Nothing in `lib/` may need ecto_sql** outside the code guarded by
  `Code.ensure_loaded?(Ecto.Adapter.Migration)`: build with and without it.
- **An index belongs to columns in Mnesia, to a name in Ecto**: dropping one
  Ecto index must not remove a column another one uses.
- **A table on disc is loaded after Mnesia starts**: a test that migrates and
  queries in the same VM does not prove a restarted application finds its
  tables; the example (2.5) does.
- **Ecto's query cache holds the layout of a table**: after a DDL command,
  a cached query reads the old positions and returns the wrong column
  without an error. Every command of `execute_ddl/3` empties
  `adapter_meta.cache`; a test drops a table, creates it again with its
  attributes in another order, and runs the same query.
- `create_if_not_exists` succeeds on an existing table whatever its layout,
  as in SQL: do not "fix" it.

## Order and checks

2.1 → 2.2 → 2.3 → 2.4 → 2.5 (2.5 also after 1.4). Workstream 3 (Query speed)
builds on 2.1. Each task adds its line to `CHANGELOG.md`.

Before a task is done, on the newest toolchain: `mix compile
--warnings-as-errors` with and without ecto_sql, `mix test`,
`mix format --check-formatted`, `mix credo --strict`, `mix dialyzer`, and the
CI of 1.4.

Start a task by assigning it
(`gh issue edit <n> -R jeanparpaillon/ecto3_mnesia --add-assignee @me`); the
commit that finishes it ends with `Closes #<n>`, an earlier one says
`Part of #<n>`.

## When the workstream is done

`docs/migrations.md` stays, cut to what explains the code (§3 and §9 go),
until the guide on migrations (#13) holds what users need; the rationale
stays. This skill is removed.
