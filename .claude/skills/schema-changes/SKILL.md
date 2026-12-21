---
name: schema-changes
description: Use when working on a workstream 4 task (Schema changes) in ecto3_mnesia - removing the old API (mix mnesia.migrate, Ecto.Adapters.Mnesia.Migration, Migrator, Constraint.ForeignKey, __record_name__, Repo.checkout and add_waited_schemas) and converting the foreign keys 0.3 stored, unique indexes (create unique_index, nulls_distinct, unique_constraint, {:invalid, [unique: name]}, index_read and its table lock), the table property version 2, on_conflict and conflict_target on unique indexes, insert_all on a violated constraint, alter table (add, modify, remove, rename of a column) with :mnesia.transform_table, on_delete and on_update (delete_all, nilify_all, default_all, restrict) in Constraint.Reference, drop with mode :cascade, drop constraint, create constraint check/exclude, examples/blog. Tasks 4.1 to 4.6, feature #12.
---

# Workstream 4 — Schema changes

Migrations alter tables that hold records and enforce unique indexes, the
references follow their `on_delete` and `on_update`, and the old API is
gone. Feature [#12](https://github.com/jeanparpaillon/ecto3_mnesia/issues/12)
of the story [#9](https://github.com/jeanparpaillon/ecto3_mnesia/issues/9),
milestone `v1 2: Complete and fast`.

## Read first

| What | Where |
|---|---|
| The task | `gh issue view <n> -R jeanparpaillon/ecto3_mnesia` |
| The design | `docs/schema-changes.md`: what ecto_sql sends (§2), decisions (§3), design per task (§4), tests (§5), tasks (§8) |
| What it builds on | `docs/migrations.md` (workstream 2): the table property, `Mnesia.DDL`, `:unsupported_ddl`, `Constraint.Reference` |
| ecto_sql | `deps/ecto_sql/lib/ecto/migration.ex`: `%Reference{}`, `%Index{}`, `add/3`, `modify/3`, `remove/1,3`, `rename/2,3`, `constraint/3` |
| Mnesia | `transform_table/3,4` in `mnesia_schema.erl` (`make_transform/4`), `index_read/3` and `mnesia_locker:ixrlock/5`, in the OTP source of the toolchain |

Tasks: 4.1 (#28, old API), 4.2 (#29, unique indexes), 4.3 (#30, upserts),
4.4 (#31, `alter`), 4.5 (#32, referential actions), 4.6 (#33, example and
guide). What a task adds or changes for users goes in
`guides/migrations.md`, not in the README, and in `usage-rules.md` where
its rules say otherwise (at most 110 lines, `test/docs_test.exs`). Whether
one is open or done, ask `gh`; this file never says. **The code wins over
the plan** once a task is merged.

## Decided, not to reopen

- The old API goes first; tables it or 0.3 made keep working, the way to
  create them goes. Foreign keys 0.3 stored are converted at start, not
  dropped.
- Table property version 2: an index is `%{columns:, unique:,
  nulls_distinct:}`, plus `defaults:`. Version 1 is still read; any other
  raises.
- A unique index is checked by the adapter in the write's transaction;
  writes to its table are serialised, and guides/migrations.md says so. `nil` is
  distinct unless `nulls_distinct: false`. A violation is
  `{:invalid, [unique: name]}`, named as ecto_sql names the index.
- `on_conflict: :nothing` covers every unique index; a `conflict_target`
  names the key or one unique index; replace without a target is the key.
- `alter` is `transform_table`, O(n); a rename is `:ignore`. The primary key
  never changes.
- `:nothing` and `:restrict` both refuse a delete or an update of a
  referenced record. A reference stored before 4.5 is `:nothing`.
- Always raise, for good: check and exclusion constraints, a unique index
  with `where:`, a `fragment` default, renaming a table.
- Out: `on_conflict` as a query or a keyword list (`[inc: …]`), which raises
  a clear `ArgumentError`; writes without a schema; `mix ecto.dump`/`load`.

## Easy to break

- **Test through `Ecto.Migrator.run/4`**, with migration modules, as in
  workstream 2: what ecto_sql sends is what must work.
- **Every DDL command empties Ecto's query cache**; an `alter` moves the
  positions of the attributes, and a cached query would read the wrong
  column without an error.
- **`index_read` locks the whole table.** That is what makes a unique check
  correct under concurrency; reading with `dirty_index_read` or outside the
  write's transaction breaks it. The concurrency test waits on a message
  between the check and the commit; it never sleeps.
- **An update must not conflict with itself**: leave the record's own key
  out of the candidates of a unique index.
- **`%Constraint.Reference{}` is persisted**: add fields, never rename or
  remove one, and read a missing field as its default.
- **An Ecto index belongs to a name, a Mnesia index to a column**: dropping
  one, or removing a column, must keep the Mnesia index another Ecto index
  uses.
- **`transform_table` rebuilds Mnesia's indexes** and must keep
  `user_properties`; a test proves it.
- **A check of the whole `alter` runs before its first subcommand**: each
  subcommand is a schema transaction of its own, and none can be undone.
- **ecto_sql 3.11 has no `:default_all` nor `{:default, cols}`**: their
  tests are skipped below 3.15, not removed, and CI's lowest job runs the
  rest.
- **Workstream 3 rewrites the same write paths** (3.3: `update/6`,
  `delete/5`, `update_all`, `delete_all`). 4.3 and 4.5 add a call per record
  there; whichever lands second rebases. Check `git log origin/master` before
  starting either.

## Order and checks

4.1 → 4.2 → (4.3 and 4.4 in parallel) → 4.5 after 4.4 → 4.6 after 4.3 and
4.5.

Before a task is done, on the newest toolchain: `mix compile
--warnings-as-errors` with and without ecto_sql, `mix test`,
`mix format --check-formatted`, `mix credo --strict`, `mix dialyzer`, the
example (`examples/blog`), and CI with its lowest job. Each task adds its
lines to `CHANGELOG.md`.

Start a task by assigning it
(`gh issue edit <n> -R jeanparpaillon/ecto3_mnesia --add-assignee @me`); the
commit that finishes it ends with `Closes #<n>`, an earlier one says
`Part of #<n>`.

## When the workstream is done

`docs/schema-changes.md` stays, cut to what explains the code (§7 and §8
go), until the guide of #13 holds what users need. This skill is removed
(4.6).
